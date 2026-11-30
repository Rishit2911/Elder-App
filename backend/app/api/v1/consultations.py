import uuid
from typing import Optional
from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.schemas.consultations import DoctorDirectoryResponse, DoctorSearchQuery
from app.services.doctor_directory_service import doctor_directory_service

router = APIRouter(prefix="/consultations", tags=["Medical Consultations & Doctor Directory"])


# ==============================================================================
# 1. NEARBY HOSPITALS (HOME DASHBOARD CARD)
# ==============================================================================

@router.get("/nearby-hospitals")
async def get_nearby_hospitals(
    latitude: float = Query(26.9124),
    longitude: float = Query(75.7873),
    radius_km: float = Query(10.0),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Powers the 'Nearby Hospitals' card on Person 1's Home Dashboard.
    """
    return {
        "hospitals": [
            {
                "name": "SMS Government Hospital & Emergency Trauma",
                "distance_km": 2.4,
                "helpline_phone": "0141-2560291",
                "ambulance_phone": "108",
                "address": "Jawaharlal Nehru Marg, Jaipur",
                "has_icu": True
            },
            {
                "name": "Fortis Escorts Hospital",
                "distance_km": 4.1,
                "helpline_phone": "0141-2547000",
                "ambulance_phone": "1050",
                "address": "Malviya Nagar, Jaipur",
                "has_icu": True
            },
            {
                "name": "Apex Heart & Critical Care Hospital",
                "distance_km": 3.2,
                "helpline_phone": "0141-2751871",
                "ambulance_phone": "108",
                "address": "Malviya Nagar Sector 8, Jaipur",
                "has_icu": True
            }
        ]
    }


# ==============================================================================
# 2. DOCTOR DIRECTORY & DISCOVERY
# ==============================================================================

@router.get("/doctors")
@router.get("/doctors/search")
async def search_doctor_directory(
    city: Optional[str] = Query(None, description="City (e.g. Jaipur)"),
    locality: Optional[str] = Query(None, description="Locality or area (e.g. Malviya Nagar)"),
    specialization: Optional[str] = Query(None, description="Medical specialization (e.g. Geriatric, Cardiologist)"),
    min_rating: Optional[float] = Query(None, ge=0.0, le=5.0),
    max_fee: Optional[float] = Query(None, ge=0),
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Search active and verified doctor directory entries.
    Returns doctor profile, qualifications, clinic address, and direct contact phone.
    """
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
            DoctorDirectoryResponse.model_validate(d).model_dump()
            for d in doctors
        ]
    }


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
        target_senior_id = sp.id if sp else user_id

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
