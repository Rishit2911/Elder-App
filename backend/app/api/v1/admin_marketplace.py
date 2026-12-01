import uuid
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import require_roles
from app.database.connection import get_db
from app.models.caregivers import Booking, CaregiverVerificationDocument, Service
from app.models.users import CaregiverProfile
from app.models.payments import Review
from app.schemas.caregivers import (
    AdminReviewDecision, BookingResponse, CaregiverPublicProfileResponse,
    DisputeResolveRequest, DisputeResponse, ReviewResponse, ServiceCreateRequest,
    ServiceResponse, VerificationDocumentResponse
)
from app.schemas.consultations import DoctorAdminCreateRequest, DoctorDirectoryResponse
from app.schemas.payments import PaymentResponse
from app.services.caregiver_service import caregiver_service
from app.services.dispute_service import dispute_service
from app.services.doctor_directory_service import doctor_directory_service
from app.services.payment_service import payment_service
from app.services.review_service import review_service

router = APIRouter(prefix="/admin", tags=["Admin Marketplace Management"])


# ==============================================================================
# 1. CAREGIVER VERIFICATION & APPROVAL WORKFLOW
# ==============================================================================

@router.get("/caregivers/pending")
async def list_pending_caregivers(
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    List all caregivers awaiting administrative credential review.
    """
    stmt = (
        select(CaregiverProfile)
        .where(CaregiverProfile.verification_status.in_(["pending", "under_review", "resubmission_required"]))
        .order_by(CaregiverProfile.created_at.asc())
    )
    caregivers = list((await db.execute(stmt)).scalars().all())
    return {
        "success": True,
        "count": len(caregivers),
        "pending_caregivers": [
            CaregiverPublicProfileResponse.model_validate(cg).model_dump()
            for cg in caregivers
        ]
    }


@router.get("/caregivers/{caregiver_id}/verification-documents", response_model=List[VerificationDocumentResponse])
async def get_caregiver_verification_documents(
    caregiver_id: uuid.UUID,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin review of uploaded credential documents for a specific caregiver.
    """
    return await caregiver_service.list_verification_documents(db, caregiver_id)


@router.post("/caregivers/{caregiver_id}/approve", response_model=CaregiverPublicProfileResponse)
async def approve_caregiver(
    caregiver_id: uuid.UUID,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin approves a caregiver. Sets status to 'approved' and enables bookings.
    """
    admin_id = uuid.UUID(current_user["sub"])
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, admin_id, "approve")


@router.post("/caregivers/{caregiver_id}/reject", response_model=CaregiverPublicProfileResponse)
async def reject_caregiver(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin rejects a caregiver application with an audit reason.
    """
    admin_id = uuid.UUID(current_user["sub"])
    reason = payload.reason if payload else "Application does not meet platform verification standards"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, admin_id, "reject", reason)


@router.post("/caregivers/{caregiver_id}/request-resubmission", response_model=CaregiverPublicProfileResponse)
async def request_document_resubmission(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin requests clearer or updated verification documents from caregiver.
    """
    admin_id = uuid.UUID(current_user["sub"])
    reason = payload.reason if payload else "Uploaded documents are blurry or incomplete"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, admin_id, "request_resubmission", reason)


@router.post("/caregivers/{caregiver_id}/suspend", response_model=CaregiverPublicProfileResponse)
async def suspend_caregiver(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin suspends a caregiver due to policy violations or complaints.
    Immediately hides caregiver from search and disables new bookings.
    """
    admin_id = uuid.UUID(current_user["sub"])
    reason = payload.reason if payload else "Suspended by administration"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, admin_id, "suspend", reason)


@router.post("/caregivers/verification-documents/{doc_id}/review", response_model=VerificationDocumentResponse)
async def review_single_document(
    doc_id: uuid.UUID,
    payload: AdminReviewDecision,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin reviews and approves or rejects an individual verification document.
    """
    admin_id = uuid.UUID(current_user["sub"])
    return await caregiver_service.admin_review_document(db, doc_id, admin_id, payload.decision, payload.reason)


# ==============================================================================
# 2. SERVICE CATALOG ADMIN
# ==============================================================================

@router.post("/services", response_model=ServiceResponse, status_code=status.HTTP_201_CREATED)
async def admin_create_service(
    payload: ServiceCreateRequest,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin creates a new service in the marketplace catalog.
    """
    return await caregiver_service.create_service(db, payload)


# ==============================================================================
# 3. BOOKINGS OVERSIGHT
# ==============================================================================

@router.get("/bookings")
async def admin_list_all_bookings(
    status_filter: Optional[str] = Query(None, pattern="^(requested|confirmed|in_progress|completed|cancelled)$"),
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin monitoring of all platform bookings.
    """
    query = select(Booking)
    if status_filter:
        query = query.where(Booking.status == status_filter)
    query = query.order_by(Booking.created_at.desc())

    offset = (page - 1) * limit
    paged = query.offset(offset).limit(limit)
    bookings = list((await db.execute(paged)).scalars().all())

    return {
        "success": True,
        "page": page,
        "limit": limit,
        "count": len(bookings),
        "bookings": bookings
    }


# ==============================================================================
# 4. DISPUTE & COMPLAINT RESOLUTION
# ==============================================================================

@router.get("/disputes", response_model=List[DisputeResponse])
async def admin_list_disputes(
    status_filter: Optional[str] = Query(None, pattern="^(open|under_review|resolved|rejected|closed)$"),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin views all platform disputes and complaints.
    """
    return await dispute_service.list_disputes(db, status_filter)


@router.post("/disputes/{dispute_id}/resolve", response_model=DisputeResponse)
async def admin_resolve_dispute(
    dispute_id: uuid.UUID,
    payload: DisputeResolveRequest,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin resolves or closes a dispute with audit resolution notes.
    """
    admin_id = uuid.UUID(current_user["sub"])
    return await dispute_service.resolve_dispute(db, dispute_id, admin_id, payload)


# ==============================================================================
# 5. REVIEW MODERATION
# ==============================================================================

@router.delete("/reviews/{review_id}")
async def admin_moderate_review(
    review_id: uuid.UUID,
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin removes an abusive or fraudulent review and recalculates caregiver rating metrics.
    """
    await review_service.admin_moderate_review(db, review_id)
    return {"success": True, "message": "Review removed and caregiver ratings recalculated"}


# ==============================================================================
# 6. DOCTOR DIRECTORY ADMIN
# ==============================================================================

@router.post("/doctors", response_model=DoctorDirectoryResponse, status_code=status.HTTP_201_CREATED)
async def admin_create_or_update_doctor(
    payload: DoctorAdminCreateRequest,
    doctor_id: Optional[uuid.UUID] = Query(None),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin creates or updates a verified doctor directory entry with contact telephone and clinic hours.
    """
    return await doctor_directory_service.admin_create_or_update_doctor(db, payload, doctor_id)


@router.post("/doctors/{doctor_id}/verify", response_model=DoctorDirectoryResponse)
async def admin_verify_doctor(
    doctor_id: uuid.UUID,
    is_verified: bool = Query(True),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin verifies or unverifies a doctor directory entry.
    """
    return await doctor_directory_service.admin_toggle_doctor_verification(db, doctor_id, is_verified)


@router.post("/doctors/{doctor_id}/toggle-active", response_model=DoctorDirectoryResponse)
async def admin_toggle_doctor_active(
    doctor_id: uuid.UUID,
    is_active: bool = Query(...),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin activates or deactivates a doctor directory profile.
    """
    return await doctor_directory_service.admin_toggle_doctor_active(db, doctor_id, is_active)


# ==============================================================================
# 7. PAYMENTS OVERSIGHT
# ==============================================================================

@router.get("/payments")
async def admin_list_payments(
    status_filter: Optional[str] = Query(None, pattern="^(pending|paid|failed|refunded)$"),
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    current_user: dict = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin tracks all platform cash, pay-after-service, and gateway payments.
    """
    result = await payment_service.admin_list_payments(db, status_filter, page, limit)
    return {
        "success": True,
        "page": result["page"],
        "limit": result["limit"],
        "total": result["total"],
        "payments": [
            PaymentResponse.model_validate(p).model_dump()
            for p in result["items"]
        ]
    }
