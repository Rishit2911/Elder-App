import uuid
from datetime import date, datetime, time, timezone
from typing import AsyncGenerator
from unittest.mock import AsyncMock, MagicMock

import pytest
from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient

from app.api.v1.family import router as family_router
from app.api.v1.healthcare import router as healthcare_router
from app.core.permissions import check_senior_rebac_access, get_current_user_payload
from app.database.connection import get_db
from app.models.family import AccessPermission, FamilyRelationship
from app.models.healthcare import HealthDocumentRecord, Medicine, MedicineLog, MedicineSchedule
from app.models.users import SeniorProfile, User


# ==============================================================================
# 1. UNIT TESTS: check_senior_rebac_access
# ==============================================================================

@pytest.mark.asyncio
async def test_rebac_senior_own_records_allowed():
    """A senior citizen accessing their own records must be allowed."""
    senior_id = uuid.uuid4()
    mock_db = AsyncMock()

    # DB returns senior profile matching user_id
    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    mock_result = MagicMock()
    mock_result.scalars.return_value.first.return_value = mock_profile
    mock_db.execute.return_value = mock_result

    user = {"sub": str(senior_id), "role": "senior"}
    allowed = await check_senior_rebac_access(
        senior_id=senior_id,
        module="health_records",
        required_level="view_only",
        user=user,
        db=mock_db
    )
    assert allowed is True


@pytest.mark.asyncio
async def test_rebac_senior_accessing_other_senior_forbidden():
    """A senior citizen attempting to access another senior's records must be blocked with HTTP 403."""
    senior_a_id = uuid.uuid4()
    senior_b_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile_b = MagicMock(spec=SeniorProfile)
    mock_profile_b.id = senior_b_id
    mock_profile_b.user_id = senior_b_id

    mock_result = MagicMock()
    mock_result.scalars.return_value.first.return_value = mock_profile_b
    mock_db.execute.return_value = mock_result

    user_a = {"sub": str(senior_a_id), "role": "senior"}

    with pytest.raises(HTTPException) as exc_info:
        await check_senior_rebac_access(
            senior_id=senior_b_id,
            module="health_records",
            required_level="view_only",
            user=user_a,
            db=mock_db
        )
    assert exc_info.value.status_code == 403
    assert "another senior citizen" in exc_info.value.detail


@pytest.mark.asyncio
async def test_rebac_family_authorized_shared_records_allowed():
    """An authorized family member with active relationship and module permission must be allowed."""
    senior_id = uuid.uuid4()
    family_user_id = uuid.uuid4()
    mock_db = AsyncMock()

    # 1. Profile query
    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = uuid.uuid4()

    # 2. Relationship query with permissions
    mock_rel = MagicMock(spec=FamilyRelationship)
    mock_rel.status = "active"
    mock_perm = MagicMock(spec=AccessPermission)
    mock_perm.permission_module = "health_records"
    mock_perm.access_level = "view_only"
    mock_rel.permissions = [mock_perm]

    def mock_execute(stmt):
        res = MagicMock()
        # Distinguish by query target
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = mock_rel
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    family_user = {"sub": str(family_user_id), "role": "family_member"}
    allowed = await check_senior_rebac_access(
        senior_id=senior_id,
        module="health_records",
        required_level="view_only",
        user=family_user,
        db=mock_db
    )
    assert allowed is True


@pytest.mark.asyncio
async def test_rebac_family_unlinked_forbidden():
    """An unlinked family member attempting to access a senior's records must receive HTTP 403."""
    senior_id = uuid.uuid4()
    stranger_family_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = None  # No relationship
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    user = {"sub": str(stranger_family_id), "role": "family_member"}
    with pytest.raises(HTTPException) as exc_info:
        await check_senior_rebac_access(
            senior_id=senior_id,
            module="health_records",
            required_level="view_only",
            user=user,
            db=mock_db
        )
    assert exc_info.value.status_code == 403
    assert "No approved family relationship" in exc_info.value.detail


@pytest.mark.asyncio
async def test_rebac_family_revoked_relationship_forbidden():
    """A revoked or inactive family relationship must be rejected with HTTP 403."""
    senior_id = uuid.uuid4()
    family_user_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id

    mock_rel = MagicMock(spec=FamilyRelationship)
    mock_rel.status = "revoked"

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = mock_rel
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    user = {"sub": str(family_user_id), "role": "family_member"}
    with pytest.raises(HTTPException) as exc_info:
        await check_senior_rebac_access(
            senior_id=senior_id,
            module="health_records",
            required_level="view_only",
            user=user,
            db=mock_db
        )
    assert exc_info.value.status_code == 403
    assert "revoked" in exc_info.value.detail


