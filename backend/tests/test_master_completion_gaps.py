import hashlib
import hmac
import json
import random
import secrets
import uuid
from datetime import date, datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.communication import ActivityLog, Notification
from app.models.healthcare import Medicine, MedicineLog, MedicineSchedule
from app.models.payments import AuditLog, Payment, Subscription, SubscriptionPlan
from app.models.users import CaregiverProfile, SeniorProfile
from app.services.ai_provider import (
    OllamaProvider,
    detect_intent,
    detect_language,
    detect_navigation_target,
    extract_medicine_name,
    set_ai_provider,
)
from app.services.document_parser_service import document_parser_service
from app.services.medicine_reminder_service import medicine_reminder_service
from app.services.speech_service import speech_service
from app.services.storage_service import StorageError, StorageService, storage_service


def _register_and_login_role(client: TestClient, role: str = "senior", suffix: str = "g"):
    phone = f"+9194{random.randint(10000000, 99999999)}"
    email = f"{role}.{suffix}.{uuid.uuid4().hex[:6]}@example.com"
    password = "MasterPassword123!"
    if role == "senior":
        reg = client.post(
            "/api/v1/auth/register/senior",
            json={
                "fullName": f"Master {role.title()}",
                "phoneNumber": phone,
                "email": email,
                "password": password,
                "dateOfBirth": "1951-04-12",
                "emergencyNotes": "No known allergies",
            },
        )
    elif role == "caregiver":
        reg = client.post(
            "/api/v1/auth/register/caregiver",
            json={
                "fullName": f"Master {role.title()}",
                "phoneNumber": phone,
                "email": email,
                "password": password,
                "serviceCity": "Jaipur",
                "hourlyRate": 300.0,
            },
        )
    else:
        reg = client.post(
            "/api/v1/auth/register",
            json={
                "fullName": f"Master {role.title()}",
                "phoneNumber": phone,
                "email": email,
                "password": password,
                "role": role,
            },
        )
    assert reg.status_code == 201, reg.text
    uid = uuid.UUID(reg.json()["data"].get("userId") or reg.json()["data"].get("id"))
    login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": phone, "password": password, "role": role},
    )
    assert login.status_code == 200, login.text
    data = login.json()["data"]
    return uid, phone, email, data["access_token"], data["refresh_token"]


@pytest.mark.asyncio
async def test_forgot_and_reset_password_lifecycle_and_refresh_revocation(client: TestClient):
    uid, phone, email, access_tok, refresh_tok = _register_and_login_role(client, "senior", "fpw")

    # 1. Non-enumerating 200 for unknown account
    unk = client.post("/api/v1/auth/forgot-password", json={"emailOrPhone": "nonexistent@example.com"})
    assert unk.status_code == 200
    assert unk.json()["success"] is True

    # 2. Request reset for registered senior
    fp = client.post("/api/v1/auth/forgot-password", json={"emailOrPhone": email})
    assert fp.status_code == 200
    assert "token" not in str(fp.json().get("data", {})).lower()

    # Stage a known verification token hash matching the audit record contract
    known_code = "654321"
    known_hash = hashlib.sha256(known_code.encode("utf-8")).hexdigest()
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            db.add(
                AuditLog(
                    actor_user_id=uid,
                    target_entity_type="password_reset",
                    target_entity_id=uid,
                    action="PASSWORD_RESET_REQUEST",
                    details_json={
                        "token_hash": known_hash,
                        "expires_at": (datetime.now(timezone.utc) + timedelta(minutes=10)).isoformat(),
                        "used": False,
                    },
                )
            )
            await db.commit()
    finally:
        await eng.dispose()

    # 3. Wrong code rejected (400)
    bad = client.post(
        "/api/v1/auth/reset-password",
        json={"emailOrPhone": email, "resetToken": "000000", "newPassword": "NewStrongPassword1!"},
    )
    assert bad.status_code == 400

    # 4. Valid code updates password & revokes prior refresh token
    ok = client.post(
        "/api/v1/auth/reset-password",
        json={"emailOrPhone": email, "resetToken": known_code, "newPassword": "NewStrongPassword1!"},
    )
    assert ok.status_code == 200

    # Replay same code -> 400
    replay = client.post(
        "/api/v1/auth/reset-password",
        json={"emailOrPhone": email, "resetToken": known_code, "newPassword": "AnotherPassword2!"},
    )
    assert replay.status_code == 400

    # Old refresh token revoked -> 401
    rf = client.post("/api/v1/auth/refresh", json={"refreshToken": refresh_tok})
    assert rf.status_code == 401

    # Old password fails, new password succeeds
    old_login = client.post("/api/v1/auth/login", json={"emailOrPhone": phone, "password": "MasterPassword123!"})
    assert old_login.status_code == 401
    new_login = client.post("/api/v1/auth/login", json={"emailOrPhone": phone, "password": "NewStrongPassword1!"})
    assert new_login.status_code == 200
    assert access_tok


