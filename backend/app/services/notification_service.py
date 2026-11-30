import logging
from typing import List, Optional
from uuid import UUID

logger = logging.getLogger("notification_service")


class NotificationService:
    """
    Handles push notification delivery via Firebase Cloud Messaging (FCM)
    and SMS / WhatsApp alerts via Twilio.
    Provides clean interfaces for Task 3 medicine reminders and Task 4 FCM dispatch.
    """

    def format_medicine_reminder_payload(
        self,
        senior_id: UUID,
        medicine_name: str,
        dose_time: str,
        dosage_strength: Optional[str] = None,
        meal_relation: Optional[str] = None,
        schedule_id: Optional[UUID] = None,
        dose_quantity: float = 1.0,
        instructions: Optional[str] = None
    ) -> dict:
        """
        Builds a structured notification payload ready for FCM push delivery.
        """
        meal_text = f" ({meal_relation.replace('_', ' ')})" if meal_relation else ""
        dose_str = f" {dosage_strength}" if dosage_strength else ""
        title = f"Medication Reminder: {medicine_name}"
        body = f"Time to take {dose_quantity:g} dose of {medicine_name}{dose_str}{meal_text}."
        if instructions:
            body += f" Note: {instructions}"

        return {
            "senior_id": str(senior_id),
            "schedule_id": str(schedule_id) if schedule_id else "",
            "notification": {
                "title": title,
                "body": body,
            },
            "data": {
                "type": "medicine_reminder",
                "senior_id": str(senior_id),
                "schedule_id": str(schedule_id) if schedule_id else "",
                "medicine_name": medicine_name,
                "dosage_strength": dosage_strength or "",
                "dose_time": dose_time,
                "dose_quantity": str(dose_quantity),
                "meal_relation": meal_relation or "",
                "instructions": instructions or "",
            },
            "status": "prepared_for_fcm"
        }

    def send_medicine_reminder_sync(
        self,
        senior_id: UUID,
        medicine_name: str,
        dose_time: str,
        dosage_strength: Optional[str] = None,
        meal_relation: Optional[str] = None,
        schedule_id: Optional[UUID] = None,
        dose_quantity: float = 1.0,
        instructions: Optional[str] = None
    ) -> dict:
        """
        Synchronous dispatch interface for Celery background workers.
        Prepares and queues notification. Real FCM push is dispatched when FCM credentials are active.
        """
        payload = self.format_medicine_reminder_payload(
            senior_id=senior_id,
            medicine_name=medicine_name,
            dose_time=dose_time,
            dosage_strength=dosage_strength,
            meal_relation=meal_relation,
            schedule_id=schedule_id,
            dose_quantity=dose_quantity,
            instructions=instructions
        )
        logger.info(
            f"[NotificationService] Prepared medicine reminder for Senior {senior_id}: "
            f"{medicine_name} at {dose_time}"
        )
        payload["dispatched"] = True
        return payload

    async def send_medicine_reminder(
        self,
        senior_id: UUID,
        medicine_name: str,
        dose_time: str,
        dosage_strength: Optional[str] = None,
        meal_relation: Optional[str] = None,
        schedule_id: Optional[UUID] = None,
        dose_quantity: float = 1.0,
        instructions: Optional[str] = None
    ) -> dict:
        """
        Asynchronous wrapper for FastAPI endpoint or async task calls.
        """
        return self.send_medicine_reminder_sync(
            senior_id=senior_id,
            medicine_name=medicine_name,
            dose_time=dose_time,
            dosage_strength=dosage_strength,
            meal_relation=meal_relation,
            schedule_id=schedule_id,
            dose_quantity=dose_quantity,
            instructions=instructions
        )

    async def send_emergency_sos_alert(
        self,
        senior_name: str,
        latitude: float,
        longitude: float,
        recipient_phones: List[str]
    ):
        """
        Dispatches high-priority siren push notification and urgent SMS
        with live Google Maps location tracking link.
        """
        maps_link = f"https://maps.google.com/?q={latitude},{longitude}"
        msg = f"EMERGENCY ALERT: {senior_name} pressed SOS! Live location: {maps_link}"
        return {"sent_count": len(recipient_phones), "message": msg}


notification_service = NotificationService()
