import logging
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Union
from fastapi import HTTPException, status
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access, resolve_user_identity
from app.models.caregivers import Booking
from app.models.payments import Payment
from app.models.users import CaregiverProfile, SeniorProfile, User
from app.schemas.payments import PaymentConfirmRequest, PaymentCreateRequest
from app.services.activity_service import activity_service

logger = logging.getLogger("payment_service")


class PaymentService:
    """
    Initial cash / pay-after-service payment foundation for seniorcare marketplace.
    Extensible for future payment gateway integrations (Razorpay, Stripe) without modifying schema.
    """

    @staticmethod
    async def create_booking_payment(
        db: AsyncSession,
        booking_id: uuid.UUID,
        payload: PaymentCreateRequest,
        current_user: dict
    ) -> Payment:
        stmt = select(Booking).where(Booking.id == booking_id)
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Authorization: senior themselves, authorized family member, or admin
        user_id, user_role = resolve_user_identity(current_user)
        if user_role == "senior":
            if booking.senior_id != user_id and booking.booked_by_user_id != user_id:
                await check_senior_rebac_access(
                    senior_id=booking.senior_id,
                    module="caregiver_bookings",
                    required_level="view_only",
                    user=current_user,
                    db=db
                )
        elif user_role == "family":
            await check_senior_rebac_access(
                senior_id=booking.senior_id,
                module="caregiver_bookings",
                required_level="view_only",
                user=current_user,
                db=db
            )
        elif user_role != "admin":
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Unauthorized to initiate payment")

        # Validate amount equals agreed booking price
        if round(float(payload.amount), 2) != round(float(booking.total_amount), 2):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Payment amount ({payload.amount}) does not match agreed booking price ({booking.total_amount})"
            )

        # Prevent duplicate payment if already paid
        existing_paid = (
            await db.execute(
                select(Payment).where(
                    Payment.booking_id == booking_id,
                    Payment.status == "paid"
                )
            )
        ).scalars().first()
        if existing_paid:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Booking is already marked as paid")

        payment = Payment(
            user_id=user_id,
            booking_id=booking_id,
            amount=booking.total_amount,
            currency="INR",
            gateway_provider=payload.payment_method,
            gateway_order_id=payload.notes,
            status="pending"
        )
        db.add(payment)
        await db.commit()
        await db.refresh(payment)

        logger.info(f"[PaymentService] Payment created for booking {booking_id}: amount={payment.amount}, method={payment.gateway_provider}")
        return payment

    @staticmethod
    async def confirm_payment(
        db: AsyncSession,
        payment_id: uuid.UUID,
        payload: PaymentConfirmRequest,
        current_user: dict
    ) -> Payment:
        stmt = select(Payment).where(Payment.id == payment_id)
        payment = (await db.execute(stmt)).scalars().first()
        if not payment:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Payment record not found")

        # Fetch linked booking
        booking = None
        if payment.booking_id:
            bk_stmt = select(Booking).where(Booking.id == payment.booking_id)
            booking = (await db.execute(bk_stmt)).scalars().first()

        user_id, user_role = resolve_user_identity(current_user)

        # Caregiver assigned to booking or Admin can confirm cash settlement
        is_assigned_caregiver = False
        if user_role == "caregiver" and booking:
            cg_stmt = select(CaregiverProfile).where(CaregiverProfile.user_id == user_id)
            cg = (await db.execute(cg_stmt)).scalars().first()
            if cg and cg.id == booking.caregiver_id:
                is_assigned_caregiver = True

        if not (is_assigned_caregiver or user_role == "admin"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only the assigned caregiver or platform administrator can confirm payment receipt"
            )

        payment.status = "paid"
        if payload.transaction_reference:
            payment.gateway_payment_id = payload.transaction_reference
        if payload.payment_method:
            payment.gateway_provider = payload.payment_method

        if booking:
            booking.payment_status = "paid"
            # Log activity event
            await activity_service.log_activity(
                db=db,
                senior_id=booking.senior_id,
                event_type="payment_completed",
                event_title="Payment Received",
                description=f"Payment of ₹{payment.amount} ({payment.gateway_provider.upper()}) confirmed for caregiver service.",
                actor_user_id=user_id,
                metadata={"booking_id": str(booking.id), "amount": float(payment.amount), "method": payment.gateway_provider}
            )

        await db.commit()
        await db.refresh(payment)
        logger.info(f"[PaymentService] Payment {payment_id} confirmed as PAID by {user_id}")
        return payment

    @staticmethod
    async def get_payment_by_id(
        db: AsyncSession,
        payment_id: uuid.UUID,
        current_user: Union[User, dict]
    ) -> Payment:
        stmt = select(Payment).where(Payment.id == payment_id)
        payment = (await db.execute(stmt)).scalars().first()
        if not payment:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Payment not found")
        user_id, user_role = resolve_user_identity(current_user)
        if user_role != "admin" and payment.user_id != user_id:
            if payment.booking_id:
                bk = (await db.execute(select(Booking).where(Booking.id == payment.booking_id))).scalars().first()
                is_cg = False
                if bk and user_role == "caregiver":
                    cg = (await db.execute(select(CaregiverProfile).where(CaregiverProfile.user_id == user_id))).scalars().first()
                    is_cg = bool(cg and cg.id == bk.caregiver_id)
                if not is_cg:
                    if bk:
                        await check_senior_rebac_access(bk.senior_id, "caregiver_bookings", "view_only", current_user, db)
                    else:
                        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Access denied")
            else:
                raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Access denied")
        return payment

    @staticmethod
    async def list_booking_payments(
        db: AsyncSession,
        booking_id: uuid.UUID,
        current_user: Union[User, dict]
    ) -> List[Payment]:
        bk = (await db.execute(select(Booking).where(Booking.id == booking_id))).scalars().first()
        if not bk:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")
        user_id, user_role = resolve_user_identity(current_user)
        if user_role == "caregiver":
            cg = (await db.execute(select(CaregiverProfile).where(CaregiverProfile.user_id == user_id))).scalars().first()
            if not cg or cg.id != bk.caregiver_id:
                raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Access denied")
        elif user_role != "admin" and bk.booked_by_user_id != user_id:
            await check_senior_rebac_access(bk.senior_id, "caregiver_bookings", "view_only", current_user, db)
        stmt = (
            select(Payment)
            .where(Payment.booking_id == booking_id)
            .order_by(Payment.created_at.desc())
        )
        return list((await db.execute(stmt)).scalars().all())

    @staticmethod
    async def admin_list_payments(
        db: AsyncSession,
        status_filter: Optional[str] = None,
        page: int = 1,
        limit: int = 50
    ) -> Dict[str, Any]:
        query = select(Payment)
        if status_filter:
            query = query.where(Payment.status == status_filter)
        query = query.order_by(Payment.created_at.desc())

        offset = (page - 1) * limit
        paged = query.offset(offset).limit(limit)
        payments = list((await db.execute(paged)).scalars().all())

        count_query = select(func.count(Payment.id))
        if status_filter:
            count_query = count_query.where(Payment.status == status_filter)
        total = (await db.execute(count_query)).scalar() or 0

        return {
            "items": payments,
            "total": total,
            "page": page,
            "limit": limit
        }


payment_service = PaymentService()
