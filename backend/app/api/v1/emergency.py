import re
import uuid
from datetime import date, datetime, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.models.communication import Notification
from app.models.emergency import EmergencyContact, SOSEvent
from app.models.family import FamilyRelationship
from app.models.users import SeniorProfile
from app.schemas.emergency import SOSEventResponse, SOSResolveRequest, SOSTriggerRequest
from app.services.activity_service import activity_service

router = APIRouter(prefix="/emergency", tags=["Emergency SOS"])


async def _resolve_senior_id(current_user: dict, db: AsyncSession, senior_id_str: Optional[str] = None) -> uuid.UUID:
    """Helper to get or ensure a SeniorProfile.id for current user."""
    user_id = uuid.UUID(current_user["sub"])
    if not senior_id_str or senior_id_str in ("me", "current") or senior_id_str == str(user_id):
        stmt = select(SeniorProfile).where(SeniorProfile.user_id == user_id)
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        # Auto-create if not existing
        profile = SeniorProfile(
            user_id=user_id,
            full_name=current_user.get("full_name") or current_user.get("name") or "Elder Citizen",
            date_of_birth=date(1955, 1, 1),
            gender="other",
            address="Primary Residence",
            city="City",
            postal_code="110001"
        )
        db.add(profile)
        await db.commit()
        await db.refresh(profile)
        return profile.id

    try:
        parsed_uuid = uuid.UUID(senior_id_str)
        stmt = select(SeniorProfile).where((SeniorProfile.id == parsed_uuid) | (SeniorProfile.user_id == parsed_uuid))
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        return parsed_uuid
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid senior ID")


