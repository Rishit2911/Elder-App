import uuid
from datetime import date, datetime, time, timedelta, timezone
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch
from zoneinfo import ZoneInfo

import pytest
from celery.exceptions import Retry

from app.models.healthcare import Medicine, MedicineLog, MedicineSchedule
from app.services.medicine_reminder_service import MedicineReminderService, medicine_reminder_service
from app.workers.celery_app import celery
from app.workers.tasks import check_medicine_reminders


# ==============================================================================
# FIXTURES & HELPERS
# ==============================================================================

@pytest.fixture
def reminder_service():
    """Create a clean isolated instance of MedicineReminderService for testing."""
    return MedicineReminderService()


def create_mock_medicine(
    medicine_id: uuid.UUID = None,
    senior_id: uuid.UUID = None,
    name: str = "Amlodipine",
    is_active: bool = True,
    start_date: date = None,
    end_date: date = None,
    schedules: list = None
):
    med = MagicMock(spec=Medicine)
    med.id = medicine_id or uuid.uuid4()
    med.senior_id = senior_id or uuid.uuid4()
    med.name = name
    med.dosage_strength = "5 mg"
    med.form = "tablet"
    med.meal_relation = "after_breakfast"
    med.instructions = "Take with water"
    med.is_active = is_active
    med.start_date = start_date or date(2026, 1, 1)
    med.end_date = end_date
    med.schedules = schedules or []
    return med


def create_mock_schedule(
    schedule_id: uuid.UUID = None,
    medicine: Medicine = None,
    time_of_day: time = time(8, 0, 0),
    days_of_week: list = None,
    dose_quantity: float = 1.0
):
    sched = MagicMock(spec=MedicineSchedule)
    sched.id = schedule_id or uuid.uuid4()
    sched.time_of_day = time_of_day
    sched.days_of_week = days_of_week
    sched.dose_quantity = dose_quantity
    sched.reminder_lead_minutes = 10
    sched.medicine = medicine
    return sched


# ==============================================================================
# 1. CORE MATCHING & TIMEZONE TESTS
# ==============================================================================

@pytest.mark.asyncio
async def test_schedule_matching_current_time(reminder_service):
    """A schedule matching the current local time in Asia/Kolkata must dispatch a reminder."""
    # 08:00:00 IST on Wednesday, 2026-11-25
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))
    
    med = create_mock_medicine(name="Metformin")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    # First query: returns active schedules
    mock_res.scalars.return_value.all.return_value = [sched]
    # Second query: checks medicine_logs (returns None = not taken/skipped yet)
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt
    )

    assert res["status"] == "success"
    assert res["reminders_dispatched"] == 1
    assert len(res["dispatched"]) == 1
    assert res["dispatched"][0]["medicine_name"] == "Metformin"
    assert res["dispatched"][0]["scheduled_time"] == "08:00:00"


@pytest.mark.asyncio
async def test_schedule_outside_configured_time(reminder_service):
    """A schedule configured for 14:00:00 must NOT fire when current time is 08:00:00."""
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Metformin")
    sched = create_mock_schedule(medicine=med, time_of_day=time(14, 0, 0))  # 2 PM
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_db.execute.return_value = mock_res

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt
    )

    assert res["status"] == "success"
    assert res["reminders_dispatched"] == 0
    assert res["skipped_outside_time"] == 1


@pytest.mark.asyncio
async def test_schedule_outside_day_of_week(reminder_service):
    """A schedule configured only for Mondays (dow=0) must NOT fire on Wednesday (dow=2)."""
    # 2026-11-25 is Wednesday (weekday = 2)
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Vitamin D3")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0), days_of_week=[0])  # Monday only
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_db.execute.return_value = mock_res

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt
    )

    assert res["reminders_dispatched"] == 0
    assert res["skipped_outside_dow"] == 1


@pytest.mark.asyncio
async def test_timezone_conversion_utc_to_ist(reminder_service):
    """
    UTC time 02:30:00 corresponds to 08:00:00 IST.
    A schedule set for 08:00:00 must match correctly when given UTC 02:30:00.
    """
    utc_dt = datetime(2026, 11, 25, 2, 30, 0, tzinfo=timezone.utc)

    med = create_mock_medicine(name="Thyroxine")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=utc_dt,
        timezone_str="Asia/Kolkata"
    )

    assert res["reminders_dispatched"] == 1
    assert res["dispatched"][0]["medicine_name"] == "Thyroxine"


# ==============================================================================
# 2. ADHERENCE & LOG STATUS TESTS (TAKEN / SKIPPED)
# ==============================================================================

@pytest.mark.asyncio
async def test_dose_already_taken_skipped(reminder_service):
    """If a dose has already been recorded as 'taken' today, do NOT generate a reminder."""
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Amlodipine")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()

    mock_log = MagicMock(spec=MedicineLog)
    mock_log.status = "taken"

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = mock_log
        else:
            res.scalars.return_value.all.return_value = [sched]
        return res

    mock_db.execute.side_effect = mock_execute

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt
    )

    assert res["reminders_dispatched"] == 0
    assert res["skipped_already_logged"] == 1


