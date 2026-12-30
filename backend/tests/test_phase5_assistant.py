from datetime import date, datetime, time, timezone
import random
import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.assistant import AIConversation, AIMessage
from app.models.healthcare import HealthRecord, MedicineSchedule
from app.models.users import SeniorProfile


def _register_and_login_senior(client: TestClient, name: str):
    phone = f"+9195{random.randint(10000000, 99999999)}"
    email = f"senior.p5.{uuid.uuid4().hex[:6]}@example.com"
    password = "AssistantPassword123!"
    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "fullName": name,
            "phoneNumber": phone,
            "email": email,
            "password": password,
            "dateOfBirth": "1952-05-20",
            "emergencyNotes": "Penicillin allergy",
        },
    )
    assert reg.status_code == 201
    user_id = uuid.UUID(reg.json()["data"]["userId"])

    login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": phone, "password": password, "role": "senior"},
    )
    assert login.status_code == 200
    token = login.json()["data"]["access_token"]
    return user_id, token


@pytest.mark.asyncio
async def test_assistant_intents_grounded_real_data_and_no_fabrication(client: TestClient):
    user_id, token = _register_and_login_senior(client, "Phase5 Grounded Senior")
    headers = {"Authorization": f"Bearer {token}"}

    # 1. With no DB records, assistant must NOT fabricate Metformin, 120/80, or Dr. Ramesh Gupta
    med_empty = client.post(
        "/api/v1/assistant/chat",
        json={"message": "What is my medicine schedule?", "language": "en"},
        headers=headers,
    )
    assert med_empty.status_code == 200
    assert med_empty.json()["detected_intent"] == "medicine_schedule_query"
    assert "Metformin" not in med_empty.json()["reply_text"]

    bp_empty = client.post(
        "/api/v1/assistant/chat",
        json={"message": "What was my last BP?", "language": "en"},
        headers=headers,
    )
    assert bp_empty.status_code == 200
    assert bp_empty.json()["detected_intent"] in ("check_vitals", "vital_signs_query")
    assert "120/80" not in bp_empty.json()["reply_text"]

    doc_empty = client.post(
        "/api/v1/assistant/chat",
        json={"message": "When is my next doctor appointment?", "language": "en"},
        headers=headers,
    )
    assert doc_empty.status_code == 200
    assert doc_empty.json()["detected_intent"] in ("doctor_directory", "doctor_appointment_query")
    assert "Ramesh Gupta" not in doc_empty.json()["reply_text"]

    emerg = client.post(
        "/api/v1/assistant/chat",
        json={"message": "Help emergency SOS", "language": "en"},
        headers=headers,
    )
    assert emerg.status_code == 200
    assert emerg.json()["detected_intent"] in ("emergency_distress", "emergency_query")
    assert emerg.json()["action_triggered"] == "show_sos"
    assert "112" in emerg.json()["reply_text"]
    assert "Penicillin allergy" in emerg.json()["reply_text"]

    # 2. Seed actual Medicine, HealthReading, and DailyReminder for this senior
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            sp = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))).scalars().first()
            assert sp is not None

            med_id = uuid.uuid4()
            await db.execute(
                text(
                    "INSERT INTO medicines "
                    "(id, senior_id, name, dosage_strength, form, meal_relation, start_date, is_active, created_at) "
                    "VALUES (:id, :senior_id, :name, :dosage, :form, :meal_relation, :start_date, true, :created_at)"
                ),
                {
                    "id": med_id,
                    "senior_id": sp.id,
                    "name": "Atorvastatin",
                    "dosage": "10mg",
                    "form": "tablet",
                    "meal_relation": "after_meal",
                    "start_date": date(2026, 1, 1),
                    "created_at": datetime.now(timezone.utc),
                },
            )
            db.add(MedicineSchedule(medicine_id=med_id, time_of_day=time(20, 30)))

            db.add(
                HealthRecord(
                    senior_id=sp.id,
                    title="Morning BP Check",
                    record_type="vitals",
                    recorded_at=datetime.now(timezone.utc),
                    recorded_by_user_id=user_id,
                    vital_bp_systolic=134,
                    vital_bp_diastolic=86,
                )
            )
            await db.commit()
    finally:
        await eng.dispose()

    # 3. Query again and verify real DB data appears
    med_real = client.post(
        "/api/v1/assistant/chat",
        json={"message": "मेरी दवाई कब है?", "language": "hi"},
        headers=headers,
    )
    assert med_real.status_code == 200
    assert "Atorvastatin" in med_real.json()["reply_text"]
    assert "20:30" in med_real.json()["reply_text"]

    bp_real = client.post(
        "/api/v1/assistant/chat",
        json={"message": "मेरा बीपी कितना था?", "language": "hi"},
        headers=headers,
    )
    assert bp_real.status_code == 200
    assert "134/86" in bp_real.json()["reply_text"]

    rem_real = client.post(
        "/api/v1/assistant/chat",
        json={"message": "What are my reminders?", "language": "en"},
        headers=headers,
    )
    assert rem_real.status_code == 200
    assert rem_real.json()["detected_intent"] in ("check_medicines", "medicine_schedule_query", "reminder_query")
    assert "Atorvastatin" in rem_real.json()["reply_text"]


