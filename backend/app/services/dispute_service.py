import logging
import uuid
from datetime import datetime, timezone
from typing import List, Optional
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.caregivers import Booking, MarketplaceDispute
from app.schemas.caregivers import DisputeCreateRequest, DisputeResolveRequest

logger = logging.getLogger("dispute_service")


class DisputeService:
    """Service layer for Marketplace Complaints and Dispute Resolution."""

    @staticmethod
    async def create_dispute(
        db: AsyncSession,
        payload: DisputeCreateRequest,
        current_user: dict
    ) -> MarketplaceDispute:
        user_id = uuid.UUID(current_user["sub"])

        # Validate booking exists
        b_stmt = select(Booking).where(Booking.id == payload.booking_id)
        booking = (await db.execute(b_stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Complainant must be associated with the booking
        from app.models.users import CaregiverProfile
        cg = (await db.execute(select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id))).scalars().first()
        is_caregiver = cg and cg.user_id == user_id
        is_booker = booking.booked_by_user_id == user_id

        if not (is_booker or is_caregiver or current_user.get("role") == "admin"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only participants in this booking can file a dispute"
            )

        dispute = MarketplaceDispute(
            booking_id=payload.booking_id,
            complainant_user_id=user_id,
            category=payload.category,
            description=payload.description,
            status="open"
        )
        db.add(dispute)
        await db.commit()
        await db.refresh(dispute)
        return dispute

    @staticmethod
    async def list_disputes(
        db: AsyncSession,
        status_filter: Optional[str] = None
    ) -> List[MarketplaceDispute]:
        query = select(MarketplaceDispute)
        if status_filter:
            query = query.where(MarketplaceDispute.status == status_filter)
        query = query.order_by(MarketplaceDispute.created_at.desc())
        return list((await db.execute(query)).scalars().all())

    @staticmethod
    async def resolve_dispute(
        db: AsyncSession,
        dispute_id: uuid.UUID,
        admin_id: uuid.UUID,
        payload: DisputeResolveRequest
    ) -> MarketplaceDispute:
        stmt = select(MarketplaceDispute).where(MarketplaceDispute.id == dispute_id)
        dispute = (await db.execute(stmt)).scalars().first()
        if not dispute:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Dispute not found")

        dispute.status = payload.status
        dispute.resolution_notes = payload.resolution_notes
        dispute.resolved_by_admin_id = admin_id
        dispute.resolved_at = datetime.now(timezone.utc)

        await db.commit()
        await db.refresh(dispute)
        return dispute


dispute_service = DisputeService()
