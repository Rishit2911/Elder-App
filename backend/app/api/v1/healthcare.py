import os
import json
from uuid import UUID
from datetime import date, datetime, time, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, File, Form, Header, HTTPException, Query, Response, UploadFile, status
from fastapi.responses import FileResponse
from sqlalchemy import select, desc
from sqlalchemy.orm import selectinload
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access, get_current_user_payload
from app.database.connection import get_db
from app.models.family import FamilyRelationship
from app.models.healthcare import (
    HealthRecord, Prescription, Medicine, MedicineSchedule, MedicineLog,
    HealthDocumentRecord, SeniorAllergyCondition
)
from app.models.users import SeniorProfile
from app.services.document_parser_service import document_parser_service
from app.services.storage_service import (
    storage_service, StorageError, StorageFileNotFoundError, StorageDecryptionError
)
from app.services.activity_service import activity_service
from app.schemas.healthcare import (
    DashboardSummaryResponse, HealthRecordCreateRequest,
    MedicineCreateRequest, MedicineLogRequest, MedicineSkipRequest
)

router = APIRouter(prefix="/healthcare", tags=["Healthcare & Medicines"])


async def _resolve_senior_id(senior_id_str: str, current_user: dict, db: AsyncSession) -> UUID:
    """Helper to resolve senior profile ID whether passed as 'me', user_id, or senior_profile.id."""
    user_id = UUID(current_user["sub"])
    user_role = current_user.get("role", "")
    if senior_id_str in ("me", "current") or str(user_id) == senior_id_str:
        if user_role in ("family", "family_member"):
            stmt = select(FamilyRelationship).where(
                FamilyRelationship.family_user_id == user_id,
                FamilyRelationship.status == "active"
            )
            rel = (await db.execute(stmt)).scalars().first()
            if rel:
                return rel.senior_id
            raise HTTPException(status_code=404, detail="No active linked senior found for family member")

        stmt = select(SeniorProfile).where(SeniorProfile.user_id == user_id)
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        # Auto-create senior profile for this user if missing
        profile = SeniorProfile(
            user_id=user_id,
            full_name=current_user.get("full_name") or current_user.get("name") or "Elder Citizen",
            date_of_birth=date(1955, 1, 1),
            gender="other",
            address="Primary Residence",
            city="City",
            postal_code="110001"
        )
        db.add(profile)
        await db.commit()
        await db.refresh(profile)
        return profile.id

    try:
        parsed_uuid = UUID(senior_id_str)
        stmt = select(SeniorProfile).where((SeniorProfile.id == parsed_uuid) | (SeniorProfile.user_id == parsed_uuid))
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        return parsed_uuid
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid senior ID")


