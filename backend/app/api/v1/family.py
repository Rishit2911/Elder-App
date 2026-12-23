import os
import re
from datetime import date, datetime, time, timezone
import random
import uuid
from typing import List, Optional, Tuple
from fastapi import APIRouter, Depends, File, Form, Header, HTTPException, Query, Response, UploadFile, status
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.permissions import check_senior_rebac_access, get_current_user, get_current_user_payload
from app.database.connection import get_db
from app.models.appointments import DoctorAppointment
from app.models.caregivers import Booking, Service
from app.models.communication import ActivityLog, Notification
from app.models.family import (
    FamilyRelationship, FamilyInvitation, AccessPermission,
    FamilyPhoto, FamilyNote
)
from app.models.healthcare import Medicine, MedicineSchedule, MedicineLog, HealthDocumentRecord, HealthRecord
from app.models.emergency import SOSEvent
from app.models.users import CaregiverProfile, DoctorProfile, SeniorProfile, User
from app.schemas.auth import StandardResponse
from app.schemas.family import (
    FamilyInvitationCreate, FamilyLinkApproval,
    FamilyLinkItem, PermissionsUpdateRequest
)
from app.services.family_service import FamilyService
from app.services.storage_service import storage_service, StorageFileNotFoundError
from app.services.activity_service import activity_service
from app.services.fcm_service import fcm_service

MAX_PHOTO_SIZE_BYTES = 10 * 1024 * 1024  # 10 MB limit
MIN_PHOTO_SIZE_BYTES = 64
ALLOWED_PHOTO_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}


def validate_photo_upload(file_bytes: bytes, original_filename: str) -> Tuple[str, str]:
    """Validates image magic bytes, size limit, and extension."""
    file_size = len(file_bytes)
    if file_size == 0:
        raise HTTPException(status_code=400, detail="Upload error: Photo is empty (0 bytes).")
    if file_size < MIN_PHOTO_SIZE_BYTES:
        raise HTTPException(status_code=400, detail=f"Upload error: Photo file too small ({file_size} bytes).")
    if file_size > MAX_PHOTO_SIZE_BYTES:
        mb = file_size / (1024 * 1024)
        raise HTTPException(status_code=413, detail=f"Upload error: Photo size ({mb:.1f} MB) exceeds maximum allowed limit of 10 MB.")

    clean_name = os.path.basename(original_filename.strip())
    ext = os.path.splitext(clean_name.lower())[1]
    if not ext or ext not in ALLOWED_PHOTO_EXTENSIONS:
        raise HTTPException(status_code=400, detail=f"Upload error: Extension '{ext}' is not permitted. Only JPEG, PNG, and WebP images are allowed.")

    detected_mime: Optional[str] = None
    expected_extensions: set = set()
    if file_bytes.startswith(b"\xff\xd8\xff"):
        detected_mime = "image/jpeg"
        expected_extensions = {".jpg", ".jpeg"}
    elif file_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        detected_mime = "image/png"
        expected_extensions = {".png"}
    elif len(file_bytes) >= 12 and file_bytes[:4] == b"RIFF" and file_bytes[8:12] == b"WEBP":
        detected_mime = "image/webp"
        expected_extensions = {".webp"}

    if not detected_mime:
        raise HTTPException(status_code=400, detail="Security validation error: Binary file signature does not match any valid image format (JPEG, PNG, WebP). Disguised files are rejected.")
    if ext not in expected_extensions:
        raise HTTPException(status_code=400, detail=f"File extension mismatch: File is named '{clean_name}', but binary content is '{detected_mime}'.")

    return detected_mime, ext

router = APIRouter(prefix="/family", tags=["Family Connections & Linking"])


async def _resolve_senior_id(senior_id_str: str, current_user_id: uuid.UUID, db: AsyncSession) -> uuid.UUID:
    """Helper to resolve senior profile ID."""
    if senior_id_str in ("me", "current"):
        stmt = select(SeniorProfile).where(SeniorProfile.user_id == current_user_id)
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        # Also check active family relationship
        rel_stmt = select(FamilyRelationship).where(
            FamilyRelationship.family_user_id == current_user_id,
            FamilyRelationship.status == "active"
        )
        rel = (await db.execute(rel_stmt)).scalars().first()
        if rel:
            return rel.senior_id
        return current_user_id
    try:
        parsed_uuid = uuid.UUID(senior_id_str)
        stmt = select(SeniorProfile).where((SeniorProfile.id == parsed_uuid) | (SeniorProfile.user_id == parsed_uuid))
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        return parsed_uuid
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid senior ID")


