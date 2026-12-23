import uuid
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload, require_roles, resolve_user_identity
from app.database.connection import get_db
from app.models.caregivers import Service
from app.models.users import CaregiverProfile, SeniorProfile, User
from app.schemas.caregivers import (
    BookingActionRequest, BookingCreateRequest, BookingRescheduleRequest,
    BookingResponse, BookingStatusHistoryResponse, CaregiverVisitReportResponse,
    DisputeCreateRequest, DisputeResponse, ReviewCreateRequest, ReviewResponse,
    VisitCheckInRequest, VisitReportCreateRequest
)
from app.services.booking_service import booking_service
from app.services.dispute_service import dispute_service
from app.services.review_service import review_service
from app.services.visit_report_service import visit_report_service

router = APIRouter(prefix="/bookings", tags=["Bookings & Care Visits"])


# ==============================================================================
# 1. BOOKING CREATION & USER QUERIES
# ==============================================================================

@router.post("", response_model=BookingResponse, status_code=status.HTTP_201_CREATED)
async def create_booking(
    payload: BookingCreateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Request a new caregiver booking.
    Enforces ReBAC permissions (senior or authorized family) and double-booking concurrency protection.
    """
    booking = await booking_service.create_booking(db, payload, current_user)
    return booking


@router.get("/my")
async def list_my_bookings(
    status_filter: Optional[str] = Query(None, pattern="^(requested|confirmed|in_progress|completed|cancelled)$"),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    List all care bookings placed by or for the authenticated user.
    """
    user_id = uuid.UUID(current_user["sub"])
    bookings = await booking_service.list_user_bookings(db, user_id, status_filter)
    service_ids = list({b.service_id for b in bookings if getattr(b, "service_id", None)})
    caregiver_ids = list({b.caregiver_id for b in bookings if getattr(b, "caregiver_id", None)})
    svc_map = {}
    if service_ids:
        svcs = (await db.execute(select(Service).where(Service.id.in_(service_ids)))).scalars().all()
        svc_map = {s.id: s.title for s in svcs}
    cg_map = {}
    if caregiver_ids:
        cgs = (await db.execute(select(CaregiverProfile).where(CaregiverProfile.id.in_(caregiver_ids)))).scalars().all()
        cg_map = {c.id: c.full_name for c in cgs}

    enriched = []
    for b in bookings:
        item = BookingResponse.model_validate(b).model_dump()
        svc_title = svc_map.get(getattr(b, "service_id", None), "Caregiving Service")
        item["service_title"] = svc_title
        item["service_name"] = svc_title
        item["caregiver_name"] = cg_map.get(getattr(b, "caregiver_id", None), "Caregiver")
        enriched.append(item)

    return {
        "success": True,
        "count": len(enriched),
        "bookings": enriched
    }


@router.get("/{booking_id}", response_model=BookingResponse)
async def get_booking_details(
    booking_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve booking details with role and ReBAC authorization checks.
    """
    return await booking_service.get_booking_by_id(db, booking_id, current_user)


# ==============================================================================
# 2. CAREGIVER ACTIONS (ACCEPT / REJECT)
# ==============================================================================

@router.post("/{booking_id}/accept", response_model=BookingResponse)
async def accept_booking(
    booking_id: uuid.UUID,
    current_user: User = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver accepts a requested booking shift.
    Transitions status: requested -> confirmed.
    """
    user_id, _ = resolve_user_identity(current_user)
    return await booking_service.accept_booking(db, booking_id, user_id)


@router.post("/{booking_id}/reject", response_model=BookingResponse)
async def reject_booking(
    booking_id: uuid.UUID,
    payload: Optional[BookingActionRequest] = None,
    current_user: User = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver declines a requested booking shift with an optional reason.
    Transitions status: requested -> rejected.
    """
    user_id, _ = resolve_user_identity(current_user)
    reason = payload.reason if payload else None
    return await booking_service.reject_booking(db, booking_id, user_id, reason)


# ==============================================================================
# 3. CANCELLATION & RESCHEDULING
# ==============================================================================

@router.post("/{booking_id}/cancel", response_model=BookingResponse)
async def cancel_booking(
    booking_id: uuid.UUID,
    payload: Optional[BookingActionRequest] = None,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Cancel an active booking (requested or confirmed).
    Allowed for senior, authorized family member, assigned caregiver, or admin.
    """
    reason = payload.reason if payload else None
    return await booking_service.cancel_booking(db, booking_id, current_user, reason)


@router.post("/{booking_id}/reschedule", response_model=BookingResponse)
async def reschedule_booking(
    booking_id: uuid.UUID,
    payload: BookingRescheduleRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Reschedule booking to a new time window with double-booking collision checks.
    Transitions status back to requested for caregiver re-confirmation.
    """
    return await booking_service.reschedule_booking(db, booking_id, payload, current_user)


@router.get("/{booking_id}/history", response_model=List[BookingStatusHistoryResponse])
async def get_booking_status_history(
    booking_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Audit log of all state transitions for this booking.
    """
    # Verify permission to view booking first
    await booking_service.get_booking_by_id(db, booking_id, current_user)
    return await booking_service.get_booking_history(db, booking_id)


# ==============================================================================
# 4. VISIT CHECK-IN & VISIT REPORT
# ==============================================================================

@router.post("/{booking_id}/check-in", response_model=BookingResponse)
async def caregiver_check_in(
    booking_id: uuid.UUID,
    payload: Optional[VisitCheckInRequest] = None,
    current_user: User = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver arrives on-site and checks in.
    Transitions status: confirmed -> in_progress.
    """
    user_id, _ = resolve_user_identity(current_user)
    return await visit_report_service.check_in(db, booking_id, user_id, payload)


@router.post("/{booking_id}/visit-report", response_model=CaregiverVisitReportResponse, status_code=status.HTTP_201_CREATED)
async def submit_visit_report(
    booking_id: uuid.UUID,
    payload: VisitReportCreateRequest,
    current_user: User = Depends(require_roles(["caregiver", "admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver completes the shift and submits final visit report with health vitals,
    activities performed, mood observations, and notes.
    Transitions status: in_progress -> completed.
    """
    user_id, _ = resolve_user_identity(current_user)
    return await visit_report_service.submit_visit_report(db, booking_id, user_id, payload)


@router.get("/{booking_id}/visit-report", response_model=CaregiverVisitReportResponse)
async def get_visit_report(
    booking_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve the completed visit report for a booking.
    Accessible to senior, authorized family member, caregiver, and admin.
    """
    return await visit_report_service.get_visit_report(db, booking_id, current_user)


# ==============================================================================
# 5. RATINGS & REVIEWS
# ==============================================================================

@router.post("/{booking_id}/review", response_model=ReviewResponse, status_code=status.HTTP_201_CREATED)
async def review_booking(
    booking_id: uuid.UUID,
    payload: ReviewCreateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Submit a 1 to 5 star rating and review after a service shift is completed.
    Atomically recalculates the caregiver's overall average rating.
    """
    return await review_service.create_booking_review(db, booking_id, payload, current_user)


# ==============================================================================
# 6. DISPUTES & COMPLAINTS
# ==============================================================================

@router.post("/{booking_id}/dispute", response_model=DisputeResponse, status_code=status.HTTP_201_CREATED)
async def file_booking_dispute(
    booking_id: uuid.UUID,
    payload: DisputeCreateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    File a formal complaint or dispute on a booking.
    Categories: no_show, late_arrival, misconduct, poor_service, billing.
    """
    return await dispute_service.create_dispute(db, payload, current_user)
