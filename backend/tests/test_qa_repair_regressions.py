import hashlib
import hmac
import random
import uuid
from datetime import date, datetime, time, timedelta, timezone
from unittest.mock import patch

import asyncpg
import pytest
from fastapi.testclient import TestClient

from app.core.config import settings
from app.core.security import create_access_token, hash_password
from app.main import app


def _pg_url() -> str:
    return settings.DATABASE_URL.replace("+asyncpg", "")


async def _exec_sql(fn):
    conn = await asyncpg.connect(_pg_url())
    try:
        return await fn(conn)
    finally:
        await conn.close()


def _run_async(coro):
    import asyncio
    return asyncio.run(coro)


async def _seed_user_in_db(role: str, phone: str, full_name: str, password: str = "Pass@12345") -> dict:
    async def _do(conn):
        uid = uuid.uuid4()
        pw_hash = hash_password(password)
        await conn.execute(
            """
            INSERT INTO users (id, phone_number, email, hashed_password, role, is_active, is_verified, created_at, updated_at)
            VALUES ($1, $2, $3, $4, $5, true, true, NOW(), NOW())
            """,
            uid,
            phone,
            f"qa_{uid.hex[:8]}@seniorcare.test",
            pw_hash,
            role,
        )
        profile_id = None
        if role == "senior":
            profile_id = uuid.uuid4()
            await conn.execute(
                """
                INSERT INTO senior_profiles
                    (id, user_id, full_name, preferred_name, date_of_birth, gender, address, city, postal_code, primary_language, created_at, updated_at)
                VALUES ($1, $2, $3, $4, $5, 'male', '10 QA Marg', 'Jaipur', '302006', 'hi', NOW(), NOW())
                """,
                profile_id,
                uid,
                full_name,
                full_name,
                date(1952, 5, 10),
            )
        elif role in ("family", "family_member"):
            profile_id = uuid.uuid4()
            await conn.execute(
                """
                INSERT INTO family_profiles (id, user_id, full_name, relationship_description, created_at, updated_at)
                VALUES ($1, $2, $3, 'Son', NOW(), NOW())
                """,
                profile_id,
                uid,
                full_name,
            )
        elif role == "caregiver":
            profile_id = uuid.uuid4()
            await conn.execute(
                """
                INSERT INTO caregiver_profiles
                    (id, user_id, full_name, gender, hourly_rate, experience_years, verification_status, police_clearance_verified, medical_training_verified, rating_average, total_reviews, is_available_for_hire, service_city, created_at, updated_at)
                VALUES ($1, $2, $3, 'female', 300.00, 5, 'under_review', false, false, 0.00, 0, false, 'Jaipur', NOW(), NOW())
                """,
                profile_id,
                uid,
                full_name,
            )
        return {"user_id": uid, "profile_id": profile_id, "phone": phone, "role": role}

    return await _exec_sql(_do)


