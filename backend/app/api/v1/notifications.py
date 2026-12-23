import uuid
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel
from sqlalchemy import desc, func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.models.communication import DeviceToken, Notification
from app.services.fcm_service import fcm_service

router = APIRouter(prefix="/notifications", tags=["Device Tokens & Notifications"])


class RegisterDeviceRequest(BaseModel):
    fcm_token: str
    device_type: Optional[str] = "android"  # android, ios, web


class UnregisterDeviceRequest(BaseModel):
    fcm_token: str


@router.post("/register-device", status_code=status.HTTP_200_OK)
async def register_device_token(
    payload: RegisterDeviceRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Register or reactivate an FCM device token for the authenticated user.
    Used by mobile (Android/iOS) and web clients to receive push notifications.
    """
    token_str = payload.fcm_token.strip()
    if not token_str:
        raise HTTPException(status_code=400, detail="FCM token cannot be empty.")

    user_id = uuid.UUID(current_user["sub"])
    now = datetime.now(timezone.utc)

    # Check if this token is already registered for this user
    stmt = select(DeviceToken).where(
        DeviceToken.user_id == user_id,
        DeviceToken.fcm_token == token_str
    )
    existing = (await db.execute(stmt)).scalars().first()

    if existing:
        existing.is_active = True
        existing.device_type = payload.device_type or "android"
        existing.last_used_at = now
        await db.commit()
        return {
            "status": "success",
            "message": "Device token reactivated successfully.",
            "device_id": str(existing.id)
        }

    # Otherwise insert new token
    new_token = DeviceToken(
        user_id=user_id,
        fcm_token=token_str,
        device_type=payload.device_type or "android",
        is_active=True,
        last_used_at=now
    )
    db.add(new_token)
    await db.commit()
    await db.refresh(new_token)

    return {
        "status": "success",
        "message": "Device token registered successfully.",
        "device_id": str(new_token.id)
    }


@router.delete("/unregister-device", status_code=status.HTTP_200_OK)
@router.post("/unregister-device", status_code=status.HTTP_200_OK)
async def unregister_device_token(
    payload: UnregisterDeviceRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Deactivate an FCM device token on logout or app uninstall.
    """
    token_str = payload.fcm_token.strip()
    user_id = uuid.UUID(current_user["sub"])

    stmt = select(DeviceToken).where(
        DeviceToken.user_id == user_id,
        DeviceToken.fcm_token == token_str
    )
    existing = (await db.execute(stmt)).scalars().first()
    if existing:
        existing.is_active = False
        await db.commit()

    return {
        "status": "success",
        "message": "Device token unregistered successfully."
    }


@router.get("/devices")
async def list_registered_devices(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    List all active registered devices for current user.
    """
    user_id = uuid.UUID(current_user["sub"])
    stmt = (
        select(DeviceToken)
        .where(DeviceToken.user_id == user_id, DeviceToken.is_active == True)
        .order_by(DeviceToken.last_used_at.desc())
    )
    devices = (await db.execute(stmt)).scalars().all()

    return {
        "status": "success",
        "count": len(devices),
        "devices": [
            {
                "id": str(d.id),
                "device_type": d.device_type,
                "fcm_token_preview": f"{d.fcm_token[:12]}...{d.fcm_token[-6:]}",
                "last_used_at": d.last_used_at.isoformat()
            }
            for d in devices
        ]
    }


@router.post("/test-push")
async def test_push_notification(
    title: Optional[str] = "Elder Seva Test Alert",
    body: Optional[str] = "Your push notifications are functioning normally.",
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Dispatches a test push notification to all active devices of the caller.
    """
    user_id = uuid.UUID(current_user["sub"])
    res = await fcm_service.send_to_user(
        db=db,
        user_id=user_id,
        title=title or "Elder Seva Test Alert",
        body=body or "Your push notifications are functioning normally.",
        data={"type": "test_notification"}
    )
    return {
        "status": "success",
        "result": res,
        "fcm_configured": fcm_service.is_configured
    }


@router.get("")
async def list_notifications(
    unread_only: bool = Query(False, description="Return only unread notifications"),
    page: int = Query(1, ge=1),
    limit: int = Query(25, ge=1, le=100),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """List persisted notifications for the authenticated user."""
    user_id = uuid.UUID(current_user["sub"])
    base_stmt = select(Notification).where(Notification.user_id == user_id)
    if unread_only:
        base_stmt = base_stmt.where(Notification.is_read == False)

    total = (await db.execute(select(func.count()).select_from(base_stmt.subquery()))).scalar() or 0
    unread_count = (
        await db.execute(
            select(func.count(Notification.id)).where(
                Notification.user_id == user_id,
                Notification.is_read == False,
            )
        )
    ).scalar() or 0

    rows = (
        await db.execute(
            base_stmt.order_by(desc(Notification.sent_at))
            .offset((page - 1) * limit)
            .limit(limit)
        )
    ).scalars().all()

    return {
        "status": "success",
        "total": total,
        "unread_count": unread_count,
        "page": page,
        "limit": limit,
        "notifications": [
            {
                "id": str(n.id),
                "title": n.title,
                "body": n.body,
                "category": n.category,
                "deep_link_screen": n.deep_link_screen,
                "reference_entity_id": str(n.reference_entity_id) if n.reference_entity_id else None,
                "is_read": n.is_read,
                "created_at": n.sent_at.isoformat() if n.sent_at else None,
            }
            for n in rows
        ],
    }


@router.patch("/{notification_id}/read")
async def mark_notification_read(
    notification_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Mark a single notification as read after verifying ownership."""
    user_id = uuid.UUID(current_user["sub"])
    notif = (
        await db.execute(select(Notification).where(Notification.id == notification_id))
    ).scalars().first()
    if not notif:
        raise HTTPException(status_code=404, detail="Notification not found.")
    if notif.user_id != user_id and current_user.get("role") != "admin":
        raise HTTPException(status_code=403, detail="Not authorized to modify this notification.")

    notif.is_read = True
    notif.read_at = datetime.now(timezone.utc)
    await db.commit()
    return {"status": "success", "id": str(notif.id), "is_read": True}


@router.post("/read-all")
async def mark_all_notifications_read(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Mark all notifications belonging to the authenticated user as read."""
    user_id = uuid.UUID(current_user["sub"])
    await db.execute(
        update(Notification)
        .where(Notification.user_id == user_id, Notification.is_read == False)
        .values(is_read=True, read_at=datetime.now(timezone.utc))
    )
    await db.commit()
    return {"status": "success", "message": "All notifications marked as read."}
