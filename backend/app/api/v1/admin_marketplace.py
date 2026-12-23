import uuid
from datetime import datetime, timezone
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import require_roles
from app.database.connection import get_db
from app.models.caregivers import Booking, CaregiverVerificationDocument, MarketplaceDispute, Service
from app.models.emergency import SOSEvent
from app.models.users import CaregiverProfile, DoctorProfile, FamilyProfile, SeniorProfile, User
from app.models.payments import AuditLog, Payment, Review, Subscription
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
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin approves a caregiver. Sets status to 'approved' and enables bookings.
    """
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, current_user.id, "approve")


@router.post("/caregivers/{caregiver_id}/reject", response_model=CaregiverPublicProfileResponse)
async def reject_caregiver(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin rejects a caregiver application with an audit reason.
    """
    reason = payload.reason if payload else "Application does not meet platform verification standards"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, current_user.id, "reject", reason)


@router.post("/caregivers/{caregiver_id}/request-resubmission", response_model=CaregiverPublicProfileResponse)
async def request_document_resubmission(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin requests clearer or updated verification documents from caregiver.
    """
    reason = payload.reason if payload else "Uploaded documents are blurry or incomplete"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, current_user.id, "request_resubmission", reason)


@router.post("/caregivers/{caregiver_id}/suspend", response_model=CaregiverPublicProfileResponse)
async def suspend_caregiver(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin suspends a caregiver due to policy violations or complaints.
    Immediately hides caregiver from search and disables new bookings.
    """
    reason = payload.reason if payload else "Suspended by administration"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, current_user.id, "suspend", reason)


