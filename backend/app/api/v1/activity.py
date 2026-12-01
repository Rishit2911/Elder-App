import json
import uuid
from datetime import date, datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import desc, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import check_senior_rebac_access, get_current_user_payload
from app.database.connection import get_db
from app.models.communication import ActivityLog
from app.models.family import FamilyRelationship
from app.models.users import SeniorProfile

router = APIRouter(prefix="/activity", tags=["Activity Feed & Events"])


async def _resolve_senior_id(senior_id_str: str, current_user: dict, db: AsyncSession) -> uuid.UUID:
    """Helper to resolve senior profile ID."""
    user_id = uuid.UUID(current_user["sub"])
    user_role = current_user.get("role", "")
    if senior_id_str in ("me", "current") or str(user_id) == senior_id_str:
        if user_role in ("family", "family_member"):
            stmt = select(FamilyRelationship).where(
                FamilyRelationship.family_user_id == user_id,
                FamilyRelationship.status == "active"
            )
            rel = (await db.execute(stmt)).scalars().first()
            if rel:
                return rel.senior_id
        stmt = select(SeniorProfile).where(SeniorProfile.user_id == user_id)
        p = (await db.execute(stmt)).scalars().first()
        if p:
            return p.id
        return user_id

    try:
        parsed = uuid.UUID(senior_id_str)
        stmt = select(SeniorProfile).where((SeniorProfile.id == parsed) | (SeniorProfile.user_id == parsed))
        p = (await db.execute(stmt)).scalars().first()
        if p:
            return p.id
        return parsed
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid senior ID")


def _get_event_category(event_type: str) -> str:
    """Categorizes activity events for Flutter UI styling."""
    if "medicine" in event_type or "dose" in event_type:
        return "medicine"
    if "document" in event_type or "prescription" in event_type or "report" in event_type or "allergy" in event_type or "condition" in event_type:
        return "health"
    if "sos" in event_type or "emergency" in event_type:
        return "emergency"
    if "photo" in event_type or "note" in event_type or "family" in event_type:
        return "family"
    return "general"


@router.get("/seniors/{senior_id}")
async def get_senior_activity_feed(
    senior_id: str,
    event_type: Optional[str] = Query(None, description="Filter by event type"),
    page: int = Query(1, ge=1, description="Page number"),
    limit: int = Query(20, ge=1, le=100, description="Items per page"),
    start_date: Optional[date] = Query(None, description="Start date filter"),
    end_date: Optional[date] = Query(None, description="End date filter"),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve chronological activity feed events for a senior citizen.
    Supports filtering by event type and date range with pagination.
    Enforces ReBAC verification.
    """
    resolved_id = await _resolve_senior_id(senior_id, current_user, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    query = select(ActivityLog).where(ActivityLog.senior_id == resolved_id)

    if event_type:
        query = query.where(ActivityLog.event_type == event_type)

    if start_date:
        start_dt = datetime(start_date.year, start_date.month, start_date.day, 0, 0, 0, tzinfo=timezone.utc)
        query = query.where(ActivityLog.created_at >= start_dt)

    if end_date:
        end_dt = datetime(end_date.year, end_date.month, end_date.day, 23, 59, 59, tzinfo=timezone.utc)
        query = query.where(ActivityLog.created_at <= end_dt)

    # Count total
    count_stmt = select(func.count()).select_from(query.subquery())
    total_records = (await db.execute(count_stmt)).scalar() or 0

    # Paginate and order by newest first
    offset_val = (page - 1) * limit
    paged_query = query.order_by(desc(ActivityLog.created_at)).offset(offset_val).limit(limit)
    logs = (await db.execute(paged_query)).scalars().all()

    items = []
    for log in logs:
        meta = {}
        if log.metadata_json:
            try:
                meta = json.loads(log.metadata_json)
            except Exception:
                meta = {"raw": log.metadata_json}

        items.append({
            "id": str(log.id),
            "senior_id": str(log.senior_id),
            "actor_user_id": str(log.actor_user_id) if log.actor_user_id else None,
            "actor_name": log.actor_name,
            "event_type": log.event_type,
            "event_category": _get_event_category(log.event_type),
            "event_title": log.event_title,
            "description": log.description,
            "metadata": meta,
            "created_at": log.created_at.isoformat()
        })

    return {
        "status": "success",
        "page": page,
        "limit": limit,
        "total": total_records,
        "pages": (total_records + limit - 1) // limit if limit > 0 else 1,
        "data": items
    }


@router.get("/{activity_id}")
async def get_activity_detail(
    activity_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve single activity event detail with ReBAC authorization.
    """
    stmt = select(ActivityLog).where(ActivityLog.id == activity_id)
    activity = (await db.execute(stmt)).scalars().first()
    if not activity:
        raise HTTPException(status_code=404, detail="Activity event not found.")

    await check_senior_rebac_access(activity.senior_id, module="health_records", required_level="view_only", user=current_user, db=db)

    meta = {}
    if activity.metadata_json:
        try:
            meta = json.loads(activity.metadata_json)
        except Exception:
            meta = {"raw": activity.metadata_json}

    return {
        "status": "success",
        "data": {
            "id": str(activity.id),
            "senior_id": str(activity.senior_id),
            "actor_user_id": str(activity.actor_user_id) if activity.actor_user_id else None,
            "actor_name": activity.actor_name,
            "event_type": activity.event_type,
            "event_category": _get_event_category(activity.event_type),
            "event_title": activity.event_title,
            "description": activity.description,
            "metadata": meta,
            "created_at": activity.created_at.isoformat()
        }
    }
