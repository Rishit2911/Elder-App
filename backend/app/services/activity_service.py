import json
import logging
from typing import Any, Dict, Optional
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.communication import ActivityLog

logger = logging.getLogger("activity_service")


class ActivityService:
    """
    Central Activity Event Service for tracking all senior citizen events:
    - Medications (taken, skipped, added, modified)
    - Health Records (uploaded, deleted, shared)
    - Emergency SOS (triggered, resolved, contacts notified)
    - Family Interactions (photos shared, care notes posted)
    """

    @staticmethod
    async def log_activity(
        db: AsyncSession,
        senior_id: UUID,
        event_type: str,
        event_title: str,
        description: Optional[str] = None,
        actor_user_id: Optional[UUID] = None,
        actor_name: Optional[str] = None,
        metadata: Optional[Dict[str, Any]] = None
    ) -> Optional[ActivityLog]:
        """
        Records an event in the senior's activity feed.
        Fails safely without interrupting the primary operation.
        """
        try:
            metadata_str = json.dumps(metadata) if metadata else None
            activity = ActivityLog(
                senior_id=senior_id,
                actor_user_id=actor_user_id,
                actor_name=actor_name or "System",
                event_type=event_type,
                event_title=event_title,
                description=description,
                metadata_json=metadata_str
            )
            db.add(activity)
            # We don't commit here; caller's session commit will persist it.
            return activity
        except Exception as exc:
            logger.error(f"[ActivityService] Failed to record activity log '{event_type}': {exc}")
            return None


activity_service = ActivityService()
