from datetime import datetime, timezone
import random
import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.communication import DeviceToken
from app.models.emergency import SOSEvent
from app.models.healthcare import Medicine, MedicineLog
from app.models.users import SeniorProfile


def _register_and_login(client: TestClient, role: str, name: str):
    phone = f"+9196{random.randint(10000000, 99999999)}"
    email = f"{role}.p3.{uuid.uuid4().hex[:6]}@example.com"
    password = "Phase3Password123!"
    if role == "senior":
        reg = client.post(
            "/api/v1/auth/register/senior",
            json={
                "fullName": name,
                "phoneNumber": phone,
                "email": email,
                "password": password,
                "dateOfBirth": "1951-08-15",
                "emergencyNotes": "No allergies",
            },
        )
    else:
        reg = client.post(
            "/api/v1/auth/register/family",
            json={
                "fullName": name,
                "phoneNumber": phone,
                "email": email,
                "password": password,
                "relationshipType": "son",
            },
        )
    assert reg.status_code == 201
    user_id = uuid.UUID(reg.json()["data"]["userId"])
    login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": phone, "password": password, "role": role},
    )
    assert login.status_code == 200
    token = login.json()["data"]["access_token"]
    return user_id, phone, token


@pytest.mark.asyncio
async def test_phase3_health_records_documents_allergies_and_rebac(client: TestClient):
    senior_a_uid, _, token_a = _register_and_login(client, "senior", "Phase3 Senior A")
    _, _, token_b = _register_and_login(client, "senior", "Phase3 Senior B")
    _, _, token_f = _register_and_login(client, "family", "Phase3 Family F")

    headers_a = {"Authorization": f"Bearer {token_a}"}
    headers_b = {"Authorization": f"Bearer {token_b}"}
    headers_f = {"Authorization": f"Bearer {token_f}"}

    # Resolve Senior A's senior_id
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            sp_a = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == senior_a_uid))).scalars().first()
            assert sp_a is not None
            senior_a_id = str(sp_a.id)
    finally:
        await eng.dispose()

    # 1. Add vital HealthRecord
    rec_res = client.post(
        "/api/v1/healthcare/seniors/me/records",
        json={
            "title": "Morning BP & Glucose",
            "record_type": "vitals",
            "recorded_at": datetime.now(timezone.utc).isoformat(),
            "vital_bp_systolic": 128,
            "vital_bp_diastolic": 82,
            "vital_heart_rate": 74,
            "vital_blood_glucose": 108.5,
        },
        headers=headers_a,
    )
    assert rec_res.status_code == 201
    list_rec = client.get("/api/v1/healthcare/seniors/me/records", headers=headers_a)
    assert list_rec.status_code == 200
    assert any(r["title"] == "Morning BP & Glucose" and r["bp_systolic"] == 128 for r in list_rec.json()["items"])

    # 2. Add Allergy/Condition
    allergy_res = client.post(
        "/api/v1/healthcare/seniors/me/allergies-conditions",
        json={"item_type": "allergy", "name": "Sulfa Drugs", "severity": "Severe"},
        headers=headers_a,
    )
    assert allergy_res.status_code == 201
    list_allergy = client.get("/api/v1/healthcare/seniors/me/allergies-conditions", headers=headers_a)
    assert list_allergy.status_code == 200
    assert any(a["name"] == "Sulfa Drugs" for a in list_allergy.json()["allergies"])

    # 3. Upload encrypted PDF document
    import pymupdf
    doc = pymupdf.open()
    page = doc.new_page()
    page.insert_text((72, 72), "Dr. Mehta Clinic Lab Report - Normal")
    pdf_bytes = doc.tobytes()
    doc.close()

    upload_res = client.post(
        "/api/v1/healthcare/seniors/me/documents/upload",
        data={"record_type": "lab_report"},
        files={"file": ("lab_report.pdf", pdf_bytes, "application/pdf")},
        headers=headers_a,
    )
    assert upload_res.status_code == 201
    doc_id = upload_res.json()["data"]["id"]

    # Senior A can download and decrypt exact bytes
    dl_a = client.get(f"/api/v1/healthcare/seniors/me/documents/{doc_id}/download", headers=headers_a)
    assert dl_a.status_code == 200
    assert dl_a.content == pdf_bytes

    # Senior B (unrelated) is blocked with 403
    assert client.get(f"/api/v1/healthcare/seniors/{senior_a_id}/records", headers=headers_b).status_code == 403
    assert client.get(f"/api/v1/healthcare/seniors/{senior_a_id}/documents/{doc_id}/download", headers=headers_b).status_code == 403

    # 4. Link Family F via pairing code
    code_res = client.get("/api/v1/family/pairing-code", headers=headers_a)
    assert code_res.status_code == 200
    pair_code = code_res.json()["pairing_code"]

    pair_res = client.post("/api/v1/family/pair-code", json={"pairing_code": pair_code, "relationship": "Son"}, headers=headers_f)
    assert pair_res.status_code == 200

    # Mark document private -> Family F cannot download private document
    priv_res = client.patch(
        f"/api/v1/healthcare/seniors/me/documents/{doc_id}/sharing",
        json={"is_family_shared": False},
        headers=headers_a,
    )
    assert priv_res.status_code == 200
    assert client.get(f"/api/v1/healthcare/seniors/{senior_a_id}/documents/{doc_id}/download", headers=headers_f).status_code == 403

    # Senior A shares document -> Family F can now download
    share_res = client.patch(
        f"/api/v1/healthcare/seniors/me/documents/{doc_id}/sharing",
        json={"is_family_shared": True},
        headers=headers_a,
    )
    assert share_res.status_code == 200
    dl_f = client.get(f"/api/v1/healthcare/seniors/{senior_a_id}/documents/{doc_id}/download", headers=headers_f)
    assert dl_f.status_code == 200
    assert dl_f.content == pdf_bytes


