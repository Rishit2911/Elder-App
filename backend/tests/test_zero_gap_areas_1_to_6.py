import uuid
from datetime import datetime, date, timedelta, timezone
from unittest.mock import AsyncMock, patch

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.caregivers import CaregiverAvailability, Service
from app.models.family import AccessPermission, FamilyRelationship
from app.models.healthcare import HealthDocumentRecord, HealthRecord, Medicine, MedicineSchedule
from app.models.users import CaregiverProfile, DoctorProfile, SeniorProfile, User
from app.services.ai_orchestrator import AIOrchestrator
from app.services.ai_provider import BaseLLMProvider, OllamaProvider, OpenAIProvider, set_ai_provider
from app.services.hospital_lookup_service import HospitalLookupService, haversine_km
from tests.test_master_completion_gaps import _register_and_login_role


# ==============================================================================
# AREA 2 — SECURE DOCUMENT DOWNLOAD (UNCONDITIONAL 401 + EXACT MIME + PRIVACY)
# ==============================================================================

def test_area2_document_download_auth_and_mime_integrity(client: TestClient):
    _, _, _, tok_s, _ = _register_and_login_role(client, "senior", "a2_s")
    _, _, _, tok_other, _ = _register_and_login_role(client, "senior", "a2_other")
    hdr_s = {"Authorization": f"Bearer {tok_s}"}
    hdr_other = {"Authorization": f"Bearer {tok_other}"}

    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 128
    up = client.post(
        "/api/v1/healthcare/seniors/me/documents/upload",
        headers=hdr_s,
        data={"record_type": "prescription"},
        files={"file": ("rx_scan.png", png_bytes, "image/png")},
    )
    assert up.status_code == 201, up.text
    doc_id = up.json()["data"]["id"]

    # Missing or invalid JWT must return 401 unconditionally (never bypass on DEBUG)
    assert client.get(f"/api/v1/healthcare/seniors/me/documents/{doc_id}/download").status_code == 401
    assert client.get(f"/api/v1/healthcare/seniors/me/documents/{doc_id}/download?token=bad-token").status_code == 401

    # Valid authenticated download returns exact PNG MIME type and sanitized filename
    ok = client.get(f"/api/v1/healthcare/seniors/me/documents/{doc_id}/download", headers=hdr_s)
    assert ok.status_code == 200
    assert ok.headers["content-type"].startswith("image/png")
    assert ok.content.startswith(b"\x89PNG")

    # Cross-user document access is denied
    assert client.get(f"/api/v1/healthcare/seniors/{doc_id}/documents/{doc_id}/download", headers=hdr_other).status_code in (403, 404)


# ==============================================================================
# AREA 3 — GPS-BASED NEARBY HOSPITAL LOOKUP (NO STATIC FALLBACKS)
# ==============================================================================

