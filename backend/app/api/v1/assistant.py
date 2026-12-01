"""
AI Voice Assistant (RAM) – Phase 5
Provides DB-backed chat endpoint + session-isolated conversation history management
using `ai_chat_history` and real PostgreSQL senior health/care context.
"""

from typing import Optional
import uuid

from fastapi import APIRouter, Body, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.models.communication import AIChatHistory
from app.services.ai_service import ai_service

router = APIRouter(prefix="/assistant", tags=["AI Voice Assistant"])


class ChatQueryRequest(BaseModel):
    message: str = Field(..., min_length=1, max_length=2000)
    language: str = "hi"
    session_id: Optional[str] = Field(default=None, max_length=64)


class ClearHistoryRequest(BaseModel):
    session_id: Optional[str] = Field(default=None, max_length=64)


def _resolve_user_uuid(current_user: dict) -> uuid.UUID:
    raw_id = current_user.get("user_id") or current_user.get("sub")
    if not raw_id:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user token")
    try:
        return uuid.UUID(str(raw_id))
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user identifier") from exc


def _resolve_session_key(raw_session_id: Optional[str], user_uuid: uuid.UUID) -> str:
    cleaned = (raw_session_id or "").strip()
    if not cleaned:
        return str(user_uuid)
    if len(cleaned) > 64:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="session_id max length is 64")
    return cleaned


async def _ensure_session_ownership(db: AsyncSession, session_key: str, user_uuid: uuid.UUID) -> None:
    """Prevent a user from reading, appending to, or deleting another user's session_id."""
    foreign_row = (
        await db.execute(
            select(AIChatHistory.id)
            .where(
                AIChatHistory.session_id == session_key,
                AIChatHistory.user_id != user_uuid,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if foreign_row is not None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access denied: session belongs to another user",
        )


# ---------------------------------------------------------------------------
# POST /api/v1/assistant/chat
# ---------------------------------------------------------------------------

@router.post("/chat")
async def chat_with_assistant(
    payload: ChatQueryRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    RAM AI Voice Assistant chat endpoint.
    Grounded in actual user/senior records and persisted in `ai_chat_history`.
    """
    user_uuid = _resolve_user_uuid(current_user)
    session_key = _resolve_session_key(payload.session_id, user_uuid)
    await _ensure_session_ownership(db, session_key, user_uuid)

    senior_context = await ai_service.build_senior_context(db, user_uuid)
    senior_id = senior_context.get("senior_id")

    reply, detected_intent, action_triggered = await ai_service.generate_response(
        query=payload.message,
        senior_context=senior_context,
        language=payload.language,
    )

    db.add(
        AIChatHistory(
            user_id=user_uuid,
            senior_id=senior_id,
            session_id=session_key,
            role="user",
            assistant_name="RAM",
            message_text=payload.message.strip(),
            intent_detected=detected_intent,
            is_private=True,
        )
    )
    db.add(
        AIChatHistory(
            user_id=user_uuid,
            senior_id=senior_id,
            session_id=session_key,
            role="assistant",
            assistant_name="RAM",
            message_text=reply,
            intent_detected=detected_intent,
            is_private=True,
        )
    )
    await db.commit()

    return {
        "reply_text": reply,
        "response_text": reply,
        "detected_intent": detected_intent,
        "audio_tts_url": None,
        "action_triggered": action_triggered,
        "session_id": session_key,
    }


# ---------------------------------------------------------------------------
# GET /api/v1/assistant/history
# ---------------------------------------------------------------------------

@router.get("/history")
async def get_chat_history(
    session_id: Optional[str] = Query(default=None, max_length=64),
    limit: int = Query(default=50, ge=1, le=200),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return persistent conversation history for the authenticated user's session."""
    user_uuid = _resolve_user_uuid(current_user)
    session_key = _resolve_session_key(session_id, user_uuid)
    await _ensure_session_ownership(db, session_key, user_uuid)

    rows = list(
        (
            await db.execute(
                select(AIChatHistory)
                .where(
                    AIChatHistory.user_id == user_uuid,
                    AIChatHistory.session_id == session_key,
                )
                .order_by(AIChatHistory.created_at.asc())
                .limit(limit)
            )
        )
        .scalars()
        .all()
    )

    messages = [
        {
            "id": str(row.id),
            "role": row.role,
            "text": row.message_text,
            "assistant_name": row.assistant_name,
            "detected_intent": row.intent_detected,
            "created_at": row.created_at.isoformat(),
        }
        for row in rows
    ]

    return {
        "session_id": session_key,
        "messages": messages,
        "count": len(messages),
    }


# ---------------------------------------------------------------------------
# DELETE /api/v1/assistant/history
# ---------------------------------------------------------------------------

@router.delete("/history")
async def clear_chat_history(
    req: Optional[ClearHistoryRequest] = Body(default=None),
    session_id: Optional[str] = Query(default=None, max_length=64),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Clear persistent conversation history for the authenticated user's session."""
    user_uuid = _resolve_user_uuid(current_user)
    requested_session = session_id or (req.session_id if req else None)
    session_key = _resolve_session_key(requested_session, user_uuid)
    await _ensure_session_ownership(db, session_key, user_uuid)

    result = await db.execute(
        delete(AIChatHistory).where(
            AIChatHistory.user_id == user_uuid,
            AIChatHistory.session_id == session_key,
        )
    )
    await db.commit()

    return {
        "success": True,
        "message": "Conversation history cleared.",
        "session_id": session_key,
        "deleted_count": result.rowcount or 0,
    }
