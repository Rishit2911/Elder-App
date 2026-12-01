import hashlib
import hmac
import random
import sys
import types
import uuid
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.payments import Payment, Subscription


def _register_and_login(client: TestClient, role: str = "senior"):
    phone = f"+9197{random.randint(10000000, 99999999)}"
    email = f"{role}.p6.{uuid.uuid4().hex[:6]}@example.com"
    password = "Phase6Password123!"
    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "fullName": f"Phase6 {role.title()}",
            "phoneNumber": phone,
            "email": email,
            "password": password,
            "dateOfBirth": "1953-03-10",
            "emergencyNotes": "None",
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
async def test_phase6_plans_server_pricing_gst_and_unconfigured_fail_closed(client: TestClient):
    user_id, token = _register_and_login(client)
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Fetch active plans from PostgreSQL
    plans_res = client.get("/api/v1/subscriptions/plans", headers=headers)
    assert plans_res.status_code == 200
    body = plans_res.json()
    assert body["source"] == "database"
    plans_by_code = {p["plan_code"]: p for p in body["plans"]}
    assert "care_plus_monthly" in plans_by_code
    care_plus = plans_by_code["care_plus_monthly"]
    assert care_plus["monthly_price_inr"] == 499.0
    assert care_plus["gst_rate"] == 0.18
    assert care_plus["monthly_total_with_gst_inr"] == 588.82

    # 2. Reject free plan checkout & tampered client price
    free_order = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "basic_free", "amount_inr": 100.0, "billing_interval": "monthly"},
        headers=headers,
    )
    assert free_order.status_code == 400

    tampered = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "care_plus_monthly", "amount_inr": 10.0, "billing_interval": "monthly"},
        headers=headers,
    )
    assert tampered.status_code == 400

    # 3. Valid order persists Payment(status='created') with canonical server total (including 18% GST)
    order_res = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "care_plus_monthly", "amount_inr": 588.82, "billing_interval": "monthly"},
        headers=headers,
    )
    assert order_res.status_code == 200
    order_data = order_res.json()
    assert order_data["total_amount_inr"] == 588.82
    assert order_data["gst_amount_inr"] == 89.82
    order_id = order_data["gateway_order_id"]

    # 4. Without live RAZORPAY_KEY_SECRET, verify MUST fail closed (NOT activate subscription)
    verify_res = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order_id,
            "razorpay_payment_id": f"pay_unverified_{uuid.uuid4().hex[:8]}",
            "razorpay_signature": "mock_sig",
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers,
    )
    assert verify_res.status_code == 200
    vdata = verify_res.json()
    assert vdata["is_verified"] is False
    assert vdata["status"] == "pending_verification"
    assert vdata["subscription_id"] is None

    # Confirm subscription is NOT active
    cur_res = client.get("/api/v1/subscriptions/current", headers=headers)
    assert cur_res.status_code == 200
    assert cur_res.json()["is_active"] is False
    assert cur_res.json()["status"] == "none"

    # Confirm PostgreSQL Payment record is pending_verification (not captured) and no Subscription created
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            pay = (
                await db.execute(select(Payment).where(Payment.gateway_order_id == order_id))
            ).scalars().first()
            assert pay is not None
            assert pay.user_id == user_id
            assert float(pay.amount) == 588.82
            assert pay.status == "pending_verification"

            subs = (
                await db.execute(select(Subscription).where(Subscription.user_id == user_id))
            ).scalars().all()
            assert len(subs) == 0
    finally:
        await eng.dispose()