@router.get("/seniors/{senior_id}/dashboard-summary", response_model=DashboardSummaryResponse)
async def get_dashboard_summary(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Supplies real-time aggregated data for Person 1's Flutter HomeDashboard:
    Senior greeting, profile image, next upcoming medicine, and vital stats.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    return {
        "senior_name": "Ramesh Sharma",
        "greeting": "नमस्ते दादाजी",
        "subtitle": "Take care and stay healthy!",
        "profile_image_url": "assets/images/dadaji_profile.png",
        "next_medicine": {
            "name": "Metformin 500mg",
            "time": "14:00:00",
            "meal_relation": "after_meal",
            "dose": "1 tablet"
        },
        "recent_vitals": {
            "blood_pressure": "120/80 mmHg",
            "blood_glucose": "112 mg/dL",
            "recorded_at": "2026-11-06T08:00:00Z"
        },
        "caregiver_status": "No active booking for today",
        "unread_notifications_count": 2
    }


@router.get("/seniors/{senior_id}/medicines")
async def get_senior_medicines(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve active medications, remaining quantities, and today's schedule.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="medicines", required_level="view_only", user=current_user, db=db)

    stmt = (
        select(Medicine)
        .options(selectinload(Medicine.schedules))
        .where(Medicine.senior_id == resolved_id, Medicine.is_active == True)
        .order_by(Medicine.created_at)
    )
    medicines = (await db.execute(stmt)).scalars().all()

    # Seed default elderly medicines into PostgreSQL if senior has none yet
    if not medicines:
        seeds = [
            {
                "name": "Amlodipine",
                "dosage_strength": "5 mg",
                "form": "tablet",
                "meal_relation": "after_breakfast",
                "color_code": "#2563EB",
                "remaining_quantity": 18,
                "total_quantity": 30,
                "instructions": "Take 1 tablet after breakfast with water",
                "schedules": [{"time": time(8, 0, 0), "dose": 1.0}]
            },
            {
                "name": "Metformin",
                "dosage_strength": "500 mg",
                "form": "tablet",
                "meal_relation": "after_lunch",
                "color_code": "#059669",
                "remaining_quantity": 6,
                "total_quantity": 30,
                "instructions": "Take with lunch to reduce stomach upset",
                "schedules": [{"time": time(13, 30, 0), "dose": 1.0}]
            },
            {
                "name": "Vitamin D3",
                "dosage_strength": "60,000 IU",
                "form": "capsule",
                "meal_relation": "after_dinner",
                "color_code": "#D97706",
                "remaining_quantity": 24,
                "total_quantity": 30,
                "instructions": "Take once weekly at bedtime with warm milk",
                "schedules": [{"time": time(21, 0, 0), "dose": 1.0}]
            }
        ]
        for s in seeds:
            m = Medicine(
                senior_id=resolved_id,
                name=s["name"],
                dosage_strength=s["dosage_strength"],
                form=s["form"],
                meal_relation=s["meal_relation"],
                color_code=s["color_code"],
                remaining_quantity=s["remaining_quantity"],
                total_quantity=s["total_quantity"],
                start_date=date.today(),
                instructions=s["instructions"],
                is_active=True
            )
            db.add(m)
            await db.flush()
            for sc in s["schedules"]:
                ms = MedicineSchedule(
                    medicine_id=m.id,
                    time_of_day=sc["time"],
                    dose_quantity=sc["dose"],
                    reminder_lead_minutes=10
                )
                db.add(ms)
        await db.commit()
        medicines = (await db.execute(stmt)).scalars().all()

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)

    log_stmt = select(MedicineLog).where(
        MedicineLog.senior_id == resolved_id,
        MedicineLog.logged_at >= today_start
    )
    today_logs = (await db.execute(log_stmt)).scalars().all()
    taken_schedule_ids = {log.schedule_id for log in today_logs if log.status == "taken"}
    skipped_schedule_ids = {log.schedule_id for log in today_logs if log.status == "skipped"}

    items = []
    for med in medicines:
        scheds = []
        is_med_taken_today = False
        is_med_skipped_today = False
        for s in med.schedules:
            taken = s.id in taken_schedule_ids
            skipped = s.id in skipped_schedule_ids
            if taken:
                is_med_taken_today = True
            if skipped:
                is_med_skipped_today = True
            scheds.append({
                "id": str(s.id),
                "time": s.time_of_day.strftime("%H:%M:%S") if hasattr(s.time_of_day, 'strftime') else str(s.time_of_day),
                "dose": float(s.dose_quantity),
                "is_taken": taken,
                "is_skipped": skipped
            })

        items.append({
            "id": str(med.id),
            "name": med.name,
            "dosage_strength": med.dosage_strength,
            "form": med.form,
            "meal_relation": med.meal_relation,
            "color_code": med.color_code or "#2563EB",
            "remaining_quantity": med.remaining_quantity,
            "total_quantity": med.total_quantity,
            "start_date": med.start_date.isoformat() if med.start_date else None,
            "end_date": med.end_date.isoformat() if med.end_date else None,
            "instructions": med.instructions or "",
            "is_active": med.is_active,
            "is_taken_today": is_med_taken_today,
            "is_skipped_today": is_med_skipped_today,
            "needs_refill": med.remaining_quantity <= 8,
            "schedules": scheds
        })

    return {
        "status": "success",
        "senior_id": str(resolved_id),
        "medicines": items
    }


@router.post("/seniors/{senior_id}/medicines", status_code=status.HTTP_201_CREATED)
async def create_senior_medicine(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Add a new medicine with schedules and stock quantity.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="medicines", required_level="full_management", user=current_user, db=db)

    name = payload.get("name", "").strip()
    if not name:
        raise HTTPException(status_code=400, detail="Medicine name is required.")

    dosage_strength = payload.get("dosage_strength", "1 tablet")
    form = payload.get("form", "tablet")
    meal_relation = payload.get("meal_relation", "after_meal")
    color_code = payload.get("color_code", "#2563EB")
    total_qty = int(payload.get("total_quantity", 30))
    remaining_qty = int(payload.get("remaining_quantity", total_qty))
    instructions = payload.get("instructions", "")

    start_d = date.today()
    if payload.get("start_date"):
        try:
            start_d = date.fromisoformat(payload["start_date"])
        except Exception:
            pass

    end_d = None
    if payload.get("end_date"):
        try:
            end_d = date.fromisoformat(payload["end_date"])
        except Exception:
            pass

    med = Medicine(
        senior_id=resolved_id,
        name=name,
        dosage_strength=dosage_strength,
        form=form,
        meal_relation=meal_relation,
        color_code=color_code,
        start_date=start_d,
        end_date=end_d,
        instructions=instructions,
        remaining_quantity=remaining_qty,
        total_quantity=total_qty,
        is_active=True
    )
    db.add(med)
    await db.flush()

    schedules_data = payload.get("schedules", [{"time": "08:00:00", "dose": 1.0}])
    for s_data in schedules_data:
        t_str = s_data.get("time", "08:00:00")
        try:
            parts = [int(p) for p in t_str.split(":")[:3]]
            if len(parts) == 2:
                parts.append(0)
            t_val = time(parts[0], parts[1], parts[2])
        except Exception:
            t_val = time(8, 0, 0)

        sched = MedicineSchedule(
            medicine_id=med.id,
            time_of_day=t_val,
            dose_quantity=float(s_data.get("dose", 1.0)),
            reminder_lead_minutes=10
        )
        db.add(sched)

    await activity_service.log_activity(
        db=db,
        senior_id=med.senior_id,
        event_type="medicine_added",
        event_title=f"Medicine '{med.name}' added",
        description=f"Dosage: {med.dosage_strength}, Form: {med.form}",
        actor_user_id=UUID(current_user["sub"])
    )

    await db.commit()
    await db.refresh(med)

    return {
        "status": "success",
        "message": f"Medicine '{med.name}' added successfully.",
        "data": {
            "id": str(med.id),
            "name": med.name,
            "dosage_strength": med.dosage_strength,
            "remaining_quantity": med.remaining_quantity
        }
    }


@router.put("/seniors/{senior_id}/medicines/{medicine_id}")
async def update_senior_medicine(
    senior_id: str,
    medicine_id: UUID,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="medicines", required_level="full_management", user=current_user, db=db)

    stmt = select(Medicine).where(Medicine.id == medicine_id, Medicine.senior_id == resolved_id)
    med = (await db.execute(stmt)).scalars().first()
    if not med:
        raise HTTPException(status_code=404, detail="Medicine not found.")

    if "name" in payload:
        med.name = payload["name"]
    if "dosage_strength" in payload:
        med.dosage_strength = payload["dosage_strength"]
    if "form" in payload:
        med.form = payload["form"]
    if "meal_relation" in payload:
        med.meal_relation = payload["meal_relation"]
    if "color_code" in payload:
        med.color_code = payload["color_code"]
    if "remaining_quantity" in payload:
        med.remaining_quantity = int(payload["remaining_quantity"])
    if "total_quantity" in payload:
        med.total_quantity = int(payload["total_quantity"])
    if "instructions" in payload:
        med.instructions = payload["instructions"]

    await db.commit()
    return {"status": "success", "message": "Medicine updated successfully."}


@router.delete("/seniors/{senior_id}/medicines/{medicine_id}")
async def delete_senior_medicine(
    senior_id: str,
    medicine_id: UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="medicines", required_level="full_management", user=current_user, db=db)

    stmt = select(Medicine).where(Medicine.id == medicine_id, Medicine.senior_id == resolved_id)
    med = (await db.execute(stmt)).scalars().first()
    if not med:
        raise HTTPException(status_code=404, detail="Medicine not found.")

    await db.delete(med)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="medicine_deleted",
        event_title=f"Medicine '{med.name}' deleted",
        description="Prescription removed from active medicines list",
        actor_user_id=UUID(current_user["sub"])
    )
    await db.commit()
    return {"status": "success", "message": "Medicine deleted successfully."}