@pytest.mark.asyncio
async def test_phase3_sos_gps_and_notifications_real_db(client: TestClient):
    senior_uid, _, token = _register_and_login(client, "senior", "Phase3 SOS Senior")
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Register & verify FCM device token in PostgreSQL
    fcm_tok = f"fcm-test-token-{uuid.uuid4().hex[:12]}"
    reg_dev = client.post(
        "/api/v1/notifications/register-device",
        json={"fcm_token": fcm_tok, "device_type": "android"},
        headers=headers,
    )
    assert reg_dev.status_code == 200
    devs = client.get("/api/v1/notifications/devices", headers=headers)
    assert devs.status_code == 200
    assert any(d["fcm_token_preview"].startswith(fcm_tok[:12]) for d in devs.json()["devices"])

    # 2. Trigger SOS with actual GPS coordinates -> verify sos_events in PostgreSQL
    sos_res = client.post(
        "/api/v1/emergency/sos",
        json={
            "latitude": 19.0760,
            "longitude": 72.8777,
            "approximate_address": "GPS (19.0760, 72.8777)",
            "trigger_source": "in_app_button",
        },
        headers=headers,
    )
    assert sos_res.status_code == 201
    event_id = uuid.UUID(sos_res.json()["sos_event_id"])

    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            ev = (await db.execute(select(SOSEvent).where(SOSEvent.id == event_id))).scalars().first()
            assert ev is not None
            assert float(ev.latitude) == pytest.approx(19.0760, abs=1e-4)
            assert float(ev.longitude) == pytest.approx(72.8777, abs=1e-4)
            assert ev.status == "active"

            dt = (
                await db.execute(
                    select(DeviceToken).where(DeviceToken.user_id == senior_uid, DeviceToken.fcm_token == fcm_tok)
                )
            ).scalars().first()
            assert dt is not None and dt.is_active is True
    finally:
        await eng.dispose()

    # 3. Cross-user SOS resolve blocked (403) + Owner resolve & unregister device
    _, _, other_token = _register_and_login(client, "senior", "Unrelated SOS User")
    other_res = client.post(
        f"/api/v1/emergency/sos/{event_id}/resolve",
        json={"resolution_status": "resolved", "notes": "Unauthorized attempt"},
        headers={"Authorization": f"Bearer {other_token}"},
    )
    assert other_res.status_code == 403

    res_sos = client.post(
        f"/api/v1/emergency/sos/{event_id}/resolve",
        json={"resolution_status": "resolved", "notes": "False alarm"},
        headers=headers,
    )
    assert res_sos.status_code == 200

    unreg = client.request("DELETE", "/api/v1/notifications/unregister-device", json={"fcm_token": fcm_tok}, headers=headers)
    assert unreg.status_code == 200


