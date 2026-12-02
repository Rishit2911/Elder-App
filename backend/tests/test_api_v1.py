import random
import uuid
from fastapi.testclient import TestClient


def test_senior_registration(client: TestClient):
    unique_phone = f"+91987{random.randint(1000000, 9999999)}"
    payload = {
        "phone_number": unique_phone,
        "full_name": "Ramesh Sharma",
        "preferred_name": "दादाजी",
        "date_of_birth": "1952-08-15",
        "gender": "male",
        "address": "402, Shanti Niketan",
        "city": "Jaipur",
        "postal_code": "302006",
        "primary_language": "hi"
    }
    response = client.post("/api/v1/auth/register/senior", json=payload)
    assert response.status_code == 201
    data = response.json()
    assert data["success"] is True
    assert data["data"]["role"] == "senior"


def test_auth_login(client: TestClient):
    unique_phone = f"+91986{random.randint(1000000, 9999999)}"
    client.post("/api/v1/auth/register", json={
        "fullName": "Login Test Senior",
        "phoneNumber": unique_phone,
        "password": "ValidPassword123!",
        "role": "senior"
    })

    payload = {
        "emailOrPhone": unique_phone,
        "password": "ValidPassword123!"
    }
    response = client.post("/api/v1/auth/login", json=payload)
    assert response.status_code == 200
    data = response.json()
    assert data["success"] is True
    assert "access_token" in data["data"]
    assert data["data"]["user"]["role"] == "senior"


def test_dashboard_summary(client: TestClient):
    from datetime import datetime, timezone

    unique_phone = f"+91985{random.randint(1000000, 9999999)}"
    client.post("/api/v1/auth/register", json={
        "fullName": "Dashboard Senior",
        "phoneNumber": unique_phone,
        "password": "ValidPassword123!",
        "role": "senior"
    })
    login_res = client.post("/api/v1/auth/login", json={
        "emailOrPhone": unique_phone,
        "password": "ValidPassword123!"
    })
    assert login_res.status_code == 200
    token = login_res.json()["data"]["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    senior_id = "me"

    # Empty state: no hardcoded Ramesh Sharma / Morning Vitals placeholder
    empty_res = client.get(
        f"/api/v1/healthcare/seniors/{senior_id}/dashboard-summary",
        headers=headers
    )
    assert empty_res.status_code == 200
    empty_data = empty_res.json()
    assert empty_data["senior_name"] == "Dashboard Senior"
    assert empty_data["greeting"] == "नमस्ते दादाजी"
    assert empty_data["next_medicine"] is None
    assert empty_data["recent_vitals"] is None

    # Populate real medicine schedule & real persisted HealthRecord
    add_med = client.post(
        f"/api/v1/healthcare/seniors/{senior_id}/medicines",
        headers=headers,
        json={
            "name": "Losartan",
            "dosage_strength": "50 mg",
            "form": "tablet",
            "meal_relation": "after_breakfast",
            "schedules": [{"time": "08:30:00", "dose": 1.0}],
            "total_quantity": 30,
            "remaining_quantity": 30,
        },
    )
    assert add_med.status_code == 201
    rec_res = client.post(
        f"/api/v1/healthcare/seniors/{senior_id}/records",
        headers=headers,
        json={
            "title": "Dashboard Check Vitals",
            "record_type": "vitals",
            "recorded_at": datetime.now(timezone.utc).isoformat(),
            "vital_bp_systolic": 126,
            "vital_bp_diastolic": 82,
            "vital_blood_glucose": 108.0,
            "vital_heart_rate": 74,
        }
    )
    assert rec_res.status_code == 201

    response = client.get(
        f"/api/v1/healthcare/seniors/{senior_id}/dashboard-summary",
        headers=headers
    )
    assert response.status_code == 200
    data = response.json()
    assert data["senior_name"] == "Dashboard Senior"
    assert data["next_medicine"] is not None
    assert data["recent_vitals"]["blood_pressure"] == "126/82 mmHg"


def test_emergency_sos(client: TestClient):
    unique_phone = f"+91984{random.randint(1000000, 9999999)}"
    client.post("/api/v1/auth/register", json={
        "fullName": "SOS Senior",
        "phoneNumber": unique_phone,
        "password": "ValidPassword123!",
        "role": "senior"
    })
    login_res = client.post("/api/v1/auth/login", json={
        "emailOrPhone": unique_phone,
        "password": "ValidPassword123!"
    })
    assert login_res.status_code == 200
    token = login_res.json()["data"]["access_token"]

    payload = {
        "latitude": 26.9124,
        "longitude": 75.7873,
        "trigger_source": "in_app_button",
        "approximate_address": "Civil Lines, Jaipur",
        "battery_level_percent": 88
    }
    response = client.post(
        "/api/v1/emergency/sos",
        json=payload,
        headers={"Authorization": f"Bearer {token}"}
    )
    assert response.status_code == 201
    data = response.json()
    assert data["status"] == "active"
    assert isinstance(data["notified_contacts_count"], int)
    assert data["notified_contacts_count"] >= 0


def test_assistant_chat(client: TestClient):
    unique_phone = f"+91983{random.randint(1000000, 9999999)}"
    client.post("/api/v1/auth/register", json={
        "fullName": "Assistant Senior",
        "phoneNumber": unique_phone,
        "password": "ValidPassword123!",
        "role": "senior"
    })
    login_res = client.post("/api/v1/auth/login", json={
        "emailOrPhone": unique_phone,
        "password": "ValidPassword123!"
    })
    assert login_res.status_code == 200
    token = login_res.json()["data"]["access_token"]

    payload = {"message": "मेरी दवाई कब है?", "language": "hi"}
    response = client.post(
        "/api/v1/assistant/chat",
        json=payload,
        headers={"Authorization": f"Bearer {token}"}
    )
    assert response.status_code == 200
    data = response.json()
    assert "response_text" in data
    assert data["detected_intent"] == "medicine_schedule_query"