@pytest.mark.asyncio
async def test_rebac_family_module_disabled_forbidden():
    """A family member accessing a module configured with access_level='none' must be blocked with HTTP 403."""
    senior_id = uuid.uuid4()
    family_user_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id

    mock_rel = MagicMock(spec=FamilyRelationship)
    mock_rel.status = "active"
    mock_perm = MagicMock(spec=AccessPermission)
    mock_perm.permission_module = "medicines"
    mock_perm.access_level = "none"
    mock_rel.permissions = [mock_perm]

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = mock_rel
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    user = {"sub": str(family_user_id), "role": "family_member"}
    with pytest.raises(HTTPException) as exc_info:
        await check_senior_rebac_access(
            senior_id=senior_id,
            module="medicines",
            required_level="view_only",
            user=user,
            db=mock_db
        )
    assert exc_info.value.status_code == 403
    assert "disabled" in exc_info.value.detail


@pytest.mark.asyncio
async def test_rebac_family_module_not_granted_forbidden():
    """When granular permissions are set but requested module is omitted, access must be blocked with HTTP 403."""
    senior_id = uuid.uuid4()
    family_user_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id

    mock_rel = MagicMock(spec=FamilyRelationship)
    mock_rel.status = "active"
    # Only emergency module granted
    mock_perm = MagicMock(spec=AccessPermission)
    mock_perm.permission_module = "emergency"
    mock_perm.access_level = "view_only"
    mock_rel.permissions = [mock_perm]

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = mock_rel
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    user = {"sub": str(family_user_id), "role": "family_member"}
    with pytest.raises(HTTPException) as exc_info:
        await check_senior_rebac_access(
            senior_id=senior_id,
            module="health_records",
            required_level="view_only",
            user=user,
            db=mock_db
        )
    assert exc_info.value.status_code == 403
    assert "not been granted" in exc_info.value.detail


# ==============================================================================
# 2. FASTAPI ENDPOINT TESTS: REBAC + MEDICINE SKIP & TAKE
# ==============================================================================

@pytest.fixture
def fast_app():
    """Build a lightweight FastAPI app mounting healthcare and family routers for isolated testing."""
    test_app = FastAPI()
    test_app.include_router(healthcare_router, prefix="/api/v1")
    test_app.include_router(family_router, prefix="/api/v1")
    return test_app


def test_endpoint_senior_accessing_other_senior_blocked(fast_app):
    """Calling GET /api/v1/healthcare/seniors/{id}/medicines with another senior's UUID must return 403."""
    senior_a_id = uuid.uuid4()
    senior_b_id = uuid.uuid4()

    mock_db = AsyncMock()
    mock_profile_b = MagicMock(spec=SeniorProfile)
    mock_profile_b.id = senior_b_id
    mock_profile_b.user_id = senior_b_id

    mock_res = MagicMock()
    mock_res.scalars.return_value.first.return_value = mock_profile_b
    mock_db.execute.return_value = mock_res

    async def override_get_db():
        yield mock_db

    fast_app.dependency_overrides[get_db] = override_get_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_a_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.get(f"/api/v1/healthcare/seniors/{senior_b_id}/medicines")
    assert response.status_code == 403
    assert "another senior citizen" in response.json()["detail"]


def test_endpoint_family_view_private_document_restricted(fast_app):
    """An authorized family member accessing a document with is_family_shared=False must receive HTTP 403."""
    senior_id = uuid.uuid4()
    doc_id = uuid.uuid4()
    family_user_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id

    mock_rel = MagicMock(spec=FamilyRelationship)
    mock_rel.status = "active"
    mock_perm = MagicMock(spec=AccessPermission)
    mock_perm.permission_module = "health_records"
    mock_perm.access_level = "view_only"
    mock_rel.permissions = [mock_perm]

    # Private document
    mock_doc = MagicMock(spec=HealthDocumentRecord)
    mock_doc.id = doc_id
    mock_doc.senior_id = senior_id
    mock_doc.is_family_shared = False
    mock_doc.key_points = '["Private checkup notes"]'

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "family_relationships" in stmt_str:
            res.scalars.return_value.first.return_value = mock_rel
        elif "health_document_records" in stmt_str:
            res.scalars.return_value.first.return_value = mock_doc
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(family_user_id),
        "role": "family_member"
    }

    client = TestClient(fast_app)
    response = client.get(f"/api/v1/healthcare/seniors/{senior_id}/documents/{doc_id}")
    assert response.status_code == 403
    assert "Private" in response.json()["detail"]