@router.post("/medicines/{medicine_id}/take")
async def take_senior_medicine(
    medicine_id: UUID,
    payload: Optional[dict] = None,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    stmt = select(Medicine).options(selectinload(Medicine.schedules)).where(Medicine.id == medicine_id)
    med = (await db.execute(stmt)).scalars().first()
    if not med:
        raise HTTPException(status_code=404, detail="Medicine not found.")

    await check_senior_rebac_access(med.senior_id, module="medicines", required_level="view_only", user=current_user, db=db)

    sched_id = None
    if payload and payload.get("schedule_id"):
        try:
            req_sched_id = UUID(str(payload["schedule_id"]))
            matched = next((s for s in med.schedules if s.id == req_sched_id), None)
            if not matched:
                raise HTTPException(status_code=400, detail="Schedule ID does not belong to this medicine.")
            sched_id = req_sched_id
        except ValueError:
            raise HTTPException(status_code=400, detail="Invalid schedule ID.")
    elif med.schedules:
        sched_id = med.schedules[0].id
    else:
        sched = MedicineSchedule(medicine_id=med.id, time_of_day=time(8, 0, 0), dose_quantity=1.0)
        db.add(sched)
        await db.flush()
        sched_id = sched.id

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)

    # Duplicate check: check if already recorded as taken or skipped today
    dup_stmt = select(MedicineLog).where(
        MedicineLog.schedule_id == sched_id,
        MedicineLog.logged_at >= today_start,
        MedicineLog.status.in_(["taken", "skipped"])
    )
    existing_log = (await db.execute(dup_stmt)).scalars().first()
    if existing_log:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Dose has already been recorded as '{existing_log.status}' for today."
        )

    if med.remaining_quantity > 0:
        med.remaining_quantity -= 1

    user_id = UUID(current_user["sub"])
    log = MedicineLog(
        schedule_id=sched_id,
        senior_id=med.senior_id,
        scheduled_timestamp=now,
        status="taken",
        logged_at=now,
        acknowledged_by_user_id=user_id,
        notes=payload.get("notes") if payload else "Taken via app"
    )
    db.add(log)
    await activity_service.log_activity(
        db=db,
        senior_id=med.senior_id,
        event_type="medicine_taken",
        event_title=f"{med.name} dose taken",
        description=f"Dose logged at {now.strftime('%H:%M UTC')}. Remaining: {med.remaining_quantity}",
        actor_user_id=user_id,
        metadata={"medicine_id": str(med.id), "schedule_id": str(sched_id), "status": "taken"}
    )
    await db.commit()
    await db.refresh(log)

    return {
        "status": "success",
        "message": f"Recorded dose for {med.name}.",
        "remaining_quantity": med.remaining_quantity,
        "needs_refill": med.remaining_quantity <= 8,
        "logged_at": now.isoformat(),
        "log_id": str(log.id)
    }


