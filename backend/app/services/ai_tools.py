import logging
import uuid
import secrets
from datetime import datetime, date, timezone, timedelta
from typing import Any, Dict, List, Optional
from fastapi import HTTPException
from sqlalchemy import select, and_, or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.permissions import check_senior_rebac_access
from app.models.appointments import DoctorAppointment
from app.models.communication import Notification
from app.models.users import User, SeniorProfile, DoctorProfile, CaregiverProfile, FamilyProfile
from app.models.healthcare import (
    Medicine, MedicineSchedule, MedicineLog, HealthRecord, HealthDocumentRecord
)
from app.models.emergency import EmergencyContact, SOSEvent
from app.models.caregivers import Booking, Service
from app.models.family import FamilyNote, FamilyRelationship
from app.services.activity_service import activity_service
from app.services.fcm_service import FCMService

logger = logging.getLogger(__name__)
fcm_service = FCMService()


def get_user_display_name(user: User) -> str:
    """Safe helper to obtain display name for any user role."""
    if getattr(user, "senior_profile", None) and getattr(user.senior_profile, "full_name", None):
        return user.senior_profile.full_name
    if getattr(user, "family_profile", None) and getattr(user.family_profile, "full_name", None):
        return user.family_profile.full_name
    if getattr(user, "caregiver_profile", None) and getattr(user.caregiver_profile, "full_name", None):
        return user.caregiver_profile.full_name
    if getattr(user, "doctor_profile", None) and getattr(user.doctor_profile, "full_name", None):
        return user.doctor_profile.full_name
    return getattr(user, "full_name", None) or getattr(user, "phone_number", "User")


