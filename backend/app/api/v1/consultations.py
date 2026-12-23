import uuid
from datetime import datetime, timezone
from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from pydantic import BaseModel, Field
from sqlalchemy import desc, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access, get_current_user_payload, require_roles, resolve_user_identity
from app.database.connection import get_db
from app.models.appointments import DoctorAppointment
from app.models.communication import Notification
from app.models.family import FamilyRelationship
from app.models.healthcare import HealthRecord
from app.models.users import DoctorProfile, SeniorProfile, User
from app.schemas.consultations import (
    DoctorAppointmentCreateRequest,
    DoctorAppointmentStatusUpdateRequest,
    DoctorDirectoryResponse,
    DoctorSearchQuery,
)
from app.services.activity_service import activity_service
from app.services.doctor_directory_service import doctor_directory_service
from app.services.hospital_lookup_service import hospital_lookup_service

router = APIRouter(prefix="/consultations", tags=["Medical Consultations & Doctor Directory"])


# ==============================================================================
# 1. NEARBY HOSPITALS (HOME DASHBOARD CARD)
# ==============================================================================

@router.get("/nearby-hospitals")
async def get_nearby_hospitals(
    latitude: Optional[float] = Query(None, ge=-90.0, le=90.0),
    longitude: Optional[float] = Query(None, ge=-180.0, le=180.0),
    radius_km: float = Query(10.0, gt=0.5, le=50.0),
    location_query: Optional[str] = Query(None, min_length=2, max_length=120),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Location-aware nearby hospital discovery using validated GPS coordinates
    or manual city/area query via configured Places / OpenStreetMap Overpass provider.
    Never fabricates static hospitals or unverified emergency capabilities.
    """
    return await hospital_lookup_service.find_nearby_hospitals(
        latitude=latitude,
        longitude=longitude,
        radius_km=radius_km,
        location_query=location_query,
    )


# ==============================================================================
# 2. DOCTOR DIRECTORY & DISCOVERY
# ==============================================================================

class UserLocationSaveRequest(BaseModel):
    latitude: Optional[float] = Field(None, ge=-90.0, le=90.0)
    longitude: Optional[float] = Field(None, ge=-180.0, le=180.0)
    location_query: Optional[str] = Field(None, min_length=2, max_length=120)
    city: Optional[str] = Field(None, max_length=100)
    postal_code: Optional[str] = Field(None, max_length=20)


@router.get("/my-location")
async def get_my_saved_location(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Retrieve the user's last confirmed GPS/city location from SeniorProfile."""
    user_id = uuid.UUID(current_user["sub"])
    sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
    if not sp:
        return {"success": True, "has_saved_location": False}

    has_coords = sp.latitude is not None and sp.longitude is not None
    default_cities = {"", "city", "not specified"}
    clean_city = (sp.city or "").strip()
    has_city = clean_city.lower() not in default_cities
    return {
        "success": True,
        "has_saved_location": has_coords,
        "latitude": float(sp.latitude) if has_coords else None,
        "longitude": float(sp.longitude) if has_coords else None,
        "city": clean_city if has_coords and has_city else None,
        "postal_code": sp.postal_code if has_coords and sp.postal_code else None,
    }


@router.get("/detect-location")
async def detect_approximate_location(
    request: Request,
    current_user: dict = Depends(get_current_user_payload),
):
    """Best-effort approximate location from request network IP when browser GPS is unavailable over HTTP."""
    fwd = request.headers.get("x-forwarded-for")
    client_ip = fwd.split(",")[0].strip() if fwd else (request.client.host if request.client else None)
    result = await hospital_lookup_service.detect_approximate_location_from_ip(client_ip=client_ip)
    return {"success": True, **result}


@router.put("/my-location")
async def save_my_location(
    payload: UserLocationSaveRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Persist validated GPS coordinates or resolved area onto SeniorProfile across sessions."""
    user_id = uuid.UUID(current_user["sub"])
    sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
    if not sp:
        return {"success": True, "saved": False}

    lat = payload.latitude
    lng = payload.longitude
    resolved_city = payload.city
    resolved_postal = payload.postal_code
    resolved_label = payload.location_query

    if (lat is None or lng is None) and payload.location_query:
        try:
            lat, lng, resolved_label = await hospital_lookup_service.geocode_location(payload.location_query)
        except HTTPException:
            pass

    if lat is not None and lng is not None:
        sp.latitude = lat
        sp.longitude = lng
        if not resolved_city or not resolved_label:
            rev = await hospital_lookup_service.reverse_geocode_location(lat, lng)
            resolved_city = resolved_city or rev.get("city") or rev.get("locality")
            resolved_postal = resolved_postal or rev.get("postal_code")
            resolved_label = resolved_label or rev.get("display_name")

    if resolved_city:
        sp.city = resolved_city[:100]
    if resolved_postal:
        sp.postal_code = resolved_postal[:20]

    await db.commit()
    return {
        "success": True,
        "saved": True,
        "latitude": float(sp.latitude) if sp.latitude is not None else None,
        "longitude": float(sp.longitude) if sp.longitude is not None else None,
        "city": sp.city,
        "postal_code": sp.postal_code,
        "resolved_location": resolved_label,
    }


@router.get("/doctors")
@router.get("/doctors/search")
async def search_doctor_directory(
    city: Optional[str] = Query(None, description="City (e.g. Jaipur)"),
    locality: Optional[str] = Query(None, description="Locality or area (e.g. Malviya Nagar)"),
    specialization: Optional[str] = Query(None, description="Medical specialization (e.g. Geriatric, Cardiologist)"),
    min_rating: Optional[float] = Query(None, ge=0.0, le=5.0),
    max_fee: Optional[float] = Query(None, ge=0),
    latitude: Optional[float] = Query(None, ge=-90.0, le=90.0),
    longitude: Optional[float] = Query(None, ge=-180.0, le=180.0),
    radius_km: float = Query(10.0, gt=0.5, le=50.0),
    location_query: Optional[str] = Query(None, min_length=2, max_length=120),
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Location-aware Doctor Directory:
    - When GPS coordinates or location_query are supplied, returns city-matched verified doctors
      plus live nearby clinics & medical practices sorted by distance.
    - When called without coordinates/location_query, returns deduplicated verified platform doctors.
    """
    if (latitude is None) != (longitude is None):
        raise HTTPException(
            status_code=422,
            detail="Both latitude and longitude must be provided together.",
        )

    if latitude is None and longitude is None and not location_query:
        params = DoctorSearchQuery(
            city=city,
            locality=locality,
            specialization=specialization,
            min_rating=min_rating,
            max_fee=max_fee,
            page=page,
            limit=limit
        )
        doctors, total = await doctor_directory_service.search_doctors(db, params)
        return {
            "success": True,
            "total": total,
            "page": page,
            "limit": limit,
            "doctors": [
                {
                    **DoctorDirectoryResponse.model_validate(d).model_dump(),
                    "is_platform_verified": True,
                    "can_book_in_app": True,
                    "source": "SeniorCare Verified Directory",
                }
                for d in doctors
            ]
        }

    resolved_label: Optional[str] = None
    resolved_city: Optional[str] = city
    if latitude is None and longitude is None and location_query:
        latitude, longitude, resolved_label = await hospital_lookup_service.geocode_location(location_query)

    assert latitude is not None and longitude is not None
    rev = await hospital_lookup_service.reverse_geocode_location(latitude, longitude)
    resolved_label = resolved_label or rev.get("display_name")
    resolved_city = resolved_city or rev.get("city") or rev.get("locality")

    matched_platform_docs = []
    if resolved_city:
        platform_params = DoctorSearchQuery(
            city=resolved_city,
            locality=locality,
            specialization=specialization,
            min_rating=min_rating,
            max_fee=max_fee,
            page=1,
            limit=limit,
        )
        matched_platform_docs, _ = await doctor_directory_service.search_doctors(db, platform_params)

    serialized_platform = [
        {
            **DoctorDirectoryResponse.model_validate(d).model_dump(),
            "is_platform_verified": True,
            "can_book_in_app": True,
            "source": "SeniorCare Verified Directory",
        }
        for d in matched_platform_docs
    ]

    live_docs = []
    live_provider = None
    provider_notice = None
    try:
        live_docs, live_provider = await hospital_lookup_service.find_nearby_doctors_and_clinics(
            latitude=latitude,
            longitude=longitude,
            radius_km=radius_km,
            specialization=specialization,
        )
    except HTTPException as exc:
        provider_notice = exc.detail
        if not serialized_platform:
            raise HTTPException(status_code=exc.status_code, detail=exc.detail)

    combined = serialized_platform + live_docs
    return {
        "success": True,
        "provider": live_provider or "database",
        "provider_notice": provider_notice,
        "resolved_location": resolved_label,
        "resolved_city": resolved_city,
        "query_coordinates": {
            "latitude": round(latitude, 6),
            "longitude": round(longitude, 6),
            "radius_km": radius_km,
        },
        "total": len(combined),
        "page": page,
        "limit": limit,
        "doctors": combined[:limit],
    }


class DoctorSelfProfileUpdateRequest(BaseModel):
    specialization: Optional[str] = Field(None, min_length=2, max_length=100)
    qualifications: Optional[str] = Field(None, min_length=2, max_length=200)
    hospital_affiliation: Optional[str] = Field(None, max_length=200)
    clinic_address: Optional[str] = Field(None, max_length=250)
    clinic_city: Optional[str] = Field(None, max_length=100)
    clinic_locality: Optional[str] = Field(None, max_length=100)
    contact_phone: Optional[str] = Field(None, max_length=30)
    consultation_fee: Optional[float] = Field(None, ge=0)
    available_days: Optional[str] = Field(None, max_length=100)
    available_hours: Optional[str] = Field(None, max_length=100)


class ConsultationVitalsCreateRequest(BaseModel):
    vital_bp_systolic: Optional[int] = Field(None, ge=50, le=280)
    vital_bp_diastolic: Optional[int] = Field(None, ge=30, le=180)
    vital_heart_rate: Optional[int] = Field(None, ge=30, le=220)
    vital_blood_glucose: Optional[float] = Field(None, ge=20.0, le=800.0)
    vital_oxygen_saturation: Optional[float] = Field(None, ge=50.0, le=100.0)
    vital_temperature: Optional[float] = Field(None, ge=90.0, le=110.0)
    notes: Optional[str] = Field(None, max_length=2000)


@router.get("/doctors/me", response_model=DoctorDirectoryResponse)
async def get_my_doctor_profile(
    current_user=Depends(require_roles(["doctor", "admin"])),
    db: AsyncSession = Depends(get_db),
):
    """Retrieve the authenticated doctor's clinic profile."""
    user_id, _ = resolve_user_identity(current_user)
    doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.user_id == user_id))).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Doctor profile not found.")
    return doc