@pytest.mark.asyncio
async def test_assistant_persistent_history_and_session_isolation(client: TestClient):
    user_a_id, token_a = _register_and_login_senior(client, "Senior A History")
    user_b_id, token_b = _register_and_login_senior(client, "Senior B Isolated")

    headers_a = {"Authorization": f"Bearer {token_a}"}
    headers_b = {"Authorization": f"Bearer {token_b}"}

    # 1. Senior A sends a message -> persisted in ai_conversations & ai_messages
    chat_res = client.post(
        "/api/v1/assistant/chat",
        json={"message": "Hello RAM", "language": "en"},
        headers=headers_a,
    )
    assert chat_res.status_code == 200
    session_a = chat_res.json()["session_id"]
    session_a_uuid = uuid.UUID(session_a)

    # Verify DB rows directly
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            conv = (
                await db.execute(
                    select(AIConversation).where(
                        AIConversation.id == session_a_uuid,
                        AIConversation.user_id == user_a_id,
                    )
                )
            ).scalars().first()
            assert conv is not None
            rows = list(
                (
                    await db.execute(
                        select(AIMessage).where(AIMessage.conversation_id == session_a_uuid)
                    )
                )
                .scalars()
                .all()
            )
            assert len(rows) == 2
            assert {r.role for r in rows} == {"user", "assistant"}
    finally:
        await eng.dispose()

    # 2. Senior A retrieves persistent history
    hist_a = client.get(f"/api/v1/assistant/history?session_id={session_a}", headers=headers_a)
    assert hist_a.status_code == 200
    assert hist_a.json()["count"] == 2
    assert hist_a.json()["messages"][0]["text"] == "Hello RAM"

    # 3. Senior B cannot read, append to, or delete Senior A's session_id
    assert client.get(f"/api/v1/assistant/history?session_id={session_a}", headers=headers_b).status_code == 403
    assert (
        client.post(
            "/api/v1/assistant/chat",
            json={"message": "Sneaky", "session_id": session_a},
            headers=headers_b,
        ).status_code
        == 403
    )
    assert client.delete(f"/api/v1/assistant/history?session_id={session_a}", headers=headers_b).status_code == 403

    # Senior B's own default history is empty
    hist_b = client.get("/api/v1/assistant/history", headers=headers_b)
    assert hist_b.status_code == 200
    assert hist_b.json()["count"] == 0
    assert user_b_id != user_a_id

    # 4. Senior A clears own session history
    del_a = client.request("DELETE", "/api/v1/assistant/history", json={"session_id": session_a}, headers=headers_a)
    assert del_a.status_code == 200
    assert del_a.json()["deleted_count"] == 2

    hist_a_after = client.get(f"/api/v1/assistant/history?session_id={session_a}", headers=headers_a)
    assert hist_a_after.status_code == 200
    assert hist_a_after.json()["count"] == 0


def test_hey_beta_wake_vs_family_intent():
    from app.services.ai_provider import detect_intent

    assert detect_intent("Hey Beta") == "general_query"
    assert detect_intent("हे बेटा") == "general_query"
    assert detect_intent("Call my beta") == "family_contacts"
