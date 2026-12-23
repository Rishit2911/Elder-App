import logging
import os
from typing import Any, Dict, List, Optional
from uuid import UUID

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.models.communication import DeviceToken
from app.models.family import FamilyRelationship
from app.models.users import SeniorProfile

logger = logging.getLogger("fcm_service")


class FCMService:
    """
    Firebase Cloud Messaging (FCM) Service for push notification delivery.
    Features:
    - Lazy safe initialization with fallback to dry-run/mock mode when credentials are missing.
    - Multicast push notifications to multiple device tokens.
    - Automatic token cleanup: marks invalid or expired tokens as inactive in the database.
    - Dispatches to senior and linked family members.
    """

    def __init__(self):
        self._app = None
        self.is_configured = False
        self._init_firebase()

    def _init_firebase(self):
        """Initializes Firebase Admin SDK if credentials exist."""
        cred_path = getattr(settings, "FIREBASE_CREDENTIALS_PATH", None) or os.getenv("GOOGLE_APPLICATION_CREDENTIALS")

        try:
            import firebase_admin
            from firebase_admin import credentials

            if cred_path and os.path.exists(cred_path):
                if not firebase_admin._apps:
                    cred = credentials.Certificate(cred_path)
                    self._app = firebase_admin.initialize_app(cred)
                else:
                    self._app = firebase_admin.get_app()
                self.is_configured = True
                logger.info(f"[FCMService] Firebase Admin SDK successfully initialized from {cred_path}")
            else:
                self.is_configured = False
                logger.info("[FCMService] No valid Firebase credentials found. FCM service operating in simulation/mock mode.")
        except Exception as exc:
            self.is_configured = False
            logger.warning(f"[FCMService] Failed to initialize Firebase Admin SDK ({exc}). Operating in simulation mode.")

    def send_multicast(
        self,
        tokens: List[str],
        title: str,
        body: str,
        data: Optional[Dict[str, Any]] = None
    ) -> Dict[str, Any]:
        """
        Sends push notification to multiple device tokens using Firebase Admin SDK.
        Detects invalid or expired tokens for automatic database deactivation.
        """
        if not tokens:
            return {"success_count": 0, "failure_count": 0, "invalid_tokens": [], "mode": "no_tokens"}

        # Stringify data dict values as required by FCM
        str_data = {str(k): str(v) for k, v in (data or {}).items()}

        if not self.is_configured:
            logger.info(
                f"[FCM Simulation] Multicast simulated to {len(tokens)} tokens: "
                f"Title='{title}' | Body='{body}'"
            )
            return {
                "success_count": len(tokens),
                "failure_count": 0,
                "invalid_tokens": [],
                "mode": "simulation"
            }

        try:
            from firebase_admin import messaging

            notification = messaging.Notification(title=title, body=body)
            message = messaging.MulticastMessage(
                tokens=tokens,
                notification=notification,
                data=str_data
            )
            response = messaging.send_each_for_multicast(message)

            invalid_tokens = []
            for idx, resp in enumerate(response.responses):
                if not resp.success:
                    err = resp.exception
                    # Unregistered or invalid tokens
                    if err and hasattr(err, "code") and err.code in (
                        "registration-token-not-registered",
                        "invalid-argument",
                        "invalid-registration-token"
                    ):
                        invalid_tokens.append(tokens[idx])

            logger.info(
                f"[FCM] Multicast dispatched: {response.success_count} succeeded, "
                f"{response.failure_count} failed, {len(invalid_tokens)} stale tokens identified."
            )
            return {
                "success_count": response.success_count,
                "failure_count": response.failure_count,
                "invalid_tokens": invalid_tokens,
                "mode": "live"
            }
        except Exception as exc:
            logger.error(f"[FCM] Multicast delivery failed: {exc}")
            return {
                "success_count": 0,
                "failure_count": len(tokens),
                "invalid_tokens": [],
                "error": str(exc),
                "mode": "error"
            }

    async def send_to_user(
        self,
        db: AsyncSession,
        user_id: UUID,
        title: str,
        body: str,
        data: Optional[Dict[str, Any]] = None
    ) -> Dict[str, Any]:
        """
        Queries active device tokens for user and sends push notification.
        Automatically cleans up invalid tokens in database.
        """
        stmt = select(DeviceToken.fcm_token).where(
            DeviceToken.user_id == user_id,
            DeviceToken.is_active == True
        )
        tokens = (await db.execute(stmt)).scalars().all()

        if not tokens:
            return {"user_id": str(user_id), "status": "no_registered_devices", "sent": 0}

        result = self.send_multicast(tokens=list(tokens), title=title, body=body, data=data)

        # Deactivate any invalid tokens found
        invalid_tokens = result.get("invalid_tokens", [])
        if invalid_tokens:
            upd = (
                update(DeviceToken)
                .where(DeviceToken.fcm_token.in_(invalid_tokens))
                .values(is_active=False)
            )
            await db.execute(upd)
            await db.commit()

        mode = result.get("mode")
        status_str = (
            "dispatched"
            if mode == "live"
            else ("simulated_unconfigured" if mode == "simulation" else "delivery_failed")
        )
        return {
            "user_id": str(user_id),
            "status": status_str,
            "sent": result.get("success_count", 0) if mode == "live" else 0,
            "simulated": result.get("success_count", 0) if mode == "simulation" else 0,
            "failed": result.get("failure_count", 0),
            "mode": mode,
        }

    async def send_to_senior_and_family(
        self,
        db: AsyncSession,
        senior_id: UUID,
        title: str,
        body: str,
        data: Optional[Dict[str, Any]] = None,
        include_family: bool = True
    ) -> Dict[str, Any]:
        """
        Broadcasts notification to the senior citizen and all active linked family members.
        Used for SOS emergencies, urgent medication alerts, and care updates.
        """
        user_ids = set()

        # 1. Senior user ID
        stmt_senior = select(SeniorProfile.user_id).where(SeniorProfile.id == senior_id)
        senior_uid = (await db.execute(stmt_senior)).scalar()
        if senior_uid:
            user_ids.add(senior_uid)

        # 2. Family member user IDs
        if include_family:
            stmt_fam = select(FamilyRelationship.family_user_id).where(
                FamilyRelationship.senior_id == senior_id,
                FamilyRelationship.status == "active"
            )
            fam_uids = (await db.execute(stmt_fam)).scalars().all()
            for f_uid in fam_uids:
                user_ids.add(f_uid)

        # 3. Retrieve all active tokens for target users
        if not user_ids:
            return {"status": "no_recipients", "sent": 0}

        stmt_tokens = select(DeviceToken.fcm_token).where(
            DeviceToken.user_id.in_(list(user_ids)),
            DeviceToken.is_active == True
        )
        tokens = (await db.execute(stmt_tokens)).scalars().all()

        if not tokens:
            return {"status": "no_active_tokens", "recipients": len(user_ids), "sent": 0}

        result = self.send_multicast(tokens=list(tokens), title=title, body=body, data=data)

        # Token cleanup
        invalid_tokens = result.get("invalid_tokens", [])
        if invalid_tokens:
            upd = (
                update(DeviceToken)
                .where(DeviceToken.fcm_token.in_(invalid_tokens))
                .values(is_active=False)
            )
            await db.execute(upd)
            await db.commit()

        mode = result.get("mode")
        status_str = (
            "broadcast_completed"
            if mode == "live"
            else ("simulated_unconfigured" if mode == "simulation" else "delivery_failed")
        )
        return {
            "status": status_str,
            "recipients_count": len(user_ids),
            "device_tokens_count": len(tokens),
            "sent": result.get("success_count", 0) if mode == "live" else 0,
            "simulated": result.get("success_count", 0) if mode == "simulation" else 0,
            "failed": result.get("failure_count", 0),
            "mode": mode,
        }


# Singleton instance
fcm_service = FCMService()