@router.put("/doctors/me", response_model=DoctorDirectoryResponse)
async def update_my_doctor_profile(
    payload: DoctorSelfProfileUpdateRequest,
    current_user=Depends(require_roles(["doctor", "admin"])),
    db: AsyncSession = Depends(get_db),
):
    """Update authenticated doctor's clinic hours, fee, address, and contact details."""
    user_id, _ = resolve_user_identity(current_user)
    doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.user_id == user_id))).scalars().first()
    if not doc:
        raise HTTPException(status_code=404, detail="Doctor profile not found.")
    for field, value in payload.model_dump(exclude_unset=True).items():
        setattr(doc, field, value)
    await db.commit()
    await db.refresh(doc)
    return doc


@router.get("/doctors/{doctor_id}", response_model=DoctorDirectoryResponse)
async def get_doctor_details(
    doctor_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Fetch comprehensive directory information for a specific doctor,
    including clinic location and direct telephone number for 1-tap dialing.
    """
    return await doctor_directory_service.get_doctor_by_id(db, doctor_id)


@router.get("/doctors/{doctor_id}/availability")
async def get_doctor_consultation_availability(
    doctor_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Returns doctor's configured consultation days and clinic hours.
    Returns clear message if hours are not configured.
    """
    return await doctor_directory_service.get_doctor_availability(db, doctor_id)


@router.get("/family-doctor")
async def get_existing_family_doctor(
    senior_id: Optional[uuid.UUID] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieves the senior's designated primary family doctor from Emergency Contacts.
    Preserves existing family doctor data without modification.
    """
    user_id = uuid.UUID(current_user["sub"])
    user_role = current_user.get("role", "")

    target_senior_id = senior_id
    if not target_senior_id:
        from app.models.users import SeniorProfile
        from sqlalchemy import select
        sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
        if sp:
            target_senior_id = sp.id
        elif user_role in ("family", "family_member"):
            rel = (
                await db.execute(
                    select(FamilyRelationship).where(
                        FamilyRelationship.family_user_id == user_id,
                        FamilyRelationship.status == "active",
                    )
                )
            ).scalars().first()
            target_senior_id = rel.senior_id if rel else user_id
        else:
            target_senior_id = user_id

    await check_senior_rebac_access(target_senior_id, module="health_records", required_level="view_only", user=current_user, db=db)

    doc = await doctor_directory_service.get_family_doctor_for_senior(db, target_senior_id)
    if not doc:
        return {
            "success": True,
            "has_family_doctor": False,
            "message": "No designated family doctor found in contacts. You can search the Doctor Directory to find a physician."
        }

    return {
        "success": True,
        "has_family_doctor": True,
        "doctor": doc
    }


async def _resolve_consultation_senior_id(
    senior_id: Optional[uuid.UUID],
    current_user: dict,
    db: AsyncSession,
) -> uuid.UUID:
    user_id = uuid.UUID(current_user["sub"])
    if senior_id:
        sp = (
            await db.execute(select(SeniorProfile).where((SeniorProfile.id == senior_id) | (SeniorProfile.user_id == senior_id)))
        ).scalars().first()
        return sp.id if sp else senior_id

    sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
    if sp:
        return sp.id
    rel = (
        await db.execute(
            select(FamilyRelationship).where(
                FamilyRelationship.family_user_id == user_id,
                FamilyRelationship.status == "active",
            )
        )
    ).scalars().first()
    if rel:
        return rel.senior_id
    return user_id


@router.post("/appointments", status_code=status.HTTP_201_CREATED)
async def create_clinic_appointment(
    payload: DoctorAppointmentCreateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Schedule an in-person clinic or doctor home visit appointment (video tele-consultation disabled per product scope).
    """
    sched_utc = (
        payload.scheduled_time.replace(tzinfo=timezone.utc)
        if payload.scheduled_time.tzinfo is None
        else payload.scheduled_time.astimezone(timezone.utc)
    )
    if sched_utc <= datetime.now(timezone.utc):
        raise HTTPException(status_code=400, detail="Appointment scheduled_time must be in the future.")

    resolved_senior_id = await _resolve_consultation_senior_id(payload.senior_id, current_user, db)
    await check_senior_rebac_access(resolved_senior_id, module="health_records", required_level="view_only", user=current_user, db=db)

    doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.id == payload.doctor_id))).scalars().first()
    if not doc or not doc.is_active:
        raise HTTPException(status_code=404, detail="Doctor profile not found or inactive.")

    user_id = uuid.UUID(current_user["sub"])
    appt = DoctorAppointment(
        senior_id=resolved_senior_id,
        doctor_id=doc.id,
        booked_by_user_id=user_id,
        scheduled_time=sched_utc,
        appointment_type=payload.appointment_type,
        status="scheduled",
        reason_for_consultation=payload.reason_for_consultation.strip(),
        fee_amount=float(doc.consultation_fee),
        payment_status="pay_at_clinic",
    )
    db.add(appt)
    await db.flush()

    await activity_service.log_activity(
        db=db,
        senior_id=resolved_senior_id,
        event_type="consultation_created",
        event_title=f"Clinic appointment with Dr. {doc.full_name}",
        description=f"{payload.appointment_type.replace('_', ' ').title()} scheduled for {sched_utc.strftime('%d %b %Y %H:%M UTC')}.",
        actor_user_id=user_id,
        metadata={"appointment_id": str(appt.id), "doctor_id": str(doc.id)},
    )
    db.add(
        Notification(
            user_id=doc.user_id,
            title="New Clinic Appointment Request",
            body=f"New {payload.appointment_type.replace('_', ' ')} scheduled for {sched_utc.strftime('%d %b %Y %H:%M UTC')}.",
            category="consultation",
            deep_link_screen="consultations",
            reference_entity_id=appt.id,
        )
    )
    await db.commit()
    await db.refresh(appt)

    return {
        "success": True,
        "message": "Clinic consultation scheduled successfully.",
        "appointment": {
            "id": str(appt.id),
            "senior_id": str(appt.senior_id),
            "doctor_id": str(appt.doctor_id),
            "doctor_name": doc.full_name,
            "specialization": doc.specialization,
            "clinic_address": doc.clinic_address,
            "scheduled_time": appt.scheduled_time.isoformat(),
            "appointment_type": appt.appointment_type,
            "status": appt.status,
            "fee_amount": float(appt.fee_amount),
            "payment_status": appt.payment_status,
        },
    }