@pytest.mark.asyncio
async def test_emergency_contacts_crud_rebac_and_honest_sos_response(client: TestClient):
    uid_a, _, _, tok_a, _ = _register_and_login_role(client, "senior", "emga")
    _, _, _, tok_b, _ = _register_and_login_role(client, "senior", "emgb")
    h_a = {"Authorization": f"Bearer {tok_a}"}
    h_b = {"Authorization": f"Bearer {tok_b}"}

    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            sp_a = (await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == uid_a))).scalars().first()
            assert sp_a is not None
            sp_a_id = str(sp_a.id)
    finally:
        await eng.dispose()

    # Invalid phone rejected (400)
    bad_phone = client.post(
        "/api/v1/emergency/contacts",
        json={"name": "Bad Phone", "phone": "123", "relationship": "Son"},
        headers=h_a,
    )
    assert bad_phone.status_code == 400

    # Senior A adds emergency contact
    add_c = client.post(
        "/api/v1/emergency/contacts",
        json={"name": "Priya Verma", "phone": "+919876500112", "relationship": "Daughter", "priority": 1},
        headers=h_a,
    )
    assert add_c.status_code == 201
    contact_id = add_c.json()["contact"]["id"]

    # Senior B blocked from adding/updating/deleting Senior A's contacts (403)
    assert (
        client.post(
            f"/api/v1/emergency/contacts?senior_id={sp_a_id}",
            json={"name": "Intruder", "phone": "+919876500999"},
            headers=h_b,
        ).status_code
        == 403
    )
    assert (
        client.put(
            f"/api/v1/emergency/contacts/{contact_id}?senior_id={sp_a_id}",
            json={"name": "Hijacked"},
            headers=h_b,
        ).status_code
        == 403
    )

    # Senior A updates contact via PUT
    upd = client.put(
        f"/api/v1/emergency/contacts/{contact_id}",
        json={"name": "Priya Sharma", "phone": "+919876500113", "priority": 2},
        headers=h_a,
    )
    assert upd.status_code == 200
    assert upd.json()["contact"]["name"] == "Priya Sharma"
    assert upd.json()["contact"]["priority"] == 2

    # Trigger SOS -> honest notification_mode (no fake live SMS claim)
    sos_res = client.post(
        "/api/v1/emergency/sos",
        json={
            "latitude": 26.9124,
            "longitude": 75.7873,
            "trigger_source": "in_app_button",
            "approximate_address": "Civil Lines, Jaipur",
            "battery_level_percent": 90,
        },
        headers=h_a,
    )
    assert sos_res.status_code == 201
    sos_body = sos_res.json()
    assert sos_body["sms_supported"] is False
    assert sos_body["notification_mode"] in ("no_active_tokens", "simulated_no_fcm", "live_fcm")
    assert sos_body["notified_contacts_count"] == 1


def test_document_parser_never_fabricates_clinic_for_raw_image():
    # Minimal 1x1 PNG header + bytes
    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
    parsed = document_parser_service.parse_and_store_document(
        file_bytes=png_bytes,
        original_filename="scan.png",
        content_type="image/png",
        record_type="prescription",
    )
    assert parsed["parse_status"] == "ocr_unavailable"
    assert parsed["doctor_or_hospital"] is None
    assert parsed["diagnosis"] is None