@pytest.mark.asyncio
async def test_dose_already_marked_skipped_is_skipped(reminder_service):
    """If a dose has already been recorded as 'skipped' today, do NOT generate a reminder."""
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Amlodipine")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()

    mock_log = MagicMock(spec=MedicineLog)
    mock_log.status = "skipped"

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = mock_log
        else:
            res.scalars.return_value.all.return_value = [sched]
        return res

    mock_db.execute.side_effect = mock_execute

    res = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt
    )

    assert res["reminders_dispatched"] == 0
    assert res["skipped_already_logged"] == 1


# ==============================================================================
# 3. DUPLICATE REMINDER PREVENTION (REDIS + IN-MEMORY FALLBACK)
# ==============================================================================

@pytest.mark.asyncio
async def test_duplicate_reminder_prevention_redis(reminder_service):
    """
    Redis atomic NX lock must prevent repeated reminder delivery for the same slot.
    Run 1: lock acquired -> reminder sent.
    Run 2: lock rejected -> duplicate prevented.
    """
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Atorvastatin")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    # Mock Redis client
    mock_redis = MagicMock()
    # First call: returns True (new lock acquired)
    # Second call: returns False (key already exists)
    mock_redis.set.side_effect = [True, False]

    # Run 1
    res1 = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt,
        redis_client=mock_redis
    )
    assert res1["reminders_dispatched"] == 1
    assert res1["skipped_duplicate_lock"] == 0

    # Run 2 (e.g. repeated Celery Beat trigger or concurrent worker)
    res2 = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt,
        redis_client=mock_redis
    )
    assert res2["reminders_dispatched"] == 0
    assert res2["skipped_duplicate_lock"] == 1


@pytest.mark.asyncio
async def test_duplicate_reminder_prevention_in_memory_fallback(reminder_service):
    """
    When Redis is offline, the in-memory deduplication cache must prevent duplicate reminders.
    """
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Pantocid")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    # Run 1 (redis_client=None)
    res1 = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt,
        redis_client=None
    )
    assert res1["reminders_dispatched"] == 1

    # Run 2 with same service instance
    res2 = await reminder_service.evaluate_and_dispatch_reminders(
        db=mock_db,
        target_dt=target_dt,
        redis_client=None
    )
    assert res2["reminders_dispatched"] == 0
    assert res2["skipped_duplicate_lock"] == 1


# ==============================================================================
# 4. CELERY BEAT CONFIGURATION & WORKER REGISTRATION
# ==============================================================================

def test_celery_task_registration_and_beat_schedule():
    """Verify Celery task registration and Celery Beat cron configuration."""
    # 1. Verify task is registered
    assert "app.workers.tasks.check_medicine_reminders" in celery.tasks

    # 2. Verify beat schedule is configured to run every 60 seconds
    beat_schedule = celery.conf.beat_schedule
    assert "medicine-reminder-cron" in beat_schedule
    cron_entry = beat_schedule["medicine-reminder-cron"]
    assert cron_entry["task"] == "app.workers.tasks.check_medicine_reminders"
    assert cron_entry["schedule"] == 60.0
    assert cron_entry.get("options", {}).get("queue") == "schedules"


def test_celery_task_execution_with_test_session():
    """Verify Celery task can execute synchronously via .apply() with mock session."""
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    med = create_mock_medicine(name="Losartan")
    sched = create_mock_schedule(medicine=med, time_of_day=time(8, 0, 0))
    med.schedules = [sched]

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = [sched]
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    # Run Celery task synchronously
    result = check_medicine_reminders.apply(
        kwargs={
            "target_time_iso": target_dt.isoformat(),
            "test_session": mock_db,
            "test_redis": None
        }
    )

    assert result.successful()
    data = result.result
    assert data["status"] == "success"
    assert data["reminders_dispatched"] == 1
    assert data["dispatched"][0]["medicine_name"] == "Losartan"


def test_celery_task_handles_redis_connection_failure():
    """
    When Redis is completely unreachable, the Celery task must log a warning
    and continue executing without crashing.
    """
    target_dt = datetime(2026, 11, 25, 8, 0, 0, tzinfo=ZoneInfo("Asia/Kolkata"))

    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = []
    mock_db.execute.return_value = mock_res

    # Failing Redis mock that raises on ping
    mock_failing_redis = MagicMock()
    mock_failing_redis.ping.side_effect = Exception("Connection refused")

    with patch("redis.Redis.from_url", return_value=mock_failing_redis):
        result = check_medicine_reminders.apply(
            kwargs={
                "target_time_iso": target_dt.isoformat(),
                "test_session": mock_db
            }
        )
        assert result.successful()
        assert result.result["status"] == "success"


def test_celery_task_database_failure_retries():
    """
    When a database or network failure occurs during evaluation, the Celery task
    must trigger a retry.
    """
    mock_failing_db = AsyncMock()
    mock_failing_db.execute.side_effect = Exception("FATAL: PostgreSQL server terminated abruptly")

    # In Celery eager mode, retry raises Retry exception
    with pytest.raises(Retry):
        check_medicine_reminders.apply(
            kwargs={
                "target_time_iso": "2026-11-25T08:00:00+05:30",
                "test_session": mock_failing_db,
                "test_redis": None
            },
            throw=True
        )