@router.get("/appointments")
async def list_clinic_appointments(
    senior_id: Optional[uuid.UUID] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    List scheduled clinic/home appointments for authenticated senior, linked family, or doctor.
    """
    user_id = uuid.UUID(current_user["sub"])
    role = (current_user.get("role") or "").lower()

    if role == "doctor":
        doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.user_id == user_id))).scalars().first()
        if not doc:
            return {"success": True, "appointments": []}
        stmt = (
            select(DoctorAppointment)
            .where(DoctorAppointment.doctor_id == doc.id)
            .order_by(desc(DoctorAppointment.scheduled_time))
        )
        rows = (await db.execute(stmt)).scalars().all()
    else:
        resolved_senior_id = await _resolve_consultation_senior_id(senior_id, current_user, db)
        await check_senior_rebac_access(resolved_senior_id, module="health_records", required_level="view_only", user=current_user, db=db)
        stmt = (
            select(DoctorAppointment)
            .where(DoctorAppointment.senior_id == resolved_senior_id)
            .order_by(desc(DoctorAppointment.scheduled_time))
        )
        rows = (await db.execute(stmt)).scalars().all()

    doc_ids = list({a.doctor_id for a in rows})
    doc_map = {}
    if doc_ids:
        docs = (await db.execute(select(DoctorProfile).where(DoctorProfile.id.in_(doc_ids)))).scalars().all()
        doc_map = {d.id: d for d in docs}

    senior_ids = list({a.senior_id for a in rows})
    senior_map = {}
    senior_phone_map = {}
    if senior_ids:
        sps = (await db.execute(select(SeniorProfile).where(SeniorProfile.id.in_(senior_ids)))).scalars().all()
        senior_map = {s.id: s for s in sps}
        u_ids = [s.user_id for s in sps if s.user_id]
        if u_ids:
            u_rows = (await db.execute(select(User).where(User.id.in_(u_ids)))).scalars().all()
            senior_phone_map = {u.id: u.phone_number for u in u_rows}

    return {
        "success": True,
        "count": len(rows),
        "appointments": [
            {
                "id": str(a.id),
                "senior_id": str(a.senior_id),
                "senior_name": senior_map[a.senior_id].full_name if a.senior_id in senior_map else "Senior Patient",
                "senior_blood_group": senior_map[a.senior_id].blood_group if a.senior_id in senior_map else None,
                "senior_phone": senior_phone_map.get(senior_map[a.senior_id].user_id) if a.senior_id in senior_map else None,
                "doctor_id": str(a.doctor_id),
                "doctor_name": doc_map[a.doctor_id].full_name if a.doctor_id in doc_map else "Doctor",
                "specialization": doc_map[a.doctor_id].specialization if a.doctor_id in doc_map else None,
                "scheduled_time": a.scheduled_time.isoformat(),
                "appointment_type": a.appointment_type,
                "status": a.status,
                "reason_for_consultation": a.reason_for_consultation,
                "doctor_notes": a.doctor_notes,
                "fee_amount": float(a.fee_amount),
                "payment_status": a.payment_status,
            }
            for a in rows
        ],
    }


@router.post("/appointments/{appointment_id}/vitals", status_code=status.HTTP_201_CREATED)
async def record_appointment_vitals(
    appointment_id: uuid.UUID,
    payload: ConsultationVitalsCreateRequest,
    current_user=Depends(require_roles(["doctor", "admin"])),
    db: AsyncSession = Depends(get_db),
):
    """Assigned doctor logs clinical vitals from a scheduled clinic/home consultation."""
    appt = (await db.execute(select(DoctorAppointment).where(DoctorAppointment.id == appointment_id))).scalars().first()
    if not appt:
        raise HTTPException(status_code=404, detail="Appointment not found.")

    user_id, role = resolve_user_identity(current_user)
    if role == "doctor":
        doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.user_id == user_id))).scalars().first()
        if not doc or doc.id != appt.doctor_id:
            raise HTTPException(status_code=403, detail="Only the assigned doctor can submit consultation vitals.")
        doc_label = doc.full_name
    else:
        doc_label = "Consulting Physician"

    has_any = any(
        v is not None
        for v in (
            payload.vital_bp_systolic,
            payload.vital_bp_diastolic,
            payload.vital_heart_rate,
            payload.vital_blood_glucose,
            payload.vital_oxygen_saturation,
            payload.vital_temperature,
        )
    )
    if not has_any:
        raise HTTPException(status_code=422, detail="At least one vital measurement must be supplied.")

    now_utc = datetime.now(timezone.utc)
    rec = HealthRecord(
        senior_id=appt.senior_id,
        title=f"Clinic Consultation Vitals (Dr. {doc_label})",
        record_type="vitals",
        recorded_at=now_utc,
        recorded_by_user_id=user_id,
        vital_bp_systolic=payload.vital_bp_systolic,
        vital_bp_diastolic=payload.vital_bp_diastolic,
        vital_heart_rate=payload.vital_heart_rate,
        vital_blood_glucose=payload.vital_blood_glucose,
        vital_oxygen_saturation=payload.vital_oxygen_saturation,
        vital_temperature=payload.vital_temperature,
        notes=payload.notes,
    )
    db.add(rec)
    await db.commit()
    await db.refresh(rec)
    return {"success": True, "record_id": str(rec.id), "senior_id": str(appt.senior_id)}


@router.patch("/appointments/{appointment_id}/status")
async def update_clinic_appointment_status(
    appointment_id: uuid.UUID,
    payload: DoctorAppointmentStatusUpdateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Update clinic appointment status (cancel, reschedule, complete, doctor_notes).
    Enforces senior/family ReBAC or assigned doctor ownership.
    """
    appt = (await db.execute(select(DoctorAppointment).where(DoctorAppointment.id == appointment_id))).scalars().first()
    if not appt:
        raise HTTPException(status_code=404, detail="Appointment not found.")

    user_id = uuid.UUID(current_user["sub"])
    role = (current_user.get("role") or "").lower()
    if role == "doctor":
        doc = (await db.execute(select(DoctorProfile).where(DoctorProfile.user_id == user_id))).scalars().first()
        if not doc or doc.id != appt.doctor_id:
            raise HTTPException(status_code=403, detail="Only the assigned doctor can update this appointment.")
    elif role != "admin":
        await check_senior_rebac_access(appt.senior_id, module="health_records", required_level="view_only", user=current_user, db=db)

    if payload.status == "rescheduled":
        if not payload.scheduled_time:
            raise HTTPException(status_code=400, detail="scheduled_time is required when rescheduling.")
        new_utc = (
            payload.scheduled_time.replace(tzinfo=timezone.utc)
            if payload.scheduled_time.tzinfo is None
            else payload.scheduled_time.astimezone(timezone.utc)
        )
        if new_utc <= datetime.now(timezone.utc):
            raise HTTPException(status_code=400, detail="New scheduled_time must be in the future.")
        appt.scheduled_time = new_utc

    appt.status = payload.status
    if payload.doctor_notes is not None and role in ("doctor", "admin"):
        appt.doctor_notes = payload.doctor_notes.strip()

    await db.commit()
    await db.refresh(appt)
    return {
        "success": True,
        "appointment": {
            "id": str(appt.id),
            "status": appt.status,
            "scheduled_time": appt.scheduled_time.isoformat(),
            "doctor_notes": appt.doctor_notes,
        },
    }
