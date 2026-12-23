import time
import uuid
import pytest
from fastapi import HTTPException

from app.services.hospital_lookup_service import HospitalLookupService


@pytest.mark.asyncio
async def test_hospital_lookup_overpass_502_falls_back_to_nominatim_bounded_search():
    class _FakeResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _FallbackClient:
        async def post(self, url, **kwargs):
            return _FakeResp(502, {"error": "Bad Gateway"})

        async def get(self, url, **kwargs):
            if "reverse" in url:
                return _FakeResp(200, {"display_name": "Bandra West, Mumbai, India", "address": {"city": "Mumbai"}})
            return _FakeResp(
                200,
                [
                    {
                        "osm_type": "node",
                        "osm_id": 11,
                        "lat": "19.0600",
                        "lon": "72.8300",
                        "name": "Lilavati Hospital",
                        "display_name": "Lilavati Hospital, Bandra West, Mumbai",
                        "address": {"city": "Mumbai", "suburb": "Bandra West"},
                        "extratags": {"phone": "+91-22-26568000", "emergency": "yes"},
                    }
                ],
            )

    svc = HospitalLookupService()
    res = await svc.find_nearby_hospitals(latitude=19.0596, longitude=72.8295, radius_km=8.0, http_client=_FallbackClient())
    assert res["provider"] == "nominatim"
    assert res["count"] == 1
    assert res["hospitals"][0]["name"] == "Lilavati Hospital"
    assert res["hospitals"][0]["emergency_verified"] is True
    assert res["query_coordinates"]["resolved_location"] == "Bandra West, Mumbai, India"

    class _AllDownClient:
        async def post(self, *args, **kwargs):
            raise RuntimeError("Overpass down")

        async def get(self, *args, **kwargs):
            raise RuntimeError("Nominatim down")

    with pytest.raises(HTTPException) as exc:
        await svc.find_nearby_hospitals(latitude=19.0596, longitude=72.8295, http_client=_AllDownClient())
    assert exc.value.status_code == 503


def test_my_location_persistence_and_gps_doctor_directory(client, monkeypatch):
    suffix = str(int(time.time() * 1000))[-8:]
    phone = f"+919{suffix}4"
    password = "Password123!"

    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "full_name": "GPS Location Tester",
            "phone_number": phone,
            "email": f"gps_loc_{suffix}@example.com",
            "password": password,
            "preferred_language": "en",
        },
    )
    assert reg.status_code in (200, 201), reg.text

    login = client.post(
        "/api/v1/auth/login",
        json={"identifier": phone, "password": password, "role": "senior"},
    )
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.json()['data']['access_token']}"}

    async def fake_reverse(lat, lon, http_client=None):
        return {
            "city": "Mumbai",
            "locality": "Bandra West",
            "postal_code": "400050",
            "display_name": "Bandra West, Mumbai, Maharashtra, India",
        }

    async def fake_live_docs(latitude, longitude, radius_km=10.0, specialization=None, http_client=None):
        return (
            [
                {
                    "id": "nom-doc-node-99",
                    "full_name": "Bandra Care Medical Clinic",
                    "specialization": "Clinic & General Practice",
                    "qualifications": "Registered Medical Facility",
                    "hospital_affiliation": "Bandra Care Medical Clinic",
                    "clinic_address": "Hill Road, Bandra West, Mumbai",
                    "clinic_city": "Mumbai",
                    "clinic_locality": "Bandra West",
                    "contact_phone": "+912226401111",
                    "available_days": "Mon-Sat",
                    "available_hours": "09:00-20:00",
                    "consultation_fee": None,
                    "rating_average": None,
                    "is_verified": False,
                    "is_platform_verified": False,
                    "can_book_in_app": False,
                    "latitude": 19.0550,
                    "longitude": 72.8300,
                    "distance_km": 0.6,
                    "source": "OpenStreetMap Nominatim",
                }
            ],
            "nominatim",
        )

    from app.services import hospital_lookup_service as hls_mod
    monkeypatch.setattr(hls_mod.hospital_lookup_service, "reverse_geocode_location", fake_reverse)
    monkeypatch.setattr(hls_mod.hospital_lookup_service, "find_nearby_doctors_and_clinics", fake_live_docs)

    # Fresh profile with default city and no saved coords must NOT report has_saved_location=True
    initial_loc = client.get("/api/v1/consultations/my-location", headers=headers)
    assert initial_loc.status_code == 200
    assert initial_loc.json()["has_saved_location"] is False

    save_loc = client.put(
        "/api/v1/consultations/my-location",
        headers=headers,
        json={"latitude": 19.0596, "longitude": 72.8295},
    )
    assert save_loc.status_code == 200, save_loc.text
    assert save_loc.json()["city"] == "Mumbai"

    get_loc = client.get("/api/v1/consultations/my-location", headers=headers)
    assert get_loc.status_code == 200
    assert get_loc.json()["has_saved_location"] is True
    assert get_loc.json()["latitude"] == pytest.approx(19.0596, abs=1e-3)

    # Approximate IP detection endpoint works when forwarded from LAN or proxy
    async def fake_ip_detect(client_ip=None, http_client=None):
        return {
            "detected": True,
            "approximate": True,
            "source": "network_ip",
            "latitude": 28.6139,
            "longitude": 77.2090,
            "city": "New Delhi",
            "display_name": "New Delhi, Delhi",
        }

    monkeypatch.setattr(hls_mod.hospital_lookup_service, "detect_approximate_location_from_ip", fake_ip_detect)
    det_res = client.get("/api/v1/consultations/detect-location", headers=headers)
    assert det_res.status_code == 200
    assert det_res.json()["detected"] is True
    assert det_res.json()["city"] == "New Delhi"

    docs_res = client.get(
        "/api/v1/consultations/doctors?latitude=19.0596&longitude=72.8295&radius_km=10",
        headers=headers,
    )
    assert docs_res.status_code == 200, docs_res.text
    payload = docs_res.json()
    assert payload["resolved_city"] == "Mumbai"
    names = [d["full_name"] for d in payload["doctors"]]
    assert "Bandra Care Medical Clinic" in names
    assert all("Jaipur" not in (d.get("clinic_city") or "") for d in payload["doctors"])

    # Unfiltered directory listing deduplicates repeated entries
    unfiltered = client.get("/api/v1/consultations/doctors", headers=headers)
    assert unfiltered.status_code == 200
    unfiltered_keys = [
        (
            (d.get("full_name") or "").strip().lower(),
            (d.get("clinic_city") or "").strip().lower(),
            (d.get("clinic_locality") or "").strip().lower(),
            (d.get("clinic_address") or "").strip().lower(),
        )
        for d in unfiltered.json()["doctors"]
    ]
    assert len(unfiltered_keys) == len(set(unfiltered_keys))