async def _cleanup_users_in_db(user_ids: list[uuid.UUID], service_ids: list[uuid.UUID] | None = None):
    async def _do(conn):
        stray_ids = [
            r["id"]
            for r in await conn.fetch("SELECT id FROM users WHERE email LIKE 'qa_%@seniorcare.test'")
        ]
        target_uids = list({*(user_ids or []), *stray_ids})
        if target_uids:
            senior_ids = [
                r["id"]
                for r in await conn.fetch("SELECT id FROM senior_profiles WHERE user_id = ANY($1::uuid[])", target_uids)
            ]
            cg_ids = [
                r["id"]
                for r in await conn.fetch("SELECT id FROM caregiver_profiles WHERE user_id = ANY($1::uuid[])", target_uids)
            ]
            booking_ids = []
            if senior_ids or cg_ids:
                booking_ids = [
                    r["id"]
                    for r in await conn.fetch(
                        "SELECT id FROM bookings WHERE senior_id = ANY($1::uuid[]) OR caregiver_id = ANY($2::uuid[]) OR booked_by_user_id = ANY($3::uuid[])",
                        senior_ids or [uuid.UUID(int=0)],
                        cg_ids or [uuid.UUID(int=0)],
                        target_uids,
                    )
                ]
            if booking_ids:
                await conn.execute("DELETE FROM payments WHERE booking_id = ANY($1::uuid[])", booking_ids)
                await conn.execute("DELETE FROM reviews WHERE booking_id = ANY($1::uuid[])", booking_ids)
                await conn.execute("DELETE FROM marketplace_disputes WHERE booking_id = ANY($1::uuid[])", booking_ids)
                await conn.execute("DELETE FROM caregiver_visit_reports WHERE booking_id = ANY($1::uuid[])", booking_ids)
                await conn.execute("DELETE FROM booking_status_history WHERE booking_id = ANY($1::uuid[])", booking_ids)
                await conn.execute("DELETE FROM bookings WHERE id = ANY($1::uuid[])", booking_ids)

            await conn.execute("DELETE FROM payments WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM subscriptions WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM reviews WHERE reviewer_user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM audit_logs WHERE actor_user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM activity_logs WHERE actor_user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM notifications WHERE user_id = ANY($1::uuid[])", target_uids)
            if senior_ids:
                await conn.execute("DELETE FROM activity_logs WHERE senior_id = ANY($1::uuid[])", senior_ids)
                await conn.execute("DELETE FROM health_records WHERE senior_id = ANY($1::uuid[])", senior_ids)
                await conn.execute("DELETE FROM sos_events WHERE senior_id = ANY($1::uuid[])", senior_ids)
                await conn.execute("DELETE FROM family_relationships WHERE senior_id = ANY($1::uuid[])", senior_ids)
                await conn.execute("DELETE FROM senior_profiles WHERE id = ANY($1::uuid[])", senior_ids)
            if cg_ids:
                await conn.execute("DELETE FROM caregiver_availability WHERE caregiver_id = ANY($1::uuid[])", cg_ids)
                await conn.execute("DELETE FROM caregiver_profiles WHERE id = ANY($1::uuid[])", cg_ids)
            await conn.execute("DELETE FROM family_relationships WHERE family_user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM family_profiles WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM refresh_tokens WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM login_sessions WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM devices WHERE user_id = ANY($1::uuid[])", target_uids)
            await conn.execute("DELETE FROM users WHERE id = ANY($1::uuid[])", target_uids)
        if service_ids:
            await conn.execute("DELETE FROM services WHERE id = ANY($1::uuid[])", service_ids)

    await _exec_sql(_do)


def _auth_header(user_id: uuid.UUID, role: str, expired: bool = False) -> dict[str, str]:
    delta = timedelta(seconds=-30) if expired else timedelta(minutes=30)
    token = create_access_token(str(user_id), role, expires_delta=delta)
    return {"Authorization": f"Bearer {token}"}


def test_auth_jwt_role_boundaries_and_refresh_reuse(client: TestClient):
    created_users: list[uuid.UUID] = []
    phone = f"+9195{random.randint(10000000, 99999999)}"
    try:
        # 1. Unauthenticated / invalid / expired tokens must return 401
        assert client.get("/api/v1/auth/me").status_code == 401
        assert client.get("/api/v1/caregivers/me", headers={"Authorization": "Bearer invalid.jwt.here"}).status_code == 401
        assert client.get("/api/v1/admin/overview").status_code == 401

        senior = _run_async(_seed_user_in_db("senior", phone, "QA Auth Senior"))
        created_users.append(senior["user_id"])

        expired_headers = _auth_header(senior["user_id"], "senior", expired=True)
        assert client.get("/api/v1/auth/me", headers=expired_headers).status_code == 401

        senior_headers = _auth_header(senior["user_id"], "senior")
        assert client.get("/api/v1/auth/me", headers=senior_headers).status_code == 200

        # 2. Strict RBAC (403 on wrong roles)
        assert client.get("/api/v1/caregivers/me", headers=senior_headers).status_code == 403
        assert client.get("/api/v1/admin/overview", headers=senior_headers).status_code == 403
        assert client.get("/api/v1/admin/users", headers=senior_headers).status_code == 403
        assert client.get("/api/v1/admin/sos-alerts", headers=senior_headers).status_code == 403

        # 3. Password login -> refresh rotation -> reuse detection -> logout revocation
        login_res = client.post(
            "/api/v1/auth/login",
            json={"identifier": phone, "password": "Pass@12345", "deviceUuid": "qa-device-1"},
        )
        assert login_res.status_code == 200
        tokens = login_res.json()["data"]
        r1 = tokens["refresh_token"]

        ref_res = client.post(
            "/api/v1/auth/refresh",
            json={"refreshToken": r1, "deviceUuid": "qa-device-1"},
        )
        assert ref_res.status_code == 200
        new_tokens = ref_res.json()["data"]
        r2 = new_tokens["refresh_token"]
        a2 = new_tokens["access_token"]
        assert r2 != r1

        # Reusing rotated refresh token r1 must fail with 401
        reuse_res = client.post(
            "/api/v1/auth/refresh",
            json={"refreshToken": r1, "deviceUuid": "qa-device-1"},
        )
        assert reuse_res.status_code == 401

        # Logout revokes r2
        logout_res = client.post(
            "/api/v1/auth/logout",
            headers={"Authorization": f"Bearer {a2}"},
            json={"refreshToken": r2},
        )
        assert logout_res.status_code == 200

        after_logout_res = client.post(
            "/api/v1/auth/refresh",
            json={"refreshToken": r2, "deviceUuid": "qa-device-1"},
        )
        assert after_logout_res.status_code == 401
    finally:
        _run_async(_cleanup_users_in_db(created_users))