def test_endpoint_skip_medicine_success(fast_app):
    """
    POST /api/v1/healthcare/medicines/{id}/skip:
    - Must record MedicineLog with status='skipped'
    - Must NOT decrease remaining_quantity
    - Must return HTTP 200 with success status
    """
    senior_id = uuid.uuid4()
    med_id = uuid.uuid4()
    sched_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_sched = MagicMock(spec=MedicineSchedule)
    mock_sched.id = sched_id

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = med_id
    mock_med.senior_id = senior_id
    mock_med.name = "Amlodipine 5mg"
    mock_med.remaining_quantity = 25
    mock_med.schedules = [mock_sched]

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = None  # No duplicate log today
        elif "medicines" in stmt_str:
            res.scalars.return_value.first.return_value = mock_med
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    added_objects = []
    mock_db.add = MagicMock(side_effect=lambda obj: added_objects.append(obj))

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    payload = {
        "schedule_id": str(sched_id),
        "reason": "Feeling dizzy, doctor advised waiting"
    }
    response = client.post(f"/api/v1/healthcare/medicines/{med_id}/skip", json=payload)

    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "success"
    assert data["data"]["status"] == "skipped"
    assert data["data"]["remaining_quantity"] == 25  # Stock untouched!
    assert mock_med.remaining_quantity == 25         # Unchanged in DB model!

    # Verify MedicineLog was persisted via db.add
    saved_logs = [o for o in added_objects if isinstance(o, MedicineLog)]
    assert len(saved_logs) == 1
    assert saved_logs[0].status == "skipped"
    assert saved_logs[0].schedule_id == sched_id
    assert saved_logs[0].notes == "Feeling dizzy, doctor advised waiting"
    mock_db.commit.assert_called_once()


def test_endpoint_skip_medicine_duplicate_prevented(fast_app):
    """
    POST /api/v1/healthcare/medicines/{id}/skip:
    - Attempting to skip or take a dose that was already logged today returns HTTP 409 Conflict.
    """
    senior_id = uuid.uuid4()
    med_id = uuid.uuid4()
    sched_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_sched = MagicMock(spec=MedicineSchedule)
    mock_sched.id = sched_id

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = med_id
    mock_med.senior_id = senior_id
    mock_med.schedules = [mock_sched]

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    # Existing log found for today
    existing_log = MagicMock(spec=MedicineLog)
    existing_log.status = "skipped"

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = existing_log
        elif "medicines" in stmt_str:
            res.scalars.return_value.first.return_value = mock_med
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.post(f"/api/v1/healthcare/medicines/{med_id}/skip", json={"schedule_id": str(sched_id)})
    assert response.status_code == 409
    assert "already been recorded" in response.json()["detail"]


def test_endpoint_skip_medicine_invalid_medicine_id(fast_app):
    """Non-existent medicine ID must return HTTP 404."""
    mock_db = AsyncMock()
    mock_res = MagicMock()
    mock_res.scalars.return_value.first.return_value = None
    mock_db.execute.return_value = mock_res

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(uuid.uuid4()),
        "role": "senior"
    }

    client = TestClient(fast_app)
    non_existent_id = uuid.uuid4()
    response = client.post(f"/api/v1/healthcare/medicines/{non_existent_id}/skip", json={})
    assert response.status_code == 404
    assert "Medicine not found" in response.json()["detail"]


def test_endpoint_skip_medicine_mismatched_schedule_id(fast_app):
    """Passing a schedule_id that does not belong to the medicine returns HTTP 400."""
    senior_id = uuid.uuid4()
    med_id = uuid.uuid4()
    actual_sched_id = uuid.uuid4()
    alien_sched_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_sched = MagicMock(spec=MedicineSchedule)
    mock_sched.id = actual_sched_id

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = med_id
    mock_med.senior_id = senior_id
    mock_med.schedules = [mock_sched]

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicines" in stmt_str:
            res.scalars.return_value.first.return_value = mock_med
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.post(f"/api/v1/healthcare/medicines/{med_id}/skip", json={"schedule_id": str(alien_sched_id)})
    assert response.status_code == 400
    assert "Schedule ID does not belong" in response.json()["detail"]