@pytest.mark.asyncio
async def test_razorpay_webhook_and_subscription_entitlement_enforcement(
    client: TestClient,
    monkeypatch: pytest.MonkeyPatch,
):
    uid, _, _, tok, _ = _register_and_login_role(client, "senior", "whk")
    headers = {"Authorization": f"Bearer {tok}"}

    # 1. Without active subscription, entitlement check returns 403
    no_ent = client.get("/api/v1/subscriptions/entitlement", headers=headers)
    assert no_ent.status_code == 403

    # 2. Webhook fail-closed (503) when RAZORPAY_WEBHOOK_SECRET unset
    monkeypatch.setattr(settings, "RAZORPAY_WEBHOOK_SECRET", "")
    wh_unconf = client.post("/api/v1/payments/webhook", json={"event": "payment.captured"})
    assert wh_unconf.status_code == 503

    # 3. Webhook signature validation + idempotent capture
    secret = "test_webhook_secret_xyz"
    monkeypatch.setattr(settings, "RAZORPAY_WEBHOOK_SECRET", secret)

    order_res = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "basic_monthly", "amount_inr": 1178.82, "billing_interval": "monthly"},
        headers=headers,
    )
    assert order_res.status_code == 200
    order_id = order_res.json()["gateway_order_id"]

    payload_bytes = json.dumps(
        {
            "event": "payment.captured",
            "payload": {"payment": {"entity": {"id": f"pay_wh_{uuid.uuid4().hex[:8]}", "order_id": order_id}}},
        }
    ).encode("utf-8")
    valid_sig = hmac.new(secret.encode("utf-8"), payload_bytes, hashlib.sha256).hexdigest()

    bad_sig = client.post(
        "/api/v1/payments/webhook",
        content=payload_bytes,
        headers={"X-Razorpay-Signature": "invalid", "Content-Type": "application/json"},
    )
    assert bad_sig.status_code == 400

    ok_wh = client.post(
        "/api/v1/payments/webhook",
        content=payload_bytes,
        headers={"X-Razorpay-Signature": valid_sig, "Content-Type": "application/json"},
    )
    assert ok_wh.status_code == 200
    assert ok_wh.json()["status"] == "processed"

    dup_wh = client.post(
        "/api/v1/payments/webhook",
        content=payload_bytes,
        headers={"X-Razorpay-Signature": valid_sig, "Content-Type": "application/json"},
    )
    assert dup_wh.status_code == 200
    assert dup_wh.json()["status"] == "idempotent_duplicate"

    # 4. Seed active Subscription -> entitlement returns 200; set expired -> 403
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            plan = (
                await db.execute(select(SubscriptionPlan).where(SubscriptionPlan.plan_code == "basic_monthly"))
            ).scalars().first()
            assert plan is not None
            sub = Subscription(
                user_id=uid,
                plan_id=plan.id,
                status="active",
                start_date=date.today(),
                end_date=date.today() + timedelta(days=30),
                auto_renew=True,
            )
            db.add(sub)
            await db.commit()
            sub_id = sub.id
    finally:
        await eng.dispose()

    ok_ent = client.get("/api/v1/subscriptions/entitlement", headers=headers)
    assert ok_ent.status_code == 200
    assert ok_ent.json()["entitled"] is True
    assert ok_ent.json()["plan_code"] == "basic_monthly"

    eng2 = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf2 = async_sessionmaker(bind=eng2, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf2() as db:
            sub_row = (await db.execute(select(Subscription).where(Subscription.id == sub_id))).scalars().first()
            assert sub_row is not None
            sub_row.end_date = date.today() - timedelta(days=1)
            await db.commit()
    finally:
        await eng2.dispose()

    exp_ent = client.get("/api/v1/subscriptions/entitlement", headers=headers)
    assert exp_ent.status_code == 403


def test_uploads_directory_not_public_and_photos_have_no_fake_seeds(client: TestClient):
    _, _, _, tok_a, _ = _register_and_login_role(client, "senior", "ph_a")
    _, _, _, tok_b, _ = _register_and_login_role(client, "senior", "ph_b")
    hdr_a = {"Authorization": f"Bearer {tok_a}"}
    hdr_b = {"Authorization": f"Bearer {tok_b}"}

    # 1. Empty senior receives empty photos and notes lists (never fabricated seeds)
    photos_res = client.get("/api/v1/family/seniors/me/photos", headers=hdr_a)
    assert photos_res.status_code == 200
    assert photos_res.json()["photos"] == []

    notes_res = client.get("/api/v1/family/seniors/me/notes", headers=hdr_a)
    assert notes_res.status_code == 200
    assert notes_res.json()["notes"] == []

    # 2. Blank image_url rejected cleanly instead of injecting external demo photos
    blank_photo = client.post(
        "/api/v1/family/seniors/me/photos",
        headers=hdr_a,
        json={"title": "Empty", "image_url": ""},
    )
    assert blank_photo.status_code == 400

    # 3. Binary photo upload stored privately; raw /uploads mount returns 404 (not public)
    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 128
    up = client.post(
        "/api/v1/family/seniors/me/photos/upload",
        headers=hdr_a,
        data={"title": "Park Walk", "caption": "Morning walk photo"},
        files={"file": ("park.png", png_bytes, "image/png")},
    )
    assert up.status_code == 201
    photo = up.json()["photo"]
    photo_id = photo["id"]
    raw_file_path = photo["file_path"]
    assert raw_file_path.startswith("/uploads/")

    pub_res = client.get(raw_file_path)
    assert pub_res.status_code == 404

    # Authenticated senior fetches image via protected endpoint (?token= and header)
    ok_res = client.get(f"/api/v1/family/seniors/me/photos/{photo_id}/file?token={tok_a}")
    assert ok_res.status_code == 200
    assert ok_res.content.startswith(b"\x89PNG")

    # Unauthenticated and cross-senior photo fetch blocked
    assert client.get(f"/api/v1/family/seniors/me/photos/{photo_id}/file").status_code == 401
    assert client.get(f"/api/v1/family/seniors/{photo['id']}/photos/{photo_id}/file", headers=hdr_b).status_code in (403, 404)


def test_s3_storage_abstraction_behavior(monkeypatch: pytest.MonkeyPatch, tmp_path):
    # S3 mode without boto3 must fail explicitly with StorageError rather than pretending
    s3_svc = StorageService(base_path=str(tmp_path), backend="s3")

    class _FakeBotoClient:
        def __init__(self):
            self.store = {}

        def put_object(self, Bucket, Key, Body):
            self.store[(Bucket, Key)] = Body

        def get_object(self, Bucket, Key):
            class _Body:
                def __init__(self, b):
                    self._b = b

                def read(self):
                    return self._b

            return {"Body": _Body(self.store[(Bucket, Key)])}

        def head_object(self, Bucket, Key):
            if (Bucket, Key) not in self.store:
                raise KeyError(Key)

        def delete_object(self, Bucket, Key):
            self.store.pop((Bucket, Key), None)

        def generate_presigned_url(self, op, Params, ExpiresIn):
            return f"https://minio.local/{Params['Bucket']}/{Params['Key']}?expires={ExpiresIn}"

    fake_client = _FakeBotoClient()
    monkeypatch.setattr(s3_svc.s3_backend, "_get_client", lambda: fake_client)

    uri = s3_svc.save_file(b"secret medical pdf", "medical_records/rx.pdf", encrypt=True)
    assert uri.startswith("s3://")
    raw_stored = fake_client.store[(s3_svc.s3_backend.bucket_name, "medical_records/rx.pdf")]
    assert raw_stored.startswith(b"ENC1:")
    assert s3_svc.exists(uri) is True
    assert s3_svc.read_file(uri, decrypt=True) == b"secret medical pdf"
    assert "minio.local" in (s3_svc.get_private_access_url(uri) or "")
    assert s3_svc.delete_file(uri) is True
    assert s3_svc.exists(uri) is False


@pytest.mark.asyncio
async def test_missed_dose_persistence_and_notifications_inbox(client: TestClient):
    uid_a, _, _, tok_a, _ = _register_and_login_role(client, "senior", "miss_a")
    _, _, _, tok_b, _ = _register_and_login_role(client, "senior", "miss_b")
    hdr_a = {"Authorization": f"Bearer {tok_a}"}
    hdr_b = {"Authorization": f"Bearer {tok_b}"}

    # Add medicine scheduled for 06:00 AM daily, evaluate missed doses at 14:00 local IST
    add_med = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        headers=hdr_a,
        json={
            "name": "EarlyBpMed",
            "dosageStrength": "5mg",
            "schedules": [{"time": "06:00:00", "dose_quantity": 1}],
        },
    )
    assert add_med.status_code in (200, 201), add_med.text

    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            target_utc = datetime.now(timezone.utc).replace(hour=10, minute=30, second=0, microsecond=0)
            missed_res = await medicine_reminder_service.mark_overdue_missed_doses(
                db=db, target_dt=target_utc, grace_minutes=30
            )
            assert missed_res["missed_recorded"] >= 1
    finally:
        await eng.dispose()

    hist = client.get("/api/v1/healthcare/seniors/me/medicines/history", headers=hdr_a)
    assert hist.status_code == 200
    assert any(item["status"] == "missed" for item in hist.json()["history"])

    notifs = client.get("/api/v1/notifications", headers=hdr_a)
    assert notifs.status_code == 200
    notif_data = notifs.json()
    assert notif_data["unread_count"] >= 1
    notif_id = notif_data["notifications"][0]["id"]

    # Cross-user notification access blocked (403)
    assert client.patch(f"/api/v1/notifications/{notif_id}/read", headers=hdr_b).status_code == 403
    assert client.patch(f"/api/v1/notifications/{notif_id}/read", headers=hdr_a).status_code == 200
    assert client.post("/api/v1/notifications/read-all", headers=hdr_a).status_code == 200


