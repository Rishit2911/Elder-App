import logging
import uuid
from datetime import datetime, timezone
from typing import List, Optional, Union
from fastapi import HTTPException, status
from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access, resolve_user_identity
from app.models.caregivers import Booking, BookingStatusHistory, Service
from app.models.users import CaregiverProfile, SeniorProfile, User
from app.schemas.caregivers import BookingActionRequest, BookingCreateRequest, BookingRescheduleRequest
from app.services.activity_service import activity_service
from app.services.fcm_service import fcm_service

logger = logging.getLogger("booking_service")


class BookingService:
    """Core transactional booking engine with concurrency protection and state machine."""

    @staticmethod
    async def create_booking(
        db: AsyncSession,
        payload: BookingCreateRequest,
        current_user: Union[User, dict]
    ) -> Booking:
        user_id, user_role = resolve_user_identity(current_user)

        # 1. Resolve canonical SeniorProfile.id (accepting SeniorProfile.id, User.id, or omitted self)
        if payload.senior_id is None:
            if user_role == "senior":
                sp_stmt = select(SeniorProfile).where(SeniorProfile.user_id == user_id)
                senior_profile = (await db.execute(sp_stmt)).scalars().first()
            elif user_role in ("family", "family_member"):
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="senior_id is required when a family member creates a booking"
                )
            else:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Only senior citizens or authorized family members can create bookings"
                )
        else:
            sp_stmt = select(SeniorProfile).where(
                (SeniorProfile.id == payload.senior_id) | (SeniorProfile.user_id == payload.senior_id)
            )
            senior_profile = (await db.execute(sp_stmt)).scalars().first()

        if not senior_profile:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Senior profile not found"
            )

        canonical_senior_id = senior_profile.id

        # 2. Authorize: Senior self-booking or Family with ReBAC
        await check_senior_rebac_access(
            senior_id=canonical_senior_id,
            module="caregiver_bookings",
            required_level="full_management",
            user=current_user,
            db=db
        )

        # 2. Validate Caregiver
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == payload.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if not caregiver:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver not found")
        if caregiver.verification_status != "approved":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Caregiver is not approved for service bookings (current status: {caregiver.verification_status})"
            )
        if not caregiver.is_available_for_hire:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Caregiver is temporarily not accepting new hire requests"
            )

        # 3. Validate Service
        srv_stmt = select(Service).where(Service.id == payload.service_id, Service.is_active == True)
        service = (await db.execute(srv_stmt)).scalars().first()
        if not service:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Selected service is invalid or inactive")

        # 4. Strict Concurrency & Overlapping Double-Booking Protection
        # Use SELECT ... FOR UPDATE or overlap condition to prevent concurrent race conditions
        overlap_stmt = (
            select(Booking)
            .where(
                Booking.caregiver_id == payload.caregiver_id,
                Booking.status.in_(["requested", "confirmed", "in_progress"]),
                and_(
                    Booking.start_datetime < payload.end_datetime,
                    Booking.end_datetime > payload.start_datetime
                )
            )
            .with_for_update()
        )
        overlap = (await db.execute(overlap_stmt)).scalars().first()
        if overlap:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Caregiver already has an active or requested booking for this overlapping time slot"
            )

        # 5. Pricing calculation
        total_seconds = (payload.end_datetime - payload.start_datetime).total_seconds()
        total_hours = max(round(total_seconds / 3600.0, 2), 0.5)
        rate = float(caregiver.hourly_rate)
        total_amount = round(total_hours * rate, 2)

        booking = Booking(
            senior_id=canonical_senior_id,
            booked_by_user_id=user_id,
            caregiver_id=payload.caregiver_id,
            service_id=payload.service_id,
            booking_type=payload.booking_type,
            start_datetime=payload.start_datetime,
            end_datetime=payload.end_datetime,
            service_address=payload.service_address,
            special_instructions=payload.special_instructions,
            total_hours=total_hours,
            hourly_rate_agreed=rate,
            total_amount=total_amount,
            payment_status="unpaid",
            status="requested"
        )
        db.add(booking)
        await db.flush()

        # Audit status history
        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=None,
            new_status="requested",
            changed_by_user_id=user_id,
            reason_or_notes="Booking request created"
        )
        db.add(history)

        # Activity log entry for the senior
        await activity_service.log_activity(
            db=db,
            senior_id=canonical_senior_id,
            event_type="caregiver_booked",
            event_title=f"Caregiver Booking Requested ({service.title})",
            description=f"Requested {caregiver.full_name} for {payload.start_datetime.strftime('%d %b %Y, %I:%M %p')}",
            actor_user_id=user_id,
            metadata={"booking_id": str(booking.id), "caregiver_id": str(caregiver.id), "amount": total_amount}
        )

        await db.commit()
        await db.refresh(booking)

        # Push notification to Caregiver
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=caregiver.user_id,
                title="New Service Booking Request",
                body=f"You have received a new booking request for {service.title} on {payload.start_datetime.strftime('%d %b, %I:%M %p')}",
                data={"type": "booking_requested", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[Booking] Notification dispatch failed: {exc}")

        return booking

    # ==========================================================================
    # STATE MACHINE TRANSITIONS
    # ==========================================================================

    @staticmethod
    async def accept_booking(
        db: AsyncSession,
        booking_id: uuid.UUID,
        caregiver_user_id: uuid.UUID
    ) -> Booking:
        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Verify assigned caregiver
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if not caregiver or caregiver.user_id != caregiver_user_id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only the assigned caregiver can accept this booking")

        if booking.status != "requested":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot accept booking in current status '{booking.status}' (must be 'requested')"
            )

        previous_status = booking.status
        booking.status = "confirmed"
        booking.updated_at = datetime.now(timezone.utc)

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="confirmed",
            changed_by_user_id=caregiver_user_id,
            reason_or_notes="Booking accepted by caregiver"
        )
        db.add(history)

        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="booking_confirmed",
            event_title="Caregiver Confirmed Shift",
            description=f"{caregiver.full_name} accepted the booking for {booking.start_datetime.strftime('%d %b %Y, %I:%M %p')}",
            actor_user_id=caregiver_user_id,
            metadata={"booking_id": str(booking.id)}
        )

        await db.commit()
        await db.refresh(booking)

        # Notify senior / family member who booked
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=booking.booked_by_user_id,
                title="Booking Confirmed!",
                body=f"{caregiver.full_name} has accepted your care booking for {booking.start_datetime.strftime('%d %b, %I:%M %p')}",
                data={"type": "booking_confirmed", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[Booking] Notification dispatch failed: {exc}")

        return booking

    @staticmethod
    async def reject_booking(
        db: AsyncSession,
        booking_id: uuid.UUID,
        caregiver_user_id: uuid.UUID,
        reason: Optional[str] = None
    ) -> Booking:
        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if not caregiver or caregiver.user_id != caregiver_user_id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only assigned caregiver can reject this booking")

        if booking.status != "requested":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot reject booking in current status '{booking.status}' (must be 'requested')"
            )

        previous_status = booking.status
        booking.status = "rejected"
        booking.updated_at = datetime.now(timezone.utc)

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="rejected",
            changed_by_user_id=caregiver_user_id,
            reason_or_notes=reason or "Declined by caregiver"
        )
        db.add(history)

        await db.commit()
        await db.refresh(booking)

        # Notify booker
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=booking.booked_by_user_id,
                title="Booking Declined",
                body=f"Caregiver was unable to accept the booking for {booking.start_datetime.strftime('%d %b')}. {reason or ''}".strip(),
                data={"type": "booking_rejected", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[Booking] Notification failed: {exc}")

        return booking

    @staticmethod
    async def cancel_booking(
        db: AsyncSession,
        booking_id: uuid.UUID,
        current_user: dict,
        reason: Optional[str] = None
    ) -> Booking:
        user_id = uuid.UUID(current_user["sub"])
        user_role = current_user.get("role", "")

        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Authorization: Must be the booker, senior, assigned caregiver, or admin
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        is_assigned_caregiver = caregiver and caregiver.user_id == user_id
        is_booker = booking.booked_by_user_id == user_id

        if not (is_booker or is_assigned_caregiver or user_role == "admin"):
            await check_senior_rebac_access(booking.senior_id, "caregiver_bookings", "full_management", current_user, db)

        if booking.status not in ("requested", "confirmed"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot cancel booking in status '{booking.status}' (only 'requested' or 'confirmed' bookings can be cancelled)"
            )

        previous_status = booking.status
        booking.status = "cancelled"
        booking.updated_at = datetime.now(timezone.utc)

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="cancelled",
            changed_by_user_id=user_id,
            reason_or_notes=reason or f"Cancelled by {user_role}"
        )
        db.add(history)

        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="booking_cancelled",
            event_title="Caregiver Booking Cancelled",
            description=f"Booking for {booking.start_datetime.strftime('%d %b %Y, %I:%M %p')} was cancelled. Reason: {reason or 'Not specified'}",
            actor_user_id=user_id,
            metadata={"booking_id": str(booking.id)}
        )

        await db.commit()
        await db.refresh(booking)

        # Notify counterparty
        recipient_id = caregiver.user_id if is_booker and caregiver else booking.booked_by_user_id
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=recipient_id,
                title="Booking Cancelled",
                body=f"Care booking for {booking.start_datetime.strftime('%d %b')} has been cancelled. Reason: {reason or 'No reason provided'}",
                data={"type": "booking_cancelled", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[Booking] Notification failed: {exc}")

        return booking

    @staticmethod
    async def reschedule_booking(
        db: AsyncSession,
        booking_id: uuid.UUID,
        payload: BookingRescheduleRequest,
        current_user: dict
    ) -> Booking:
        user_id = uuid.UUID(current_user["sub"])
        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Must be booker, senior, or family with ReBAC
        if booking.booked_by_user_id != user_id:
            await check_senior_rebac_access(booking.senior_id, "caregiver_bookings", "full_management", current_user, db)

        if booking.status not in ("requested", "confirmed"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot reschedule booking with status '{booking.status}'"
            )

        now_utc = datetime.now(timezone.utc)
        req_start = payload.new_start_datetime
        req_end = payload.new_end_datetime
        if req_start.tzinfo is None:
            req_start = req_start.replace(tzinfo=timezone.utc)
        if req_end.tzinfo is None:
            req_end = req_end.replace(tzinfo=timezone.utc)
        if req_start <= now_utc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Rescheduled start time must be in the future."
            )

        # Check concurrency overlap on caregiver's schedule for the NEW time window
        overlap_stmt = (
            select(Booking)
            .where(
                Booking.caregiver_id == booking.caregiver_id,
                Booking.id != booking.id,
                Booking.status.in_(["requested", "confirmed", "in_progress"]),
                and_(
                    Booking.start_datetime < req_end,
                    Booking.end_datetime > req_start
                )
            )
            .with_for_update()
        )
        if (await db.execute(overlap_stmt)).scalars().first():
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Caregiver is unavailable or already booked for the requested reschedule window"
            )

        previous_status = booking.status
        booking.start_datetime = req_start
        booking.end_datetime = req_end
        total_seconds = (req_end - req_start).total_seconds()
        booking.total_hours = max(round(total_seconds / 3600.0, 2), 0.5)
        booking.total_amount = round(booking.total_hours * float(booking.hourly_rate_agreed), 2)
        booking.status = "requested"  # Requires re-confirmation from caregiver
        booking.updated_at = now_utc

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="requested",
            changed_by_user_id=user_id,
            reason_or_notes=f"Rescheduled to {req_start.isoformat()}. {payload.reason or ''}".strip()
        )
        db.add(history)

        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="booking_rescheduled",
            event_title="Caregiver Booking Rescheduled",
            description=f"Booking {booking.id} rescheduled to {req_start.strftime('%d %b %Y %H:%M UTC')}.",
            actor_user_id=user_id,
            metadata={"booking_id": str(booking.id), "new_start": req_start.isoformat()},
        )

        await db.commit()
        await db.refresh(booking)

        try:
            cg = (
                await db.execute(select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id))
            ).scalars().first()
            if cg and cg.user_id:
                await fcm_service.send_to_user(
                    db=db,
                    user_id=cg.user_id,
                    title="Booking Reschedule Request",
                    body=f"A booking was rescheduled to {req_start.strftime('%d %b %Y %H:%M UTC')} and needs confirmation.",
                    data={"type": "booking_rescheduled", "booking_id": str(booking.id)},
                )
        except Exception as push_exc:
            logger.warning(f"Reschedule push notice failed for booking {booking.id}: {push_exc}")

        return booking

    # ==========================================================================
    # QUERIES
    # ==========================================================================

    @staticmethod
    async def get_booking_by_id(
        db: AsyncSession,
        booking_id: uuid.UUID,
        current_user: dict
    ) -> Booking:
        user_id = uuid.UUID(current_user["sub"])
        user_role = current_user.get("role", "")

        stmt = select(Booking).where(Booking.id == booking_id)
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Admin can access any booking
        if user_role == "admin":
            return booking

        # Caregiver can access if assigned
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if caregiver and caregiver.user_id == user_id:
            return booking

        # Senior or Family can access if authorized
        if booking.booked_by_user_id == user_id:
            return booking

        await check_senior_rebac_access(booking.senior_id, "caregiver_bookings", "view_only", current_user, db)
        return booking

    @staticmethod
    async def list_user_bookings(
        db: AsyncSession,
        user_id: uuid.UUID,
        status_filter: Optional[str] = None
    ) -> List[Booking]:
        query = select(Booking).where(
            or_(
                Booking.booked_by_user_id == user_id,
                Booking.senior_id.in_(
                    select(SeniorProfile.id).where(SeniorProfile.user_id == user_id)
                )
            )
        )
        if status_filter:
            query = query.where(Booking.status == status_filter)
        query = query.order_by(Booking.start_datetime.desc())
        return list((await db.execute(query)).scalars().all())

    @staticmethod
    async def list_caregiver_bookings(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        status_filter: Optional[str] = None
    ) -> List[Booking]:
        query = select(Booking).where(Booking.caregiver_id == caregiver_id)
        if status_filter:
            query = query.where(Booking.status == status_filter)
        query = query.order_by(Booking.start_datetime.asc())
        return list((await db.execute(query)).scalars().all())

    @staticmethod
    async def get_booking_history(
        db: AsyncSession,
        booking_id: uuid.UUID
    ) -> List[BookingStatusHistory]:
        stmt = (
            select(BookingStatusHistory)
            .where(BookingStatusHistory.booking_id == booking_id)
            .order_by(BookingStatusHistory.created_at.asc())
        )
        return list((await db.execute(stmt)).scalars().all())


booking_service = BookingService()
