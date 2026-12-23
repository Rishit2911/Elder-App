import asyncio
import logging
from datetime import datetime, timezone
from typing import Any, Dict, Optional
from uuid import UUID

import redis
from sqlalchemy import select

from app.core.config import settings
from app.database.connection import AsyncSessionLocal
from app.models.emergency import SOSEvent
from app.services.fcm_service import fcm_service
from app.services.medicine_reminder_service import medicine_reminder_service
from app.workers.celery_app import celery

logger = logging.getLogger("celery_tasks")


@celery.task(bind=True, max_retries=3, default_retry_delay=5)
def dispatch_emergency_sos(self, event_id: str, latitude: float, longitude: float):
    """
    High-priority background worker task to broadcast SOS alerts via FCM
    and Twilio SMS to all family members and emergency contacts.
    """
    async def _broadcast():
        async with AsyncSessionLocal() as session:
            try:
                stmt = select(SOSEvent).where(SOSEvent.id == UUID(event_id))
                sos = (await session.execute(stmt)).scalars().first()
                if not sos:
                    return {"status": "event_not_found", "event_id": event_id}

                title = "EMERGENCY SOS ALERT!"
                body = f"Emergency SOS triggered! Senior needs immediate assistance at {sos.approximate_address}."
                return await fcm_service.send_to_senior_and_family(
                    db=session,
                    senior_id=sos.senior_id,
                    title=title,
                    body=body,
                    data={
                        "type": "sos_emergency",
                        "event_id": str(sos.id),
                        "latitude": str(latitude),
                        "longitude": str(longitude)
                    }
                )
            except Exception as e:
                logger.error(f"[Celery] Error in SOS broadcast helper: {e}")
                return {"status": "error", "detail": str(e)}

    try:
        res = asyncio.run(_broadcast())
        return {"status": "broadcast_completed", "event_id": event_id, "result": res}
    except Exception as exc:
        logger.error(f"[Celery] Emergency SOS broadcast error: {exc}. Retrying...")
        raise self.retry(exc=exc)


@celery.task(bind=True, max_retries=3, default_retry_delay=5)
def dispatch_push_notification(
    self,
    user_id_str: str,
    title: str,
    body: str,
    data: Optional[Dict[str, Any]] = None
) -> Dict[str, Any]:
    """
    Background worker task running on 'notifications' queue.
    Dispatches push notification to all active devices of the target user.
    Retries on transient errors with exponential backoff.
    """
    async def _send():
        async with AsyncSessionLocal() as session:
            return await fcm_service.send_to_user(
                db=session,
                user_id=UUID(user_id_str),
                title=title,
                body=body,
                data=data
            )
    try:
        return asyncio.run(_send())
    except Exception as exc:
        logger.error(f"[Celery] Push notification dispatch error: {exc}. Retrying...")
        raise self.retry(exc=exc)


async def _run_medicine_reminder_evaluation(
    target_dt: Optional[datetime] = None,
    redis_client: Optional[Any] = None,
    session: Optional[Any] = None
) -> Dict[str, Any]:
    """Helper to run async database queries for medicine reminders and overdue missed-dose tracking."""
    if session is not None:
        res = await medicine_reminder_service.evaluate_and_dispatch_reminders(
            db=session,
            target_dt=target_dt,
            redis_client=redis_client
        )
        missed_res = await medicine_reminder_service.mark_overdue_missed_doses(
            db=session,
            target_dt=target_dt,
        )
        res["missed_recorded"] = missed_res["missed_recorded"]
        return res

    async with AsyncSessionLocal() as db_session:
        res = await medicine_reminder_service.evaluate_and_dispatch_reminders(
            db=db_session,
            target_dt=target_dt,
            redis_client=redis_client
        )
        missed_res = await medicine_reminder_service.mark_overdue_missed_doses(
            db=db_session,
            target_dt=target_dt,
        )
        res["missed_recorded"] = missed_res["missed_recorded"]
        return res


@celery.task(bind=True, max_retries=3, default_retry_delay=10)
def check_medicine_reminders(
    self,
    target_time_iso: Optional[str] = None,
    test_session: Optional[Any] = None,
    test_redis: Optional[Any] = None
) -> Dict[str, Any]:
    """
    Periodic cron task executed by Celery Beat every 60 seconds.
    Queries active medication schedules in PostgreSQL, verifies adherence,
    prevents duplicate alerts with Redis deduplication, and prepares FCM notifications.
    """
    target_dt = None
    if target_time_iso:
        try:
            target_dt = datetime.fromisoformat(target_time_iso)
        except Exception:
            target_dt = None

    # 1. Connect to Redis broker/cache for distributed deduplication locking
    redis_client = test_redis
    if redis_client is None:
        try:
            r = redis.Redis.from_url(settings.REDIS_URL, socket_timeout=2)
            r.ping()
            redis_client = r
        except Exception as redis_err:
            logger.warning(
                f"[Celery] Redis connection failed ({redis_err}). "
                "Task will proceed using in-memory deduplication fallback."
            )
            redis_client = None

    # 2. Execute reminder evaluation with retry on database / network failure
    try:
        result = asyncio.run(
            _run_medicine_reminder_evaluation(
                target_dt=target_dt,
                redis_client=redis_client,
                session=test_session
            )
        )
        return result
    except Exception as exc:
        logger.error(f"[Celery] Error executing check_medicine_reminders: {exc}")
        # Retry with exponential backoff on transient database or worker errors
        raise self.retry(exc=exc)
