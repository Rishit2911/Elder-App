import logging
import uuid
from typing import List, Optional, Tuple
from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.caregivers import Booking
from app.models.users import CaregiverProfile
from app.models.payments import Review
from app.schemas.caregivers import ReviewCreateRequest
from app.services.activity_service import activity_service
from app.services.fcm_service import fcm_service

logger = logging.getLogger("review_service")


class ReviewService:
    """Service layer for Post-Booking Ratings, Reviews, and Metric Aggregation."""

    @staticmethod
    async def create_booking_review(
        db: AsyncSession,
        booking_id: uuid.UUID,
        payload: ReviewCreateRequest,
        current_user: dict
    ) -> Review:
        user_id = uuid.UUID(current_user["sub"])
        user_role = current_user.get("role", "")

        # 1. Fetch booking
        stmt = select(Booking).where(Booking.id == booking_id)
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # 2. Only completed bookings can be reviewed
        if booking.status != "completed":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot review booking with status '{booking.status}'. Only completed bookings can be reviewed."
            )

        # 3. Only the senior or family member who booked can submit the review
        if booking.booked_by_user_id != user_id:
            # Check if user is senior
            from app.models.users import SeniorProfile
            sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
            if not sp or sp.id != booking.senior_id:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Only the senior or family member who placed the booking can review this service"
                )

        # 4. Prevent duplicate reviews
        existing_stmt = select(Review).where(Review.booking_id == booking_id)
        if (await db.execute(existing_stmt)).scalars().first():
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="A review has already been submitted for this booking")

        # 5. Insert review
        review = Review(
            reviewer_user_id=user_id,
            target_type="caregiver",
            target_id=booking.caregiver_id,
            booking_id=booking_id,
            rating=payload.rating,
            review_text=payload.review_text
        )
        db.add(review)
        await db.flush()

        # 6. Recalculate Caregiver rating average and total reviews
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if caregiver:
            agg_stmt = select(func.avg(Review.rating), func.count(Review.id)).where(
                Review.target_type == "caregiver",
                Review.target_id == caregiver.id
            )
            res = (await db.execute(agg_stmt)).first()
            if res and res[0] is not None:
                caregiver.rating_average = round(float(res[0]), 2)
                caregiver.total_reviews = int(res[1])

        # 7. Log Activity
        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="caregiver_reviewed",
            event_title="Caregiver Service Reviewed",
            description=f"Submitted a {payload.rating}-star review for the service visit.",
            actor_user_id=user_id,
            metadata={"booking_id": str(booking.id), "rating": payload.rating}
        )

        await db.commit()
        await db.refresh(review)

        # Notify Caregiver
        if caregiver:
            try:
                await fcm_service.send_to_user(
                    db=db,
                    user_id=caregiver.user_id,
                    title="New Service Review Received",
                    body=f"You received a {payload.rating}-star review for a completed care visit.",
                    data={"type": "new_review", "booking_id": str(booking.id)}
                )
            except Exception as exc:
                logger.warning(f"[Review] Notification failed: {exc}")

        return review

    @staticmethod
    async def list_caregiver_reviews(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        page: int = 1,
        limit: int = 20
    ) -> Tuple[List[Review], int]:
        query = select(Review).where(
            Review.target_type == "caregiver",
            Review.target_id == caregiver_id
        ).order_by(Review.created_at.desc())

        count_stmt = select(func.count()).select_from(query.subquery())
        total = (await db.execute(count_stmt)).scalar() or 0

        paged_query = query.offset((page - 1) * limit).limit(limit)
        items = list((await db.execute(paged_query)).scalars().all())
        return items, total

    @staticmethod
    async def admin_moderate_review(
        db: AsyncSession,
        review_id: uuid.UUID
    ) -> bool:
        stmt = select(Review).where(Review.id == review_id)
        review = (await db.execute(stmt)).scalars().first()
        if not review:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Review not found")

        target_id = review.target_id
        await db.delete(review)
        await db.flush()

        # Recalculate
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == target_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if caregiver:
            agg_stmt = select(func.avg(Review.rating), func.count(Review.id)).where(
                Review.target_type == "caregiver",
                Review.target_id == caregiver.id
            )
            res = (await db.execute(agg_stmt)).first()
            if res and res[0] is not None:
                caregiver.rating_average = round(float(res[0]), 2)
                caregiver.total_reviews = int(res[1])
            else:
                caregiver.rating_average = 0.0
                caregiver.total_reviews = 0

        await db.commit()
        return True


review_service = ReviewService()
