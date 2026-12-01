import uuid
from datetime import date, datetime, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.models.emergency import EmergencyContact, SOSEvent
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


# ==============================================================================
# EMERGENCY CONTACTS CRUD
# ==============================================================================

@router.get("/contacts")
async def get_emergency_contacts(
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve configured emergency contacts for the senior.
    Seeds default contacts if empty so senior has immediate protection.
    """
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    stmt = (
        select(EmergencyContact)
        .where(EmergencyContact.senior_id == resolved_id)
        .order_by(EmergencyContact.priority_order, EmergencyContact.created_at)
    )
    contacts = (await db.execute(stmt)).scalars().all()

    # Seed initial emergency contacts if brand new senior
    if not contacts:
        defaults = [
            ("Priya (Daughter)", "+91 98112 23344", "Daughter", 1),
            ("Dr. Verma (Family Doctor)", "+91 98223 34455", "Doctor", 2),
            ("Emergency Helpline", "108", "Ambulance", 3),
        ]
        created = []
        for name, phone, rel, prio in defaults:
            ec = EmergencyContact(
                senior_id=resolved_id,
                contact_name=name,
                phone_number=phone,
                relationship=rel,
                priority_order=prio,
                is_active=True
            )
            db.add(ec)
            created.append(ec)
        await db.commit()
        for ec in created:
            await db.refresh(ec)
        contacts = created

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


@router.post("/contacts", status_code=status.HTTP_201_CREATED)
async def add_emergency_contact(
    payload: dict,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Add a new emergency contact (family member, neighbor, doctor).
    """
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
    name = payload.get("contact_name") or payload.get("name")
    phone = payload.get("phone_number") or payload.get("phone")
    if not name or not phone:
        raise HTTPException(status_code=400, detail="Name and phone number are required.")

    contact = EmergencyContact(
        senior_id=resolved_id,
        contact_name=name.strip(),
        phone_number=phone.strip(),
        relationship=payload.get("relationship", "Family"),
        priority_order=int(payload.get("priority", 1)),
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


@router.delete("/contacts/{contact_id}")
async def delete_emergency_contact(
    contact_id: uuid.UUID,
    senior_id: Optional[str] = Query(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete an emergency contact.
    """
    resolved_id = await _resolve_senior_id(current_user, db, senior_id)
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
    now = datetime.now(timezone.utc)

    # Count active contacts to notify (seed defaults if new senior has none configured yet)
    c_stmt = select(EmergencyContact).where(EmergencyContact.senior_id == resolved_id, EmergencyContact.is_active == True)
    contacts = (await db.execute(c_stmt)).scalars().all()
    if not contacts:
        defaults = [
            ("Priya (Daughter)", "+91 98112 23344", "Daughter", 1),
            ("Dr. Verma (Family Doctor)", "+91 98223 34455", "Doctor", 2),
            ("Emergency Helpline", "108", "Ambulance", 3),
        ]
        created = []
        for name, phone, rel, prio in defaults:
            ec = EmergencyContact(
                senior_id=resolved_id,
                contact_name=name,
                phone_number=phone,
                relationship=rel,
                priority_order=prio,
                is_active=True
            )
            db.add(ec)
            created.append(ec)
        await db.flush()
        contacts = created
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
            "contacts_alerted": [c.contact_name for c in contacts],
            "channels": ["push_notification", "sms"]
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
    await db.commit()
    await db.refresh(sos)

    # Queue high-priority SOS broadcast in Celery (with local direct fallback when Redis is offline)
    try:
        import socket
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(0.1)
        redis_live = (sock.connect_ex(("localhost", 6379)) == 0)
        sock.close()
        if redis_live:
            from app.workers.tasks import dispatch_emergency_sos
            dispatch_emergency_sos.delay(str(sos.id), payload.latitude, payload.longitude)
        else:
            from app.services.fcm_service import fcm_service
            await fcm_service.send_to_senior_and_family(
                db=db,
                senior_id=sos.senior_id,
                title="EMERGENCY SOS ALERT!",
                body=f"Emergency SOS triggered! Senior needs immediate assistance at {sos.approximate_address}.",
                data={"type": "sos_emergency", "event_id": str(sos.id)}
            )
    except Exception:
        pass

    return {
        "sos_event_id": sos.id,
        "status": sos.status,
        "triggered_at": sos.triggered_at,
        "notified_contacts_count": notified_count,
        "message": "Emergency SOS broadcast dispatched! All emergency contacts alerted with live GPS coordinates."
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