def test_endpoint_persistent_medicine_logs_skip(fast_app):
    """
    POST /api/v1/healthcare/medicines/logs with status='skipped':
    - Persists log to database
    - Does not decrease medicine stock
    """
    senior_id = uuid.uuid4()
    sched_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = uuid.uuid4()
    mock_med.senior_id = senior_id
    mock_med.remaining_quantity = 15

    mock_sched = MagicMock(spec=MedicineSchedule)
    mock_sched.id = sched_id
    mock_sched.medicine = mock_med

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_schedules" in stmt_str:
            res.scalars.return_value.first.return_value = mock_sched
        elif "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = None
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    added = []
    mock_db.add = MagicMock(side_effect=lambda obj: added.append(obj))

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.post("/api/v1/healthcare/medicines/logs", json={
        "schedule_id": str(sched_id),
        "status": "skipped",
        "notes": "Fast morning"
    })

    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "success"
    assert data["logged_status"] == "skipped"
    assert data["remaining_quantity"] == 15
    assert mock_med.remaining_quantity == 15

    saved = [o for o in added if isinstance(o, MedicineLog)]
    assert len(saved) == 1
    assert saved[0].status == "skipped"


def test_endpoint_persistent_medicine_logs_take_decrements_stock(fast_app):
    """
    POST /api/v1/healthcare/medicines/logs with status='taken':
    - Persists log to database
    - Decrements medicine stock by 1
    """
    senior_id = uuid.uuid4()
    sched_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = uuid.uuid4()
    mock_med.senior_id = senior_id
    mock_med.remaining_quantity = 20

    mock_sched = MagicMock(spec=MedicineSchedule)
    mock_sched.id = sched_id
    mock_sched.medicine = mock_med

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_schedules" in stmt_str:
            res.scalars.return_value.first.return_value = mock_sched
        elif "medicine_logs" in stmt_str:
            res.scalars.return_value.first.return_value = None
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute
    mock_db.add = MagicMock()

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.post("/api/v1/healthcare/medicines/logs", json={
        "schedule_id": str(sched_id),
        "status": "taken",
        "notes": "Taken with warm milk"
    })

    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "success"
    assert data["logged_status"] == "taken"
    assert data["remaining_quantity"] == 19
    assert mock_med.remaining_quantity == 19


def test_endpoint_medicine_history_includes_skipped_dose(fast_app):
    """
    GET /api/v1/healthcare/seniors/{id}/medicines/history:
    - Verifies that skipped doses appear in medicine history with status='skipped'.
    """
    senior_id = uuid.uuid4()
    mock_db = AsyncMock()

    mock_profile = MagicMock(spec=SeniorProfile)
    mock_profile.id = senior_id
    mock_profile.user_id = senior_id

    mock_log = MagicMock(spec=MedicineLog)
    mock_log.id = uuid.uuid4()
    mock_log.status = "skipped"
    mock_log.logged_at = datetime.now(timezone.utc)
    mock_log.notes = "Skipped dose via app"

    mock_row = (mock_log, "Metformin", "500 mg")

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicine_logs" in stmt_str:
            res.all.return_value = [mock_row]
        else:
            res.scalars.return_value.first.return_value = mock_profile
        return res

    mock_db.execute.side_effect = mock_execute

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.get(f"/api/v1/healthcare/seniors/{senior_id}/medicines/history")

    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "success"
    assert len(data["history"]) == 1
    item = data["history"][0]
    assert item["medicine_name"] == "Metformin"
    assert item["status"] == "skipped"
    assert item["notes"] == "Skipped dose via app"


def test_endpoint_skip_medicine_unauthorized_senior_forbidden(fast_app):
    """
    POST /api/v1/healthcare/medicines/{id}/skip:
    - Attempting to skip another senior citizen's medicine returns HTTP 403 Forbidden.
    """
    senior_owner_id = uuid.uuid4()
    senior_attacker_id = uuid.uuid4()
    med_id = uuid.uuid4()

    mock_db = AsyncMock()

    mock_med = MagicMock(spec=Medicine)
    mock_med.id = med_id
    mock_med.senior_id = senior_owner_id
    mock_med.schedules = []

    mock_owner_profile = MagicMock(spec=SeniorProfile)
    mock_owner_profile.id = senior_owner_id
    mock_owner_profile.user_id = senior_owner_id

    def mock_execute(stmt):
        res = MagicMock()
        stmt_str = str(stmt)
        if "medicines" in stmt_str:
            res.scalars.return_value.first.return_value = mock_med
        else:
            res.scalars.return_value.first.return_value = mock_owner_profile
        return res

    mock_db.execute.side_effect = mock_execute

    fast_app.dependency_overrides[get_db] = lambda: mock_db
    fast_app.dependency_overrides[get_current_user_payload] = lambda: {
        "sub": str(senior_attacker_id),
        "role": "senior"
    }

    client = TestClient(fast_app)
    response = client.post(f"/api/v1/healthcare/medicines/{med_id}/skip", json={})
    assert response.status_code == 403
    assert "another senior citizen" in response.json()["detail"]