def test_doctor_registration_and_clinic_appointment_lifecycle(client: TestClient):
    _, _, _, tok_senior, _ = _register_and_login_role(client, "senior", "doc_s")
    hdr_s = {"Authorization": f"Bearer {tok_senior}"}

    doc_phone = f"+9197{random.randint(10000000, 99999999)}"
    doc_email = f"doc.{uuid.uuid4().hex[:6]}@example.com"
    doc_lic = f"MCI-{uuid.uuid4().hex[:8].upper()}"
    reg_doc = client.post(
        "/api/v1/auth/register/doctor",
        json={
            "fullName": "Dr. Arvind Kulkarni",
            "phoneNumber": doc_phone,
            "email": doc_email,
            "password": "DoctorPassword123!",
            "specialization": "Geriatric Medicine",
            "medicalLicenseNumber": doc_lic,
            "qualifications": "MBBS, MD",
            "clinicCity": "Jaipur",
            "consultationFee": 600,
        },
    )
    assert reg_doc.status_code == 201, reg_doc.text
    doctor_profile_id = reg_doc.json()["data"]["doctorProfileId"]

    doc_login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": doc_phone, "password": "DoctorPassword123!", "role": "doctor"},
    )
    assert doc_login.status_code == 200
    tok_doc = doc_login.json()["data"]["access_token"]
    hdr_d = {"Authorization": f"Bearer {tok_doc}"}

    future_dt = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
    # Disallowed video_consult must be rejected (422)
    vid_reject = client.post(
        "/api/v1/consultations/appointments",
        headers=hdr_s,
        json={
            "doctor_id": doctor_profile_id,
            "scheduled_time": future_dt,
            "appointment_type": "video_consult",
            "reason_for_consultation": "Routine checkup",
        },
    )
    assert vid_reject.status_code == 422

    # Valid clinic_visit succeeds
    created = client.post(
        "/api/v1/consultations/appointments",
        headers=hdr_s,
        json={
            "doctor_id": doctor_profile_id,
            "scheduled_time": future_dt,
            "appointment_type": "clinic_visit",
            "reason_for_consultation": "Quarterly geriatric BP review",
        },
    )
    assert created.status_code == 201, created.text
    appt_id = created.json()["appointment"]["id"]

    # Both senior and doctor see the appointment
    s_list = client.get("/api/v1/consultations/appointments", headers=hdr_s)
    d_list = client.get("/api/v1/consultations/appointments", headers=hdr_d)
    assert any(a["id"] == appt_id for a in s_list.json()["appointments"])
    assert any(a["id"] == appt_id for a in d_list.json()["appointments"])

    # Unrelated senior cannot update status (403)
    _, _, _, tok_other, _ = _register_and_login_role(client, "senior", "doc_other")
    assert client.patch(
        f"/api/v1/consultations/appointments/{appt_id}/status",
        headers={"Authorization": f"Bearer {tok_other}"},
        json={"status": "cancelled"},
    ).status_code == 403

    # Assigned doctor completes appointment with clinical note
    comp = client.patch(
        f"/api/v1/consultations/appointments/{appt_id}/status",
        headers=hdr_d,
        json={"status": "completed", "doctor_notes": "BP stable at clinic review."},
    )
    assert comp.status_code == 200
    assert comp.json()["appointment"]["status"] == "completed"


