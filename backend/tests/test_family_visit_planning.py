import time
from datetime import date, datetime, timedelta, timezone


def test_family_visit_planning_validation_persistence_and_notification(client):
    suffix = str(int(time.time() * 1000))[-8:]
    senior_phone = f"+919{suffix}3"
    family_phone = f"+919{suffix}4"
    password = "Password123!"

    # 1. Register & login Senior
    reg_senior = client.post(
        "/api/v1/auth/register/senior",
        json={
            "full_name": "Rishit Anand",
            "phone_number": senior_phone,
            "email": f"senior_visit_{suffix}@example.com",
            "password": password,
            "preferred_language": "en",
        },
    )
    assert reg_senior.status_code in (200, 201), reg_senior.text

    login_senior = client.post(
        "/api/v1/auth/login",
        json={"identifier": senior_phone, "password": password, "role": "senior"},
    )
    assert login_senior.status_code == 200, login_senior.text
    senior_token = login_senior.json()["data"]["access_token"]

    # 2. Register & login Family Member
    reg_family = client.post(
        "/api/v1/auth/register/family",
        json={
            "full_name": "Rishit Kumar",
            "phone_number": family_phone,
            "email": f"family_visit_{suffix}@example.com",
            "password": password,
            "preferred_language": "en",
        },
    )
    assert reg_family.status_code in (200, 201), reg_family.text

    login_family = client.post(
        "/api/v1/auth/login",
        json={"identifier": family_phone, "password": password, "role": "family"},
    )
    assert login_family.status_code == 200, login_family.text
    family_token = login_family.json()["data"]["access_token"]

    # 3. Pair Family Member to Senior via pairing code
    code_res = client.get(
        "/api/v1/family/pairing-code",
        headers={"Authorization": f"Bearer {senior_token}"},
    )
    assert code_res.status_code == 200, code_res.text
    pairing_code = code_res.json()["pairing_code"]

    pair_res = client.post(
        "/api/v1/family/pair-code",
        headers={"Authorization": f"Bearer {family_token}"},
        json={"pairing_code": pairing_code, "relationship": "Son"},
    )
    assert pair_res.status_code == 200, pair_res.text
    senior_id = pair_res.json()["senior_id"]

    # 4. Reject past date and invalid end_time <= start_time
    past_day = (date.today() - timedelta(days=2)).isoformat()
    future_day = (date.today() + timedelta(days=3)).isoformat()

    bad_date = client.post(
        f"/api/v1/family/seniors/{senior_id}/notes",
        headers={"Authorization": f"Bearer {family_token}"},
        json={
            "content": "Family Visit: Past test",
            "author_name": "Rishit Kumar",
            "event_type": "family_visit_planned",
            "visit_date": past_day,
            "start_time": "16:00",
            "end_time": "18:00",
            "notify_family": True,
        },
    )
    assert bad_date.status_code == 400

    bad_time = client.post(
        f"/api/v1/family/seniors/{senior_id}/notes",
        headers={"Authorization": f"Bearer {family_token}"},
        json={
            "content": "Family Visit: Bad time window",
            "author_name": "Rishit Kumar",
            "event_type": "family_visit_planned",
            "visit_date": future_day,
            "start_time": "18:00",
            "end_time": "16:00",
            "notify_family": True,
        },
    )
    assert bad_time.status_code == 400

    # 5. Schedule valid custom Family Visit with real notification creation
    visit_content = f"Family Visit: {future_day} • 05:30 PM - 07:00 PM\nNotes: Evening tea and health check"
    ok_res = client.post(
        f"/api/v1/family/seniors/{senior_id}/notes",
        headers={"Authorization": f"Bearer {family_token}"},
        json={
            "content": visit_content,
            "author_name": "Rishit Kumar",
            "color_code": "#FFF7ED",
            "is_pinned": True,
            "event_type": "family_visit_planned",
            "visit_date": future_day,
            "start_time": "17:30",
            "end_time": "19:00",
            "notify_family": True,
        },
    )
    assert ok_res.status_code == 201, ok_res.text
    ok_json = ok_res.json()
    assert ok_json["notifications_created"] >= 1
    assert ok_json["note"]["is_pinned"] is True
    assert "05:30 PM - 07:00 PM" in ok_json["note"]["content"]

    # 6. Verify Family Note persisted in PostgreSQL
    notes_res = client.get(
        f"/api/v1/family/seniors/{senior_id}/notes",
        headers={"Authorization": f"Bearer {family_token}"},
    )
    assert notes_res.status_code == 200, notes_res.text
    contents = [n["content"] for n in notes_res.json()["notes"]]
    assert visit_content in contents

    # 7. Verify linked Senior received persistent Notification
    notif_res = client.get(
        "/api/v1/notifications",
        headers={"Authorization": f"Bearer {senior_token}"},
    )
    assert notif_res.status_code == 200, notif_res.text
    notif_categories = [n["category"] for n in notif_res.json()["notifications"]]
    notif_bodies = [n["body"] for n in notif_res.json()["notifications"]]
    assert "family_visit" in notif_categories
    assert any("05:30 PM - 07:00 PM" in b for b in notif_bodies)

    # 8. Paired Family Guardian can delete their own planned visit, senior-created notes,
    #    add health records & medicines without "Full management permission required"
    visit_note_id = ok_json["note"]["id"]
    del_own = client.delete(
        f"/api/v1/family/seniors/{senior_id}/notes/{visit_note_id}",
        headers={"Authorization": f"Bearer {family_token}"},
    )
    assert del_own.status_code == 200, del_own.text

    senior_note_res = client.post(
        f"/api/v1/family/seniors/{senior_id}/notes",
        headers={"Authorization": f"Bearer {senior_token}"},
        json={"content": "Senior note created before visit", "author_name": "Rishit Anand"},
    )
    assert senior_note_res.status_code == 201, senior_note_res.text
    senior_note_id = senior_note_res.json()["note"]["id"]

    del_senior_note = client.delete(
        f"/api/v1/family/seniors/{senior_id}/notes/{senior_note_id}",
        headers={"Authorization": f"Bearer {family_token}"},
    )
    assert del_senior_note.status_code == 200, del_senior_note.text

    rec_res = client.post(
        f"/api/v1/healthcare/seniors/{senior_id}/records",
        headers={"Authorization": f"Bearer {family_token}"},
        json={
            "title": "BP Check by Family",
            "record_type": "vitals",
            "recorded_at": datetime.now(timezone.utc).isoformat(),
            "vital_bp_systolic": 120,
            "vital_bp_diastolic": 80,
        },
    )
    assert rec_res.status_code == 201, rec_res.text

    med_res = client.post(
        f"/api/v1/healthcare/seniors/{senior_id}/medicines",
        headers={"Authorization": f"Bearer {family_token}"},
        json={
            "name": "Vitamin D",
            "dosage_strength": "1000 IU",
            "form": "tablet",
            "total_quantity": 30,
            "remaining_quantity": 30,
            "schedules": [{"time": "09:00:00", "dose": 1.0}],
        },
    )
    assert med_res.status_code == 201, med_res.text