@router.post("/link/request", response_model=StandardResponse, status_code=status.HTTP_201_CREATED)
@router.post("/invite", response_model=StandardResponse, status_code=status.HTTP_201_CREATED)
async def request_connection(
    payload: FamilyInvitationCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Request a connection between a family member and senior citizen.
    Generates a cryptographically random invitation code (SC-XXXXXX) valid for 7 days.
    """
    invitation = await FamilyService.create_invitation(db, current_user, payload)
    return StandardResponse(
        success=True,
        message="Family connection invitation created successfully",
        data={
            "invitationId": str(invitation.id),
            "invitationCode": invitation.invitation_code,
            "targetPhone": invitation.invitee_phone,
            "proposedRelationship": invitation.relation_proposed,
            "status": invitation.status,
            "expiresAt": invitation.expires_at.isoformat()
        }
    )


@router.post("/link/approve", response_model=StandardResponse)
async def approve_connection(
    payload: FamilyLinkApproval,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Approve or reject a family connection invitation.
    Only the invited senior citizen can approve the request.
    On approval, assigns verified ReBAC permissions.
    """
    relationship = await FamilyService.approve_invitation(db, current_user, payload)
    return StandardResponse(
        success=True,
        message="Family connection approved and permissions assigned",
        data={
            "relationshipId": str(relationship.id),
            "seniorId": str(relationship.senior_id),
            "familyUserId": str(relationship.family_user_id),
            "relationType": relationship.relation_type,
            "status": relationship.status
        }
    )


@router.get("/links", response_model=StandardResponse)
async def list_connections(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    List all active family links for the current user.
    If Senior: lists connected family members and their permissions.
    If Family: lists connected senior citizens.
    """
    links = await FamilyService.list_links(db, current_user)
    return StandardResponse(
        success=True,
        message="Family connections retrieved",
        data=[link.model_dump(by_alias=True) for link in links]
    )


@router.get("/links/{relationship_id}", response_model=StandardResponse)
async def get_connection_details(
    relationship_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve specific relationship link details with ownership verification.
    """
    rel = await db.get(FamilyRelationship, relationship_id)
    if not rel:
        raise HTTPException(status_code=404, detail="Relationship link not found")

    # Verify user is either the senior or the family member
    is_senior = current_user.senior_profile and current_user.senior_profile.id == rel.senior_id
    is_family = current_user.id == rel.family_user_id
    if not (is_senior or is_family or current_user.role == "admin"):
        raise HTTPException(status_code=403, detail="Unauthorized access to this relationship")

    return StandardResponse(
        success=True,
        message="Relationship details retrieved",
        data={
            "id": str(rel.id),
            "seniorId": str(rel.senior_id),
            "familyUserId": str(rel.family_user_id),
            "relationType": rel.relation_type,
            "status": rel.status,
            "isEmergencyContact": rel.is_emergency_contact,
            "isPrimaryCaregiverContact": rel.is_primary_caregiver_contact,
            "createdAt": rel.created_at.isoformat()
        }
    )


@router.patch("/links/{relationship_id}/permissions", response_model=StandardResponse)
async def update_permissions(
    relationship_id: uuid.UUID,
    payload: PermissionsUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Update permissions and emergency priorities on an approved relationship.
    Only the senior citizen who owns the records can modify permissions.
    """
    rel = await FamilyService.update_permissions(db, current_user, relationship_id, payload)
    return StandardResponse(
        success=True,
        message="Permissions updated successfully",
        data={
            "relationshipId": str(rel.id),
            "isEmergencyContact": rel.is_emergency_contact,
            "isPrimaryCaregiverContact": rel.is_primary_caregiver_contact,
            "status": rel.status
        }
    )


@router.post("/links/{relationship_id}/revoke", response_model=StandardResponse)
async def revoke_connection(
    relationship_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Revoke a family connection link immediately.
    Can be executed by either the senior citizen or the connected family member.
    """
    await FamilyService.revoke_link(db, current_user, relationship_id)
    return StandardResponse(
        success=True,
        message="Family connection was successfully revoked"
    )


# ==============================================================================
# FAMILY DASHBOARD OVERVIEW & AGGREGATE STATS (MODULE 4)
# ==============================================================================

@router.get("/seniors/{senior_id}/overview")
async def get_family_senior_overview(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Supplies all-in-one real-time data for the Family Portal:
    - Senior vital health indicators
    - Active SOS emergency status
    - Today's medicine adherence
    - Shared medical documents
    - Recent family memory photos & care messages
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    # 1. Senior Profile Info & Age
    sp_stmt = select(SeniorProfile).where(SeniorProfile.id == resolved_id)
    profile = (await db.execute(sp_stmt)).scalars().first()
    senior_user = await db.get(User, profile.user_id) if profile else None

    calculated_age = 0
    if profile and profile.date_of_birth:
        today_d = date.today()
        calculated_age = (
            today_d.year
            - profile.date_of_birth.year
            - ((today_d.month, today_d.day) < (profile.date_of_birth.month, profile.date_of_birth.day))
        )

    # Check family health_records sharing consent permission
    has_health_consent = True
    user_role = current_user.get("role", "")
    if user_role in ("family", "family_member"):
        rel = (
            await db.execute(
                select(FamilyRelationship)
                .options(selectinload(FamilyRelationship.permissions))
                .where(
                    FamilyRelationship.senior_id == resolved_id,
                    FamilyRelationship.family_user_id == user_id,
                    FamilyRelationship.status == "active",
                )
            )
        ).scalars().first()
        if rel:
            perm = next((p for p in (rel.permissions or []) if p.permission_module == "health_records"), None)
            if perm and perm.access_level == "none":
                has_health_consent = False

    # 2. Active SOS Alert
    sos_stmt = select(SOSEvent).where(SOSEvent.senior_id == resolved_id, SOSEvent.status == "active").order_by(desc(SOSEvent.triggered_at))
    active_sos = (await db.execute(sos_stmt)).scalars().first()

    # 3. Latest Health Vitals (if consented)
    latest_vitals = None
    if has_health_consent:
        hr_stmt = (
            select(HealthRecord)
            .where(HealthRecord.senior_id == resolved_id)
            .order_by(desc(HealthRecord.recorded_at))
            .limit(10)
        )
        hr_rows = (await db.execute(hr_stmt)).scalars().all()
        if hr_rows:
            newest = hr_rows[0]
            sys_val = newest.vital_bp_systolic
            dia_val = newest.vital_bp_diastolic
            hr_val = newest.vital_heart_rate
            glu_val = newest.vital_blood_glucose
            spo2_val = newest.vital_oxygen_saturation
            temp_val = newest.vital_temperature
            for row in hr_rows[1:]:
                if sys_val is None and row.vital_bp_systolic is not None:
                    sys_val = row.vital_bp_systolic
                    dia_val = row.vital_bp_diastolic
                if hr_val is None and row.vital_heart_rate is not None:
                    hr_val = row.vital_heart_rate
                if glu_val is None and row.vital_blood_glucose is not None:
                    glu_val = row.vital_blood_glucose
                if spo2_val is None and row.vital_oxygen_saturation is not None:
                    spo2_val = row.vital_oxygen_saturation
                if temp_val is None and row.vital_temperature is not None:
                    temp_val = row.vital_temperature

            latest_vitals = {
                "title": newest.title,
                "notes": newest.notes,
                "recorded_at": newest.recorded_at.isoformat() if newest.recorded_at else None,
                "vital_bp_systolic": sys_val,
                "vital_bp_diastolic": dia_val,
                "vital_heart_rate": hr_val,
                "vital_blood_glucose": float(glu_val) if glu_val is not None else None,
                "vital_oxygen_saturation": float(spo2_val) if spo2_val is not None else None,
                "vital_temperature": float(temp_val) if temp_val is not None else None,
            }

    # 4. Today's Medicines & Adherence (taken / missed / skipped / pending)
    med_stmt = select(Medicine).options(selectinload(Medicine.schedules)).where(Medicine.senior_id == resolved_id, Medicine.is_active == True)
    medicines = (await db.execute(med_stmt)).scalars().all()

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)
    log_stmt = select(MedicineLog).where(MedicineLog.senior_id == resolved_id, MedicineLog.logged_at >= today_start)
    today_logs = (await db.execute(log_stmt)).scalars().all()
    taken_schedule_ids = {log.schedule_id for log in today_logs if log.status == "taken"}
    missed_schedule_ids = {log.schedule_id for log in today_logs if log.status == "missed"}
    skipped_schedule_ids = {log.schedule_id for log in today_logs if log.status == "skipped"}

    med_list = []
    taken_count = 0
    missed_count = 0
    for m in medicines:
        sched_ids = [s.id for s in m.schedules]
        is_taken = any(sid in taken_schedule_ids for sid in sched_ids)
        is_missed = (not is_taken) and any(sid in missed_schedule_ids for sid in sched_ids)
        is_skipped = (not is_taken) and any(sid in skipped_schedule_ids for sid in sched_ids)
        if is_taken:
            taken_count += 1
        elif is_missed:
            missed_count += 1
        med_list.append({
            "id": str(m.id),
            "name": m.name,
            "dosage": m.dosage_strength,
            "time": m.schedules[0].time_of_day.strftime("%H:%M") if m.schedules else "08:00",
            "is_taken": is_taken,
            "is_missed": is_missed,
            "is_skipped": is_skipped,
            "remaining_quantity": m.remaining_quantity,
            "needs_refill": m.remaining_quantity <= 8
        })

    # 5. Upcoming Doctor Appointments
    appt_stmt = (
        select(DoctorAppointment, DoctorProfile)
        .outerjoin(DoctorProfile, DoctorProfile.id == DoctorAppointment.doctor_id)
        .where(
            DoctorAppointment.senior_id == resolved_id,
            DoctorAppointment.status.in_(["scheduled", "rescheduled"]),
        )
        .order_by(DoctorAppointment.scheduled_time.asc())
        .limit(5)
    )
    appt_rows = (await db.execute(appt_stmt)).all()
    upcoming_appointments = [
        {
            "id": str(appt.id),
            "doctor_id": str(appt.doctor_id),
            "doctor_name": doc.full_name if doc else "Doctor",
            "specialization": doc.specialization if doc else "Specialist",
            "clinic_address": doc.clinic_address if doc else None,
            "appointment_type": appt.appointment_type,
            "scheduled_time": appt.scheduled_time.isoformat() if appt.scheduled_time else None,
            "status": appt.status,
        }
        for appt, doc in appt_rows
    ]

    # 6. Upcoming Caregiver Bookings & Shifts
    bk_stmt = (
        select(Booking, CaregiverProfile, Service, User)
        .outerjoin(CaregiverProfile, CaregiverProfile.id == Booking.caregiver_id)
        .outerjoin(Service, Service.id == Booking.service_id)
        .outerjoin(User, User.id == CaregiverProfile.user_id)
        .where(
            Booking.senior_id == resolved_id,
            Booking.status.in_(["requested", "confirmed", "in_progress"]),
        )
        .order_by(Booking.start_datetime.asc())
        .limit(5)
    )
    bk_rows = (await db.execute(bk_stmt)).all()
    upcoming_bookings = [
        {
            "id": str(bk.id),
            "caregiver_id": str(bk.caregiver_id),
            "caregiver_name": cg.full_name if cg else "Caregiver",
            "caregiver_phone": cg_user.phone_number if cg_user else None,
            "service_title": svc.title if svc else "Caregiving Shift",
            "booking_type": bk.booking_type,
            "start_datetime": bk.start_datetime.isoformat() if bk.start_datetime else None,
            "end_datetime": bk.end_datetime.isoformat() if bk.end_datetime else None,
            "status": bk.status,
        }
        for bk, cg, svc, cg_user in bk_rows
    ]

    # 7. Shared Medical Documents (is_family_shared == True)
    shared_docs = []
    if has_health_consent:
        doc_stmt = (
            select(HealthDocumentRecord)
            .where(HealthDocumentRecord.senior_id == resolved_id, HealthDocumentRecord.is_family_shared == True)
            .order_by(desc(HealthDocumentRecord.document_date))
            .limit(5)
        )
        shared_docs = (await db.execute(doc_stmt)).scalars().all()

    # 8. Recent Activity Timeline
    act_stmt = (
        select(ActivityLog)
        .where(ActivityLog.senior_id == resolved_id)
        .order_by(desc(ActivityLog.created_at))
        .limit(10)
    )
    act_rows = (await db.execute(act_stmt)).scalars().all()
    recent_activities = [
        {
            "id": str(a.id),
            "event_type": a.event_type,
            "title": a.event_title,
            "description": a.description,
            "created_at": a.created_at.isoformat() if a.created_at else None,
        }
        for a in act_rows
    ]

    # 9. Recent Family Notes & Photos Counts
    notes_stmt = select(FamilyNote).where(FamilyNote.senior_id == resolved_id).order_by(desc(FamilyNote.is_pinned), desc(FamilyNote.created_at)).limit(10)
    notes = (await db.execute(notes_stmt)).scalars().all()

    photos_stmt = select(FamilyPhoto).where(FamilyPhoto.senior_id == resolved_id).order_by(desc(FamilyPhoto.created_at)).limit(10)
    photos = (await db.execute(photos_stmt)).scalars().all()

    return {
        "status": "success",
        "has_health_consent": has_health_consent,
        "senior": {
            "id": str(resolved_id),
            "name": profile.full_name if profile else "Senior",
            "preferred_name": profile.preferred_name if profile else "",
            "age": calculated_age,
            "blood_group": profile.blood_group if profile and profile.blood_group else "--",
            "phone_number": senior_user.phone_number if senior_user else None,
            "address": profile.address if profile else "Not specified",
            "city": profile.city if profile else ""
        },
        "active_emergency": {
            "has_active_sos": active_sos is not None,
            "sos_id": str(active_sos.id) if active_sos else None,
            "triggered_at": active_sos.triggered_at.isoformat() if active_sos else None,
            "latitude": float(active_sos.latitude) if active_sos else None,
            "longitude": float(active_sos.longitude) if active_sos else None,
            "address": active_sos.approximate_address if active_sos else None,
        } if active_sos else None,
        "latest_vitals": latest_vitals,
        "adherence_today": {
            "total_medicines": len(medicines),
            "taken_medicines": taken_count,
            "missed_medicines": missed_count,
            "pending_medicines": max(0, len(medicines) - taken_count - missed_count),
            "percentage": int((taken_count / len(medicines) * 100)) if medicines else 100
        },
        "medicines": med_list,
        "next_appointment": upcoming_appointments[0] if upcoming_appointments else None,
        "upcoming_appointments": upcoming_appointments,
        "next_caregiver_shift": upcoming_bookings[0] if upcoming_bookings else None,
        "upcoming_bookings": upcoming_bookings,
        "recent_activities": recent_activities,
        "shared_documents_count": len(shared_docs),
        "notes_count": len(notes),
        "photos_count": len(photos)
    }


# ==============================================================================
# FAMILY PHOTOS / MEMORY ALBUM (ITEM 30)
# ==============================================================================

@router.get("/seniors/{senior_id}/photos")
async def get_family_photos(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve family album photos and memories for the senior.
    Seeds default pleasant family memories if list is empty.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.senior_id == resolved_id).order_by(desc(FamilyPhoto.created_at))
    photos = (await db.execute(stmt)).scalars().all()

    return {
        "status": "success",
        "photos": [
            {
                "id": str(p.id),
                "title": p.title,
                "caption": p.caption,
                "image_url": p.image_url,
                "file_path": p.file_path,
                "file_mime_type": p.file_mime_type,
                "file_size_bytes": p.file_size_bytes,
                "taken_at": p.taken_at.isoformat() if p.taken_at else None,
                "created_at": p.created_at.isoformat() if p.created_at else None
            }
            for p in photos
        ]
    }


@router.post("/seniors/{senior_id}/photos", status_code=status.HTTP_201_CREATED)
async def upload_family_photo(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload a family memory photo with caption to comfort the senior citizen.
    Maintains compatibility with JSON URL-based photo creation.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    title = payload.get("title", "Family Memory").strip()
    image_url = payload.get("image_url", "").strip()
    if not image_url:
        raise HTTPException(
            status_code=400,
            detail="Please upload an image file via /photos/upload or supply a valid image reference.",
        )

    photo = FamilyPhoto(
        senior_id=resolved_id,
        uploaded_by_user_id=user_id,
        title=title,
        caption=payload.get("caption", ""),
        image_url=image_url,
        taken_at=date.today()
    )
    db.add(photo)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="photo_uploaded",
        event_title=f"New family memory '{photo.title}' shared",
        description=photo.caption,
        actor_user_id=user_id,
        metadata={"photo_id": str(photo.id)}
    )
    await db.commit()
    await db.refresh(photo)

    return {
        "status": "success",
        "message": "Memory photo shared with senior successfully.",
        "photo": {
            "id": str(photo.id),
            "title": photo.title,
            "caption": photo.caption,
            "image_url": photo.image_url,
            "file_path": photo.file_path,
            "taken_at": photo.taken_at.isoformat(),
            "created_at": photo.created_at.isoformat()
        }
    }


@router.post("/seniors/{senior_id}/photos/upload", status_code=status.HTTP_201_CREATED)
async def upload_family_photo_file(
    senior_id: str,
    file: UploadFile = File(...),
    title: str = Form("Family Memory"),
    caption: Optional[str] = Form(None),
    taken_at: Optional[str] = Form(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload a binary image (JPEG, PNG, WebP) up to 10 MB with magic-bytes validation,
    random UUID filename, and ReBAC authorization.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    file_bytes = await file.read()
    detected_mime, clean_ext = validate_photo_upload(file_bytes, file.filename or "photo.jpg")

    photo_uuid = uuid.uuid4().hex
    safe_filename = f"{photo_uuid}{clean_ext}"
    relative_path = f"family_photos/{safe_filename}"

    file_url = storage_service.save_file(
        file_bytes=file_bytes,
        relative_path=relative_path,
        encrypt=False
    )

    t_date = date.today()
    if taken_at:
        try:
            t_date = date.fromisoformat(taken_at)
        except Exception:
            pass

    photo = FamilyPhoto(
        senior_id=resolved_id,
        uploaded_by_user_id=user_id,
        title=title.strip() or "Family Memory",
        caption=caption,
        image_url=file_url,
        file_path=file_url,
        file_mime_type=detected_mime,
        file_size_bytes=len(file_bytes),
        original_filename=file.filename or safe_filename,
        taken_at=t_date
    )
    db.add(photo)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="photo_uploaded",
        event_title=f"New family memory '{photo.title}' shared",
        description=photo.caption,
        actor_user_id=user_id,
        metadata={"photo_id": str(photo.id)}
    )
    await db.commit()
    await db.refresh(photo)

    return {
        "status": "success",
        "message": "Memory photo uploaded successfully.",
        "photo": {
            "id": str(photo.id),
            "title": photo.title,
            "caption": photo.caption,
            "image_url": photo.image_url,
            "file_path": photo.file_path,
            "file_mime_type": photo.file_mime_type,
            "file_size_bytes": photo.file_size_bytes,
            "taken_at": photo.taken_at.isoformat(),
            "created_at": photo.created_at.isoformat()
        }
    }


@router.get("/seniors/{senior_id}/photos/{photo_id}/file")
async def get_family_photo_file(
    senior_id: str,
    photo_id: uuid.UUID,
    token: Optional[str] = Query(None),
    authorization: Optional[str] = Header(None),
    db: AsyncSession = Depends(get_db)
):
    """
    Stream or retrieve binary family photo file with JWT + ReBAC verification.
    Supports Authorization header or ?token= query parameter for authenticated image loading.
    """
    from app.core.security import decode_access_token

    raw_token = None
    if authorization and authorization.startswith("Bearer "):
        raw_token = authorization.split(" ")[1]
    elif token:
        raw_token = token

    if not raw_token:
        raise HTTPException(status_code=401, detail="Authentication token required")

    current_user = decode_access_token(raw_token)
    if not current_user:
        raise HTTPException(status_code=401, detail="Invalid or expired access token")

    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.id == photo_id, FamilyPhoto.senior_id == resolved_id)
    photo = (await db.execute(stmt)).scalars().first()
    if not photo:
        raise HTTPException(status_code=404, detail="Photo not found.")

    target_path = photo.file_path or photo.image_url
    try:
        data = storage_service.read_file(target_path, decrypt=False)
    except StorageFileNotFoundError:
        raise HTTPException(status_code=404, detail="Photo binary file not found on disk.")

    media_type = photo.file_mime_type or "image/jpeg"
    safe_photo_title = re.sub(r"[^A-Za-z0-9._\-]+", "_", (photo.title or "memory")).strip("._") or "memory"
    ext = ".png" if "png" in media_type else (".webp" if "webp" in media_type else ".jpg")
    return Response(
        content=data,
        media_type=media_type,
        headers={"Content-Disposition": f'inline; filename="{safe_photo_title}{ext}"'}
    )


@router.delete("/seniors/{senior_id}/photos/{photo_id}")
async def delete_family_photo(
    senior_id: str,
    photo_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete a memory photo and remove its file from storage.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.id == photo_id, FamilyPhoto.senior_id == resolved_id)
    photo = (await db.execute(stmt)).scalars().first()
    if not photo:
        raise HTTPException(status_code=404, detail="Photo not found.")

    if photo.uploaded_by_user_id != user_id:
        await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    if photo.file_path:
        storage_service.delete_file(photo.file_path)

    await db.delete(photo)
    await db.commit()
    return {"status": "success", "message": "Photo removed from album."}


# ==============================================================================
# FAMILY CARE NOTES & MESSAGES (ITEM 31)
# ==============================================================================

@router.get("/seniors/{senior_id}/notes")
async def get_family_notes(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve care notes and messages left for the senior citizen.
    Seeds loving family notes if list is empty.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyNote).where(FamilyNote.senior_id == resolved_id).order_by(desc(FamilyNote.is_pinned), desc(FamilyNote.created_at))
    notes = (await db.execute(stmt)).scalars().all()

    return {
        "status": "success",
        "notes": [
            {
                "id": str(n.id),
                "author_name": n.author_name,
                "author_role": n.author_role,
                "content": n.content,
                "color_code": n.color_code,
                "is_pinned": n.is_pinned,
                "created_at": n.created_at.isoformat()
            }
            for n in notes
        ]
    }


@router.post("/seniors/{senior_id}/notes", status_code=status.HTTP_201_CREATED)
async def add_family_note(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Post a sticky care note or planned family visit on senior's board.
    When notify_family=True or event_type='family_visit_planned', validates
    optional visit date/time and creates notifications for the senior & family circle.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    content = str(payload.get("content", "")).strip()
    if not content:
        raise HTTPException(status_code=400, detail="Note content cannot be empty.")

    event_type = str(payload.get("event_type") or "note_added").strip() or "note_added"
    notify_family = bool(payload.get("notify_family", False)) or event_type == "family_visit_planned"
    visit_date_raw = payload.get("visit_date")
    start_time_raw = payload.get("start_time")
    end_time_raw = payload.get("end_time")

    parsed_visit_date: Optional[date] = None
    parsed_start_time: Optional[time] = None
    parsed_end_time: Optional[time] = None

    if visit_date_raw is not None and str(visit_date_raw).strip():
        try:
            parsed_visit_date = date.fromisoformat(str(visit_date_raw).strip())
        except ValueError:
            raise HTTPException(status_code=400, detail="Invalid visit_date format. Use YYYY-MM-DD.")
        if parsed_visit_date < date.today():
            raise HTTPException(status_code=400, detail="Visit date cannot be in the past.")

    if start_time_raw is not None and str(start_time_raw).strip():
        try:
            parsed_start_time = time.fromisoformat(str(start_time_raw).strip())
        except ValueError:
            raise HTTPException(status_code=400, detail="Invalid start_time format. Use HH:MM.")

    if end_time_raw is not None and str(end_time_raw).strip():
        try:
            parsed_end_time = time.fromisoformat(str(end_time_raw).strip())
        except ValueError:
            raise HTTPException(status_code=400, detail="Invalid end_time format. Use HH:MM.")

    if parsed_start_time and parsed_end_time and parsed_end_time <= parsed_start_time:
        raise HTTPException(status_code=400, detail="Visit end time must be after start time.")

    is_pinned = bool(payload.get("is_pinned", False))
    if event_type == "family_visit_planned":
        is_pinned = True

    author_name = str(payload.get("author_name") or "Family Member").strip() or "Family Member"
    author_role = str(payload.get("author_role") or "Family").strip() or "Family"
    color_code = str(payload.get("color_code") or "#FEF3C7").strip() or "#FEF3C7"

    note = FamilyNote(
        senior_id=resolved_id,
        author_user_id=user_id,
        author_name=author_name,
        author_role=author_role,
        content=content,
        color_code=color_code,
        is_pinned=is_pinned,
    )
    db.add(note)
    await db.flush()

    activity_title = (
        f"Family Visit Planned by {author_name}"
        if event_type == "family_visit_planned"
        else f"Care note from {author_name}"
    )
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type=event_type if event_type in ("note_added", "family_visit_planned") else "note_added",
        event_title=activity_title,
        description=content[:180] + ("..." if len(content) > 180 else ""),
        actor_user_id=user_id,
        metadata={
            "note_id": str(note.id),
            "author_name": author_name,
            **({"visit_date": parsed_visit_date.isoformat()} if parsed_visit_date else {}),
            **({"start_time": parsed_start_time.strftime("%H:%M")} if parsed_start_time else {}),
            **({"end_time": parsed_end_time.strftime("%H:%M")} if parsed_end_time else {}),
        },
    )

    notifications_created = 0
    if notify_family:
        recipient_ids = set()
        sp_uid = (
            await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == resolved_id))
        ).scalar()
        if sp_uid and sp_uid != user_id:
            recipient_ids.add(sp_uid)

        fam_uids = (
            await db.execute(
                select(FamilyRelationship.family_user_id).where(
                    FamilyRelationship.senior_id == resolved_id,
                    FamilyRelationship.status == "active",
                )
            )
        ).scalars().all()
        for f_uid in fam_uids:
            if f_uid and f_uid != user_id:
                recipient_ids.add(f_uid)

        notif_title = f"Family Visit Planned by {author_name}"
        notif_body = content[:240]
        for rec_uid in recipient_ids:
            db.add(
                Notification(
                    user_id=rec_uid,
                    title=notif_title,
                    body=notif_body,
                    category="family_visit",
                    deep_link_screen="family",
                    reference_entity_id=note.id,
                )
            )
            notifications_created += 1

    await db.commit()
    await db.refresh(note)

    if notify_family:
        try:
            await fcm_service.send_to_senior_and_family(
                db=db,
                senior_id=resolved_id,
                title=f"Family Visit Planned by {author_name}",
                body=content[:200],
                data={"type": "family_visit_planned", "note_id": str(note.id)},
            )
        except Exception:
            pass

    return {
        "status": "success",
        "message": "Family visit planned and circle notified." if notify_family else "Care note posted to senior board.",
        "notifications_created": notifications_created,
        "note": {
            "id": str(note.id),
            "author_name": note.author_name,
            "author_role": note.author_role,
            "content": note.content,
            "color_code": note.color_code,
            "is_pinned": note.is_pinned,
            "created_at": note.created_at.isoformat()
        }
    }


@router.delete("/seniors/{senior_id}/notes/{note_id}")
async def delete_family_note(
    senior_id: str,
    note_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete a family care note.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyNote).where(FamilyNote.id == note_id, FamilyNote.senior_id == resolved_id)
    note = (await db.execute(stmt)).scalars().first()
    if not note:
        raise HTTPException(status_code=404, detail="Note not found.")

    if note.author_user_id != user_id:
        await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)
    await db.delete(note)
    await db.commit()
    return {"status": "success", "message": "Note deleted."}