@router.post("/caregivers/{caregiver_id}/reinstate", response_model=CaregiverPublicProfileResponse)
async def reinstate_caregiver(
    caregiver_id: uuid.UUID,
    payload: Optional[AdminReviewDecision] = None,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin reinstates a previously suspended or rejected caregiver.
    """
    reason = payload.reason if payload else "Reinstated by administration"
    return await caregiver_service.admin_update_caregiver_status(db, caregiver_id, current_user.id, "reinstate", reason)


@router.get("/caregivers")
async def admin_list_all_caregivers(
    status_filter: Optional[str] = Query(None),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """List all registered caregivers (for verification, suspension, or reinstatement)."""
    stmt = select(CaregiverProfile).order_by(CaregiverProfile.created_at.desc())
    if status_filter:
        stmt = stmt.where(CaregiverProfile.verification_status == status_filter)
    caregivers = list((await db.execute(stmt)).scalars().all())
    return {
        "success": True,
        "count": len(caregivers),
        "caregivers": [
            CaregiverPublicProfileResponse.model_validate(cg).model_dump()
            for cg in caregivers
        ],
    }


@router.post("/caregivers/verification-documents/{doc_id}/review", response_model=VerificationDocumentResponse)
async def review_single_document(
    doc_id: uuid.UUID,
    payload: AdminReviewDecision,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin reviews and approves or rejects an individual verification document.
    """
    return await caregiver_service.admin_review_document(db, doc_id, current_user.id, payload.decision, payload.reason)


# ==============================================================================
# 2. SERVICE CATALOG ADMIN
# ==============================================================================

@router.get("/services", response_model=List[ServiceResponse])
async def admin_list_services(
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """List all marketplace services for admin management."""
    return await caregiver_service.list_services(db, category=None)


@router.post("/services", response_model=ServiceResponse, status_code=status.HTTP_201_CREATED)
async def admin_create_service(
    payload: ServiceCreateRequest,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin creates a new service in the marketplace catalog.
    """
    svc = await caregiver_service.create_service(db, payload)
    db.add(
        AuditLog(
            actor_user_id=current_user.id,
            target_entity_type="service",
            target_entity_id=svc.id,
            action="ADMIN_CREATE_SERVICE",
            details_json={"title": svc.title, "category": svc.category},
        )
    )
    await db.commit()
    return svc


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
    service_ids = list({b.service_id for b in bookings if getattr(b, "service_id", None)})
    svc_map = {}
    if service_ids:
        svcs = (await db.execute(select(Service).where(Service.id.in_(service_ids)))).scalars().all()
        svc_map = {s.id: s.title for s in svcs}

    enriched = []
    for b in bookings:
        item = BookingResponse.model_validate(b).model_dump()
        svc_title = svc_map.get(getattr(b, "service_id", None), "Caregiving Service")
        item["service_title"] = svc_title
        item["service_name"] = svc_title
        enriched.append(item)

    return {
        "success": True,
        "page": page,
        "limit": limit,
        "count": len(enriched),
        "bookings": enriched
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
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin resolves or closes a dispute with audit resolution notes.
    """
    return await dispute_service.resolve_dispute(db, dispute_id, current_user.id, payload)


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

@router.get("/doctors")
async def admin_list_doctors(
    verified_only: Optional[bool] = Query(None),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """Admin lists all doctors including pending verification and inactive profiles."""
    stmt = select(DoctorProfile).order_by(DoctorProfile.created_at.desc())
    if verified_only is not None:
        stmt = stmt.where(DoctorProfile.is_verified == verified_only)
    doctors = list((await db.execute(stmt)).scalars().all())
    return {
        "success": True,
        "count": len(doctors),
        "doctors": [
            DoctorDirectoryResponse.model_validate(d).model_dump()
            for d in doctors
        ],
    }


@router.post("/doctors", response_model=DoctorDirectoryResponse, status_code=status.HTTP_201_CREATED)
async def admin_create_or_update_doctor(
    payload: DoctorAdminCreateRequest,
    doctor_id: Optional[uuid.UUID] = Query(None),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin creates or updates a verified doctor directory entry with contact telephone and clinic hours.
    """
    doc = await doctor_directory_service.admin_create_or_update_doctor(db, payload, doctor_id)
    db.add(
        AuditLog(
            actor_user_id=current_user.id,
            target_entity_type="doctor_profile",
            target_entity_id=doc.id,
            action="ADMIN_UPSERT_DOCTOR",
            details_json={"full_name": doc.full_name, "specialization": doc.specialization},
        )
    )
    await db.commit()
    return doc


@router.post("/doctors/{doctor_id}/verify", response_model=DoctorDirectoryResponse)
async def admin_verify_doctor(
    doctor_id: uuid.UUID,
    is_verified: bool = Query(True),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin verifies or unverifies a doctor directory entry.
    """
    doc = await doctor_directory_service.admin_toggle_doctor_verification(db, doctor_id, is_verified)
    db.add(
        AuditLog(
            actor_user_id=current_user.id,
            target_entity_type="doctor_profile",
            target_entity_id=doc.id,
            action="ADMIN_VERIFY_DOCTOR" if is_verified else "ADMIN_UNVERIFY_DOCTOR",
        )
    )
    await db.commit()
    return doc


@router.post("/doctors/{doctor_id}/toggle-active", response_model=DoctorDirectoryResponse)
async def admin_toggle_doctor_active(
    doctor_id: uuid.UUID,
    is_active: bool = Query(...),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Admin activates or deactivates a doctor directory profile.
    """
    doc = await doctor_directory_service.admin_toggle_doctor_active(db, doctor_id, is_active)
    db.add(
        AuditLog(
            actor_user_id=current_user.id,
            target_entity_type="doctor_profile",
            target_entity_id=doc.id,
            action="ADMIN_ACTIVATE_DOCTOR" if is_active else "ADMIN_DEACTIVATE_DOCTOR",
        )
    )
    await db.commit()
    return doc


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


# ==============================================================================
# 8. ADMIN PLATFORM OVERVIEW, SOS CONSOLE & SAFE USER DIRECTORY
# ==============================================================================

class AdminSosResolveBody(BaseModel):
    resolution_status: str = "resolved"
    notes: Optional[str] = "Resolved by administrator"


@router.get("/overview")
async def admin_platform_overview(
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """
    Real PostgreSQL platform telemetry & queue counts for AdminDashboardScreen.
    Returns exact DB counts (no fabricated statistics).
    """
    total_users = int((await db.execute(select(func.count(User.id)))).scalar() or 0)
    senior_citizens = int((await db.execute(select(func.count(User.id)).where(User.role == "senior"))).scalar() or 0)
    family_members = int((await db.execute(select(func.count(User.id)).where(User.role.in_(["family", "family_member"])))).scalar() or 0)
    verified_caregivers = int((await db.execute(select(func.count(CaregiverProfile.id)).where(CaregiverProfile.verification_status == "approved"))).scalar() or 0)
    pending_caregivers = int((await db.execute(select(func.count(CaregiverProfile.id)).where(CaregiverProfile.verification_status.in_(["pending", "under_review", "resubmission_required"])))).scalar() or 0)
    active_sos_events = int((await db.execute(select(func.count(SOSEvent.id)).where(SOSEvent.status == "active"))).scalar() or 0)
    pending_bookings = int((await db.execute(select(func.count(Booking.id)).where(Booking.status == "requested"))).scalar() or 0)
    total_bookings = int((await db.execute(select(func.count(Booking.id)))).scalar() or 0)
    open_disputes = int((await db.execute(select(func.count(MarketplaceDispute.id)).where(MarketplaceDispute.status.in_(["open", "under_review"])))).scalar() or 0)
    active_subscriptions = int((await db.execute(select(func.count(Subscription.id)).where(Subscription.status == "active"))).scalar() or 0)
    captured_payments_count = int((await db.execute(select(func.count(Payment.id)).where(Payment.status.in_(["captured", "paid"])))).scalar() or 0)

    return {
        "success": True,
        "total_users": total_users,
        "senior_citizens": senior_citizens,
        "family_members": family_members,
        "verified_caregivers": verified_caregivers,
        "pending_caregivers": pending_caregivers,
        "active_sos_events": active_sos_events,
        "pending_bookings": pending_bookings,
        "total_bookings": total_bookings,
        "open_disputes": open_disputes,
        "active_subscriptions": active_subscriptions,
        "captured_payments_count": captured_payments_count,
    }


@router.get("/sos-alerts")
async def admin_list_sos_alerts(
    status_filter: Optional[str] = Query(None, pattern="^(active|acknowledged|resolved|false_alarm)$"),
    limit: int = Query(50, ge=1, le=100),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """List SOS emergency incidents joined with senior profile info."""
    stmt = (
        select(SOSEvent, SeniorProfile)
        .outerjoin(SeniorProfile, SeniorProfile.id == SOSEvent.senior_id)
        .order_by(SOSEvent.triggered_at.desc())
        .limit(limit)
    )
    if status_filter:
        stmt = stmt.where(SOSEvent.status == status_filter)

    rows = (await db.execute(stmt)).all()
    alerts = []
    for sos, sp in rows:
        alerts.append({
            "id": str(sos.id),
            "senior_id": str(sos.senior_id),
            "senior_name": sp.full_name if sp else "Senior Citizen",
            "location": sos.approximate_address or f"{float(sos.latitude):.4f}, {float(sos.longitude):.4f}",
            "trigger_source": sos.trigger_source,
            "status": sos.status,
            "triggered_at": sos.triggered_at.isoformat(),
            "resolved_at": sos.resolved_at.isoformat() if sos.resolved_at else None,
            "resolution_notes": sos.resolution_notes,
        })

    return {"success": True, "count": len(alerts), "alerts": alerts}


@router.post("/sos-alerts/{sos_id}/resolve")
async def admin_resolve_sos_alert(
    sos_id: uuid.UUID,
    payload: Optional[AdminSosResolveBody] = None,
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """Admin marks an SOS emergency incident as resolved or false_alarm."""
    sos = (await db.execute(select(SOSEvent).where(SOSEvent.id == sos_id))).scalars().first()
    if not sos:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="SOS event not found")

    res_status = payload.resolution_status if payload else "resolved"
    if res_status not in ("resolved", "false_alarm"):
        raise HTTPException(status_code=400, detail="resolution_status must be 'resolved' or 'false_alarm'")

    sos.status = res_status
    sos.resolved_at = datetime.now(timezone.utc)
    sos.resolved_by_user_id = current_user.id
    sos.resolution_notes = (payload.notes if payload else None) or "Resolved by administrator"
    await db.commit()
    await db.refresh(sos)
    return {"success": True, "id": str(sos.id), "status": sos.status}


@router.get("/users")
async def admin_list_users(
    role: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    limit: int = Query(50, ge=1, le=100),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """Safe paginated directory of registered users without credentials."""
    query = select(User)
    if role:
        query = query.where(User.role == role)
    query = query.order_by(User.created_at.desc()).offset((page - 1) * limit).limit(limit)
    users = list((await db.execute(query)).scalars().all())

    items = []
    for u in users:
        display_name = u.phone_number
        if u.senior_profile and u.senior_profile.full_name:
            display_name = u.senior_profile.full_name
        elif u.family_profile and u.family_profile.full_name:
            display_name = u.family_profile.full_name
        elif u.caregiver_profile and u.caregiver_profile.full_name:
            display_name = u.caregiver_profile.full_name
        elif u.doctor_profile and u.doctor_profile.full_name:
            display_name = u.doctor_profile.full_name
        items.append({
            "id": str(u.id),
            "full_name": display_name,
            "phone_number": u.phone_number,
            "email": u.email,
            "role": u.role,
            "is_active": u.is_active,
            "is_verified": u.is_verified,
            "created_at": u.created_at.isoformat() if u.created_at else None,
        })

    return {"success": True, "page": page, "limit": limit, "count": len(items), "users": items}


@router.post("/users/{user_id}/toggle-active")
async def admin_toggle_user_active(
    user_id: uuid.UUID,
    is_active: bool = Query(...),
    current_user: User = Depends(require_roles(["admin"])),
    db: AsyncSession = Depends(get_db)
):
    """Admin activates or deactivates a user account with audit logging."""
    if user_id == current_user.id and not is_active:
        raise HTTPException(status_code=400, detail="Administrators cannot deactivate their own active session.")
    target_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not target_user:
        raise HTTPException(status_code=404, detail="User not found")
    target_user.is_active = bool(is_active)
    db.add(
        AuditLog(
            actor_user_id=current_user.id,
            target_entity_type="user",
            target_entity_id=target_user.id,
            action="ADMIN_ACTIVATE_USER" if is_active else "ADMIN_DEACTIVATE_USER",
            details_json={"role": target_user.role},
        )
    )
    await db.commit()
    return {"success": True, "id": str(target_user.id), "is_active": target_user.is_active}
