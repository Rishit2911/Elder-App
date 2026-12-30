from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple
import uuid

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.appointments import DoctorAppointment
from app.models.family import FamilyRelationship
from app.models.healthcare import (
    HealthRecord,
    Medicine,
    MedicineSchedule,
)
from app.models.users import DoctorProfile, FamilyProfile, SeniorProfile, User


class AIAssistantService:
    """
    Beta AI Assistant service.
    Builds senior-specific context from PostgreSQL health/care records and
    generates grounded Hindi/English responses without fabricated data.
    """

    def __init__(self) -> None:
        self.model_name = "beta-grounded-v1"

    def detect_intent(self, message: str) -> Optional[str]:
        msg_lower = message.lower()

        if any(kw in msg_lower or kw in message for kw in ["hey beta", "ok beta", "hi beta", "hello beta", "हे बेटा"]):
            return "greeting"
        if any(kw in msg_lower or kw in message for kw in ["दवाई", "दवा", "medicine", "tablet", "pill", "medication"]):
            return "medicine_schedule_query"
        if any(
            kw in msg_lower or kw in message
            for kw in ["बीपी", "bp", "blood pressure", "sugar", "glucose", "heart rate", "pulse", "vitals", "oxygen", "spo2", "temperature"]
        ):
            return "vital_signs_query"
        if any(kw in msg_lower or kw in message for kw in ["doctor", "डॉक्टर", "appointment", "visit", "consultation", "अपॉइंटमेंट"]):
            return "doctor_appointment_query"
        if any(kw in msg_lower or kw in message for kw in ["emergency", "help", "मदद", "sos", "ambulance", "बचाओ"]):
            return "emergency_query"
        if any(kw in msg_lower or kw in message for kw in ["family", "परिवार", "call", "बेटा", "बेटी", "contact"]):
            return "family_contact_query"
        if any(kw in msg_lower or kw in message for kw in ["reminder", "याद", "alarm", "schedule"]):
            return "reminder_query"
        if any(kw in msg_lower or kw in message for kw in ["hello", "hi", "namaste", "नमस्ते", "beta"]):
            return "greeting"
        return None

    async def build_senior_context(self, db: AsyncSession, user_id: uuid.UUID) -> Dict[str, Any]:
        """Fetch real user and senior healthcare records from PostgreSQL."""
        user_row = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
        senior_profile = (
            await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == user_id))
        ).scalars().first()

        display_name = None
        if senior_profile is not None:
            display_name = senior_profile.preferred_name or senior_profile.full_name
        if not display_name and user_row is not None:
            display_name = user_row.email or user_row.phone_number

        context: Dict[str, Any] = {
            "user_id": str(user_id),
            "senior_id": senior_profile.id if senior_profile else None,
            "display_name": display_name,
            "emergency_notes": senior_profile.emergency_notes if senior_profile else None,
            "medicines": [],
            "latest_reading": None,
            "latest_record": None,
            "next_appointment": None,
            "reminders": [],
            "family_contacts": [],
        }

        if senior_profile is None:
            return context

        sid = senior_profile.id

        # 1. Active medicines + schedules (explicit columns to avoid unmigrated optional columns)
        med_rows = (
            await db.execute(
                select(
                    Medicine.id,
                    Medicine.name,
                    Medicine.dosage_strength,
                    Medicine.meal_relation,
                )
                .where(Medicine.senior_id == sid, Medicine.is_active == True)
                .order_by(Medicine.created_at.desc())
                .limit(5)
            )
        ).all()
        med_ids = [r.id for r in med_rows]
        times_by_med: Dict[uuid.UUID, List[str]] = {mid: [] for mid in med_ids}
        if med_ids:
            sched_rows = (
                await db.execute(
                    select(MedicineSchedule.medicine_id, MedicineSchedule.time_of_day)
                    .where(MedicineSchedule.medicine_id.in_(med_ids))
                )
            ).all()
            for sr in sched_rows:
                times_by_med[sr.medicine_id].append(sr.time_of_day.strftime("%H:%M"))

        for m in med_rows:
            context["medicines"].append(
                {
                    "name": m.name,
                    "dosage": m.dosage_strength,
                    "meal_relation": m.meal_relation,
                    "times": sorted(set(times_by_med.get(m.id, []))),
                }
            )

        # 2. Latest vital reading from health_records
        record = (
            await db.execute(
                select(
                    HealthRecord.title,
                    HealthRecord.vital_bp_systolic,
                    HealthRecord.vital_bp_diastolic,
                    HealthRecord.vital_heart_rate,
                    HealthRecord.vital_blood_glucose,
                    HealthRecord.recorded_at,
                )
                .where(HealthRecord.senior_id == sid)
                .order_by(HealthRecord.recorded_at.desc())
                .limit(1)
            )
        ).first()
        if record is not None:
            context["latest_record"] = {
                "title": record.title,
                "bp_systolic": record.vital_bp_systolic,
                "bp_diastolic": record.vital_bp_diastolic,
                "heart_rate": record.vital_heart_rate,
                "blood_glucose": float(record.vital_blood_glucose) if record.vital_blood_glucose is not None else None,
                "recorded_at": record.recorded_at.isoformat(),
            }

        # 3. Next scheduled doctor appointment
        now_naive = datetime.now(timezone.utc).replace(tzinfo=None)
        appt = (
            await db.execute(
                select(
                    DoctorAppointment.doctor_id,
                    DoctorAppointment.scheduled_time,
                    DoctorAppointment.appointment_type,
                    DoctorAppointment.reason_for_consultation,
                )
                .where(
                    DoctorAppointment.senior_id == sid,
                    DoctorAppointment.status == "scheduled",
                    DoctorAppointment.scheduled_time >= now_naive,
                )
                .order_by(DoctorAppointment.scheduled_time.asc())
                .limit(1)
            )
        ).first()
        if appt is not None:
            doc = (
                await db.execute(
                    select(DoctorProfile.full_name, DoctorProfile.specialization)
                    .where(DoctorProfile.id == appt.doctor_id)
                )
            ).first()
            context["next_appointment"] = {
                "doctor_name": doc.full_name if doc else None,
                "specialization": doc.specialization if doc else None,
                "scheduled_time": appt.scheduled_time.isoformat(),
                "appointment_type": appt.appointment_type,
                "reason": appt.reason_for_consultation,
            }

        # 4. Derive active medicine reminders from medicine_schedules
        for m in context["medicines"]:
            for t in m["times"]:
                context["reminders"].append(
                    {
                        "title": f"{m['name']} {m['dosage']}",
                        "time": t,
                    }
                )

        # 5. Active family contacts
        links = (
            await db.execute(
                select(FamilyRelationship.family_user_id, FamilyRelationship.relation_type)
                .where(FamilyRelationship.senior_id == sid, FamilyRelationship.status == "active")
                .limit(5)
            )
        ).all()
        for link in links:
            fam_prof = (
                await db.execute(
                    select(FamilyProfile.full_name).where(FamilyProfile.user_id == link.family_user_id)
                )
            ).first()
            context["family_contacts"].append(
                {
                    "name": fam_prof.full_name if fam_prof else "Family Member",
                    "relation": link.relation_type,
                }
            )

        return context

    def _is_english(self, query: str, language: str) -> bool:
        if language and language.lower().startswith("en"):
            return True
        if language and language.lower().startswith("hi"):
            # If user explicitly typed pure ASCII English while default language='hi', respond clearly in English
            has_devanagari = any("\u0900" <= ch <= "\u097F" for ch in query)
            if not has_devanagari and query.isascii():
                return True
        return False

    async def generate_response(
        self,
        query: str,
        senior_context: Dict[str, Any],
        language: str = "hi",
    ) -> Tuple[str, Optional[str], Optional[str]]:
        """
        Generate a grounded response strictly from senior_context.
        Returns (reply_text, detected_intent, action_triggered).
        """
        intent = self.detect_intent(query)
        use_en = self._is_english(query, language)
        name = senior_context.get("display_name") or ("there" if use_en else "जी")
        action_triggered: Optional[str] = None

        if intent == "medicine_schedule_query":
            meds: List[Dict[str, Any]] = senior_context.get("medicines") or []
            if meds:
                parts = []
                for m in meds:
                    times_str = ", ".join(m["times"]) if m["times"] else ("no time set" if use_en else "समय सेट नहीं है")
                    parts.append(f"{m['name']} {m['dosage']} ({times_str})")
                med_summary = "; ".join(parts)
                reply = (
                    f"{name}, your active medicines on record are: {med_summary}."
                    if use_en
                    else f"{name}, आपकी रिकॉर्ड की गई सक्रिय दवाइयाँ: {med_summary}।"
                )
            else:
                reply = (
                    f"{name}, you do not have any active medicines recorded in your profile yet. "
                    "You can add your medicines in the Medicines tab."
                    if use_en
                    else f"{name}, अभी आपकी प्रोफ़ाइल में कोई सक्रिय दवाई रिकॉर्ड नहीं है। आप Medicines टैब में अपनी दवाइयाँ जोड़ सकते हैं।"
                )
            return reply, intent, action_triggered

        if intent == "vital_signs_query":
            reading = senior_context.get("latest_reading")
            record = senior_context.get("latest_record")
            if reading is not None:
                val = (
                    f"{int(reading['value'])}/{int(reading['secondary_value'])}"
                    if reading.get("secondary_value") is not None
                    else f"{reading['value']}"
                )
                reply = (
                    f"{name}, your latest recorded {reading['type']} is {val} {reading['unit']} "
                    f"(recorded at {reading['measured_at'][:16].replace('T', ' ')})."
                    if use_en
                    else f"{name}, आपकी नवीनतम रिकॉर्ड की गई {reading['type']} रीडिंग {val} {reading['unit']} है "
                    f"({reading['measured_at'][:16].replace('T', ' ')})।"
                )
            elif record is not None and record.get("bp_systolic") is not None and record.get("bp_diastolic") is not None:
                reply = (
                    f"{name}, your latest recorded blood pressure in '{record['title']}' is "
                    f"{record['bp_systolic']}/{record['bp_diastolic']} mmHg."
                    if use_en
                    else f"{name}, '{record['title']}' में आपका नवीनतम रिकॉर्ड किया गया ब्लड प्रेशर "
                    f"{record['bp_systolic']}/{record['bp_diastolic']} mmHg है।"
                )
            else:
                reply = (
                    f"{name}, there are no blood pressure or vital readings recorded in your health profile yet. "
                    "Please log a reading in the Health tab."
                    if use_en
                    else f"{name}, अभी आपकी हेल्थ प्रोफ़ाइल में कोई ब्लड प्रेशर या वाइटल रीडिंग रिकॉर्ड नहीं है। कृपया Health टैब में रीडिंग दर्ज करें।"
                )
            return reply, intent, action_triggered

        if intent == "doctor_appointment_query":
            appt = senior_context.get("next_appointment")
            if appt is not None:
                doc_label = appt.get("doctor_name") or ("your doctor" if use_en else "आपके डॉक्टर")
                spec = f" ({appt['specialization']})" if appt.get("specialization") else ""
                when = appt["scheduled_time"][:16].replace("T", " ")
                reply = (
                    f"{name}, your next scheduled appointment is with {doc_label}{spec} on {when}."
                    if use_en
                    else f"{name}, आपकी अगली निर्धारित डॉक्टर विजिट {doc_label}{spec} के साथ {when} को है।"
                )
            else:
                reply = (
                    f"{name}, you have no upcoming doctor appointments scheduled right now. "
                    "You can book one in the Consultations tab."
                    if use_en
                    else f"{name}, अभी आपकी कोई आगामी डॉक्टर विजिट निर्धारित नहीं है। आप Consultations टैब से अपॉइंटमेंट बुक कर सकते हैं।"
                )
            return reply, intent, action_triggered

        if intent == "emergency_query":
            action_triggered = "show_sos"
            notes = senior_context.get("emergency_notes")
            notes_suffix = (
                f" Emergency notes on file: {notes}." if (use_en and notes) else (f" आपकी आपातकालीन जानकारी: {notes}।" if notes else "")
            )
            reply = (
                f"{name}, if you have an emergency, press the red SOS button immediately. "
                f"National Emergency: 112 | Ambulance: 108.{notes_suffix}"
                if use_en
                else f"{name}, यदि कोई आपातकाल है तो तुरंत लाल SOS बटन दबाएं। "
                f"National Emergency: 112 | Ambulance: 108.{notes_suffix}"
            )
            return reply, intent, action_triggered

        if intent == "family_contact_query":
            contacts: List[Dict[str, Any]] = senior_context.get("family_contacts") or []
            if contacts:
                summary = ", ".join(f"{c['name']} ({c['relation']})" for c in contacts)
                reply = (
                    f"{name}, your linked family contacts are: {summary}. You can call them from the Home tab."
                    if use_en
                    else f"{name}, आपके जुड़े हुए परिवार के सदस्य: {summary}। आप Home टैब से कॉल कर सकते हैं।"
                )
            else:
                reply = (
                    f"{name}, no family contacts are linked yet. You can view or invite family from the Home tab."
                    if use_en
                    else f"{name}, अभी कोई पारिवारिक संपर्क जुड़ा नहीं है। आप Home टैब से परिवार को जोड़ सकते हैं।"
                )
            return reply, intent, action_triggered

        if intent == "reminder_query":
            reminders: List[Dict[str, Any]] = senior_context.get("reminders") or []
            if reminders:
                rem_summary = "; ".join(f"{r['title']} ({r['time']})" for r in reminders)
                reply = (
                    f"{name}, your active reminders are: {rem_summary}."
                    if use_en
                    else f"{name}, आपके सक्रिय रिमाइंडर: {rem_summary}।"
                )
            else:
                reply = (
                    f"{name}, you do not have any active daily reminders set right now."
                    if use_en
                    else f"{name}, अभी कोई सक्रिय दैनिक रिमाइंडर सेट नहीं है।"
                )
            return reply, intent, action_triggered

        # Greeting or general fallback
        reply = (
            f"Hello {name}! I am Beta, your personal healthcare assistant. "
            "You can ask me about your recorded medicines, vital readings, doctor visits, reminders, or emergency help."
            if use_en
            else f"नमस्ते {name}! मैं Beta हूँ, आपका personal healthcare assistant। "
            "आप मुझसे अपनी रिकॉर्ड की गई दवाई, ब्लड प्रेशर, डॉक्टर विजिट, रिमाइंडर या emergency के बारे में पूछ सकते हैं।"
        )
        return reply, intent, action_triggered


ai_service = AIAssistantService()
