import logging
import uuid
from datetime import datetime, timezone
from typing import Optional
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access
from app.models.caregivers import Booking, BookingStatusHistory, CaregiverVisitReport
from app.models.healthcare import HealthRecord
from app.models.users import CaregiverProfile
from app.schemas.caregivers import VisitCheckInRequest, VisitReportCreateRequest
from app.services.activity_service import activity_service
from app.services.fcm_service import fcm_service

logger = logging.getLogger("visit_report_service")


class VisitReportService:
    """Service layer for Caregiver check-in, check-out, and vital observation reporting."""

    @staticmethod
    async def check_in(
        db: AsyncSession,
        booking_id: uuid.UUID,
        caregiver_user_id: uuid.UUID,
        payload: Optional[VisitCheckInRequest] = None
    ) -> Booking:
        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        # Verify caregiver assignment
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if not caregiver or caregiver.user_id != caregiver_user_id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only assigned caregiver can check in")

        if booking.status != "confirmed":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot check in to booking with status '{booking.status}' (must be 'confirmed')"
            )

        previous_status = booking.status
        booking.status = "in_progress"
        booking.updated_at = datetime.now(timezone.utc)

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="in_progress",
            changed_by_user_id=caregiver_user_id,
            reason_or_notes="Caregiver arrived on-site and checked in"
        )
        db.add(history)

        now_utc = datetime.now(timezone.utc)
        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="caregiver_check_in",
            event_title="Caregiver Arrived & Checked In",
            description=f"{caregiver.full_name} has arrived for the scheduled visit at {now_utc.strftime('%I:%M %p')}",
            actor_user_id=caregiver_user_id,
            metadata={"booking_id": str(booking.id), "lat": payload.latitude if payload else None, "lng": payload.longitude if payload else None}
        )

        await db.commit()
        await db.refresh(booking)

        # Notify senior and family
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=booking.booked_by_user_id,
                title="Caregiver Arrived",
                body=f"{caregiver.full_name} has arrived and started the service shift.",
                data={"type": "caregiver_check_in", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[VisitReport] Check-in notification failed: {exc}")

        return booking

    @staticmethod
    async def submit_visit_report(
        db: AsyncSession,
        booking_id: uuid.UUID,
        caregiver_user_id: uuid.UUID,
        payload: VisitReportCreateRequest
    ) -> CaregiverVisitReport:
        stmt = select(Booking).where(Booking.id == booking_id).with_for_update()
        booking = (await db.execute(stmt)).scalars().first()
        if not booking:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Booking not found")

        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == booking.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if not caregiver or caregiver.user_id != caregiver_user_id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only assigned caregiver can submit visit report")

        if booking.status != "in_progress":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot submit visit report for booking with status '{booking.status}' (must be 'in_progress')"
            )

        # Check existing report
        rpt_stmt = select(CaregiverVisitReport).where(CaregiverVisitReport.booking_id == booking_id)
        if (await db.execute(rpt_stmt)).scalars().first():
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Visit report already submitted for this booking")

        now_utc = datetime.now(timezone.utc)
        check_in = payload.check_in_time or booking.start_datetime
        check_out = payload.check_out_time or now_utc

        report = CaregiverVisitReport(
            booking_id=booking_id,
            caregiver_id=caregiver.id,
            senior_id=booking.senior_id,
            check_in_time=check_in,
            check_out_time=check_out,
            activities_performed={"activities": payload.activities_performed},
            vital_blood_pressure=payload.vital_blood_pressure,
            vital_pulse=payload.vital_pulse,
            vital_sugar=payload.vital_sugar,
            mood_observation=payload.mood_observation,
            caregiver_notes=payload.caregiver_notes
        )
        db.add(report)

        # Synchronize any recorded vitals into HealthRecord for senior & family overview
        bp_sys: Optional[int] = None
        bp_dia: Optional[int] = None
        if payload.vital_blood_pressure and "/" in payload.vital_blood_pressure:
            try:
                parts = payload.vital_blood_pressure.strip().split("/")
                bp_sys = int(parts[0])
                bp_dia = int(parts[1])
            except Exception:
                bp_sys, bp_dia = None, None

        if bp_sys is not None or payload.vital_pulse is not None or payload.vital_sugar is not None:
            db.add(
                HealthRecord(
                    senior_id=booking.senior_id,
                    title=f"Caregiver Shift Vitals ({caregiver.full_name})",
                    record_type="vitals",
                    recorded_at=now_utc,
                    recorded_by_user_id=caregiver_user_id,
                    vital_bp_systolic=bp_sys,
                    vital_bp_diastolic=bp_dia,
                    vital_heart_rate=payload.vital_pulse,
                    vital_blood_glucose=payload.vital_sugar,
                    notes=payload.caregiver_notes,
                )
            )

        # Complete booking
        previous_status = booking.status
        booking.status = "completed"
        booking.updated_at = now_utc

        history = BookingStatusHistory(
            booking_id=booking.id,
            previous_status=previous_status,
            new_status="completed",
            changed_by_user_id=caregiver_user_id,
            reason_or_notes="Visit report submitted; shift marked completed"
        )
        db.add(history)

        # Log timeline event
        await activity_service.log_activity(
            db=db,
            senior_id=booking.senior_id,
            event_type="caregiver_visit_completed",
            event_title="Caregiver Shift Completed",
            description=f"{caregiver.full_name} completed the visit report. Mood: {payload.mood_observation}",
            actor_user_id=caregiver_user_id,
            metadata={"booking_id": str(booking.id), "vitals": {"bp": payload.vital_blood_pressure, "pulse": payload.vital_pulse, "sugar": payload.vital_sugar}}
        )

        await db.commit()
        await db.refresh(report)

        # Notify senior & family
        try:
            await fcm_service.send_to_user(
                db=db,
                user_id=booking.booked_by_user_id,
                title="Service Shift Completed",
                body=f"{caregiver.full_name} has completed the service. Tap to view vitals and submit a review.",
                data={"type": "visit_completed", "booking_id": str(booking.id)}
            )
        except Exception as exc:
            logger.warning(f"[VisitReport] Completion notification failed: {exc}")

        return report

    @staticmethod
    async def get_visit_report(
        db: AsyncSession,
        booking_id: uuid.UUID,
        current_user: dict
    ) -> CaregiverVisitReport:
        user_id = uuid.UUID(current_user["sub"])
        user_role = current_user.get("role", "")

        stmt = select(CaregiverVisitReport).where(CaregiverVisitReport.booking_id == booking_id)
        report = (await db.execute(stmt)).scalars().first()
        if not report:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Visit report not found")

        # Admin access
        if user_role == "admin":
            return report

        # Caregiver access
        cg_stmt = select(CaregiverProfile).where(CaregiverProfile.id == report.caregiver_id)
        caregiver = (await db.execute(cg_stmt)).scalars().first()
        if caregiver and caregiver.user_id == user_id:
            return report

        # Senior or Family with ReBAC
        await check_senior_rebac_access(report.senior_id, "caregiver_bookings", "view_only", current_user, db)
        return report


visit_report_service = VisitReportService()
