import uuid
from datetime import date, timedelta
import pytest
from starlette.testclient import TestClient
from unittest.mock import patch, AsyncMock, MagicMock

from app.main import app
from app.models.users import User, SeniorProfile
from app.models.payments import Subscription, SubscriptionPlan, Payment
from app.core.permissions import get_current_user
from app.database.connection import get_db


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


@pytest.fixture
def client():
    return TestClient(app)


def test_get_subscription_plans(client: TestClient):
    mock_user = make_test_user(role="senior")
    app.dependency_overrides[get_current_user] = lambda: mock_user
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
    app.dependency_overrides[get_current_user] = lambda: mock_user
    try:
        payload = {
            "plan_code": "family_monthly",
            "amount_inr": 1999.0,
            "currency": "INR",
            "billing_interval": "monthly",
            "purpose": "subscription"
        }
        res = client.post("/api/v1/payments/create-order", json=payload)
        assert res.status_code == 200
        data = res.json()
        assert "gateway_order_id" in data
        assert data["amount_paise"] == 199900
        assert data["status"] == "mock_created"
    finally:
        app.dependency_overrides.clear()


def test_verify_payment_dev_mode(client: TestClient):
    mock_user = make_test_user(role="senior")
    mock_db = AsyncMock()
    app.dependency_overrides[get_current_user] = lambda: mock_user
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        payload = {
            "razorpay_order_id": "order_mock_12345",
            "razorpay_payment_id": "pay_mock_67890",
            "razorpay_signature": "mock_sig",
            "plan_code": "family_monthly",
            "amount_inr": 1999.0,
            "billing_interval": "monthly"
        }
        res = client.post("/api/v1/payments/verify", json=payload)
        assert res.status_code == 200
        data = res.json()
        assert "is_verified" in data
        assert data["status"] == "pending_verification"
        mock_db.add.assert_called_once()
        mock_db.commit.assert_called_once()
    finally:
        app.dependency_overrides.clear()


def test_payment_history_empty(client: TestClient):
    mock_user = make_test_user(role="senior")
    app.dependency_overrides[get_current_user] = lambda: mock_user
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
    app.dependency_overrides[get_db] = lambda: mock_db
    try:
        with patch("app.api.v1.assistant.check_senior_rebac_access", new=AsyncMock(return_value=True)):
            res = client.request("DELETE", "/api/v1/assistant/history", json={})
            assert res.status_code == 200
            data = res.json()
            assert data["success"] is True
    finally:
        app.dependency_overrides.clear()