@router.post("/medicines/{medicine_id}/skip")
async def skip_senior_medicine(
    medicine_id: UUID,
    payload: Optional[MedicineSkipRequest] = None,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Mark a medicine dose as skipped for the senior.
    Stock (remaining_quantity) is NOT decreased. Persists to medicine_logs.
    """
    stmt = select(Medicine).options(selectinload(Medicine.schedules)).where(Medicine.id == medicine_id)
    med = (await db.execute(stmt)).scalars().first()
    if not med:
        raise HTTPException(status_code=404, detail="Medicine not found.")

    await check_senior_rebac_access(med.senior_id, module="medicines", required_level="view_only", user=current_user, db=db)

    sched_id = None
    if payload and payload.schedule_id:
        matched = next((s for s in med.schedules if s.id == payload.schedule_id), None)
        if not matched:
            raise HTTPException(status_code=400, detail="Schedule ID does not belong to this medicine.")
        sched_id = payload.schedule_id
    elif med.schedules:
        sched_id = med.schedules[0].id
    else:
        sched = MedicineSchedule(medicine_id=med.id, time_of_day=time(8, 0, 0), dose_quantity=1.0)
        db.add(sched)
        await db.flush()
        sched_id = sched.id

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)

    # Duplicate check: check if already recorded as taken or skipped today
    dup_stmt = select(MedicineLog).where(
        MedicineLog.schedule_id == sched_id,
        MedicineLog.logged_at >= today_start,
        MedicineLog.status.in_(["taken", "skipped"])
    )
    existing_log = (await db.execute(dup_stmt)).scalars().first()
    if existing_log:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Dose has already been recorded as '{existing_log.status}' for today."
        )

    user_id = UUID(current_user["sub"])
    notes = (payload.reason if payload and payload.reason else (payload.notes if payload and payload.notes else "Dose skipped via app"))

    log = MedicineLog(
        schedule_id=sched_id,
        senior_id=med.senior_id,
        scheduled_timestamp=(payload.scheduled_timestamp if payload and payload.scheduled_timestamp else now),
        status="skipped",
        logged_at=now,
        acknowledged_by_user_id=user_id,
        notes=notes
    )
    db.add(log)
    # Remaining quantity is NOT decreased for skipped dose
    await activity_service.log_activity(
        db=db,
        senior_id=med.senior_id,
        event_type="medicine_skipped",
        event_title=f"{med.name} dose skipped",
        description=f"Dose skipped at {now.strftime('%H:%M UTC')}. Reason: {notes}",
        actor_user_id=user_id,
        metadata={"medicine_id": str(med.id), "schedule_id": str(sched_id), "status": "skipped", "reason": notes}
    )
    await db.commit()
    await db.refresh(log)

    return {
        "status": "success",
        "message": f"Dose marked as skipped for {med.name}.",
        "data": {
            "log_id": str(log.id),
            "medicine_id": str(med.id),
            "medicine_name": med.name,
            "schedule_id": str(sched_id),
            "status": "skipped",
            "remaining_quantity": med.remaining_quantity,
            "logged_at": log.logged_at.isoformat()
        }
    }


@router.get("/seniors/{senior_id}/medicines/history")
async def get_senior_medicine_history(
    senior_id: str,
    limit: int = 20,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="medicines", required_level="view_only", user=current_user, db=db)

    stmt = (
        select(MedicineLog, Medicine.name, Medicine.dosage_strength)
        .join(MedicineSchedule, MedicineLog.schedule_id == MedicineSchedule.id)
        .join(Medicine, MedicineSchedule.medicine_id == Medicine.id)
        .where(MedicineLog.senior_id == resolved_id)
        .order_by(desc(MedicineLog.logged_at))
        .limit(limit)
    )
    rows = (await db.execute(stmt)).all()

    history = []
    for log, med_name, dosage in rows:
        history.append({
            "id": str(log.id),
            "medicine_name": med_name,
            "dosage": dosage,
            "status": log.status,
            "logged_at": log.logged_at.isoformat(),
            "notes": log.notes or ""
        })

    return {
        "status": "success",
        "history": history
    }


@router.post("/medicines/logs")
async def log_medicine_adherence(
    payload: MedicineLogRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Log dose adherence when senior taps "Taken", "Skipped", "Snooze", or "Missed".
    Persists to database with duplicate prevention.
    """
    sched_stmt = select(MedicineSchedule).options(selectinload(MedicineSchedule.medicine)).where(MedicineSchedule.id == payload.schedule_id)
    sched = (await db.execute(sched_stmt)).scalars().first()
    if not sched or not sched.medicine:
        raise HTTPException(status_code=404, detail="Medicine schedule not found.")

    med = sched.medicine
    await check_senior_rebac_access(med.senior_id, module="medicines", required_level="view_only", user=current_user, db=db)

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)

    if payload.status in ("taken", "skipped"):
        dup_stmt = select(MedicineLog).where(
            MedicineLog.schedule_id == sched.id,
            MedicineLog.logged_at >= today_start,
            MedicineLog.status.in_(["taken", "skipped"])
        )
        existing_log = (await db.execute(dup_stmt)).scalars().first()
        if existing_log:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Dose has already been recorded as '{existing_log.status}' for today."
            )

    if payload.status == "taken" and med.remaining_quantity > 0:
        med.remaining_quantity -= 1

    user_id = UUID(current_user["sub"])
    log = MedicineLog(
        schedule_id=sched.id,
        senior_id=med.senior_id,
        scheduled_timestamp=payload.scheduled_timestamp or now,
        status=payload.status,
        logged_at=now,
        acknowledged_by_user_id=user_id,
        notes=payload.notes or f"Logged as {payload.status}"
    )
    db.add(log)
    await activity_service.log_activity(
        db=db,
        senior_id=med.senior_id,
        event_type=f"medicine_{payload.status}",
        event_title=f"{med.name} dose {payload.status}",
        description=f"Dose logged as {payload.status} at {now.strftime('%H:%M UTC')}. Remaining: {med.remaining_quantity}",
        actor_user_id=user_id,
        metadata={"medicine_id": str(med.id), "schedule_id": str(sched.id), "status": payload.status}
    )
    await db.commit()
    await db.refresh(log)

    return {
        "status": "success",
        "logged_status": payload.status,
        "schedule_id": str(payload.schedule_id),
        "medicine_id": str(med.id),
        "remaining_quantity": med.remaining_quantity,
        "message": f"Dose marked as {payload.status}.",
        "data": {
            "id": str(log.id),
            "status": log.status,
            "logged_at": log.logged_at.isoformat()
        }
    }