def test_caregiver_booking_admin_lifecycle_and_rebac_http(client: TestClient):
    created_users: list[uuid.UUID] = []
    created_services: list[uuid.UUID] = []
    rand = random.randint(10000000, 99999999)
    try:
        senior_a = _run_async(_seed_user_in_db("senior", f"+9191{rand}", "QA Senior Alpha"))
        senior_b = _run_async(_seed_user_in_db("senior", f"+9192{rand}", "QA Senior Beta"))
        fam_linked = _run_async(_seed_user_in_db("family", f"+9193{rand}", "QA Linked Son"))
        fam_unlinked = _run_async(_seed_user_in_db("family", f"+9194{rand}", "QA Stranger Family"))
        caregiver = _run_async(_seed_user_in_db("caregiver", f"+9196{rand}", "QA Nurse Priya"))
        admin = _run_async(_seed_user_in_db("admin", f"+9197{rand}", "QA Platform Admin"))
        created_users.extend(
            [
                senior_a["user_id"],
                senior_b["user_id"],
                fam_linked["user_id"],
                fam_unlinked["user_id"],
                caregiver["user_id"],
                admin["user_id"],
            ]
        )

        # Link fam_linked -> senior_a and insert service
        svc_id = uuid.uuid4()
        created_services.append(svc_id)

        async def _link_and_service(conn):
            rel_id = uuid.uuid4()
            await conn.execute(
                """
                INSERT INTO family_relationships
                    (id, senior_id, family_user_id, relation_type, is_primary_caregiver_contact, is_emergency_contact, status, created_at, updated_at)
                VALUES ($1, $2, $3, 'son', true, true, 'active', NOW(), NOW())
                """,
                rel_id,
                senior_a["profile_id"],
                fam_linked["user_id"],
            )
            await conn.execute(
                """
                INSERT INTO access_permissions (id, relationship_id, permission_module, access_level, granted_at, updated_at)
                VALUES ($1, $2, 'caregiver_bookings', 'full_management', NOW(), NOW())
                """,
                uuid.uuid4(),
                rel_id,
            )
            await conn.execute(
                """
                INSERT INTO services (id, title, category, description, base_hourly_rate, icon_key, is_active)
                VALUES ($1, 'QA Companionship Care', 'daily_companion', 'Test service', 300.00, 'heart', true)
                """,
                svc_id,
            )

        _run_async(_exec_sql(_link_and_service))

        admin_h = _auth_header(admin["user_id"], "admin")
        cg_h = _auth_header(caregiver["user_id"], "caregiver")
        senior_a_h = _auth_header(senior_a["user_id"], "senior")
        fam_linked_h = _auth_header(fam_linked["user_id"], "family")
        fam_unlinked_h = _auth_header(fam_unlinked["user_id"], "family")

        # Caregiver cannot approve themselves; Senior cannot approve caregiver
        assert client.post(f"/api/v1/admin/caregivers/{caregiver['profile_id']}/approve", headers=cg_h).status_code == 403
        assert client.post(f"/api/v1/admin/caregivers/{caregiver['profile_id']}/approve", headers=senior_a_h).status_code == 403

        # Admin approves caregiver (verifies require_roles ORM fix)
        app_res = client.post(f"/api/v1/admin/caregivers/{caregiver['profile_id']}/approve", headers=admin_h)
        assert app_res.status_code == 200
        assert app_res.json()["verification_status"] == "approved"

        # Caregiver reads & updates /caregivers/me and posts availability
        me_res = client.get("/api/v1/caregivers/me", headers=cg_h)
        assert me_res.status_code == 200
        assert me_res.json()["full_name"] == "QA Nurse Priya"

        upd_res = client.put("/api/v1/caregivers/me", headers=cg_h, json={"bio": "Certified elder care nurse"})
        assert upd_res.status_code == 200
        assert upd_res.json()["bio"] == "Certified elder care nurse"

        # Add availability for all days so any booking slot works
        slot_start = datetime.now(timezone.utc) + timedelta(days=2)
        dow = (slot_start.weekday() + 1) % 7
        av_res = client.post(
            "/api/v1/caregivers/me/availability",
            headers=cg_h,
            json={"day_of_week": dow, "start_time": "00:00:00", "end_time": "23:59:00"},
        )
        assert av_res.status_code == 201

        start_dt = (slot_start.replace(hour=10, minute=0, second=0, microsecond=0)).isoformat()
        end_dt = (slot_start.replace(hour=12, minute=0, second=0, microsecond=0)).isoformat()

        # Cross-senior booking attempt -> 403
        cross_res = client.post(
            "/api/v1/bookings",
            headers=senior_a_h,
            json={
                "senior_id": str(senior_b["profile_id"]),
                "caregiver_id": str(caregiver["profile_id"]),
                "service_id": str(svc_id),
                "booking_type": "hourly",
                "start_datetime": start_dt,
                "end_datetime": end_dt,
            },
        )
        assert cross_res.status_code == 403

        # Unlinked family booking attempt -> 403
        unlinked_res = client.post(
            "/api/v1/bookings",
            headers=fam_unlinked_h,
            json={
                "senior_id": str(senior_a["profile_id"]),
                "caregiver_id": str(caregiver["profile_id"]),
                "service_id": str(svc_id),
                "booking_type": "hourly",
                "start_datetime": start_dt,
                "end_datetime": end_dt,
            },
        )
        assert unlinked_res.status_code == 403

        # Senior creates booking passing User.id (Fix 2 canonical mapping) -> 201
        book_res = client.post(
            "/api/v1/bookings",
            headers=senior_a_h,
            json={
                "senior_id": str(senior_a["user_id"]),
                "caregiver_id": str(caregiver["profile_id"]),
                "service_id": str(svc_id),
                "booking_type": "hourly",
                "start_datetime": start_dt,
                "end_datetime": end_dt,
                "service_address": "10 QA Marg, Jaipur",
            },
        )
        assert book_res.status_code == 201, book_res.text
        booking_id = book_res.json()["id"]
        assert book_res.json()["senior_id"] == str(senior_a["profile_id"])

        # Double-booking same window -> 409 Conflict
        dup_res = client.post(
            "/api/v1/bookings",
            headers=senior_a_h,
            json={
                "senior_id": str(senior_a["profile_id"]),
                "caregiver_id": str(caregiver["profile_id"]),
                "service_id": str(svc_id),
                "booking_type": "hourly",
                "start_datetime": start_dt,
                "end_datetime": end_dt,
            },
        )
        assert dup_res.status_code == 409

        # Reschedule to +1h window
        resched_start = (slot_start.replace(hour=14, minute=0, second=0, microsecond=0)).isoformat()
        resched_end = (slot_start.replace(hour=16, minute=0, second=0, microsecond=0)).isoformat()
        resched_res = client.post(
            f"/api/v1/bookings/{booking_id}/reschedule",
            headers=senior_a_h,
            json={
                "new_start_datetime": resched_start,
                "new_end_datetime": resched_end,
                "reason": "Doctor appointment in morning",
            },
        )
        assert resched_res.status_code == 200
        assert resched_res.json()["status"] == "requested"

        # Caregiver /me/bookings enrichment check
        cg_books = client.get("/api/v1/caregivers/me/bookings", headers=cg_h)
        assert cg_books.status_code == 200
        cg_list = cg_books.json()["bookings"]
        assert any(b["id"] == booking_id and b["senior_name"] == "QA Senior Alpha" for b in cg_list)

        # Accept -> Check-in -> Visit Report -> Review -> Cash Payment Create + Confirm
        assert client.post(f"/api/v1/bookings/{booking_id}/accept", headers=cg_h).status_code == 200
        assert client.post(
            f"/api/v1/bookings/{booking_id}/check-in",
            headers=cg_h,
            json={"latitude": 26.9124, "longitude": 75.7873},
        ).status_code == 200

        vr_res = client.post(
            f"/api/v1/bookings/{booking_id}/visit-report",
            headers=cg_h,
            json={
                "activities_performed": ["Vitals checked", "Evening walk"],
                "mood_observation": "cheerful",
                "caregiver_notes": "All vitals normal during visit.",
                "vital_blood_pressure": "124/80",
                "vital_pulse": 74,
            },
        )
        assert vr_res.status_code == 201
        assert vr_res.json()["booking_id"] == booking_id

        rev_res = client.post(
            f"/api/v1/bookings/{booking_id}/review",
            headers=senior_a_h,
            json={"rating": 5, "review_text": "Excellent compassionate care."},
        )
        assert rev_res.status_code == 201

        pay_res = client.post(
            f"/api/v1/bookings/{booking_id}/payments",
            headers=senior_a_h,
            json={"amount": book_res.json()["total_amount"], "payment_method": "cash", "notes": "Pay after shift"},
        )
        assert pay_res.status_code == 201, pay_res.text
        payment_id = pay_res.json()["id"]

        conf_res = client.post(
            f"/api/v1/payments/{payment_id}/confirm",
            headers=cg_h,
            json={"payment_method": "cash", "notes": "Cash collected"},
        )
        assert conf_res.status_code == 200
        assert conf_res.json()["status"] == "paid"

        # Linked family creates a separate booking and cancels it
        start2 = (slot_start.replace(hour=17, minute=0, second=0, microsecond=0)).isoformat()
        end2 = (slot_start.replace(hour=19, minute=0, second=0, microsecond=0)).isoformat()
        fam_book = client.post(
            "/api/v1/bookings",
            headers=fam_linked_h,
            json={
                "senior_id": str(senior_a["profile_id"]),
                "caregiver_id": str(caregiver["profile_id"]),
                "service_id": str(svc_id),
                "booking_type": "hourly",
                "start_datetime": start2,
                "end_datetime": end2,
            },
        )
        assert fam_book.status_code == 201
        cancel_res = client.post(
            f"/api/v1/bookings/{fam_book.json()['id']}/cancel",
            headers=fam_linked_h,
            json={"reason": "Plan changed"},
        )
        assert cancel_res.status_code == 200
        assert cancel_res.json()["status"] == "cancelled"
    finally:
        _run_async(_cleanup_users_in_db(created_users, created_services))