# ==============================================================================
# FAMILY PAIRING / LINKING CODE (ITEM 26)
# ==============================================================================

@router.get("/pairing-code")
async def get_senior_pairing_code(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve or generate 6-character linking code (e.g. SC-849201) to link family devices.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id("me", user_id, db)

    # Check existing active invitation
    stmt = select(FamilyInvitation).where(
        FamilyInvitation.senior_id == resolved_id,
        FamilyInvitation.status == "pending"
    )
    inv = (await db.execute(stmt)).scalars().first()

    if not inv:
        code_str = f"SC-{random.randint(100000, 999999)}"
        inv = FamilyInvitation(
            senior_id=resolved_id,
            inviter_user_id=user_id,
            invitee_phone="+919811223344",
            invitation_code=code_str,
            relation_proposed="Family Member",
            status="pending",
            expires_at=datetime.now(timezone.utc).replace(year=2028)
        )
        db.add(inv)
        await db.commit()
        await db.refresh(inv)

    return {
        "status": "success",
        "pairing_code": inv.invitation_code,
        "instructions": "Share this 6-digit code with your children or caregivers to link their app with yours."
    }


@router.post("/pair-code")
async def pair_with_senior_code(
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Enter senior's 6-character code from Family app to instantly establish linked care circle.
    """
    code = payload.get("pairing_code", "").strip().upper()
    if not code:
        raise HTTPException(status_code=400, detail="Pairing code is required.")

    stmt = select(FamilyInvitation).where(FamilyInvitation.invitation_code == code)
    inv = (await db.execute(stmt)).scalars().first()
    if not inv:
        raise HTTPException(status_code=404, detail="Invalid or expired pairing code. Please check code with senior.")

    user_id = uuid.UUID(current_user["sub"])
    # Check or create relationship
    rel_stmt = select(FamilyRelationship).where(
        FamilyRelationship.senior_id == inv.senior_id,
        FamilyRelationship.family_user_id == user_id
    )
    rel = (await db.execute(rel_stmt)).scalars().first()
    if not rel:
        rel = FamilyRelationship(
            senior_id=inv.senior_id,
            family_user_id=user_id,
            relation_type=payload.get("relationship", "Family Member"),
            is_emergency_contact=True,
            status="active"
        )
        db.add(rel)
        await db.flush()
        for mod, level in (
            ("health_records", "full_management"),
            ("medicines", "full_management"),
            ("live_location", "full_management"),
            ("caregiver_bookings", "full_management"),
        ):
            db.add(AccessPermission(relationship_id=rel.id, permission_module=mod, access_level=level))
        inv.status = "accepted"
        await db.commit()
    else:
        changed = False
        if rel.status != "active":
            rel.status = "active"
            changed = True
        existing_perms = (
            await db.execute(select(AccessPermission).where(AccessPermission.relationship_id == rel.id))
        ).scalars().all()
        by_mod = {p.permission_module: p for p in existing_perms}
        for mod in ("health_records", "medicines", "live_location", "caregiver_bookings"):
            perm = by_mod.get(mod)
            if not perm:
                db.add(AccessPermission(relationship_id=rel.id, permission_module=mod, access_level="full_management"))
                changed = True
            elif perm.access_level == "view_only":
                perm.access_level = "full_management"
                changed = True
        if changed:
            await db.commit()

    return {
        "status": "success",
        "message": "Successfully linked to Senior citizen care circle!",
        "senior_id": str(inv.senior_id)
    }

