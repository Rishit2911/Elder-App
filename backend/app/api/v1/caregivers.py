import uuid
from datetime import date
from typing import List, Optional
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload, require_roles, resolve_user_identity
from app.database.connection import get_db
from app.models.caregivers import Service
from app.models.users import SeniorProfile, User
from app.schemas.caregivers import (
    AvailabilitySlotCreate, AvailabilitySlotResponse, BookingResponse, CaregiverProfileUpdateRequest,
    CaregiverPublicProfileResponse, CaregiverSearchQuery, ReviewResponse,
    UnavailableDateCreate, UnavailableDateResponse, VerificationDocumentResponse
)
from app.services.booking_service import booking_service
from app.services.caregiver_service import caregiver_service
from app.services.review_service import review_service

router = APIRouter(prefix="/caregivers", tags=["Caregiver Services & Marketplace"])


# ==============================================================================
# 1. CAREGIVER PROFILE MANAGEMENT
# ==============================================================================

@router.get("/me", response_model=CaregiverPublicProfileResponse)
async def get_my_caregiver_profile(
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver profile retrieval for the authenticated caregiver.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found for this user account")
    return profile


@router.put("/me", response_model=CaregiverPublicProfileResponse)
async def update_my_caregiver_profile(
    payload: CaregiverProfileUpdateRequest,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver profile update: bio, rates, service area, languages, and availability toggle.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    updated = await caregiver_service.update_profile(db, profile.id, payload)
    return updated


# ==============================================================================
# 2. CAREGIVER DISCOVERY & SEARCH
# ==============================================================================

@router.get("/search")
async def search_caregivers(
    city: Optional[str] = Query(None, description="City filter (e.g. Jaipur)"),
    locality: Optional[str] = Query(None, description="Locality or coverage area"),
    service_category: Optional[str] = Query(None, description="Service category (e.g. nursing_care)"),
    min_rating: Optional[float] = Query(None, ge=0.0, le=5.0),
    max_hourly_rate: Optional[float] = Query(None, gt=0),
    language: Optional[str] = Query(None),
    available_date: Optional[date] = Query(None, description="Check availability on this date"),
    sort_by: str = Query("rating", pattern="^(rating|price_asc|price_desc|experience)$"),
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Public multi-criteria search for approved caregivers.
    Returns only verified, approved, and active caregivers.
    """
    query_params = CaregiverSearchQuery(
        city=city,
        locality=locality,
        service_category=service_category,
        min_rating=min_rating,
        max_hourly_rate=max_hourly_rate,
        language=language,
        date=available_date,
        page=page,
        limit=limit,
        sort_by=sort_by
    )
    caregivers, total = await caregiver_service.search_caregivers(db, query_params)

    return {
        "success": True,
        "total": total,
        "page": page,
        "limit": limit,
        "caregivers": [
            CaregiverPublicProfileResponse.model_validate(cg).model_dump()
            for cg in caregivers
        ]
    }


@router.get("/{caregiver_id}", response_model=CaregiverPublicProfileResponse)
async def get_caregiver_public_profile(
    caregiver_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Fetch public profile for a specific caregiver by ID.
    Excludes private identity documents.
    """
    profile = await caregiver_service.get_profile_by_id(db, caregiver_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver not found")
    return profile


# ==============================================================================
# 3. AVAILABILITY MANAGEMENT
# ==============================================================================

@router.get("/me/availability", response_model=List[AvailabilitySlotResponse])
async def get_my_availability_slots(
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    List recurring weekly availability slots for authenticated caregiver.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.list_availability_slots(db, profile.id)


@router.post("/me/availability", response_model=AvailabilitySlotResponse, status_code=status.HTTP_201_CREATED)
async def add_availability_slot(
    payload: AvailabilitySlotCreate,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Configure a recurring weekly availability slot (day_of_week 1-7, start_time, end_time).
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.add_availability_slot(db, profile.id, payload)


@router.delete("/me/availability/{slot_id}")
async def delete_availability_slot(
    slot_id: uuid.UUID,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete an availability slot.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    await caregiver_service.delete_availability_slot(db, profile.id, slot_id)
    return {"success": True, "message": "Availability slot deleted"}


@router.put("/me/availability/{slot_id}", response_model=AvailabilitySlotResponse)
async def update_availability_slot(
    slot_id: uuid.UUID,
    payload: AvailabilitySlotCreate,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Edit an existing recurring weekly availability slot for the authenticated caregiver.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.update_availability_slot(db, profile.id, slot_id, payload)


@router.get("/me/unavailable-dates", response_model=List[UnavailableDateResponse])
async def list_my_unavailable_dates(
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    List temporary leave or holiday dates marked by the caregiver.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.list_unavailable_dates(db, profile.id)


@router.post("/me/unavailable-dates", response_model=UnavailableDateResponse, status_code=status.HTTP_201_CREATED)
async def add_unavailable_date(
    payload: UnavailableDateCreate,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Mark a specific calendar date as unavailable (leave, holiday).
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.add_unavailable_date(db, profile.id, payload)


@router.delete("/me/unavailable-dates/{date_id}")
async def delete_unavailable_date(
    date_id: uuid.UUID,
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Remove an unavailable leave date.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    await caregiver_service.delete_unavailable_date(db, profile.id, date_id)
    return {"success": True, "message": "Unavailable date removed"}


@router.get("/{caregiver_id}/availability", response_model=List[AvailabilitySlotResponse])
async def get_caregiver_public_availability(
    caregiver_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Public lookup for a caregiver's active weekly availability slots.
    """
    return await caregiver_service.list_availability_slots(db, caregiver_id)


# ==============================================================================
# 4. VERIFICATION DOCUMENTS UPLOAD
# ==============================================================================

@router.post("/me/verification-documents", response_model=VerificationDocumentResponse, status_code=status.HTTP_201_CREATED)
async def upload_verification_document(
    document_type: str = Form(..., description="aadhaar, police_verification, nursing_cert"),
    document_number: str = Form(..., description="Government ID or certificate registration number"),
    file: UploadFile = File(...),
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload official qualification or identity verification documents.
    Encrypted at rest with AES/Fernet.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    file_bytes = await file.read()
    doc = await caregiver_service.upload_verification_document(
        db=db,
        caregiver_id=profile.id,
        document_type=document_type,
        document_number=document_number,
        file_bytes=file_bytes,
        filename=file.filename or "doc.pdf"
    )
    return doc


@router.get("/me/verification-documents", response_model=List[VerificationDocumentResponse])
async def list_my_verification_documents(
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    List uploaded verification documents and approval status.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    return await caregiver_service.list_verification_documents(db, profile.id)


@router.get("/me/verification-status")
async def get_my_verification_status(
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Quick status inquiry for caregiver onboarding banner.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    docs = await caregiver_service.list_verification_documents(db, profile.id)
    return {
        "caregiver_id": str(profile.id),
        "verification_status": profile.verification_status,
        "is_available_for_hire": profile.is_available_for_hire,
        "police_clearance_verified": profile.police_clearance_verified,
        "medical_training_verified": profile.medical_training_verified,
        "documents_uploaded_count": len(docs),
        "pending_documents": sum(1 for d in docs if d.verification_status == "pending"),
        "approved_documents": sum(1 for d in docs if d.verification_status == "approved")
    }


# ==============================================================================
# 5. CAREGIVER BOOKINGS & PORTAL ENDPOINTS
# ==============================================================================

@router.get("/me/bookings")
async def get_my_caregiver_assigned_bookings(
    status_filter: Optional[str] = Query(None, pattern="^(requested|confirmed|in_progress|completed|cancelled)$"),
    current_user: dict = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Powers Person 1's Caregiver Dashboard: lists all assigned shifts/visits.
    """
    user_id, _ = resolve_user_identity(current_user)
    profile = await caregiver_service.get_profile_by_user_id(db, user_id)
    if not profile:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

    bookings = await booking_service.list_caregiver_bookings(db, profile.id, status_filter)
    senior_ids = list({b.senior_id for b in bookings})
    service_ids = list({b.service_id for b in bookings})

    senior_map = {}
    if senior_ids:
        sp_rows = (await db.execute(select(SeniorProfile).where(SeniorProfile.id.in_(senior_ids)))).scalars().all()
        senior_map = {sp.id: sp for sp in sp_rows}

    service_map = {}
    if service_ids:
        svc_rows = (await db.execute(select(Service).where(Service.id.in_(service_ids)))).scalars().all()
        service_map = {svc.id: svc for svc in svc_rows}

    enriched = []
    for b in bookings:
        item = BookingResponse.model_validate(b).model_dump()
        sp = senior_map.get(b.senior_id)
        svc = service_map.get(b.service_id)
        item["senior_name"] = sp.full_name if sp else "Senior Citizen"
        item["senior_address"] = b.service_address or (sp.address if sp else "Primary Residence")
        item["service_title"] = svc.title if svc else "Caregiving Visit"
        enriched.append(item)

    return {
        "success": True,
        "caregiver_id": str(profile.id),
        "count": len(enriched),
        "bookings": enriched
    }


# ==============================================================================
# 6. REVIEWS FOR CAREGIVER
# ==============================================================================

@router.get("/{caregiver_id}/reviews")
async def get_caregiver_reviews(
    caregiver_id: uuid.UUID,
    page: int = Query(1, ge=1),
    limit: int = Query(20, ge=1, le=100),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Public reviews and written testimonials for a caregiver.
    """
    reviews, total = await review_service.list_caregiver_reviews(db, caregiver_id, page, limit)
    return {
        "success": True,
        "total": total,
        "page": page,
        "limit": limit,
        "reviews": [ReviewResponse.model_validate(r).model_dump() for r in reviews]
    }
