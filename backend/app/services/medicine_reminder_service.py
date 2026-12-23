import logging
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Dict, List, Optional, Set
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.models.communication import ActivityLog, Notification
from app.models.healthcare import Medicine, MedicineLog, MedicineSchedule
from app.models.users import SeniorProfile
from app.services.fcm_service import fcm_service
from app.services.notification_service import notification_service

logger = logging.getLogger("medicine_reminder_service")


class MedicineReminderService:
    """
    Core engine for automatic medicine reminder scheduling.
    Evaluates active medication schedules against the current local time,
    verifies adherence status, prevents duplicates, and dispatches reminders.
    """

    def __init__(self):
        # In-memory deduplication fallback cache when Redis is offline
        self._in_memory_sent_cache: Set[str] = set()

    def get_reminder_dedup_key(
        self,
        schedule_id: UUID,
        scheduled_date: date,
        slot_time: time
    ) -> str:
        """
        Generate a unique idempotent key for a specific schedule slot on a given date.
        Format: reminder:sent:<schedule_id>:<YYYY-MM-DD>:<HHMM>
        """
        time_str = slot_time.strftime("%H%M")
        return f"reminder:sent:{schedule_id}:{scheduled_date.isoformat()}:{time_str}"

    def is_day_of_week_active(self, days_of_week: Optional[List[int]], current_dow: int) -> bool:
        """
        Check if today matches the schedule's configured days of the week.
        Supports:
        - None or empty: runs every day.
        - Standard Python 0-6 (0=Monday, 6=Sunday).
        - Standard ISO/calendar 1-7 (1=Monday, 7=Sunday).
        """
        if not days_of_week:
            return True

        if current_dow in days_of_week:
            return True

        # Check for 1-based indexing (1=Monday ... 7=Sunday)
        iso_dow = current_dow + 1
        if iso_dow in days_of_week:
            return True

        return False

    def is_time_in_reminder_window(
        self,
        schedule_time: time,
        current_time: time,
        tolerance_minutes: int = 1
    ) -> bool:
        """
        Check whether the schedule's time of day matches the current time.
        With Celery Beat running every 60 seconds, a tolerance of 1 minute
        cleanly captures the scheduled minute slot.
        """
        sched_mins = schedule_time.hour * 60 + schedule_time.minute
        curr_mins = current_time.hour * 60 + current_time.minute
        return abs(sched_mins - curr_mins) <= tolerance_minutes

    async def evaluate_and_dispatch_reminders(
        self,
        db: AsyncSession,
        target_dt: Optional[datetime] = None,
        timezone_str: str = "Asia/Kolkata",
        redis_client: Optional[Any] = None,
        time_tolerance_minutes: int = 1
    ) -> Dict[str, Any]:
        """
        Execute full medication reminder evaluation cycle.

        1. Determine current local time in target timezone (default Asia/Kolkata).
        2. Query all active medicines within valid date range.
        3. Match time of day and day of week.
        4. Check if already taken or skipped in medicine_logs.
        5. Check and acquire deduplication lock via Redis (or fallback cache).
        6. Dispatch notification via NotificationService.
        """
        try:
            tz = ZoneInfo(timezone_str)
        except Exception:
            tz = ZoneInfo("Asia/Kolkata")

        now_utc = target_dt or datetime.now(timezone.utc)
        if now_utc.tzinfo is None:
            now_utc = now_utc.replace(tzinfo=timezone.utc)

        local_dt = now_utc.astimezone(tz)
        today_date = local_dt.date()
        current_time = local_dt.time()
        current_dow = local_dt.weekday()

        # Compute UTC start of today in local timezone
        today_start_local = datetime(today_date.year, today_date.month, today_date.day, 0, 0, 0, tzinfo=tz)
        today_start_utc = today_start_local.astimezone(timezone.utc)

        # 1. Query active medicines and their schedules
        stmt = (
            select(MedicineSchedule)
            .join(Medicine, MedicineSchedule.medicine_id == Medicine.id)
            .options(selectinload(MedicineSchedule.medicine))
            .where(
                Medicine.is_active == True,
                Medicine.start_date <= today_date,
                or_(Medicine.end_date.is_(None), Medicine.end_date >= today_date)
            )
        )
        result = await db.execute(stmt)
        schedules = result.scalars().all()

        evaluated_count = len(schedules)
        matched_schedules = []
        skipped_dow = 0
        skipped_time = 0
        skipped_logged = 0
        skipped_duplicate_lock = 0
        dispatched_reminders = []

        for sched in schedules:
            med = sched.medicine
            if not med or not med.is_active:
                continue

            # 2. Check day of week
            if not self.is_day_of_week_active(sched.days_of_week, current_dow):
                skipped_dow += 1
                continue

            # 3. Check time of day window
            if not self.is_time_in_reminder_window(sched.time_of_day, current_time, time_tolerance_minutes):
                skipped_time += 1
                continue

            matched_schedules.append(sched)

            # 4. Check if dose has already been marked as taken or skipped today
            log_stmt = select(MedicineLog).where(
                MedicineLog.schedule_id == sched.id,
                MedicineLog.logged_at >= today_start_utc,
                MedicineLog.status.in_(["taken", "skipped"])
            )
            existing_log = (await db.execute(log_stmt)).scalars().first()
            if existing_log:
                logger.info(
                    f"[MedicineReminderService] Dose for {med.name} (Schedule {sched.id}) "
                    f"already marked as '{existing_log.status}' today. Skipping reminder."
                )
                skipped_logged += 1
                continue

            # 5. Prevent duplicate reminders (Redis lock + in-memory fallback)
            dedup_key = self.get_reminder_dedup_key(sched.id, today_date, sched.time_of_day)
            is_new_reminder = True

            if redis_client is not None:
                try:
                    # Atomic SET if Not eXists with 24-hour expiration
                    lock_acquired = redis_client.set(dedup_key, "1", nx=True, ex=86400)
                    if not lock_acquired:
                        is_new_reminder = False
                except Exception as redis_err:
                    logger.warning(
                        f"[MedicineReminderService] Redis error checking lock '{dedup_key}': {redis_err}. "
                        "Falling back to in-memory deduplication cache."
                    )
                    if dedup_key in self._in_memory_sent_cache:
                        is_new_reminder = False
                    else:
                        self._in_memory_sent_cache.add(dedup_key)
            else:
                if dedup_key in self._in_memory_sent_cache:
                    is_new_reminder = False
                else:
                    self._in_memory_sent_cache.add(dedup_key)

            if not is_new_reminder:
                logger.info(
                    f"[MedicineReminderService] Duplicate reminder prevented for {med.name} "
                    f"(Schedule {sched.id}, key={dedup_key})."
                )
                skipped_duplicate_lock += 1
                continue

            # 6. Dispatch reminder notification & persist Notification record
            slot_time_str = sched.time_of_day.strftime("%H:%M:%S")
            reminder_receipt = notification_service.send_medicine_reminder_sync(
                senior_id=med.senior_id,
                medicine_name=med.name,
                dose_time=slot_time_str,
                dosage_strength=med.dosage_strength,
                meal_relation=med.meal_relation,
                schedule_id=sched.id,
                dose_quantity=float(sched.dose_quantity),
                instructions=med.instructions
            )
            fcm_res: Dict[str, Any] = {"status": "skipped", "sent": 0}
            try:
                sp_uid = (
                    await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == med.senior_id))
                ).scalar_one_or_none()
                if sp_uid:
                    db.add(
                        Notification(
                            user_id=sp_uid,
                            title=reminder_receipt["title"],
                            body=reminder_receipt["body"],
                            category="medicine_reminder",
                            deep_link_screen="medicines",
                            reference_entity_id=med.id,
                        )
                    )
                    await db.flush()
                fcm_res = await fcm_service.send_to_senior_and_family(
                    db=db,
                    senior_id=med.senior_id,
                    title=reminder_receipt["title"],
                    body=reminder_receipt["body"],
                    data={"type": "medicine_reminder", "medicine_id": str(med.id)},
                    include_family=False,
                )
            except Exception as push_exc:
                logger.warning(f"[MedicineReminderService] FCM reminder push warning: {push_exc}")
            reminder_receipt["push_result"] = fcm_res

            dispatched_reminders.append({
                "medicine_id": str(med.id),
                "medicine_name": med.name,
                "senior_id": str(med.senior_id),
                "schedule_id": str(sched.id),
                "scheduled_time": slot_time_str,
                "dosage_strength": med.dosage_strength,
                "receipt": reminder_receipt
            })

        if dispatched_reminders and hasattr(db, "commit"):
            await db.commit()

        logger.info(
            f"[MedicineReminderService] Run complete: {len(dispatched_reminders)} dispatched, "
            f"{skipped_logged} already logged, {skipped_duplicate_lock} duplicate locked, "
            f"{evaluated_count} total evaluated."
        )

        return {
            "status": "success",
            "evaluated_at": now_utc.isoformat(),
            "local_time": local_dt.strftime("%Y-%m-%d %H:%M:%S %Z"),
            "evaluated_schedules": evaluated_count,
            "matched_schedules": len(matched_schedules),
            "reminders_dispatched": len(dispatched_reminders),
            "skipped_already_logged": skipped_logged,
            "skipped_duplicate_lock": skipped_duplicate_lock,
            "skipped_outside_time": skipped_time,
            "skipped_outside_dow": skipped_dow,
            "dispatched": dispatched_reminders
        }

    async def mark_overdue_missed_doses(
        self,
        db: AsyncSession,
        target_dt: Optional[datetime] = None,
        timezone_str: str = "Asia/Kolkata",
        grace_minutes: int = 90,
    ) -> Dict[str, Any]:
        """
        Records persistent 'missed' MedicineLog entries and Notifications for active schedules
        whose scheduled dose time passed today beyond grace_minutes without a taken/skipped/missed log.
        Stock (remaining_quantity) is never decreased.
        """
        try:
            tz = ZoneInfo(timezone_str)
        except Exception:
            tz = ZoneInfo("Asia/Kolkata")

        now_utc = target_dt or datetime.now(timezone.utc)
        if now_utc.tzinfo is None:
            now_utc = now_utc.replace(tzinfo=timezone.utc)

        local_dt = now_utc.astimezone(tz)
        today_date = local_dt.date()
        current_dow = local_dt.weekday()
        cutoff_local = local_dt - timedelta(minutes=grace_minutes)

        today_start_utc = datetime(
            today_date.year, today_date.month, today_date.day, 0, 0, 0, tzinfo=tz
        ).astimezone(timezone.utc)

        stmt = (
            select(MedicineSchedule)
            .join(Medicine, MedicineSchedule.medicine_id == Medicine.id)
            .options(selectinload(MedicineSchedule.medicine))
            .where(
                Medicine.is_active == True,
                Medicine.start_date <= today_date,
                or_(Medicine.end_date.is_(None), Medicine.end_date >= today_date),
            )
        )
        schedules = (await db.execute(stmt)).scalars().all()
        recorded = []

        for sched in schedules:
            med = sched.medicine
            if not med or not med.is_active:
                continue
            if not self.is_day_of_week_active(sched.days_of_week, current_dow):
                continue

            sched_local_dt = datetime.combine(today_date, sched.time_of_day, tzinfo=tz)
            if sched_local_dt > cutoff_local:
                continue

            existing_stmt = select(MedicineLog).where(
                MedicineLog.schedule_id == sched.id,
                MedicineLog.logged_at >= today_start_utc,
                MedicineLog.status.in_(["taken", "skipped", "missed"]),
            )
            if (await db.execute(existing_stmt)).scalars().first():
                continue

            sched_utc = sched_local_dt.astimezone(timezone.utc)
            sp_uid = (
                await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == med.senior_id))
            ).scalar_one_or_none()
            if not sp_uid:
                continue

            missed_log = MedicineLog(
                schedule_id=sched.id,
                senior_id=med.senior_id,
                scheduled_timestamp=sched_utc,
                status="missed",
                logged_at=now_utc,
                acknowledged_by_user_id=sp_uid,
                notes=f"Auto-recorded as missed after {grace_minutes} min grace window.",
            )
            db.add(missed_log)
            db.add(
                ActivityLog(
                    senior_id=med.senior_id,
                    event_type="medicine_missed",
                    event_title=f"{med.name} dose missed",
                    description=f"Scheduled at {sched.time_of_day.strftime('%H:%M')} with no intake logged.",
                    metadata_json=f'{{"medicine_id": "{med.id}", "schedule_id": "{sched.id}", "status": "missed"}}',
                )
            )
            db.add(
                Notification(
                    user_id=sp_uid,
                    title=f"Missed Dose Alert: {med.name}",
                    body=f"Your {sched.time_of_day.strftime('%I:%M %p')} dose of {med.name} ({med.dosage_strength}) was missed.",
                    category="medicine_missed",
                    deep_link_screen="medicines",
                    reference_entity_id=med.id,
                )
            )
            recorded.append({"medicine_id": str(med.id), "medicine_name": med.name, "schedule_id": str(sched.id)})

        if recorded:
            await db.commit()

        return {
            "status": "success",
            "missed_recorded": len(recorded),
            "missed_items": recorded,
        }


medicine_reminder_service = MedicineReminderService()