@pytest.mark.asyncio
async def test_phase3_medicine_management_real_db(client: TestClient):
    _, _, token = _register_and_login(client, "senior", "Phase3 Med Senior")
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Empty senior has no fabricated auto-seeded medicines
    empty_meds = client.get("/api/v1/healthcare/seniors/me/medicines", headers=headers)
    assert empty_meds.status_code == 200
    assert empty_meds.json()["medicines"] == []

    # 2. Add medicine with 2 schedules, edit, take dose, prevent duplicate dose (409), skip 2nd schedule
    add_res = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        json={
            "name": "Losartan",
            "dosage_strength": "50 mg",
            "form": "tablet",
            "meal_relation": "after_breakfast",
            "schedules": [{"time": "08:30:00", "dose": 1.0}, {"time": "20:30:00", "dose": 1.0}],
            "total_quantity": 30,
            "remaining_quantity": 30,
        },
        headers=headers,
    )
    assert add_res.status_code == 201
    med_id = add_res.json()["data"]["id"]

    meds_res = client.get("/api/v1/healthcare/seniors/me/medicines", headers=headers)
    assert meds_res.status_code == 200
    meds_list = meds_res.json()["medicines"]
    assert len(meds_list) == 1
    sched_id_1 = meds_list[0]["schedules"][0]["id"]
    sched_id_2 = meds_list[0]["schedules"][1]["id"]

    # Edit medicine instructions
    edit_res = client.put(
        f"/api/v1/healthcare/seniors/me/medicines/{med_id}",
        json={"instructions": "Take with water"},
        headers=headers,
    )
    assert edit_res.status_code == 200

    # Take schedule 1 -> decrements remaining_quantity to 29
    take_res = client.post(
        f"/api/v1/healthcare/medicines/{med_id}/take",
        json={"schedule_id": sched_id_1},
        headers=headers,
    )
    assert take_res.status_code == 200
    assert take_res.json()["remaining_quantity"] == 29

    # Duplicate take blocked with 409 Conflict
    dup_res = client.post(
        f"/api/v1/healthcare/medicines/{med_id}/take",
        json={"schedule_id": sched_id_1},
        headers=headers,
    )
    assert dup_res.status_code == 409

    # Skip schedule 2 -> stock remains 29
    skip_res = client.post(
        f"/api/v1/healthcare/medicines/{med_id}/skip",
        json={"schedule_id": sched_id_2, "reason": "Fasting before lab"},
        headers=headers,
    )
    assert skip_res.status_code == 200
    assert skip_res.json()["data"]["remaining_quantity"] == 29

    # Verify PostgreSQL persistence directly
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            db_med = (await db.execute(select(Medicine).where(Medicine.id == uuid.UUID(med_id)))).scalars().first()
            assert db_med is not None
            assert db_med.remaining_quantity == 29
            assert db_med.total_quantity == 30
            assert db_med.instructions == "Take with water"

            logs = list((await db.execute(select(MedicineLog).where(MedicineLog.senior_id == db_med.senior_id))).scalars().all())
            assert sorted([l.status for l in logs]) == ["skipped", "taken"]
    finally:
        await eng.dispose()