def test_healthcare_records_crud_dashboard_and_rebac(client: TestClient):
    created_users: list[uuid.UUID] = []
    rand = random.randint(10000000, 99999999)
    try:
        senior_a = _run_async(_seed_user_in_db("senior", f"+9181{rand}", "QA Health Senior"))
        senior_b = _run_async(_seed_user_in_db("senior", f"+9182{rand}", "QA Health Intruder"))
        fam_ro = _run_async(_seed_user_in_db("family", f"+9183{rand}", "QA Family ReadOnly"))
        created_users.extend([senior_a["user_id"], senior_b["user_id"], fam_ro["user_id"]])

        async def _link_fam(conn):
            await conn.execute(
                """
                INSERT INTO family_relationships
                    (id, senior_id, family_user_id, relation_type, is_primary_caregiver_contact, is_emergency_contact, status, created_at, updated_at)
                VALUES ($1, $2, $3, 'daughter', false, true, 'active', NOW(), NOW())
                """,
                uuid.uuid4(),
                senior_a["profile_id"],
                fam_ro["user_id"],
            )

        _run_async(_exec_sql(_link_fam))

        sa_h = _auth_header(senior_a["user_id"], "senior")
        sb_h = _auth_header(senior_b["user_id"], "senior")
        fam_h = _auth_header(fam_ro["user_id"], "family")

        # Empty dashboard summary must reflect real empty DB (never Ramesh Sharma stub)
        dash = client.get(f"/api/v1/healthcare/seniors/{senior_a['user_id']}/dashboard-summary", headers=sa_h)
        assert dash.status_code == 200
        d_data = dash.json()
        assert d_data["senior_name"] == "QA Health Senior"
        assert d_data["next_medicine"] is None
        assert d_data["recent_vitals"] is None

        # Create real record
        create_res = client.post(
            "/api/v1/healthcare/seniors/me/records",
            headers=sa_h,
            json={
                "title": "Morning BP & Sugar",
                "record_type": "vitals",
                "recorded_at": datetime.now(timezone.utc).isoformat(),
                "vital_bp_systolic": 134,
                "vital_bp_diastolic": 84,
                "vital_heart_rate": 72,
                "vital_blood_glucose": 112.0,
                "notes": "Fasting check",
            },
        )
        assert create_res.status_code == 201, create_res.text
        rec_id = create_res.json()["id"]

        # Read records as senior + linked family (read-only)
        list_sa = client.get("/api/v1/healthcare/seniors/me/records?record_type=all", headers=sa_h)
        assert list_sa.status_code == 200
        assert any(r["id"] == rec_id and r["vital_bp_systolic"] == 134 for r in list_sa.json()["items"])

        list_fam = client.get(f"/api/v1/healthcare/seniors/{senior_a['profile_id']}/records", headers=fam_h)
        assert list_fam.status_code == 200
        assert len(list_fam.json()["items"]) == 1

        # Cross-senior blocked (403)
        assert client.get(f"/api/v1/healthcare/seniors/{senior_a['profile_id']}/records", headers=sb_h).status_code == 403

        # Family without full_management cannot mutate/delete records
        assert (
            client.put(
                f"/api/v1/healthcare/seniors/{senior_a['profile_id']}/records/{rec_id}",
                headers=fam_h,
                json={"notes": "Tampered"},
            ).status_code
            == 403
        )
        assert (
            client.delete(
                f"/api/v1/healthcare/seniors/{senior_a['profile_id']}/records/{rec_id}",
                headers=fam_h,
            ).status_code
            == 403
        )

        # Senior updates & deletes record
        upd = client.put(
            f"/api/v1/healthcare/seniors/me/records/{rec_id}",
            headers=sa_h,
            json={"vital_bp_systolic": 126, "notes": "Updated after rest"},
        )
        assert upd.status_code == 200
        assert upd.json()["vital_bp_systolic"] == 126

        dele = client.delete(f"/api/v1/healthcare/seniors/me/records/{rec_id}", headers=sa_h)
        assert dele.status_code == 200

        after_del = client.get("/api/v1/healthcare/seniors/me/records?record_type=all", headers=sa_h)
        assert after_del.status_code == 200
        assert after_del.json()["items"] == []
    finally:
        _run_async(_cleanup_users_in_db(created_users))