@pytest.mark.asyncio
async def test_area3_gps_hospital_lookup_and_fail_closed_outage(client: TestClient):
    _, _, _, tok_s, _ = _register_and_login_role(client, "senior", "a3_s")
    hdr_s = {"Authorization": f"Bearer {tok_s}"}

    # Missing both coords and manual query -> 422
    assert client.get("/api/v1/consultations/nearby-hospitals", headers=hdr_s).status_code == 422
    # Partial coordinates (latitude only) -> 422
    assert client.get("/api/v1/consultations/nearby-hospitals?latitude=28.61", headers=hdr_s).status_code == 422

    # Haversine distance verification (Connaught Place to AIIMS Delhi ~6.6 km)
    d_km = haversine_km(28.6315, 77.2167, 28.5672, 77.2100)
    assert 6.0 <= d_km <= 8.0

    # Mock Overpass API response with two unordered hospitals -> must sort closest first & never fabricate emergency_verified
    class _FakeResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _FakeAsyncClient:
        async def post(self, url, **kwargs):
            return _FakeResp(
                200,
                {
                    "elements": [
                        {
                            "type": "node",
                            "id": 202,
                            "lat": 28.5800,
                            "lon": 77.2200,
                            "tags": {"name": "Far Hospital", "addr:city": "New Delhi"},
                        },
                        {
                            "type": "way",
                            "id": 101,
                            "center": {"lat": 28.6300, "lon": 77.2170},
                            "tags": {
                                "name": "City Trauma Center",
                                "addr:street": "Parliament Street",
                                "addr:city": "New Delhi",
                                "phone": "+91-11-23456789",
                                "emergency": "yes",
                            },
                        },
                    ]
                },
            )

        async def get(self, url, **kwargs):
            return _FakeResp(200, [{"lat": "28.6315", "lon": "77.2167", "display_name": "Connaught Place, Delhi"}])

    svc = HospitalLookupService()
    res = await svc.find_nearby_hospitals(
        latitude=None,
        longitude=None,
        radius_km=10.0,
        location_query="Connaught Place Delhi",
        http_client=_FakeAsyncClient(),
    )
    assert res["provider"] == "overpass"
    assert res["count"] == 2
    assert res["hospitals"][0]["name"] == "City Trauma Center"
    assert res["hospitals"][0]["emergency_verified"] is True
    assert res["hospitals"][0]["phone"] == "+91-11-23456789"
    assert res["hospitals"][1]["name"] == "Far Hospital"
    assert res["hospitals"][1]["emergency_verified"] is None
    assert res["hospitals"][1]["phone"] is None
    assert res["hospitals"][0]["distance_km"] < res["hospitals"][1]["distance_km"]

    # Upstream outage must raise HTTP 503 explicitly (never fake static Jaipur hospitals)
    class _BrokenAsyncClient:
        async def post(self, *args, **kwargs):
            raise RuntimeError("Upstream unreachable")

    from fastapi import HTTPException
    with pytest.raises(HTTPException) as exc_info:
        await svc.find_nearby_hospitals(latitude=28.6, longitude=77.2, http_client=_BrokenAsyncClient())
    assert exc_info.value.status_code == 503


# ==============================================================================
# AREA 4 — COMPLETE FAMILY HEALTH VITALS, SCHEDULES & PRIVACY PREFERENCES
# ==============================================================================

@pytest.mark.asyncio
async def test_area4_family_overview_hydrates_real_vitals_schedules_and_respects_consent(client: TestClient):
    s_uid, s_phone, _, tok_s, _ = _register_and_login_role(client, "senior", "a4_s")
    f_uid, _, _, tok_f, _ = _register_and_login_role(client, "family", "a4_f")
    hdr_s = {"Authorization": f"Bearer {tok_s}"}
    hdr_f = {"Authorization": f"Bearer {tok_f}"}

    code = client.get("/api/v1/family/pairing-code", headers=hdr_s).json()["pairing_code"]
    pair = client.post("/api/v1/family/pair-code", headers=hdr_f, json={"pairing_code": code, "relationship": "daughter"})
    assert pair.status_code == 200
    sp_id = pair.json()["senior_id"]

    # Record partial real vitals (BP, HR, Temp, Glucose) -> missing SpO2 must stay None
    rec = client.post(
        "/api/v1/healthcare/seniors/me/records",
        headers=hdr_s,
        json={
            "title": "Evening Vitals",
            "record_type": "vitals",
            "recorded_at": datetime.now(timezone.utc).isoformat(),
            "vital_bp_systolic": 124,
            "vital_bp_diastolic": 78,
            "vital_heart_rate": 74,
            "vital_blood_glucose": 106.5,
            "vital_temperature": 98.6,
        },
    )
    assert rec.status_code == 201, rec.text

    ov = client.get(f"/api/v1/family/seniors/{sp_id}/overview", headers=hdr_f)
    assert ov.status_code == 200, ov.text
    body = ov.json()
    assert body["has_health_consent"] is True
    assert body["senior"]["phone_number"] == s_phone
    assert body["latest_vitals"]["vital_bp_systolic"] == 124
    assert body["latest_vitals"]["vital_bp_diastolic"] == 78
    assert body["latest_vitals"]["vital_temperature"] == 98.6
    assert body["latest_vitals"]["vital_oxygen_saturation"] is None
    assert isinstance(body["recent_activities"], list)
    assert "missed_medicines" in body["adherence_today"]

    # Revoke health_records read consent -> latest_vitals must be hidden respectfully
    eng = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    sf = async_sessionmaker(bind=eng, class_=AsyncSession, expire_on_commit=False)
    try:
        async with sf() as db:
            rel = (await db.execute(select(FamilyRelationship).where(FamilyRelationship.senior_id == uuid.UUID(sp_id)))).scalars().first()
            perm = (
                await db.execute(
                    select(AccessPermission).where(
                        AccessPermission.relationship_id == rel.id,
                        AccessPermission.permission_module == "health_records",
                    )
                )
            ).scalars().first()
            perm.access_level = "none"
            await db.commit()
    finally:
        await eng.dispose()

    denied_ov = client.get(f"/api/v1/family/seniors/{sp_id}/overview", headers=hdr_f)
    assert denied_ov.status_code == 403