async def _assert_emergency_access(resolved_senior_id: uuid.UUID, current_user: dict, db: AsyncSession) -> None:
    """Allow access only to the senior owner, active linked family members, or admins."""
    if current_user.get("role") == "admin":
        return
    user_id = uuid.UUID(current_user["sub"])
    own = (
        await db.execute(
            select(SeniorProfile.id).where(
                SeniorProfile.id == resolved_senior_id,
                SeniorProfile.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if own is not None:
        return
    rel = (
        await db.execute(
            select(FamilyRelationship.id).where(
                FamilyRelationship.senior_id == resolved_senior_id,
                FamilyRelationship.family_user_id == user_id,
                FamilyRelationship.status == "active",
            )
        )
    ).scalar_one_or_none()
    if rel is not None:
        return
    raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized to access this senior's emergency data")


# ==============================================================================
# EMERGENCY CONTACTS CRUD
# ==============================================================================

@router.get("/contacts")
async def get_emergency_contacts(
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Retrieve configured emergency contacts for the authorized senior."""
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    stmt = (
        select(EmergencyContact)
        .where(EmergencyContact.senior_id == resolved_id)
        .order_by(EmergencyContact.priority_order, EmergencyContact.created_at)
    )
    contacts = (await db.execute(stmt)).scalars().all()

    return {
        "status": "success",
        "contacts": [
            {
                "id": str(c.id),
                "name": c.contact_name,
                "phone": c.phone_number,
                "relationship": c.relationship,
                "priority": c.priority_order,
                "is_active": c.is_active
            }
            for c in contacts
        ]
    }


def _validate_contact_phone(raw_phone: str) -> str:
    cleaned = raw_phone.strip()
    if not re.fullmatch(r"^\+?[0-9\-\s()]{7,20}$", cleaned) or len(re.sub(r"\D", "", cleaned)) < 7:
        raise HTTPException(status_code=400, detail="Valid emergency phone number (at least 7 digits) is required.")
    return cleaned


@router.post("/contacts", status_code=status.HTTP_201_CREATED)
async def add_emergency_contact(
    payload: dict,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Add a new emergency contact (family member, neighbor, doctor)."""
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    name = (payload.get("contact_name") or payload.get("name") or "").strip()
    phone = payload.get("phone_number") or payload.get("phone") or ""
    if not name or not phone:
        raise HTTPException(status_code=400, detail="Name and phone number are required.")
    validated_phone = _validate_contact_phone(str(phone))

    contact = EmergencyContact(
        senior_id=resolved_id,
        contact_name=name,
        phone_number=validated_phone,
        relationship=(payload.get("relationship") or "Family").strip(),
        priority_order=max(1, int(payload.get("priority", 1))),
        is_active=True
    )
    db.add(contact)
    await db.commit()
    await db.refresh(contact)

    return {
        "status": "success",
        "message": f"Emergency contact '{contact.contact_name}' added.",
        "contact": {
            "id": str(contact.id),
            "name": contact.contact_name,
            "phone": contact.phone_number,
            "relationship": contact.relationship,
            "priority": contact.priority_order,
            "is_active": contact.is_active
        }
    }


@router.put("/contacts/{contact_id}")
@router.patch("/contacts/{contact_id}")
async def update_emergency_contact(
    contact_id: uuid.UUID,
    payload: dict,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Update an authorized senior's emergency contact."""
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    stmt = select(EmergencyContact).where(
        EmergencyContact.id == contact_id,
        EmergencyContact.senior_id == resolved_id
    )
    contact = (await db.execute(stmt)).scalars().first()
    if not contact:
        raise HTTPException(status_code=404, detail="Emergency contact not found.")

    if "name" in payload or "contact_name" in payload:
        new_name = str(payload.get("contact_name") or payload.get("name") or "").strip()
        if not new_name:
            raise HTTPException(status_code=400, detail="Contact name cannot be empty.")
        contact.contact_name = new_name
    if "phone" in payload or "phone_number" in payload:
        contact.phone_number = _validate_contact_phone(str(payload.get("phone_number") or payload.get("phone") or ""))
    if "relationship" in payload and payload["relationship"]:
        contact.relationship = str(payload["relationship"]).strip()
    if "priority" in payload and payload["priority"] is not None:
        contact.priority_order = max(1, int(payload["priority"]))
    if "is_active" in payload:
        contact.is_active = bool(payload["is_active"])

    await db.commit()
    await db.refresh(contact)
    return {
        "status": "success",
        "message": f"Emergency contact '{contact.contact_name}' updated.",
        "contact": {
            "id": str(contact.id),
            "name": contact.contact_name,
            "phone": contact.phone_number,
            "relationship": contact.relationship,
            "priority": contact.priority_order,
            "is_active": contact.is_active
        }
    }


@router.delete("/contacts/{contact_id}")
async def delete_emergency_contact(
    contact_id: uuid.UUID,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Delete an emergency contact."""
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    stmt = select(EmergencyContact).where(
        EmergencyContact.id == contact_id,
        EmergencyContact.senior_id == resolved_id
    )
    contact = (await db.execute(stmt)).scalars().first()
    if not contact:
        raise HTTPException(status_code=404, detail="Emergency contact not found.")

    await db.delete(contact)
    await db.commit()
    return {"status": "success", "message": "Emergency contact deleted."}


# ==============================================================================
# SOS TRIGGER & RESOLVE
# ==============================================================================

@router.post("/sos", response_model=SOSEventResponse, status_code=status.HTTP_201_CREATED)
async def trigger_emergency_sos(
    payload: SOSTriggerRequest,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Urgent SOS trigger from Flutter SOS button.
    Records event in PostgreSQL sos_events table with GPS latitude and longitude,
    and initiates family alert broadcast.
    """
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    now = datetime.now(timezone.utc)

    # Count active configured contacts to notify
    c_stmt = select(EmergencyContact).where(EmergencyContact.senior_id == resolved_id, EmergencyContact.is_active == True)
    contacts = (await db.execute(c_stmt)).scalars().all()
    notified_count = len(contacts)

    sos = SOSEvent(
        senior_id=resolved_id,
        triggered_at=now,
        trigger_source=payload.trigger_source,
        latitude=payload.latitude,
        longitude=payload.longitude,
        approximate_address=payload.approximate_address or "Current Live Location",
        battery_level_percent=payload.battery_level_percent or 100,
        status="active",
        broadcast_payload={
            "contacts_configured": [c.contact_name for c in contacts],
            "channels": ["push_notification"]
        }
    )
    db.add(sos)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="sos_triggered",
        event_title="EMERGENCY SOS ALERT TRIGGERED",
        description=f"Triggered via {payload.trigger_source}. Location: {payload.approximate_address or 'GPS Coordinates'}",
        actor_user_id=uuid.UUID(current_user["sub"]),
        metadata={"sos_id": str(sos.id), "lat": payload.latitude, "lng": payload.longitude}
    )

    # Persist synchronized in-app Notifications for senior and active linked family
    sp_uid = (
        await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == resolved_id))
    ).scalar_one_or_none()
    fam_uids = (
        await db.execute(
            select(FamilyRelationship.family_user_id).where(
                FamilyRelationship.senior_id == resolved_id,
                FamilyRelationship.status == "active",
            )
        )
    ).scalars().all()
    recipient_uids = set(fam_uids)
    if sp_uid:
        recipient_uids.add(sp_uid)
    for target_uid in recipient_uids:
        db.add(
            Notification(
                user_id=target_uid,
                title="EMERGENCY SOS ALERT!",
                body=f"Emergency SOS triggered ({payload.trigger_source}) at {sos.approximate_address}.",
                category="sos_emergency",
                deep_link_screen="sos",
                reference_entity_id=sos.id,
            )
        )

    await db.commit()
    await db.refresh(sos)

    # Queue high-priority SOS broadcast in Celery (with local direct fallback when Redis is offline)
    notification_mode = "unavailable"
    fcm_sent_count = 0
    try:
        import socket
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(0.1)
        redis_live = (sock.connect_ex(("localhost", 6379)) == 0)
        sock.close()
        if redis_live:
            from app.workers.tasks import dispatch_emergency_sos
            dispatch_emergency_sos.delay(str(sos.id), payload.latitude, payload.longitude)
            notification_mode = "queued_celery"
        else:
            from app.services.fcm_service import fcm_service
            fcm_res = await fcm_service.send_to_senior_and_family(
                db=db,
                senior_id=sos.senior_id,
                title="EMERGENCY SOS ALERT!",
                body=f"Emergency SOS triggered! Senior needs immediate assistance at {sos.approximate_address}.",
                data={"type": "sos_emergency", "event_id": str(sos.id)}
            )
            fcm_mode = fcm_res.get("mode")
            if fcm_mode == "live" and fcm_res.get("sent", 0) > 0:
                notification_mode = "live_fcm"
                fcm_sent_count = int(fcm_res.get("sent", 0))
            elif fcm_mode == "simulation":
                notification_mode = "simulated_no_fcm"
            elif fcm_res.get("status") in ("no_active_tokens", "no_recipients"):
                notification_mode = fcm_res["status"]
            elif fcm_mode == "error":
                notification_mode = "fcm_error"
    except Exception:
        notification_mode = "dispatch_error"

    if notification_mode == "live_fcm":
        msg = f"Emergency SOS recorded and push alert delivered to {fcm_sent_count} device(s)."
    elif notification_mode == "queued_celery":
        msg = "Emergency SOS recorded and alert queued via Celery."
    else:
        msg = (
            "Emergency SOS recorded in database with GPS coordinates. "
            "Live push/SMS delivery is unavailable without Firebase/Twilio credentials or active tokens; "
            "call 112 / 108 directly in a real emergency."
        )

    return {
        "sos_event_id": sos.id,
        "status": sos.status,
        "triggered_at": sos.triggered_at,
        "notified_contacts_count": notified_count,
        "notification_mode": notification_mode,
        "fcm_sent_count": fcm_sent_count,
        "sms_supported": False,
        "message": msg,
    }


@router.post("/sos/{event_id}/resolve")
async def resolve_emergency_sos(
    event_id: uuid.UUID,
    payload: SOSResolveRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Close active SOS event after help arrives or dismiss as false alarm.
    """
    stmt = select(SOSEvent).where(SOSEvent.id == event_id)
    sos = (await db.execute(stmt)).scalars().first()
    if not sos:
        raise HTTPException(status_code=404, detail="SOS event not found.")

    await _assert_emergency_access(sos.senior_id, current_user, db)

    user_id = uuid.UUID(current_user["sub"])
    now = datetime.now(timezone.utc)
    sos.status = payload.resolution_status
    sos.resolved_at = now
    sos.resolved_by_user_id = user_id
    sos.resolution_notes = payload.notes or f"Marked as {payload.resolution_status}"

    await activity_service.log_activity(
        db=db,
        senior_id=sos.senior_id,
        event_type="sos_resolved",
        event_title=f"SOS Incident Marked as {payload.resolution_status}",
        description=sos.resolution_notes,
        actor_user_id=user_id,
        metadata={"sos_id": str(sos.id), "resolution": payload.resolution_status}
    )

    fam_uids = (
        await db.execute(
            select(FamilyRelationship.family_user_id).where(
                FamilyRelationship.senior_id == sos.senior_id,
                FamilyRelationship.status == "active",
            )
        )
    ).scalars().all()
    sp_uid = (
        await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == sos.senior_id))
    ).scalar_one_or_none()
    recipient_uids = set(fam_uids)
    if sp_uid:
        recipient_uids.add(sp_uid)
    for target_uid in recipient_uids:
        db.add(
            Notification(
                user_id=target_uid,
                title=f"SOS Update: {payload.resolution_status.replace('_', ' ').title()}",
                body=sos.resolution_notes or f"Emergency incident marked as {payload.resolution_status}.",
                category="sos_resolved",
                deep_link_screen="sos",
                reference_entity_id=sos.id,
            )
        )

    await db.commit()
    return {
        "sos_event_id": sos.id,
        "status": sos.status,
        "message": f"Emergency incident marked as {payload.resolution_status}."
    }


@router.get("/sos/history")
async def get_sos_history(
    senior_id: Optional[str] = Query(None),
    limit: int = 15,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve past emergency SOS alerts history for the senior.
    """
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    await _assert_emergency_access(resolved_id, current_user, db)
    stmt = (
        select(SOSEvent)
        .where(SOSEvent.senior_id == resolved_id)
        .order_by(desc(SOSEvent.triggered_at))
        .limit(limit)
    )
    events = (await db.execute(stmt)).scalars().all()

    return {
        "status": "success",
        "events": [
            {
                "id": str(e.id),
                "status": e.status,
                "triggered_at": e.triggered_at.isoformat(),
                "latitude": float(e.latitude),
                "longitude": float(e.longitude),
                "address": e.approximate_address or "Current Live Location",
                "trigger_source": e.trigger_source,
                "resolved_at": e.resolved_at.isoformat() if e.resolved_at else None,
                "resolution_notes": e.resolution_notes
            }
            for e in events
        ]
    }