def test_subscriptions_payments_and_admin_ops_http(client: TestClient):
    created_users: list[uuid.UUID] = []
    rand = random.randint(10000000, 99999999)
    try:
        senior = _run_async(_seed_user_in_db("senior", f"+9171{rand}", "QA Sub Senior"))
        admin = _run_async(_seed_user_in_db("admin", f"+9172{rand}", "QA Sub Admin"))
        created_users.extend([senior["user_id"], admin["user_id"]])

        sa_h = _auth_header(senior["user_id"], "senior")
        admin_h = _auth_header(admin["user_id"], "admin")

        # 1. Subscription catalog matches ₹999 / ₹1999 / ₹3499 and strings-only features
        plans_res = client.get("/api/v1/subscriptions/plans", headers=sa_h)
        assert plans_res.status_code == 200
        plans = {p["plan_code"]: p for p in plans_res.json()["plans"]}
        assert set(["basic_monthly", "family_monthly", "premium_monthly"]).issubset(plans.keys())
        assert plans["family_monthly"]["monthly_price_inr"] == 1999.0
        assert all(isinstance(f, str) for p in plans.values() for f in p["features"])

        # 2. Invalid plan_code rejected (400)
        bad_order = client.post(
            "/api/v1/payments/create-order",
            headers=sa_h,
            json={"plan_code": "invalid_plan_xyz", "amount_inr": 1999.0, "billing_interval": "monthly"},
        )
        assert bad_order.status_code in (400, 404)

        ok_order = client.post(
            "/api/v1/payments/create-order",
            headers=sa_h,
            json={"plan_code": "family_monthly", "amount_inr": 2358.82, "billing_interval": "monthly"},
        )
        assert ok_order.status_code == 200
        order_id = ok_order.json()["gateway_order_id"]

        # 3. Payment verify bad signature -> 422; valid HMAC -> activates & rejects replay with 409
        test_secret = "qa_razorpay_secret_xyz"
        pay_id = f"pay_qa_{uuid.uuid4().hex[:10]}"
        valid_sig = hmac.new(test_secret.encode(), f"{order_id}|{pay_id}".encode(), hashlib.sha256).hexdigest()

        with patch("app.api.v1.payments.settings.RAZORPAY_KEY_SECRET", test_secret):
            bad_verify = client.post(
                "/api/v1/payments/verify",
                headers=sa_h,
                json={
                    "razorpay_order_id": order_id,
                    "razorpay_payment_id": pay_id,
                    "razorpay_signature": "bad_sig",
                    "plan_code": "family_monthly",
                    "amount_inr": 2358.82,
                    "billing_interval": "monthly",
                },
            )
            assert bad_verify.status_code == 422

            v1 = client.post(
                "/api/v1/payments/verify",
                headers=sa_h,
                json={
                    "razorpay_order_id": order_id,
                    "razorpay_payment_id": pay_id,
                    "razorpay_signature": valid_sig,
                    "plan_code": "family_monthly",
                    "amount_inr": 2358.82,
                    "billing_interval": "monthly",
                },
            )
            assert v1.status_code == 200
            v1_json = v1.json()
            assert v1_json["is_verified"] is True
            sub_id = v1_json["subscription_id"]

            # Duplicate replay rejected with 409 Conflict
            v2 = client.post(
                "/api/v1/payments/verify",
                headers=sa_h,
                json={
                    "razorpay_order_id": order_id,
                    "razorpay_payment_id": pay_id,
                    "razorpay_signature": valid_sig,
                    "plan_code": "family_monthly",
                    "amount_inr": 2358.82,
                    "billing_interval": "monthly",
                },
            )
            assert v2.status_code == 409

        curr = client.get("/api/v1/subscriptions/current", headers=sa_h)
        assert curr.status_code == 200
        assert curr.json()["is_active"] is True
        assert curr.json()["plan_code"] == "family_monthly"

        c1 = client.post("/api/v1/subscriptions/cancel", headers=sa_h, json={"subscription_id": sub_id, "reason": "QA cancel"})
        assert c1.status_code == 200
        c2 = client.post("/api/v1/subscriptions/cancel", headers=sa_h, json={"subscription_id": sub_id})
        assert c2.status_code in (400, 409)

        # 4. Admin overview, users (no credential hashes), & SOS resolution
        ov = client.get("/api/v1/admin/overview", headers=admin_h)
        assert ov.status_code == 200
        assert ov.json()["total_users"] >= 2

        users_res = client.get("/api/v1/admin/users", headers=admin_h)
        assert users_res.status_code == 200
        for u in users_res.json()["users"]:
            assert "hashed_password" not in u

        sos_id = uuid.uuid4()

        async def _insert_sos(conn):
            await conn.execute(
                """
                INSERT INTO sos_events (id, senior_id, triggered_at, trigger_source, latitude, longitude, approximate_address, status)
                VALUES ($1, $2, NOW(), 'in_app_button', 26.9124, 75.7873, 'QA Test Zone', 'active')
                """,
                sos_id,
                senior["profile_id"],
            )

        _run_async(_exec_sql(_insert_sos))

        sos_list = client.get("/api/v1/admin/sos-alerts?status_filter=active", headers=admin_h)
        assert sos_list.status_code == 200
        assert any(a["id"] == str(sos_id) for a in sos_list.json()["alerts"])

        res_sos = client.post(
            f"/api/v1/admin/sos-alerts/{sos_id}/resolve",
            headers=admin_h,
            json={"resolution_status": "resolved", "notes": "QA verified"},
        )
        assert res_sos.status_code == 200
        assert res_sos.json()["status"] == "resolved"
    finally:
        _run_async(_cleanup_users_in_db(created_users))