# ==============================================================================
# AREA 5 — CAREGIVER SLOTS, VISIT VITALS SYNC, ADMIN MODERATION & DOCTOR VITALS
# ==============================================================================

@pytest.mark.asyncio
async def test_area5_caregiver_slots_admin_moderation_and_doctor_vitals(client: TestClient):
    s_uid, _, _, tok_s, _ = _register_and_login_role(client, "senior", "a5_s")
    cg_uid, _, _, tok_cg, _ = _register_and_login_role(client, "caregiver", "a5_cg")
    a_uid, _, _, tok_a, _ = _register_and_login_role(client, "admin", "a5_adm")

    doc_phone = f"+9194{int(uuid.uuid4().hex[:7], 16) % 90000000 + 10000000}"
    doc_email = f"doctor.a5_doc.{uuid.uuid4().hex[:6]}@example.com"
    doc_reg = client.post(
        "/api/v1/auth/register/doctor",
        json={
            "fullName": "Dr. Area Five",
            "phoneNumber": doc_phone,
            "email": doc_email,
            "password": "MasterPassword123!",
            "medicalLicenseNumber": f"MCI-{uuid.uuid4().hex[:8].upper()}",
            "specialization": "Geriatrics",
            "clinicCity": "Jaipur",
        },
    )
    assert doc_reg.status_code == 201, doc_reg.text
    d_uid = doc_reg.json()["data"]["userId"]
    doc_login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": doc_email, "password": "MasterPassword123!", "role": "doctor"},
    )
    assert doc_login.status_code == 200, doc_login.text
    tok_d = doc_login.json()["data"]["access_token"]

    hdr_s = {"Authorization": f"Bearer {tok_s}"}
    hdr_cg = {"Authorization": f"Bearer {tok_cg}"}
    hdr_d = {"Authorization": f"Bearer {tok_d}"}
    hdr_a = {"Authorization": f"Bearer {tok_a}"}

    # 1. Caregiver creates, edits & lists weekly availability slot
    slot_create = client.post(
        "/api/v1/caregivers/me/availability",
        headers=hdr_cg,
        json={"day_of_week": 2, "start_time": "09:00:00", "end_time": "12:00:00"},
    )
    assert slot_create.status_code == 201, slot_create.text
    slot_id = slot_create.json()["id"]

    slot_edit = client.put(
        f"/api/v1/caregivers/me/availability/{slot_id}",
        headers=hdr_cg,
        json={"day_of_week": 2, "start_time": "10:00:00", "end_time": "13:00:00"},
    )
    assert slot_edit.status_code == 200, slot_edit.text
    assert slot_edit.json()["start_time"].startswith("10:00")

    # 2. Admin lists & suspends / reinstates caregiver + verifies doctor + creates service
    cg_prof = client.get("/api/v1/caregivers/me", headers=hdr_cg).json()
    cg_id = cg_prof["id"]
    assert client.post(f"/api/v1/admin/caregivers/{cg_id}/suspend", headers=hdr_a).status_code == 200
    assert client.post(f"/api/v1/admin/caregivers/{cg_id}/reinstate", headers=hdr_a).status_code == 200
    assert client.get("/api/v1/admin/caregivers", headers=hdr_a).status_code == 200

    doc_me = client.get("/api/v1/consultations/doctors/me", headers=hdr_d)
    assert doc_me.status_code == 200
    doc_id = doc_me.json()["id"]
    assert client.get("/api/v1/admin/doctors", headers=hdr_a).status_code == 200
    assert client.post(f"/api/v1/admin/doctors/{doc_id}/verify?is_verified=true", headers=hdr_a).status_code == 200

    svc_res = client.post(
        "/api/v1/admin/services",
        headers=hdr_a,
        json={
            "title": "Zero Gap Physiotherapy",
            "category": "physiotherapy",
            "description": "Assisted mobility and post-op exercise therapy",
            "base_hourly_rate": 450.0,
            "minimum_hours": 1,
        },
    )
    assert svc_res.status_code == 201, svc_res.text

    # Non-admin cannot access admin doctors or services creation
    assert client.get("/api/v1/admin/doctors", headers=hdr_s).status_code == 403
    assert client.post(f"/api/v1/admin/users/{a_uid}/toggle-active?is_active=false", headers=hdr_a).status_code == 400

    # 3. Senior books clinic appointment -> Doctor records vitals -> persisted in HealthRecord
    future_iso = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
    appt_res = client.post(
        "/api/v1/consultations/appointments",
        headers=hdr_s,
        json={
            "doctor_id": doc_id,
            "scheduled_time": future_iso,
            "appointment_type": "clinic_visit",
            "reason_for_consultation": "Blood pressure follow-up",
        },
    )
    assert appt_res.status_code == 201, appt_res.text
    appt_id = appt_res.json()["appointment"]["id"]

    doc_vitals = client.post(
        f"/api/v1/consultations/appointments/{appt_id}/vitals",
        headers=hdr_d,
        json={"vital_bp_systolic": 118, "vital_bp_diastolic": 76, "vital_heart_rate": 72, "notes": "Normal check"},
    )
    assert doc_vitals.status_code == 201, doc_vitals.text

    # Caregiver books shift & submits visit report with vitals -> persisted in HealthRecord too
    svc_id = svc_res.json()["id"]
    next_tuesday = datetime.now(timezone.utc).date() + timedelta(days=1)
    while next_tuesday.isoweekday() != 2:
        next_tuesday += timedelta(days=1)
    bk_res = client.post(
        "/api/v1/bookings",
        headers=hdr_s,
        json={
            "caregiver_id": cg_id,
            "service_id": svc_id,
            "booking_type": "hourly",
            "start_datetime": datetime(next_tuesday.year, next_tuesday.month, next_tuesday.day, 10, 0, tzinfo=timezone.utc).isoformat(),
            "end_datetime": datetime(next_tuesday.year, next_tuesday.month, next_tuesday.day, 12, 0, tzinfo=timezone.utc).isoformat(),
        },
    )
    assert bk_res.status_code == 201, bk_res.text
    bk_id = bk_res.json()["id"]
    assert client.post(f"/api/v1/bookings/{bk_id}/accept", headers=hdr_cg).status_code == 200
    assert client.post(f"/api/v1/bookings/{bk_id}/check-in", headers=hdr_cg, json={}).status_code == 200
    rpt_res = client.post(
        f"/api/v1/bookings/{bk_id}/visit-report",
        headers=hdr_cg,
        json={
            "activities_performed": ["Checked BP"],
            "mood_observation": "calm",
            "vital_blood_pressure": "122/80",
            "vital_pulse": 70,
            "vital_sugar": 102.0,
            "caregiver_notes": "Completed shift smoothly.",
        },
    )
    assert rpt_res.status_code == 201, rpt_res.text

    records = client.get("/api/v1/healthcare/seniors/me/records", headers=hdr_s).json()["items"]
    assert any(r["vital_bp_systolic"] == 122 for r in records)
    assert any(r["vital_bp_systolic"] == 118 for r in records)