# OpenAI-compatible function calling schemas
AI_TOOL_DEFINITIONS = [
    {
        "type": "function",
        "function": {
            "name": "get_today_medicines",
            "description": "Fetch the senior's scheduled medicines for today and their taken/pending status.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_recent_vitals",
            "description": "Fetch the senior's most recent vital health measurements (BP, sugar, pulse, SpO2).",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_health_document_summary",
            "description": "Retrieve recent doctor prescriptions, diagnostic reports, and medical summaries.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_upcoming_bookings",
            "description": "Check upcoming caregiver visits and home healthcare bookings.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_doctor_contact",
            "description": "Look up contact details, clinic hours, and phone numbers for doctors and clinics.",
            "parameters": {
                "type": "object",
                "properties": {
                    "doctor_name": {
                        "type": "string",
                        "description": "Optional doctor full or partial name to filter by"
                    }
                },
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_upcoming_appointments",
            "description": "Retrieve upcoming scheduled clinic or home doctor appointments for the senior.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_missed_doses",
            "description": "Check today's missed, skipped, pending, and next due medicine doses for the senior.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_notifications_summary",
            "description": "Retrieve the user's recent unread and read care alerts and notifications.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "get_family_contacts",
            "description": "Retrieve registered emergency contacts and family phone numbers for the senior.",
            "parameters": {
                "type": "object",
                "properties": {},
                "required": []
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "log_medicine_taken",
            "description": "Record that the senior has taken their prescribed medicine dose. Requires user confirmation.",
            "parameters": {
                "type": "object",
                "properties": {
                    "medicine_name": {
                        "type": "string",
                        "description": "Name of the medicine taken (e.g., Metformin, Amlodipine)"
                    },
                    "notes": {
                        "type": "string",
                        "description": "Optional notes or remarks"
                    }
                },
                "required": ["medicine_name"]
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "send_family_note",
            "description": "Share a personal check-in note or message with linked family members. Requires user confirmation.",
            "parameters": {
                "type": "object",
                "properties": {
                    "message_text": {
                        "type": "string",
                        "description": "The message content to send to family members"
                    }
                },
                "required": ["message_text"]
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "trigger_emergency_sos",
            "description": "Immediately trigger emergency SOS distress alert. Dispatches alerts to family and emergency contacts.",
            "parameters": {
                "type": "object",
                "properties": {
                    "reason": {
                        "type": "string",
                        "description": "Description of the medical emergency or distress"
                    }
                },
                "required": ["reason"]
            }
        }
    }
]


# ==============================================================================
# READ-ONLY TOOLS
# ==============================================================================

async def execute_get_today_medicines(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve today's active medicines and logs."""
    try:
        await check_senior_rebac_access(senior_id, "medicines", "view_only", user, db)
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}

    # Fetch active medicines with schedules
    stmt = (
        select(Medicine)
        .where(Medicine.senior_id == senior_id, Medicine.is_active == True)
        .options(selectinload(Medicine.schedules))
    )
    medicines = (await db.execute(stmt)).scalars().all()

    today_start = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)

    # Fetch today's logs
    log_stmt = (
        select(MedicineLog)
        .where(MedicineLog.senior_id == senior_id, MedicineLog.logged_at >= today_start)
    )
    logs = (await db.execute(log_stmt)).scalars().all()
    logged_schedule_ids = {l.schedule_id: l.status for l in logs}

    schedule_list = []
    for med in medicines:
        for sched in med.schedules:
            status = logged_schedule_ids.get(sched.id, "pending")
            schedule_list.append({
                "medicine_id": str(med.id),
                "medicine_name": med.name,
                "dosage_strength": med.dosage_strength,
                "form": med.form,
                "meal_relation": med.meal_relation,
                "time_of_day": sched.time_of_day.strftime("%H:%M"),
                "status": status,
                "remaining_quantity": med.remaining_quantity
            })

    schedule_list.sort(key=lambda x: x["time_of_day"])

    return {
        "senior_id": str(senior_id),
        "total_medicines": len(medicines),
        "schedules": schedule_list,
        "summary": f"{len(schedule_list)} dose(s) scheduled for today. {sum(1 for s in schedule_list if s['status'] == 'taken')} completed."
    }


async def execute_get_recent_vitals(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve the senior's latest vital signs."""
    try:
        await check_senior_rebac_access(senior_id, "health_records", "view_only", user, db)
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}

    stmt = (
        select(HealthRecord)
        .where(HealthRecord.senior_id == senior_id)
        .order_by(HealthRecord.recorded_at.desc())
        .limit(5)
    )
    records = (await db.execute(stmt)).scalars().all()

    vitals = []
    for r in records:
        vitals.append({
            "record_id": str(r.id),
            "title": r.title,
            "recorded_at": r.recorded_at.isoformat(),
            "bp": f"{r.vital_bp_systolic}/{r.vital_bp_diastolic} mmHg" if r.vital_bp_systolic and r.vital_bp_diastolic else None,
            "blood_glucose": f"{r.vital_blood_glucose} mg/dL" if r.vital_blood_glucose else None,
            "heart_rate": f"{r.vital_heart_rate} bpm" if r.vital_heart_rate else None,
            "spo2": f"{r.vital_oxygen_saturation}%" if r.vital_oxygen_saturation else None,
            "temperature": f"{r.vital_temperature}°F" if r.vital_temperature else None,
            "notes": r.notes
        })

    latest = vitals[0] if vitals else None
    return {
        "senior_id": str(senior_id),
        "recent_records": vitals,
        "latest": latest,
        "summary": f"Latest BP: {latest.get('bp') if latest else 'None'}, Glucose: {latest.get('blood_glucose') if latest else 'None'}"
    }


async def execute_get_health_document_summary(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve recent medical documents and parsed key points."""
    try:
        await check_senior_rebac_access(senior_id, "health_records", "view_only", user, db)
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}

    filters = [HealthDocumentRecord.senior_id == senior_id]
    if getattr(user, "role", "") in ("family", "family_member"):
        filters.append(HealthDocumentRecord.is_family_shared == True)

    stmt = (
        select(HealthDocumentRecord)
        .where(*filters)
        .order_by(HealthDocumentRecord.document_date.desc())
        .limit(3)
    )
    docs = (await db.execute(stmt)).scalars().all()

    doc_summaries = []
    for d in docs:
        doc_summaries.append({
            "document_id": str(d.id),
            "title": d.title,
            "record_type": d.record_type,
            "document_date": d.document_date.isoformat(),
            "doctor_or_hospital": d.doctor_or_hospital,
            "diagnosis": d.diagnosis,
            "key_points": d.key_points
        })

    return {
        "senior_id": str(senior_id),
        "document_count": len(doc_summaries),
        "documents": doc_summaries
    }


async def execute_get_upcoming_bookings(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve upcoming caregiver visits and service bookings."""
    try:
        await check_senior_rebac_access(senior_id, "caregiver_bookings", "view_only", user, db)
    except HTTPException as e:
        return {"error": f"Permission denied: {e.detail}"}
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}

    stmt = (
        select(Booking, Service, CaregiverProfile)
        .join(Service, Service.id == Booking.service_id)
        .join(CaregiverProfile, CaregiverProfile.id == Booking.caregiver_id)
        .where(
            Booking.senior_id == senior_id,
            Booking.status.in_(["pending", "requested", "confirmed", "in_progress"])
        )
        .order_by(Booking.start_datetime.asc())
        .limit(5)
    )
    rows = (await db.execute(stmt)).all()

    booking_list = []
    for b, s, cp in rows:
        booking_list.append({
            "booking_id": str(b.id),
            "service_name": s.title,
            "caregiver_name": cp.full_name,
            "service_date": b.start_datetime.date().isoformat(),
            "start_time": b.start_datetime.strftime("%H:%M"),
            "end_time": b.end_datetime.strftime("%H:%M"),
            "status": b.status,
            "hourly_rate": float(b.hourly_rate_agreed)
        })

    return {
        "senior_id": str(senior_id),
        "upcoming_count": len(booking_list),
        "bookings": booking_list,
        "summary": f"{len(booking_list)} upcoming caregiver booking(s) scheduled."
    }


async def execute_get_doctor_contact(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID,
    doctor_name: Optional[str] = None,
) -> Dict[str, Any]:
    """Retrieve doctor directory and clinic contacts."""
    stmt = (
        select(DoctorProfile)
        .where(DoctorProfile.is_active == True)
    )
    if doctor_name and doctor_name.strip():
        clean_doc = doctor_name.strip().lstrip("Dr.").strip()
        if clean_doc:
            stmt = stmt.where(DoctorProfile.full_name.ilike(f"%{clean_doc}%"))
    stmt = stmt.limit(5)
    doctors = (await db.execute(stmt)).scalars().all()

    doc_list = []
    for d in doctors:
        doc_list.append({
            "doctor_id": str(d.id),
            "doctor_name": d.full_name,
            "specialization": d.specialization,
            "clinic_address": d.clinic_address,
            "clinic_city": d.clinic_city,
            "contact_phone": d.contact_phone,
            "available_days": d.available_days,
            "available_hours": d.available_hours
        })

    return {
        "senior_id": str(senior_id),
        "doctors": doc_list,
        "summary": f"Found {len(doc_list)} registered doctor(s) available for consultation."
    }


async def execute_get_upcoming_appointments(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve scheduled clinic or home doctor appointments for the senior."""
    try:
        await check_senior_rebac_access(senior_id, "health_records", "view_only", user, db)
    except HTTPException as e:
        return {"error": f"Permission denied: {e.detail}"}
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}

    stmt = (
        select(DoctorAppointment, DoctorProfile)
        .outerjoin(DoctorProfile, DoctorProfile.id == DoctorAppointment.doctor_id)
        .where(
            DoctorAppointment.senior_id == senior_id,
            DoctorAppointment.status.in_(["scheduled", "rescheduled"]),
        )
        .order_by(DoctorAppointment.scheduled_time.asc())
        .limit(5)
    )
    rows = (await db.execute(stmt)).all()
    appts = []
    for appt, doc in rows:
        appts.append({
            "appointment_id": str(appt.id),
            "doctor_id": str(appt.doctor_id),
            "doctor_name": doc.full_name if doc else "Consulting Physician",
            "specialization": doc.specialization if doc else None,
            "clinic_address": doc.clinic_address if doc else None,
            "contact_phone": doc.contact_phone if doc else None,
            "appointment_type": appt.appointment_type,
            "scheduled_time": appt.scheduled_time.isoformat() if appt.scheduled_time else None,
            "status": appt.status,
            "reason": appt.reason_for_consultation,
        })

    return {
        "senior_id": str(senior_id),
        "upcoming_count": len(appts),
        "appointments": appts,
        "next_appointment": appts[0] if appts else None,
        "summary": f"{len(appts)} upcoming doctor appointment(s) scheduled."
    }


async def execute_get_missed_doses(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Check today's missed, skipped, pending, and next due doses."""
    base = await execute_get_today_medicines(db, user, senior_id)
    if base.get("error"):
        return base

    schedules = base.get("schedules", [])
    missed = [s for s in schedules if s.get("status") == "missed"]
    skipped = [s for s in schedules if s.get("status") == "skipped"]
    pending = [s for s in schedules if s.get("status") == "pending"]
    now_hhmm = datetime.now(timezone.utc).strftime("%H:%M")
    due_next = next((s for s in pending if s.get("time_of_day", "99:99") >= now_hhmm), pending[0] if pending else None)

    return {
        "senior_id": str(senior_id),
        "missed_count": len(missed),
        "skipped_count": len(skipped),
        "pending_count": len(pending),
        "missed_doses": missed,
        "pending_doses": pending,
        "next_due": due_next,
        "schedules": schedules,
    }


async def execute_get_notifications_summary(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Fetch recent notifications belonging strictly to the authenticated user."""
    stmt = (
        select(Notification)
        .where(Notification.user_id == user.id)
        .order_by(Notification.sent_at.desc())
        .limit(8)
    )
    rows = (await db.execute(stmt)).scalars().all()
    unread = sum(1 for n in rows if not n.is_read)
    return {
        "user_id": str(user.id),
        "unread_count": unread,
        "notifications": [
            {
                "id": str(n.id),
                "title": n.title,
                "body": n.body,
                "category": n.category,
                "is_read": n.is_read,
                "sent_at": n.sent_at.isoformat() if n.sent_at else None,
            }
            for n in rows
        ],
    }


async def execute_get_family_contacts(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID
) -> Dict[str, Any]:
    """Retrieve registered emergency contacts and linked family members."""
    try:
        await check_senior_rebac_access(senior_id, "health_records", "view_only", user, db)
    except HTTPException as e:
        return {"error": f"Permission denied: {e.detail}"}
    except Exception as e:
        return {"error": f"Permission denied: {str(e)}"}
    # 1. Emergency Contacts table
    stmt = (
        select(EmergencyContact)
        .where(EmergencyContact.senior_id == senior_id, EmergencyContact.is_active == True)
        .order_by(EmergencyContact.priority_order.asc())
    )
    emergency_contacts = (await db.execute(stmt)).scalars().all()

    contacts_list = []
    for ec in emergency_contacts:
        contacts_list.append({
            "name": ec.contact_name,
            "relationship": ec.relationship,
            "phone_number": ec.phone_number,
            "priority": ec.priority_order,
            "type": "emergency_contact"
        })

    # 2. Linked active family relationships with User and FamilyProfile
    rel_stmt = (
        select(FamilyRelationship, User, FamilyProfile)
        .join(User, User.id == FamilyRelationship.family_user_id)
        .outerjoin(FamilyProfile, FamilyProfile.user_id == User.id)
        .where(FamilyRelationship.senior_id == senior_id, FamilyRelationship.status == "active")
    )
    rel_results = (await db.execute(rel_stmt)).all()
    for rel, u, fp in rel_results:
        display_name = fp.full_name if fp else "Family Member"
        contacts_list.append({
            "name": display_name,
            "relationship": rel.relation_type,
            "phone_number": u.phone_number,
            "type": "family_member"
        })

    return {
        "senior_id": str(senior_id),
        "contacts_count": len(contacts_list),
        "contacts": contacts_list,
        "summary": f"{len(contacts_list)} family & emergency contact(s) on file."
    }


# ==============================================================================
# STATE-CHANGING TOOLS
# ==============================================================================

async def execute_trigger_emergency_sos(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID,
    reason: str
) -> Dict[str, Any]:
    """
    Direct emergency SOS execution tool.
    Bypasses staging confirmations to immediately protect the elder in acute danger.
    """
    user_name = get_user_display_name(user)
    sos = SOSEvent(
        senior_id=senior_id,
        trigger_source="voice_assistant_keyword",
        latitude=0.0,
        longitude=0.0,
        status="active",
        broadcast_payload={
            "reason": reason,
            "triggered_by": str(user.id),
            "triggered_by_name": user_name
        }
    )
    db.add(sos)

    # Activity log
    await activity_service.log_activity(
        db=db,
        senior_id=senior_id,
        event_type="emergency_sos_triggered",
        event_title="Emergency SOS Triggered via Voice Assistant",
        description=f"Emergency distress recognized: {reason}",
        actor_user_id=user.id,
        actor_name=user_name,
        metadata={"sos_id": str(sos.id), "reason": reason}
    )

    # Persist in-app Notification rows & dispatch FCM push to senior/family
    try:
        sp_uid = (
            await db.execute(select(SeniorProfile.user_id).where(SeniorProfile.id == senior_id))
        ).scalar_one_or_none()
        rel_stmt = select(FamilyRelationship.family_user_id).where(
            FamilyRelationship.senior_id == senior_id,
            FamilyRelationship.status == "active"
        )
        family_user_ids = (await db.execute(rel_stmt)).scalars().all()
        recipient_uids = {uid for uid in family_user_ids if isinstance(uid, uuid.UUID)}
        if isinstance(sp_uid, uuid.UUID):
            recipient_uids.add(sp_uid)
        for uid_target in recipient_uids:
            db.add(
                Notification(
                    user_id=uid_target,
                    title="EMERGENCY SOS ALERT!",
                    body=f"Emergency distress alert triggered via voice assistant! Reason: {reason}",
                    category="sos_emergency",
                    deep_link_screen="sos",
                    reference_entity_id=sos.id,
                )
            )
        for fuid in family_user_ids:
            await fcm_service.send_to_user(
                db=db,
                user_id=fuid,
                title="EMERGENCY SOS ALERT!",
                body=f"Emergency distress alert for senior! Reason: {reason}",
                data={"event": "emergency_sos", "senior_id": str(senior_id), "sos_id": str(sos.id)}
            )
    except Exception as ex:
        logger.warning(f"Failed to dispatch FCM SOS alert: {ex}")

    await db.commit()
    await db.refresh(sos)

    return {
        "sos_id": str(sos.id),
        "status": "active",
        "message": "Emergency SOS triggered immediately. Family contacts alerted."
    }


async def stage_action_confirmation(
    action_name: str,
    action_parameters: Dict[str, Any],
    senior_id: uuid.UUID,
    user_id: uuid.UUID,
    title: str,
    description: str
) -> Dict[str, Any]:
    """
    Generates a secure confirmation token and staging metadata for two-step confirmation.
    """
    token = secrets.token_hex(24)
    expires_at = datetime.now(timezone.utc) + timedelta(minutes=settings.AI_CONFIRMATION_TIMEOUT_MINUTES)
    return {
        "confirmation_required": True,
        "confirmation_token": token,
        "confirmation_status": "pending",
        "action_name": action_name,
        "action_parameters": action_parameters,
        "title": title,
        "description": description,
        "expires_at": expires_at
    }


async def execute_confirmed_action(
    db: AsyncSession,
    user: User,
    senior_id: uuid.UUID,
    action_name: str,
    parameters: Dict[str, Any]
) -> Dict[str, Any]:
    """
    Executes a staged action once the user provides their confirmation token.
    """
    user_name = get_user_display_name(user)
    if action_name == "log_medicine_taken":
        medicine_name = (parameters.get("medicine_name") or "Scheduled Medicine").strip()
        notes = parameters.get("notes", "Recorded via AI Assistant")

        generic_names = {"", "scheduled medicine", "prescribed medicine", "medicine", "dawai", "dawa", "tablet", "pill"}
        is_generic = medicine_name.lower() in generic_names

        # Find matching active medicine
        med = None
        if not is_generic:
            med_stmt = (
                select(Medicine)
                .where(
                    Medicine.senior_id == senior_id,
                    Medicine.is_active == True,
                    Medicine.name.ilike(f"%{medicine_name}%")
                )
                .options(selectinload(Medicine.schedules))
            )
            med = (await db.execute(med_stmt)).scalars().first()
            if not med:
                return {
                    "success": False,
                    "error": f"No active prescription found matching '{medicine_name}'."
                }
        else:
            any_med_stmt = (
                select(Medicine)
                .where(Medicine.senior_id == senior_id, Medicine.is_active == True)
                .options(selectinload(Medicine.schedules))
            )
            med = (await db.execute(any_med_stmt)).scalars().first()

        if not med or not med.schedules:
            return {
                "success": False,
                "error": f"No active prescription or schedule found for '{medicine_name}'."
            }

        now = datetime.now(timezone.utc)
        today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)

        # Prefer first unlogged schedule for today when multiple doses exist
        schedule = med.schedules[0]
        if len(med.schedules) > 1:
            schedule_ids = [s.id for s in med.schedules]
            today_logs_stmt = select(MedicineLog.schedule_id).where(
                MedicineLog.senior_id == senior_id,
                MedicineLog.schedule_id.in_(schedule_ids),
                MedicineLog.logged_at >= today_start,
                MedicineLog.status == "taken",
            )
            taken_ids = set((await db.execute(today_logs_stmt)).scalars().all())
            for cand in med.schedules:
                if cand.id not in taken_ids:
                    schedule = cand
                    break

        log = MedicineLog(
            schedule_id=schedule.id,
            senior_id=senior_id,
            scheduled_timestamp=now,
            logged_at=now,
            status="taken",
            acknowledged_by_user_id=user.id,
            notes=notes
        )
        db.add(log)

        if med.remaining_quantity > 0:
            med.remaining_quantity -= 1

        # Activity log
        await activity_service.log_activity(
            db=db,
            senior_id=senior_id,
            event_type="medicine_taken",
            event_title=f"Dose Taken: {med.name}",
            description=f"Marked dose of {med.name} ({med.dosage_strength}) as taken.",
            actor_user_id=user.id,
            actor_name=user_name,
            metadata={"medicine_id": str(med.id), "schedule_id": str(schedule.id)}
        )

        await db.commit()
        await db.refresh(log)

        return {
            "success": True,
            "message": f"Successfully recorded dose of {med.name} as taken. Remaining pills: {med.remaining_quantity}.",
            "log_id": str(log.id),
            "medicine_name": med.name,
            "remaining_quantity": med.remaining_quantity
        }

    elif action_name == "send_family_note":
        note_text = (parameters.get("message_text") or "").strip()
        if not note_text:
            return {
                "success": False,
                "error": "Message text cannot be empty."
            }

        note = FamilyNote(
            senior_id=senior_id,
            author_user_id=user.id,
            author_name=user_name,
            author_role=user.role.replace("_", " ").title(),
            content=note_text[:1000],
            color_code="#DBEAFE",
            is_pinned=False
        )
        db.add(note)

        await activity_service.log_activity(
            db=db,
            senior_id=senior_id,
            event_type="family_note_sent",
            event_title="Family Note Sent via Assistant",
            description=note_text[:200],
            actor_user_id=user.id,
            actor_name=user_name,
            metadata={"note_id": str(note.id)}
        )

        try:
            rel_stmt = select(FamilyRelationship.family_user_id).where(
                FamilyRelationship.senior_id == senior_id,
                FamilyRelationship.status == "active"
            )
            family_user_ids = (await db.execute(rel_stmt)).scalars().all()
            for fuid in family_user_ids:
                await fcm_service.send_to_user(
                    db=db,
                    user_id=fuid,
                    title=f"Message from {user_name}",
                    body=note_text[:200],
                    data={"event": "family_note", "senior_id": str(senior_id), "note_id": str(note.id)}
                )
        except Exception as ex:
            logger.warning(f"Failed to notify family for note {note.id}: {ex}")

        await db.commit()
        await db.refresh(note)
        return {
            "success": True,
            "message": "Your message has been shared with your family members.",
            "note_id": str(note.id)
        }

    elif action_name == "trigger_emergency_sos":
        reason = parameters.get("reason", "Emergency SOS via Voice Assistant")
        return await execute_trigger_emergency_sos(db, user, senior_id, reason)

    else:
        return {
            "success": False,
            "error": f"Unknown action '{action_name}'"
        }