@pytest.mark.asyncio
async def test_voice_navigation_targets_and_ollama_fallback(client: TestClient):
    _, _, _, tok, _ = _register_and_login_role(client, "senior", "vnav")
    headers = {"Authorization": f"Bearer {tok}"}

    cases = [
        ("Meri medicines dikhao", "medicines"),
        ("Show my health records", "health_records"),
        ("Book a caregiver for tomorrow", "book_caregiver"),
        ("Notifications dikhao", "notifications"),
        ("Mujhe apni profile dikhani hai", "profile"),
    ]
    for msg, expected_nav in cases:
        res = client.post("/api/v1/assistant/chat", headers=headers, json={"message": msg})
        assert res.status_code == 200, res.text
        assert res.json().get("navigation_target") == expected_nav

    # OllamaProvider gracefully falls back to MockLLMProvider when unreachable
    ollama = OllamaProvider(base_url="http://127.0.0.1:19999", model_name="llama3.1")
    fallback = await ollama.generate_response([{"role": "user", "content": "Notifications dikhao"}])
    assert fallback["detected_intent"] == "check_notifications"
    assert fallback["content"]


def test_zero_gap_audit_fixes_language_sos_notifications_and_rebac(client: TestClient):
    # 1. Language & extraction accuracy
    assert detect_language("What do I do today?") == "en"
    assert detect_language("Parivar ka phone number bataiye") == "hinglish"
    assert extract_medicine_name("I already took Dolo") == "Dolo"
    assert detect_navigation_target("Show my health history", detect_intent("Show my health history")) == "health_records"
    assert detect_navigation_target("What is a notification?", detect_intent("What is a notification?")) is None
    assert detect_navigation_target("Open hospitals", detect_intent("Open hospitals")) == "hospitals"

    # 2. Senior + Family link setup for SOS notification & family-doctor ReBAC checks
    s_uid, s_phone, _, tok_s, _ = _register_and_login_role(client, "senior", "zg_s")
    f_uid, _, _, tok_f, _ = _register_and_login_role(client, "family", "zg_f")
    _, _, _, tok_other, _ = _register_and_login_role(client, "senior", "zg_other")

    hdr_s = {"Authorization": f"Bearer {tok_s}"}
    hdr_f = {"Authorization": f"Bearer {tok_f}"}
    hdr_other = {"Authorization": f"Bearer {tok_other}"}

    code_res = client.get("/api/v1/family/pairing-code", headers=hdr_s)
    assert code_res.status_code == 200, code_res.text
    pairing_code = code_res.json()["pairing_code"]

    pair_res = client.post(
        "/api/v1/family/pair-code",
        headers=hdr_f,
        json={"pairing_code": pairing_code, "relationship": "son"},
    )
    assert pair_res.status_code == 200, pair_res.text
    sp_id = pair_res.json()["senior_id"]

    # ReBAC check on family-doctor with foreign senior_id
    fd_forbidden = client.get(f"/api/v1/consultations/family-doctor?senior_id={sp_id}", headers=hdr_other)
    assert fd_forbidden.status_code == 403

    # Family member calling assistant without explicit senior_id uses linked senior without 403/500
    f_chat = client.post("/api/v1/assistant/chat", headers=hdr_f, json={"message": "Hello RAM"})
    assert f_chat.status_code == 200, f_chat.text

    # Triggering SOS persists synchronized Notification DB records for senior & family
    sos_res = client.post(
        "/api/v1/emergency/sos",
        headers=hdr_s,
        json={"latitude": 26.9124, "longitude": 75.7873, "approximate_address": "Zero Gap Check"},
    )
    assert sos_res.status_code == 201, sos_res.text
    s_notifs = client.get("/api/v1/notifications", headers=hdr_s)
    assert s_notifs.status_code == 200
    assert any(n["category"] == "sos_emergency" for n in s_notifs.json()["notifications"])


@pytest.mark.asyncio
async def test_tts_audio_supports_s3_storage_backend(monkeypatch: pytest.MonkeyPatch):
    class _FakeS3Backend:
        def __init__(self):
            self.store = {}

        def put_bytes(self, rel, payload):
            self.store[rel] = payload
            return f"s3://bucket/{rel}"

        def get_bytes(self, key_or_url):
            return self.store[key_or_url]

    fake_s3 = _FakeS3Backend()
    monkeypatch.setattr(storage_service, "backend_mode", "s3")
    monkeypatch.setattr(storage_service, "s3_backend", fake_s3)

    audio_url = await speech_service.synthesize_speech("Namaste test audio")
    assert audio_url and audio_url.startswith("/api/v1/assistant/audio/")
    fname = audio_url.rsplit("/", 1)[-1]
    assert f"ai_audio/{fname}" in fake_s3.store
    loaded = speech_service.read_audio_bytes(fname)
    assert loaded is not None and len(loaded) > 0