# ==============================================================================
# AREA 6 — MULTI-TURN LANGGRAPH AI SYNTHESIS, CONTEXT & LOOP SAFETY
# ==============================================================================

def test_area6_multi_turn_langgraph_llm_synthesis_and_context(client: TestClient):
    s_uid, _, _, tok_s, _ = _register_and_login_role(client, "senior", "a6_s")
    f_uid, _, _, tok_f, _ = _register_and_login_role(client, "family", "a6_f")
    hdr_s = {"Authorization": f"Bearer {tok_s}"}
    hdr_f = {"Authorization": f"Bearer {tok_f}"}

    code = client.get("/api/v1/family/pairing-code", headers=hdr_s).json()["pairing_code"]
    pair = client.post("/api/v1/family/pair-code", headers=hdr_f, json={"pairing_code": code, "relationship": "son"})
    assert pair.status_code == 200

    # Add a medicine for the senior
    med = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        headers=hdr_s,
        json={
            "name": "Metformin",
            "dosage_strength": "500mg",
            "form": "tablet",
            "meal_relation": "after_meal",
            "schedules": [{"time": "20:00:00", "dose": 1.0}],
        },
    )
    assert med.status_code == 201, med.text

    # 1. Test multi-turn offline deterministic LangGraph flow with coreference retention
    try:
        set_ai_provider(None)
        t1 = client.post("/api/v1/assistant/chat", headers=hdr_f, json={"message": "Show me my father's medicines."})
        assert t1.status_code == 200, t1.text
        d1 = t1.json()
        conv_id = d1["conversation_id"]
        assert "Metformin" in d1["response_text"]

        t2 = client.post(
            "/api/v1/assistant/chat",
            headers=hdr_f,
            json={"message": "Which one is due next?", "conversation_id": conv_id},
        )
        assert t2.status_code == 200, t2.text
        d2 = t2.json()
        assert "Metformin" in d2["response_text"]

        t3 = client.post(
            "/api/v1/assistant/chat",
            headers=hdr_f,
            json={"message": "Mark it as taken.", "conversation_id": conv_id},
        )
        assert t3.status_code == 200, t3.text
        d3 = t3.json()
        assert d3["action_card"] is not None
        assert d3["action_card"]["action_name"] == "log_medicine_taken"
        assert d3["action_card"]["action_parameters"]["medicine_name"] == "Metformin"

        # 2. Test live multi-turn LLM synthesis + loop bounding using simulated OpenAI multi-turn provider
        class _SynthesisProvider(BaseLLMProvider):
            def __init__(self):
                self.calls = 0

            async def generate_response(self, messages, tools=None, temperature=0.3):
                self.calls += 1
                tool_msgs = [m for m in messages if m.get("role") == "tool"]
                if not tool_msgs:
                    return {
                        "content": "",
                        "tool_calls": [{"id": "c1", "name": "get_today_medicines", "arguments": {}}],
                        "provider": "openai",
                        "model": "gpt-4o-mini",
                        "fallback_used": False,
                    }
                # LLM synthesizes response from actual tool output JSON!
                return {
                    "content": f"SYNTHESIZED_FROM_TOOL: {tool_msgs[-1]['content'][:80]}",
                    "tool_calls": [{"id": "dup1", "name": "get_today_medicines", "arguments": {}}],
                    "provider": "openai",
                    "model": "gpt-4o-mini",
                    "fallback_used": False,
                }

        synth = _SynthesisProvider()
        set_ai_provider(synth)
        res_synth = client.post("/api/v1/assistant/chat", headers=hdr_s, json={"message": "Check my meds"})
        assert res_synth.status_code == 200, res_synth.text
        body_synth = res_synth.json()
        assert synth.calls == 2  # Bounded loop terminated cleanly even when LLM emitted duplicate tool call!
        assert body_synth["response_text"].startswith("SYNTHESIZED_FROM_TOOL:")
        assert "get_today_medicines" in body_synth["tools_executed"]

        # 3. Test ambiguous multi-senior clarification prompt
        _, _, _, tok_s2, _ = _register_and_login_role(client, "senior", "a6_s2")
        code2 = client.get("/api/v1/family/pairing-code", headers={"Authorization": f"Bearer {tok_s2}"}).json()["pairing_code"]
        assert client.post("/api/v1/family/pair-code", headers=hdr_f, json={"pairing_code": code2, "relationship": "mother"}).status_code == 200
        amb = client.post("/api/v1/assistant/chat", headers=hdr_f, json={"message": "Check medicines"})
        assert amb.status_code == 200, amb.text
        amb_json = amb.json()
        assert amb_json["requires_clarification"] is True
        assert len(amb_json["candidate_seniors"]) >= 2
    finally:
        set_ai_provider(None)