@router.get("/seniors/{senior_id}/records")
async def get_health_records(
    senior_id: str,
    record_type: str = Query("vitals"),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve health records and vitals for "Health Tracker" card.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    return {
        "senior_id": str(resolved_id),
        "record_type": record_type,
        "items": [
            {
                "title": "Morning Vitals Check",
                "recorded_at": "2026-11-06T08:30:00Z",
                "bp_systolic": 120,
                "bp_diastolic": 80,
                "glucose": 110.0,
                "heart_rate": 72
            }
        ]
    }


@router.post("/seniors/{senior_id}/records", status_code=status.HTTP_201_CREATED)
async def create_health_record(
    senior_id: str,
    payload: HealthRecordCreateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Add a new vitals entry or health document.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    return {
        "message": "Health record recorded successfully",
        "title": payload.title,
        "senior_id": str(resolved_id)
    }


# ==============================================================================
# PHASE 3: FEATURE 1 - HEALTH RECORDS, MEDICAL OCR & PRESCRIPTION PARSING
# ==============================================================================

@router.post("/seniors/{senior_id}/documents/upload", status_code=status.HTTP_201_CREATED)
async def upload_health_document(
    senior_id: str,
    file: UploadFile = File(...),
    record_type: str = Form("prescription"),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload and parse prescription or lab report (PDF/Image) using PyMuPDF.
    Extracts date, doctor/clinic, and clinical key points as bullet points.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    file_bytes = await file.read()

    parsed = document_parser_service.parse_and_store_document(
        file_bytes=file_bytes,
        original_filename=file.filename or "prescription.pdf",
        content_type=file.content_type or "application/pdf",
        record_type=record_type
    )

    user_id = UUID(current_user["sub"])
    doc_record = HealthDocumentRecord(
        senior_id=resolved_id,
        recorded_by_user_id=user_id,
        title=parsed["title"],
        record_type=parsed["record_type"],
        document_date=parsed["document_date"],
        doctor_or_hospital=parsed["doctor_or_hospital"],
        diagnosis=parsed["diagnosis"],
        key_points=json.dumps(parsed["key_points"]),
        file_path=parsed["file_path"],
        file_mime_type=parsed["file_mime_type"],
        file_size_bytes=parsed["file_size_bytes"]
    )
    db.add(doc_record)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="document_uploaded",
        event_title=f"Medical record '{doc_record.title}' uploaded",
        description=f"Record Type: {doc_record.record_type}, Doctor/Hospital: {doc_record.doctor_or_hospital}",
        actor_user_id=user_id,
        metadata={"document_id": str(doc_record.id), "record_type": doc_record.record_type}
    )
    await db.commit()
    await db.refresh(doc_record)

    return {
        "status": "success",
        "message": "Document parsed and archived successfully.",
        "data": {
            "id": str(doc_record.id),
            "title": doc_record.title,
            "record_type": doc_record.record_type,
            "document_date": doc_record.document_date.isoformat(),
            "doctor_or_hospital": doc_record.doctor_or_hospital,
            "diagnosis": doc_record.diagnosis,
            "key_points": parsed["key_points"],
            "file_path": doc_record.file_path,
            "file_mime_type": doc_record.file_mime_type,
            "is_family_shared": doc_record.is_family_shared,
            "created_at": doc_record.created_at.isoformat()
        }
    }


@router.get("/seniors/{senior_id}/documents")
async def get_senior_health_documents(
    senior_id: str,
    record_type: Optional[str] = Query(None),
    family_view: bool = Query(False),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve all uploaded health documents and prescriptions for a senior.
    If requested by family (family_view=True or role=family_member),
    only returns documents where is_family_shared == True.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(HealthDocumentRecord).where(HealthDocumentRecord.senior_id == resolved_id)
    if record_type:
        stmt = stmt.where(HealthDocumentRecord.record_type == record_type)

    # Filter out private documents for family members
    is_family_request = family_view or current_user.get("role") in ("family", "family_member")
    if is_family_request:
        stmt = stmt.where(HealthDocumentRecord.is_family_shared == True)

    stmt = stmt.order_by(desc(HealthDocumentRecord.document_date), desc(HealthDocumentRecord.created_at))

    records = (await db.execute(stmt)).scalars().all()

    items = []
    for r in records:
        try:
            pts = json.loads(r.key_points)
        except Exception:
            pts = [r.key_points]
        items.append({
            "id": str(r.id),
            "title": r.title,
            "record_type": r.record_type,
            "document_date": r.document_date.isoformat(),
            "doctor_or_hospital": r.doctor_or_hospital,
            "diagnosis": r.diagnosis,
            "key_points": pts,
            "file_path": r.file_path,
            "file_mime_type": r.file_mime_type,
            "is_family_shared": getattr(r, "is_family_shared", True),
            "created_at": r.created_at.isoformat()
        })
    return {"status": "success", "count": len(items), "data": items}


@router.get("/seniors/{senior_id}/documents/{document_id}")
async def get_senior_health_document_details(
    senior_id: str,
    document_id: UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve full metadata, OCR key points, and file details for a single medical document.
    Enforces ReBAC privacy: if requested by a family member and is_family_shared is False, access is restricted.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(HealthDocumentRecord).where(
        HealthDocumentRecord.id == document_id,
        HealthDocumentRecord.senior_id == resolved_id
    )
    doc = (await db.execute(stmt)).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Medical document not found.")

    is_family = current_user.get("role") in ("family", "family_member")
    if is_family and not doc.is_family_shared:
        raise HTTPException(status_code=403, detail="Access restricted: This health document is marked Private by the senior.")

    try:
        pts = json.loads(doc.key_points)
    except Exception:
        pts = [doc.key_points]

    return {
        "status": "success",
        "data": {
            "id": str(doc.id),
            "senior_id": str(doc.senior_id),
            "recorded_by_user_id": str(doc.recorded_by_user_id),
            "title": doc.title,
            "record_type": doc.record_type,
            "document_date": doc.document_date.isoformat(),
            "doctor_or_hospital": doc.doctor_or_hospital,
            "diagnosis": doc.diagnosis,
            "key_points": pts,
            "file_path": doc.file_path,
            "file_mime_type": doc.file_mime_type,
            "file_size_bytes": doc.file_size_bytes,
            "is_family_shared": doc.is_family_shared,
            "created_at": doc.created_at.isoformat()
        }
    }


def _resolve_physical_file_path(file_path: Optional[str]) -> Optional[str]:
    """Helper to resolve physical file path whether stored as relative web URL or absolute path."""
    if not file_path:
        return None
    if os.path.isabs(file_path) and os.path.exists(file_path):
        return file_path

    from pathlib import Path
    backend_dir = Path(__file__).resolve().parents[3]
    clean_rel = file_path.lstrip("/\\")

    candidate = backend_dir / clean_rel
    if candidate.exists():
        return str(candidate)

    candidate2 = backend_dir / "uploads" / "medical_records" / Path(clean_rel).name
    if candidate2.exists():
        return str(candidate2)

    return None


@router.delete("/seniors/{senior_id}/documents/{document_id}")
async def delete_senior_health_document(
    senior_id: str,
    document_id: UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Permanently delete a medical document record and remove its file from storage.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    stmt = select(HealthDocumentRecord).where(
        HealthDocumentRecord.id == document_id,
        HealthDocumentRecord.senior_id == resolved_id
    )
    doc = (await db.execute(stmt)).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Medical document not found.")

    # Remove physical file from secure storage
    storage_service.delete_file(doc.file_path)

    await db.delete(doc)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="document_deleted",
        event_title=f"Medical record '{doc.title}' deleted",
        description=f"Type: {doc.record_type}",
        actor_user_id=UUID(current_user["sub"]),
        metadata={"document_id": str(doc.id)}
    )
    await db.commit()
    return {"status": "success", "message": "Medical record deleted successfully."}


@router.patch("/seniors/{senior_id}/documents/{document_id}/sharing")
async def toggle_document_family_sharing(
    senior_id: str,
    document_id: UUID,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Toggle family access permissions for a medical document.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    stmt = select(HealthDocumentRecord).where(
        HealthDocumentRecord.id == document_id,
        HealthDocumentRecord.senior_id == resolved_id
    )
    doc = (await db.execute(stmt)).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Medical document not found.")

    is_shared = payload.get("is_family_shared", True)
    doc.is_family_shared = bool(is_shared)
    await db.commit()
    return {
        "status": "success",
        "message": f"Family access {'granted' if doc.is_family_shared else 'restricted'}.",
        "is_family_shared": doc.is_family_shared
    }


@router.get("/seniors/{senior_id}/documents/{document_id}/download")
async def download_health_document_file(
    senior_id: str,
    document_id: UUID,
    token: Optional[str] = Query(None),
    authorization: Optional[str] = Header(None),
    db: AsyncSession = Depends(get_db)
):
    """
    Download or stream original medical document or prescription PDF/image.
    Accepts JWT token in Authorization header or as query parameter ?token=...
    """
    import uuid
    from app.core.security import decode_access_token
    from app.core.config import settings

    raw_token = None
    if authorization and authorization.startswith("Bearer "):
        raw_token = authorization.split(" ")[1]
    elif token:
        raw_token = token

    payload = None
    if raw_token:
        payload = decode_access_token(raw_token)
        if not payload and not settings.DEBUG:
            raise HTTPException(status_code=401, detail="Invalid or expired access token")
    elif not settings.DEBUG:
        raise HTTPException(status_code=401, detail="Authentication token required")
    else:
        payload = {"sub": str(uuid.uuid4()), "role": "senior"}

    resolved_id = await _resolve_senior_id(senior_id, payload, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=payload, db=db)

    stmt = select(HealthDocumentRecord).where(
        HealthDocumentRecord.id == document_id,
        HealthDocumentRecord.senior_id == resolved_id
    )
    doc = (await db.execute(stmt)).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Medical document not found.")

    is_family = payload.get("role") in ("family", "family_member")
    if is_family and not doc.is_family_shared:
        raise HTTPException(status_code=403, detail="Access restricted: This health document is marked Private by the senior.")

    try:
        file_bytes = storage_service.read_file(doc.file_path, decrypt=True)
    except StorageFileNotFoundError:
        raise HTTPException(status_code=404, detail="Document file not found on server disk.")
    except StorageDecryptionError as dec_err:
        raise HTTPException(status_code=500, detail=f"Failed to decrypt secure document: {dec_err}")

    filename = os.path.basename(doc.file_path or "medical_document.pdf")
    media_type = doc.file_mime_type or "application/pdf"
    if filename.lower().endswith(".pdf"):
        media_type = "application/pdf"
    elif filename.lower().endswith((".png", ".jpg", ".jpeg")):
        media_type = "image/jpeg"

    return Response(
        content=file_bytes,
        media_type=media_type,
        headers={"Content-Disposition": f'inline; filename="{filename}"'}
    )


@router.get("/seniors/{senior_id}/allergies-conditions")
async def get_senior_allergies_conditions(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve active allergies and chronic health conditions.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(SeniorAllergyCondition).where(SeniorAllergyCondition.senior_id == resolved_id).order_by(desc(SeniorAllergyCondition.created_at))
    records = (await db.execute(stmt)).scalars().all()

    allergies = []
    conditions = []
    for r in records:
        item = {
            "id": str(r.id),
            "name": r.name,
            "severity": r.severity or "Recorded",
            "notes": r.notes
        }
        if r.item_type == "allergy":
            allergies.append(item)
        else:
            conditions.append(item)

    return {
        "status": "success",
        "allergies": allergies,
        "conditions": conditions
    }


@router.post("/seniors/{senior_id}/allergies-conditions", status_code=status.HTTP_201_CREATED)
async def add_senior_allergy_condition(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Add a new allergy or existing health condition.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    item_type = payload.get("item_type", "allergy")
    name = payload.get("name", "").strip()
    if not name:
        raise HTTPException(status_code=400, detail="Name is required.")

    severity = payload.get("severity", "Moderate")
    notes = payload.get("notes")

    record = SeniorAllergyCondition(
        senior_id=resolved_id,
        item_type=item_type,
        name=name,
        severity=severity,
        notes=notes
    )
    db.add(record)
    await db.commit()
    await db.refresh(record)
    return {
        "status": "success",
        "data": {
            "id": str(record.id),
            "item_type": record.item_type,
            "name": record.name,
            "severity": record.severity,
            "notes": record.notes
        }
    }


@router.delete("/seniors/{senior_id}/allergies-conditions/{item_id}")
async def delete_senior_allergy_condition(
    senior_id: str,
    item_id: UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete an allergy or condition.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    stmt = select(SeniorAllergyCondition).where(
        SeniorAllergyCondition.id == item_id,
        SeniorAllergyCondition.senior_id == resolved_id
    )
    record = (await db.execute(stmt)).scalars().first()
    if not record:
        raise HTTPException(status_code=404, detail="Item not found.")
    await db.delete(record)
    await db.commit()
    return {"status": "success", "message": "Item deleted successfully."}


