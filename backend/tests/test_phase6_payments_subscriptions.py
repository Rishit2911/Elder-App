import uuid
from datetime import date, timedelta
import pytest
from starlette.testclient import TestClient
from unittest.mock import patch, AsyncMock, MagicMock

from app.main import app
from app.models.users import User, SeniorProfile
from app.models.payments import Subscription, SubscriptionPlan, Payment
from app.core.permissions import get_current_user, get_current_user_payload
from app.database.connection import get_db


def _payload_for(user: User) -> dict:
    return {"sub": str(user.id), "user_id": str(user.id), "role": user.role}


def make_test_user(role="senior"):
    user_id = uuid.uuid4()
    senior_prof = None
    if role == "senior":
        senior_prof = SeniorProfile(id=uuid.uuid4(), user_id=user_id, date_of_birth=date(1950, 1, 1))
    user = User(
        id=user_id,
        phone_number="+919876543210",
        email="test@seniorcare.local",
        role=role,
        is_active=True,
        is_verified=True
    )
    user.senior_profile = senior_prof
    return user


def test_get_subscription_plans(client: TestClient):
    mock_user = make_test_user(role="senior")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    try:
        res = client.get("/api/v1/subscriptions/plans")
        assert res.status_code == 200
        data = res.json()
        assert "plans" in data
        assert len(data["plans"]) >= 2
    finally:
        app.dependency_overrides.clear()


def test_get_current_subscription_none(client: TestClient):
    mock_user = make_test_user(role="senior")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    try:
        res = client.get("/api/v1/subscriptions/current")
        assert res.status_code == 200
        data = res.json()
        assert data["is_active"] is False
        assert data["status"] == "none"
    finally:
        app.dependency_overrides.clear()


def test_create_payment_order_mock_mode(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = AsyncMock()
    mock_db.add = MagicMock()
    plan_obj = SubscriptionPlan(
        id=uuid.uuid4(),
        plan_code="family_monthly",
        name="Family Care",
        description="Family plan",
        billing_interval="monthly",
        price_inr=1999.0,
        features_json=["SOS"],
        is_active=True,
    )
    mock_res = MagicMock()
    mock_res.scalars.return_value.first.return_value = plan_obj
    mock_db.execute.return_value = mock_res
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        payload = {
            "plan_code": "family_monthly",
            "amount_inr": 2358.82,
            "currency": "INR",
            "billing_interval": "monthly",
            "purpose": "subscription"
        }
        res = client.post("/api/v1/payments/create-order", json=payload)
        assert res.status_code == 200
        data = res.json()
        assert "gateway_order_id" in data
        assert data["amount_paise"] == 235882
        assert data["status"] == "created_unconfigured"
    finally:
        app.dependency_overrides.clear()


def _make_verify_mock_db(user_id: uuid.UUID, order_id: str, plan_code: str = "family_monthly", total_inr: float = 2358.82):
    mock_db = AsyncMock()
    mock_db.add = MagicMock()
    order_obj = Payment(
        id=uuid.uuid4(),
        user_id=user_id,
        amount=total_inr,
        currency="INR",
        gateway_provider="razorpay",
        gateway_order_id=order_id,
        status="created",
    )
    plan_obj = SubscriptionPlan(
        id=uuid.uuid4(),
        plan_code=plan_code,
        name="Family Care",
        description="Family plan",
        billing_interval="monthly",
        price_inr=1999.0,
        features_json=["SOS"],
        is_active=True,
    )
    r1 = MagicMock(); r1.scalars.return_value.first.return_value = order_obj
    r2 = MagicMock(); r2.scalars.return_value.first.return_value = None
    r3 = MagicMock(); r3.scalars.return_value.first.return_value = plan_obj
    mock_db.execute.side_effect = [r1, r2, r3]
    return mock_db


def test_verify_payment_dev_mode(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = _make_verify_mock_db(mock_user.id, "order_mock_12345")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        payload = {
            "razorpay_order_id": "order_mock_12345",
            "razorpay_payment_id": "pay_mock_67890",
            "razorpay_signature": "mock_sig",
            "plan_code": "family_monthly",
            "amount_inr": 2358.82,
            "billing_interval": "monthly"
        }
        res = client.post("/api/v1/payments/verify", json=payload)
        assert res.status_code == 200
        data = res.json()
        assert data["is_verified"] is False
        assert data["status"] == "pending_verification"
        mock_db.commit.assert_called_once()
    finally:
        app.dependency_overrides.clear()


def test_payment_history_empty(client: TestClient):
    mock_user = make_test_user(role="senior")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    try:
        res = client.get("/api/v1/payments/history")
        assert res.status_code == 200
        data = res.json()
        assert "transactions" in data
        assert "count" in data
    finally:
        app.dependency_overrides.clear()


def test_assistant_history_empty(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        with patch("app.api.v1.assistant.check_senior_rebac_access", new=AsyncMock(return_value=True)):
            res = client.get("/api/v1/assistant/history")
            assert res.status_code == 200
            data = res.json()
            assert "session_id" in data
            assert data["messages"] == []
            assert data["count"] == 0
    finally:
        app.dependency_overrides.clear()


def test_clear_assistant_history(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.all.return_value = []
    mock_db.execute.return_value = mock_res
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        with patch("app.api.v1.assistant.check_senior_rebac_access", new=AsyncMock(return_value=True)):
            res = client.request("DELETE", "/api/v1/assistant/history", json={})
            assert res.status_code == 200
            data = res.json()
            assert data["success"] is True
    finally:
        app.dependency_overrides.clear()


def test_verify_payment_legacy_gateway_aliases(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = _make_verify_mock_db(mock_user.id, "order_legacy_123")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        payload = {
            "gateway_order_id": "order_legacy_123",
            "gateway_payment_id": "pay_legacy_456",
            "gateway_signature": "mock_sig",
            "plan_code": "family_monthly",
        }
        res = client.post("/api/v1/payments/verify", json=payload)
        assert res.status_code == 200
        assert res.json()["status"] == "pending_verification"
    finally:
        app.dependency_overrides.clear()


def test_verify_payment_rejects_bad_signature(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = _make_verify_mock_db(mock_user.id, "order_123")
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_current_user_payload] = lambda: _payload_for(mock_user)
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        with patch("app.api.v1.payments.settings.RAZORPAY_KEY_SECRET", "test_secret_123"):
            payload = {
                "razorpay_order_id": "order_123",
                "razorpay_payment_id": "pay_456",
                "razorpay_signature": "invalid_signature",
                "plan_code": "family_monthly",
                "amount_inr": 2358.82,
            }
            res = client.post("/api/v1/payments/verify", json=payload)
            assert res.status_code == 422
    finally:
        app.dependency_overrides.clear()


def test_catalog_excludes_unsupported_services():
    from app.api.v1.payments import _CATALOG
    for plan in _CATALOG:
        joined = " ".join(plan["features"]).lower()
        assert "tele-consultation" not in joined
        assert "lab test home collection" not in joined


def test_quick_prompt_helpline_safe_intent():
    from app.services.ai_provider import detect_intent
    assert detect_intent("Emergency helpline numbers") == "family_contacts"
    assert detect_intent("कॉल परिवार (Call family)") == "family_contacts"
    assert detect_intent("Help me, severe chest pain!") == "emergency_distress"

