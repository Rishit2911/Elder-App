import logging
import math
from typing import Any, Dict, List, Optional, Tuple
import httpx
from fastapi import HTTPException

from app.core.config import settings

logger = logging.getLogger("hospital_lookup_service")


def haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Compute great-circle distance in kilometers between two WGS84 coordinates."""
    earth_radius_km = 6371.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lon2 - lon1)
    a = (
        math.sin(d_phi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2) * (math.sin(d_lambda / 2.0) ** 2)
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return round(earth_radius_km * c, 2)


class HospitalLookupService:
    """Location-aware nearby hospital lookup backed by Google Places or OpenStreetMap Overpass."""

    async def geocode_location(
        self,
        location_query: str,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Tuple[float, float, str]:
        clean = (location_query or "").strip()
        if len(clean) < 2:
            raise HTTPException(status_code=422, detail="location_query must be at least 2 characters.")

        headers = {"User-Agent": "SeniorCare-ElderlySeva/1.0 (contact@seniorcare.local)"}
        params = {"q": clean, "format": "jsonv2", "limit": 1}

        try:
            if http_client is not None:
                res = await http_client.get(settings.NOMINATIM_API_URL, params=params, headers=headers, timeout=10.0)
            else:
                async with httpx.AsyncClient(timeout=10.0) as client:
                    res = await client.get(settings.NOMINATIM_API_URL, params=params, headers=headers)
        except Exception as exc:
            logger.warning("[HospitalLookup] Geocoding network error: %s", exc)
            raise HTTPException(
                status_code=503,
                detail="Location lookup service is currently unavailable. Please supply GPS latitude/longitude or retry.",
            )

        if res.status_code != 200:
            raise HTTPException(
                status_code=503,
                detail=f"Location lookup provider returned HTTP {res.status_code}.",
            )

        results = res.json()
        if not isinstance(results, list) or not results:
            raise HTTPException(
                status_code=404,
                detail=f"No geographic coordinates found for location '{clean}'.",
            )

        first = results[0]
        return (
            float(first["lat"]),
            float(first["lon"]),
            str(first.get("display_name") or clean),
        )

    async def reverse_geocode_location(
        self,
        latitude: float,
        longitude: float,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Dict[str, Optional[str]]:
        """Resolve city/locality/display_name from WGS84 GPS coordinates via Nominatim /reverse."""
        reverse_url = settings.NOMINATIM_API_URL
        if "/search" in reverse_url:
            reverse_url = reverse_url.replace("/search", "/reverse")
        elif reverse_url.rstrip("/").endswith("openstreetmap.org"):
            reverse_url = reverse_url.rstrip("/") + "/reverse"

        headers = {"User-Agent": "SeniorCare-ElderlySeva/1.0 (contact@seniorcare.local)"}
        params = {
            "lat": f"{latitude:.6f}",
            "lon": f"{longitude:.6f}",
            "format": "jsonv2",
            "addressdetails": 1,
        }
        try:
            if http_client is not None:
                res = await http_client.get(reverse_url, params=params, headers=headers, timeout=8.0)
            else:
                async with httpx.AsyncClient(timeout=8.0) as client:
                    res = await client.get(reverse_url, params=params, headers=headers)
            if res.status_code != 200:
                return {}
            data = res.json() or {}
            addr = data.get("address") or {}
            city = (
                addr.get("city")
                or addr.get("town")
                or addr.get("state_district")
                or addr.get("county")
                or addr.get("village")
            )
            locality = (
                addr.get("suburb")
                or addr.get("neighbourhood")
                or addr.get("city_district")
                or addr.get("quarter")
            )
            return {
                "city": str(city).strip() if city else None,
                "locality": str(locality).strip() if locality else None,
                "postal_code": str(addr.get("postcode")).strip() if addr.get("postcode") else None,
                "display_name": str(data.get("display_name")).strip() if data.get("display_name") else None,
            }
        except Exception as exc:
            logger.debug("[HospitalLookup] Reverse geocode warning: %s", exc)
            return {}

    @staticmethod
    def _is_private_ip(ip_str: Optional[str]) -> bool:
        if not ip_str:
            return True
        clean = ip_str.strip()
        if clean in ("127.0.0.1", "::1", "localhost"):
            return True
        if clean.startswith(("10.", "192.168.", "169.254.", "fc", "fd", "fe80")):
            return True
        if clean.startswith("172."):
            try:
                second = int(clean.split(".")[1])
                if 16 <= second <= 31:
                    return True
            except Exception:
                pass
        return False

    async def detect_approximate_location_from_ip(
        self,
        client_ip: Optional[str] = None,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Dict[str, Any]:
        """
        Best-effort approximate city/lat/lng lookup using the public network IP
        (useful when mobile browsers block navigator.geolocation on plain HTTP LAN URLs).
        Explicitly flagged as approximate network location, never disguised as live GPS.
        """
        target_ip = None if self._is_private_ip(client_ip) else client_ip.strip()
        ipinfo_url = f"https://ipinfo.io/{target_ip}/json" if target_ip else "https://ipinfo.io/json"
        ipapi_url = (
            f"http://ip-api.com/json/{target_ip}?fields=status,city,regionName,zip,lat,lon"
            if target_ip
            else "http://ip-api.com/json/?fields=status,city,regionName,zip,lat,lon"
        )

        async def _get(url: str):
            if http_client is not None:
                return await http_client.get(url, timeout=4.0)
            async with httpx.AsyncClient(timeout=4.0) as client:
                return await client.get(url)

        try:
            res = await _get(ipinfo_url)
            if res.status_code == 200:
                data = res.json() or {}
                loc = str(data.get("loc") or "")
                if "," in loc:
                    lat_s, lon_s = loc.split(",", 1)
                    lat_f, lon_f = float(lat_s), float(lon_s)
                    city = str(data.get("city") or "").strip() or None
                    region = str(data.get("region") or "").strip() or None
                    postal = str(data.get("postal") or "").strip() or None
                    label = ", ".join(p for p in (city, region) if p) or "Current Network Area"
                    return {
                        "detected": True,
                        "approximate": True,
                        "source": "network_ip",
                        "latitude": lat_f,
                        "longitude": lon_f,
                        "city": city,
                        "region": region,
                        "postal_code": postal,
                        "display_name": label,
                    }
        except Exception as exc:
            logger.debug("[HospitalLookup] ipinfo lookup skipped: %s", exc)

        try:
            res2 = await _get(ipapi_url)
            if res2.status_code == 200:
                d2 = res2.json() or {}
                if d2.get("status") == "success" and d2.get("lat") is not None and d2.get("lon") is not None:
                    city = str(d2.get("city") or "").strip() or None
                    region = str(d2.get("regionName") or "").strip() or None
                    postal = str(d2.get("zip") or "").strip() or None
                    label = ", ".join(p for p in (city, region) if p) or "Current Network Area"
                    return {
                        "detected": True,
                        "approximate": True,
                        "source": "network_ip",
                        "latitude": float(d2["lat"]),
                        "longitude": float(d2["lon"]),
                        "city": city,
                        "region": region,
                        "postal_code": postal,
                        "display_name": label,
                    }
        except Exception as exc:
            logger.debug("[HospitalLookup] ip-api lookup skipped: %s", exc)

        return {"detected": False, "approximate": True, "source": "network_ip"}

    async def _query_nominatim_places(
        self,
        latitude: float,
        longitude: float,
        radius_km: float,
        query_terms: List[str],
        category: str,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Tuple[List[Dict[str, Any]], str]:
        """Bounded geographic Nominatim search around GPS coordinates (fallback when Overpass times out)."""
        delta_lat = max(0.02, radius_km / 111.0)
        cos_lat = max(0.2, abs(math.cos(math.radians(latitude))))
        delta_lon = max(0.02, radius_km / (111.0 * cos_lat))
        viewbox = f"{longitude - delta_lon:.6f},{latitude + delta_lat:.6f},{longitude + delta_lon:.6f},{latitude - delta_lat:.6f}"
        headers = {"User-Agent": "SeniorCare-ElderlySeva/1.0 (contact@seniorcare.local)"}

        results: List[Dict[str, Any]] = []
        seen = set()
        any_http_ok = False
        last_error: Optional[Exception] = None

        for term in query_terms:
            params = {
                "q": term,
                "format": "jsonv2",
                "bounded": 1,
                "viewbox": viewbox,
                "addressdetails": 1,
                "extratags": 1,
                "limit": 20,
            }
            try:
                if http_client is not None:
                    res = await http_client.get(
                        settings.NOMINATIM_API_URL, params=params, headers=headers, timeout=10.0
                    )
                else:
                    async with httpx.AsyncClient(timeout=10.0) as client:
                        res = await client.get(settings.NOMINATIM_API_URL, params=params, headers=headers)
            except Exception as exc:
                last_error = exc
                continue

            if res.status_code != 200:
                last_error = RuntimeError(f"Nominatim HTTP {res.status_code}")
                continue

            any_http_ok = True
            items = res.json()
            if not isinstance(items, list):
                continue

            for item in items:
                lat_raw = item.get("lat")
                lon_raw = item.get("lon")
                if lat_raw is None or lon_raw is None:
                    continue
                lat_f = float(lat_raw)
                lon_f = float(lon_raw)
                dist = haversine_km(latitude, longitude, lat_f, lon_f)
                if dist > max(radius_km * 1.5, 5.0):
                    continue

                extratags = item.get("extratags") or {}
                addr = item.get("address") or {}
                raw_name = str(item.get("name") or "").strip()
                if not raw_name:
                    disp = str(item.get("display_name") or "").strip()
                    raw_name = disp.split(",")[0].strip() if disp else ""
                if not raw_name:
                    continue

                dedup_key = (raw_name.lower(), round(lat_f, 4), round(lon_f, 4))
                if dedup_key in seen:
                    continue
                seen.add(dedup_key)

                full_addr = str(item.get("display_name") or "").strip()
                if not full_addr:
                    parts = [addr.get("road"), addr.get("suburb"), addr.get("city") or addr.get("town"), addr.get("state")]
                    full_addr = ", ".join(str(p).strip() for p in parts if p) or f"Coordinates: {lat_f:.4f}, {lon_f:.4f}"

                phone = (
                    extratags.get("phone:emergency")
                    or extratags.get("contact:phone")
                    or extratags.get("phone")
                )
                emerg = str(extratags.get("emergency") or "").strip().lower()
                emerg_verified: Optional[bool] = True if emerg == "yes" else (False if emerg == "no" else None)

                city_val = addr.get("city") or addr.get("town") or addr.get("state_district") or addr.get("county")
                loc_val = addr.get("suburb") or addr.get("neighbourhood") or addr.get("city_district")

                if category == "hospital":
                    results.append(
                        {
                            "id": f"nom-{item.get('osm_type', 'node')}-{item.get('osm_id', raw_name)}",
                            "name": raw_name,
                            "address": full_addr,
                            "latitude": lat_f,
                            "longitude": lon_f,
                            "distance_km": dist,
                            "phone": str(phone).strip() if phone else None,
                            "helpline_phone": str(phone).strip() if phone else None,
                            "ambulance_phone": str(extratags.get("phone:emergency")).strip()
                            if extratags.get("phone:emergency")
                            else None,
                            "emergency_verified": emerg_verified,
                            "has_icu": True if extratags.get("icu") == "yes" else None,
                            "source": "OpenStreetMap Nominatim",
                        }
                    )
                else:
                    spec = (
                        extratags.get("healthcare:speciality")
                        or extratags.get("speciality")
                        or ("Clinic & General Practice" if "clinic" in term else "Medical Specialist / Clinic")
                    )
                    results.append(
                        {
                            "id": f"nom-doc-{item.get('osm_type', 'node')}-{item.get('osm_id', raw_name)}",
                            "full_name": raw_name,
                            "specialization": str(spec).replace(";", ", ").title(),
                            "qualifications": "Registered Medical Facility",
                            "hospital_affiliation": raw_name,
                            "clinic_address": full_addr,
                            "clinic_city": str(city_val).strip() if city_val else None,
                            "clinic_locality": str(loc_val).strip() if loc_val else None,
                            "contact_phone": str(phone).strip() if phone else None,
                            "available_days": "Mon–Sat",
                            "available_hours": str(extratags.get("opening_hours") or "Call clinic for timings"),
                            "consultation_fee": None,
                            "rating_average": None,
                            "is_verified": False,
                            "is_platform_verified": False,
                            "can_book_in_app": False,
                            "latitude": lat_f,
                            "longitude": lon_f,
                            "distance_km": dist,
                            "source": "OpenStreetMap Nominatim",
                        }
                    )

        if not any_http_ok:
            raise HTTPException(
                status_code=503,
                detail="Nearby geospatial provider is unreachable right now. Please retry shortly."
                if last_error is None
                else f"Nearby geospatial provider is unreachable right now ({type(last_error).__name__}).",
            )

        return results, "nominatim"

    async def find_nearby_hospitals(
        self,
        latitude: Optional[float],
        longitude: Optional[float],
        radius_km: float = 10.0,
        location_query: Optional[str] = None,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Dict[str, Any]:
        if (latitude is None) != (longitude is None):
            raise HTTPException(
                status_code=422,
                detail="Both latitude and longitude must be provided together.",
            )

        resolved_label: Optional[str] = None
        if latitude is None and longitude is None:
            if not location_query or not location_query.strip():
                raise HTTPException(
                    status_code=422,
                    detail="Provide GPS latitude/longitude or a manual location_query.",
                )
            latitude, longitude, resolved_label = await self.geocode_location(
                location_query,
                http_client=http_client,
            )
        else:
            rev = await self.reverse_geocode_location(latitude, longitude, http_client=http_client)
            resolved_label = rev.get("display_name")

        assert latitude is not None and longitude is not None

        provider_choice = (settings.HOSPITAL_PROVIDER or "auto").lower()
        use_google = provider_choice == "google_places" or (
            provider_choice == "auto" and bool(settings.GOOGLE_PLACES_API_KEY)
        )

        if use_google:
            if not settings.GOOGLE_PLACES_API_KEY:
                raise HTTPException(
                    status_code=503,
                    detail="GOOGLE_PLACES_API_KEY is required when HOSPITAL_PROVIDER=google_places.",
                )
            hospitals, provider_name = await self._query_google_places(
                latitude, longitude, radius_km, http_client=http_client
            )
        else:
            try:
                hospitals, provider_name = await self._query_overpass(
                    latitude, longitude, radius_km, http_client=http_client
                )
                if not hospitals:
                    nom_hospitals, nom_provider = await self._query_nominatim_places(
                        latitude, longitude, radius_km, ["hospital"], "hospital", http_client=http_client
                    )
                    if nom_hospitals:
                        hospitals, provider_name = nom_hospitals, nom_provider
            except HTTPException:
                hospitals, provider_name = await self._query_nominatim_places(
                    latitude, longitude, radius_km, ["hospital"], "hospital", http_client=http_client
                )

        hospitals.sort(key=lambda item: item["distance_km"])

        query_coords: Dict[str, Any] = {
            "latitude": round(latitude, 6),
            "longitude": round(longitude, 6),
            "radius_km": radius_km,
        }
        if resolved_label:
            query_coords["resolved_location"] = resolved_label

        return {
            "success": True,
            "provider": provider_name,
            "query_coordinates": query_coords,
            "count": len(hospitals),
            "hospitals": hospitals,
        }

    async def _query_google_places(
        self,
        latitude: float,
        longitude: float,
        radius_km: float,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Tuple[List[Dict[str, Any]], str]:
        endpoint = "https://places.googleapis.com/v1/places:searchNearby"
        radius_meters = min(max(radius_km * 1000.0, 500.0), 50000.0)
        headers = {
            "Content-Type": "application/json",
            "X-Goog-Api-Key": settings.GOOGLE_PLACES_API_KEY or "",
            "X-Goog-FieldMask": (
                "places.id,places.displayName,places.formattedAddress,"
                "places.location,places.nationalPhoneNumber,places.internationalPhoneNumber"
            ),
        }
        payload = {
            "includedTypes": ["hospital"],
            "maxResultCount": 20,
            "locationRestriction": {
                "circle": {
                    "center": {"latitude": latitude, "longitude": longitude},
                    "radius": radius_meters,
                }
            },
        }

        try:
            if http_client is not None:
                res = await http_client.post(endpoint, json=payload, headers=headers, timeout=12.0)
            else:
                async with httpx.AsyncClient(timeout=12.0) as client:
                    res = await client.post(endpoint, json=payload, headers=headers)
        except Exception as exc:
            logger.warning("[HospitalLookup] Google Places request error: %s", exc)
            raise HTTPException(status_code=503, detail="Nearby hospital provider unavailable.")

        if res.status_code != 200:
            raise HTTPException(
                status_code=503,
                detail=f"Google Places hospital lookup failed (HTTP {res.status_code}).",
            )

        places = (res.json() or {}).get("places") or []
        results: List[Dict[str, Any]] = []
        for place in places:
            loc = place.get("location") or {}
            p_lat = loc.get("latitude")
            p_lng = loc.get("longitude")
            if p_lat is None or p_lng is None:
                continue
            display = place.get("displayName") or {}
            name = str(display.get("text") or "").strip()
            if not name:
                continue
            phone = place.get("nationalPhoneNumber") or place.get("internationalPhoneNumber")
            results.append(
                {
                    "id": str(place.get("id") or name),
                    "name": name,
                    "address": place.get("formattedAddress") or "Address unavailable",
                    "latitude": float(p_lat),
                    "longitude": float(p_lng),
                    "distance_km": haversine_km(latitude, longitude, float(p_lat), float(p_lng)),
                    "phone": phone,
                    "helpline_phone": phone,
                    "ambulance_phone": None,
                    "emergency_verified": None,
                    "has_icu": None,
                    "source": "Google Places API",
                }
            )
        return results, "google_places"

    async def _query_overpass(
        self,
        latitude: float,
        longitude: float,
        radius_km: float,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Tuple[List[Dict[str, Any]], str]:
        radius_m = int(min(max(radius_km * 1000.0, 500.0), 50000.0))
        query = (
            f"[out:json][timeout:12];"
            f"(node[\"amenity\"=\"hospital\"](around:{radius_m},{latitude},{longitude});"
            f"way[\"amenity\"=\"hospital\"](around:{radius_m},{latitude},{longitude});"
            f"relation[\"amenity\"=\"hospital\"](around:{radius_m},{latitude},{longitude}););"
            f"out center tags 30;"
        )
        headers = {"User-Agent": "SeniorCare-ElderlySeva/1.0 (contact@seniorcare.local)"}

        try:
            if http_client is not None:
                res = await http_client.post(
                    settings.OVERPASS_API_URL,
                    data={"data": query},
                    headers=headers,
                    timeout=6.0,
                )
            else:
                async with httpx.AsyncClient(timeout=6.0) as client:
                    res = await client.post(
                        settings.OVERPASS_API_URL,
                        data={"data": query},
                        headers=headers,
                    )
        except Exception as exc:
            logger.warning("[HospitalLookup] Overpass request error: %s: %s", type(exc).__name__, exc)
            raise HTTPException(
                status_code=503,
                detail="Nearby hospital provider is unreachable right now. Please try again shortly.",
            )

        if res.status_code != 200:
            raise HTTPException(
                status_code=503,
                detail=f"Nearby hospital provider error (HTTP {res.status_code}).",
            )

        elements = (res.json() or {}).get("elements") or []
        results: List[Dict[str, Any]] = []
        seen_names = set()
        for el in elements:
            tags = el.get("tags") or {}
            name = str(tags.get("name") or tags.get("name:en") or "").strip()
            if not name:
                continue
            lat_val = el.get("lat") if el.get("lat") is not None else (el.get("center") or {}).get("lat")
            lon_val = el.get("lon") if el.get("lon") is not None else (el.get("center") or {}).get("lon")
            if lat_val is None or lon_val is None:
                continue

            lat_f = float(lat_val)
            lon_f = float(lon_val)
            dedup_key = (name.lower(), round(lat_f, 4), round(lon_f, 4))
            if dedup_key in seen_names:
                continue
            seen_names.add(dedup_key)

            addr_parts = [
                tags.get("addr:full"),
                tags.get("addr:housenumber"),
                tags.get("addr:street"),
                tags.get("addr:suburb") or tags.get("addr:neighbourhood"),
                tags.get("addr:city") or tags.get("addr:town") or tags.get("addr:district"),
                tags.get("addr:state"),
            ]
            cleaned_parts = [str(p).strip() for p in addr_parts if p and str(p).strip()]
            address = ", ".join(cleaned_parts) if cleaned_parts else f"Coordinates: {lat_f:.4f}, {lon_f:.4f}"

            phone = (
                tags.get("phone:emergency")
                or tags.get("contact:phone")
                or tags.get("phone")
            )
            emergency_tag = str(tags.get("emergency") or "").strip().lower()
            emergency_verified: Optional[bool]
            if emergency_tag == "yes":
                emergency_verified = True
            elif emergency_tag == "no":
                emergency_verified = False
            else:
                emergency_verified = None

            results.append(
                {
                    "id": f"osm-{el.get('type', 'node')}-{el.get('id', name)}",
                    "name": name,
                    "address": address,
                    "latitude": lat_f,
                    "longitude": lon_f,
                    "distance_km": haversine_km(latitude, longitude, lat_f, lon_f),
                    "phone": str(phone).strip() if phone else None,
                    "helpline_phone": str(phone).strip() if phone else None,
                    "ambulance_phone": str(tags.get("phone:emergency")).strip()
                    if tags.get("phone:emergency")
                    else None,
                    "emergency_verified": emergency_verified,
                    "has_icu": True if tags.get("icu") == "yes" else None,
                    "source": "OpenStreetMap Overpass",
                }
            )

        return results, "overpass"

    async def find_nearby_doctors_and_clinics(
        self,
        latitude: float,
        longitude: float,
        radius_km: float = 10.0,
        specialization: Optional[str] = None,
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> Tuple[List[Dict[str, Any]], str]:
        """Find nearby clinics & doctor practices around (latitude, longitude)."""
        radius_m = int(min(max(radius_km * 1000.0, 500.0), 50000.0))
        query = (
            f"[out:json][timeout:6];"
            f"(node[\"amenity\"~\"clinic|doctors\"](around:{radius_m},{latitude},{longitude});"
            f"way[\"amenity\"~\"clinic|doctors\"](around:{radius_m},{latitude},{longitude}););"
            f"out center tags 25;"
        )
        headers = {"User-Agent": "SeniorCare-ElderlySeva/1.0 (contact@seniorcare.local)"}
        try:
            if http_client is not None:
                res = await http_client.post(
                    settings.OVERPASS_API_URL, data={"data": query}, headers=headers, timeout=6.0
                )
            else:
                async with httpx.AsyncClient(timeout=6.0) as client:
                    res = await client.post(settings.OVERPASS_API_URL, data={"data": query}, headers=headers)

            if res.status_code == 200:
                elements = (res.json() or {}).get("elements") or []
                overpass_docs: List[Dict[str, Any]] = []
                seen = set()
                for el in elements:
                    tags = el.get("tags") or {}
                    name = str(tags.get("name") or tags.get("name:en") or "").strip()
                    if not name:
                        continue
                    lat_val = el.get("lat") if el.get("lat") is not None else (el.get("center") or {}).get("lat")
                    lon_val = el.get("lon") if el.get("lon") is not None else (el.get("center") or {}).get("lon")
                    if lat_val is None or lon_val is None:
                        continue
                    lat_f, lon_f = float(lat_val), float(lon_val)
                    key = (name.lower(), round(lat_f, 4), round(lon_f, 4))
                    if key in seen:
                        continue
                    seen.add(key)
                    spec = str(
                        tags.get("healthcare:speciality")
                        or tags.get("speciality")
                        or ("Clinic & General Care" if tags.get("amenity") == "clinic" else "Medical Practitioner")
                    ).replace(";", ", ").title()
                    if specialization and specialization.strip().lower() not in spec.lower() and specialization.strip().lower() not in name.lower():
                        continue
                    addr_parts = [
                        tags.get("addr:full"),
                        tags.get("addr:street"),
                        tags.get("addr:suburb") or tags.get("addr:neighbourhood"),
                        tags.get("addr:city") or tags.get("addr:town"),
                    ]
                    address = ", ".join(str(p).strip() for p in addr_parts if p) or f"Coordinates: {lat_f:.4f}, {lon_f:.4f}"
                    phone = tags.get("contact:phone") or tags.get("phone")
                    overpass_docs.append(
                        {
                            "id": f"osm-doc-{el.get('type', 'node')}-{el.get('id', name)}",
                            "full_name": name,
                            "specialization": spec,
                            "qualifications": "Registered Medical Clinic",
                            "hospital_affiliation": name,
                            "clinic_address": address,
                            "clinic_city": tags.get("addr:city") or tags.get("addr:town"),
                            "clinic_locality": tags.get("addr:suburb") or tags.get("addr:neighbourhood"),
                            "contact_phone": str(phone).strip() if phone else None,
                            "available_days": "Mon–Sat",
                            "available_hours": str(tags.get("opening_hours") or "Call clinic for timings"),
                            "consultation_fee": None,
                            "rating_average": None,
                            "is_verified": False,
                            "is_platform_verified": False,
                            "can_book_in_app": False,
                            "latitude": lat_f,
                            "longitude": lon_f,
                            "distance_km": haversine_km(latitude, longitude, lat_f, lon_f),
                            "source": "OpenStreetMap Overpass",
                        }
                    )
                if overpass_docs:
                    overpass_docs.sort(key=lambda item: item["distance_km"])
                    return overpass_docs, "overpass"
        except Exception as exc:
            logger.debug("[HospitalLookup] Overpass clinic query failed, trying Nominatim: %s", exc)

        spec_clean = specialization.strip() if specialization and specialization.strip() else None
        terms = [f"{spec_clean} clinic", f"{spec_clean} doctor"] if spec_clean else ["clinic", "doctor"]
        nom_docs, nom_prov = await self._query_nominatim_places(
            latitude, longitude, radius_km, terms, "doctor", http_client=http_client
        )
        nom_docs.sort(key=lambda item: item["distance_km"])
        return nom_docs, nom_prov


hospital_lookup_service = HospitalLookupService()
