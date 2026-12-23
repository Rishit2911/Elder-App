import time


def test_senior_save_medicine_persists_in_postgres_across_relogin(client):
    suffix = str(int(time.time() * 1000))[-8:]
    phone = f"+919{suffix}2"
    email = f"med_persist_{suffix}@example.com"
    password = "Password123!"

    # 1. Register & login as Senior
    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "full_name": "Medicine Persist Tester",
            "phone_number": phone,
            "email": email,
            "password": password,
            "preferred_language": "en",
        },
    )
    assert reg.status_code in (200, 201), reg.text

    login_1 = client.post(
        "/api/v1/auth/login",
        json={"identifier": phone, "password": password, "role": "senior"},
    )
    assert login_1.status_code == 200, login_1.text
    token_1 = login_1.json()["data"]["access_token"]
    refresh_1 = login_1.json()["data"]["refresh_token"]

    # 2. Validation guard rejects empty / too-short name or zero quantity
    bad_name = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        headers={"Authorization": f"Bearer {token_1}"},
        json={"name": "", "dosage_strength": "3 tablets"},
    )
    assert bad_name.status_code == 400

    bad_qty = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        headers={"Authorization": f"Bearer {token_1}"},
        json={"name": "Paracetamol", "dosage_strength": "500mg", "total_quantity": 0},
    )
    assert bad_qty.status_code == 400

    # 3. Save medicine matching exact Flutter Add New Medicine form payload
    save_res = client.post(
        "/api/v1/healthcare/seniors/me/medicines",
        headers={"Authorization": f"Bearer {token_1}"},
        json={
            "name": "Dolo 650",
            "dosage_strength": "3 tablets",
            "form": "tablet",
            "meal_relation": "after_breakfast",
            "color_code": "#2563EB",
            "total_quantity": 9,
            "remaining_quantity": 9,
            "instructions": "Take after meal with water",
            "schedules": [{"time": "08:00:00", "dose": 1.0}],
        },
    )
    assert save_res.status_code == 201, save_res.text
    saved_data = save_res.json()["data"]
    assert saved_data["name"] == "Dolo 650"
    assert saved_data["dosage_strength"] == "3 tablets"
    assert saved_data["total_quantity"] == 9
    assert saved_data["remaining_quantity"] == 9
    assert saved_data["meal_relation"] == "after_breakfast"
    assert len(saved_data["schedules"]) == 1
    assert saved_data["schedules"][0]["time"] == "08:00:00"

    # 4. Logout & log back in cleanly with fresh JWT
    logout_res = client.post(
        "/api/v1/auth/logout",
        headers={"Authorization": f"Bearer {token_1}"},
        json={"refreshToken": refresh_1},
    )
    assert logout_res.status_code == 200, logout_res.text

    login_2 = client.post(
        "/api/v1/auth/login",
        json={"identifier": phone, "password": password, "role": "senior"},
    )
    assert login_2.status_code == 200, login_2.text
    token_2 = login_2.json()["data"]["access_token"]

    # 5. Fetch medicines after re-login and verify PostgreSQL persistence
    list_res = client.get(
        "/api/v1/healthcare/seniors/me/medicines",
        headers={"Authorization": f"Bearer {token_2}"},
    )
    assert list_res.status_code == 200, list_res.text
    meds = list_res.json()["medicines"]
    assert len(meds) == 1
    med = meds[0]
    assert med["name"] == "Dolo 650"
    assert med["dosage_strength"] == "3 tablets"
    assert med["form"] == "tablet"
    assert med["meal_relation"] == "after_breakfast"
    assert med["color_code"] == "#2563EB"
    assert med["total_quantity"] == 9
    assert med["remaining_quantity"] == 9
    assert med["instructions"] == "Take after meal with water"
    assert med["schedules"][0]["time"] == "08:00:00"