@pytest.mark.asyncio
async def test_phase6_verified_hmac_activation_duplicate_prevention_renewal_and_cancellation(
    client: TestClient,
    monkeypatch: pytest.MonkeyPatch,
):
    test_secret = "test_razorpay_hmac_secret_123456"
    monkeypatch.setattr(settings, "RAZORPAY_KEY_ID", "rzp_test_unit_verified")
    monkeypatch.setattr(settings, "RAZORPAY_KEY_SECRET", test_secret)

    # Mock razorpay SDK so order.create returns deterministic gateway order IDs without network calls
    class _FakeOrderApi:
        def create(self, payload):
            return {"id": f"order_rzp_{uuid.uuid4().hex[:10]}", "amount": payload["amount"]}

    class _FakeClient:
        def __init__(self, auth=None):
            self.order = _FakeOrderApi()

    fake_rzp = types.ModuleType("razorpay")
    fake_rzp.Client = _FakeClient
    monkeypatch.setitem(sys.modules, "razorpay", fake_rzp)

    user_a_id, token_a = _register_and_login(client)
    _, token_b = _register_and_login(client)
    headers_a = {"Authorization": f"Bearer {token_a}"}
    headers_b = {"Authorization": f"Bearer {token_b}"}

    # 1. Create order for User A
    order1_res = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "care_plus_monthly", "amount_inr": 588.82, "billing_interval": "monthly"},
        headers=headers_a,
    )
    assert order1_res.status_code == 200
    assert order1_res.json()["razorpay_configured"] is True
    order1_id = order1_res.json()["gateway_order_id"]

    # 2. User B cannot verify User A's order (403)
    pay1_id = f"pay_rzp_{uuid.uuid4().hex[:10]}"
    sig1 = hmac.new(
        test_secret.encode("utf-8"),
        f"{order1_id}|{pay1_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    hijack = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order1_id,
            "razorpay_payment_id": pay1_id,
            "razorpay_signature": sig1,
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_b,
    )
    assert hijack.status_code == 403

    # 3. Tampered signature rejected (422) and marks order failed
    bad_sig_res = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order1_id,
            "razorpay_payment_id": pay1_id,
            "razorpay_signature": "bad_hmac_signature_value",
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_a,
    )
    assert bad_sig_res.status_code == 422

    # 4. Valid HMAC verification activates subscription & links payment
    ok_res = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order1_id,
            "razorpay_payment_id": pay1_id,
            "razorpay_signature": sig1,
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_a,
    )
    assert ok_res.status_code == 200
    ok_data = ok_res.json()
    assert ok_data["is_verified"] is True
    assert ok_data["status"] == "captured"
    sub_id = ok_data["subscription_id"]
    assert sub_id is not None

    # 5. Duplicate verification replay on same order_id rejected (409)
    dup_order = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order1_id,
            "razorpay_payment_id": pay1_id,
            "razorpay_signature": sig1,
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_a,
    )
    assert dup_order.status_code == 409

    # 6. Duplicate payment_id replay on a NEW order rejected (409)
    order2_res = client.post(
        "/api/v1/payments/create-order",
        json={"plan_code": "care_plus_monthly", "amount_inr": 588.82, "billing_interval": "monthly"},
        headers=headers_a,
    )
    assert order2_res.status_code == 200
    order2_id = order2_res.json()["gateway_order_id"]
    sig_replay = hmac.new(
        test_secret.encode("utf-8"),
        f"{order2_id}|{pay1_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    dup_pay = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order2_id,
            "razorpay_payment_id": pay1_id,
            "razorpay_signature": sig_replay,
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_a,
    )
    assert dup_pay.status_code == 409

    # 7. Genuine renewal payment extends end_date by 30 days
    pay2_id = f"pay_rzp_{uuid.uuid4().hex[:10]}"
    sig2 = hmac.new(
        test_secret.encode("utf-8"),
        f"{order2_id}|{pay2_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    renew_res = client.post(
        "/api/v1/payments/verify",
        json={
            "razorpay_order_id": order2_id,
            "razorpay_payment_id": pay2_id,
            "razorpay_signature": sig2,
            "plan_code": "care_plus_monthly",
            "amount_inr": 588.82,
            "billing_interval": "monthly",
        },
        headers=headers_a,
    )
    assert renew_res.status_code == 200
    assert renew_res.json()["subscription_id"] == sub_id

    # Verify /subscriptions/current + /payments/history + /subscriptions/auto-renew
    cur = client.get("/api/v1/subscriptions/current", headers=headers_a)
    assert cur.status_code == 200
    cur_data = cur.json()
    assert cur_data["is_active"] is True
    assert cur_data["plan_code"] == "care_plus_monthly"
    assert cur_data["plan_name"] == "SeniorCare Plus"
    assert cur_data["end_date"] == (date.today() + timedelta(days=60)).isoformat()

    hist = client.get("/api/v1/payments/history", headers=headers_a)
    assert hist.status_code == 200
    assert hist.json()["count"] == 2

    ar = client.post(
        "/api/v1/subscriptions/auto-renew",
        json={"subscription_id": sub_id, "auto_renew": False},
        headers=headers_a,
    )
    assert ar.status_code == 200
    assert ar.json()["auto_renew"] is False

    # 8. User B cannot cancel User A's subscription; User A cancels & repeat cancel fails (400)
    assert client.post("/api/v1/subscriptions/cancel", json={"subscription_id": sub_id}, headers=headers_b).status_code == 404
    cancel_ok = client.post("/api/v1/subscriptions/cancel", json={"subscription_id": sub_id}, headers=headers_a)
    assert cancel_ok.status_code == 200
    assert cancel_ok.json()["status"] == "cancelled"
    assert client.post("/api/v1/subscriptions/cancel", json={"subscription_id": sub_id}, headers=headers_a).status_code == 400

    # 9. Expiry check directly against PostgreSQL
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            db_sub = (await db.execute(select(Subscription).where(Subscription.id == uuid.UUID(sub_id)))).scalars().first()
            assert db_sub is not None and db_sub.status == "cancelled"
            db_sub.status = "active"
            db_sub.end_date = date.today() - timedelta(days=2)
            await db.commit()
    finally:
        await eng.dispose()

    expired_cur = client.get("/api/v1/subscriptions/current", headers=headers_a)
    assert expired_cur.status_code == 200
    assert expired_cur.json()["status"] == "expired"
    assert expired_cur.json()["is_active"] is False
