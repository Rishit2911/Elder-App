import os
import secrets
import uuid
import logging
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional
from fastapi import (
    APIRouter, Depends, File, Form, Header, HTTPException,
    Query, UploadFile, status, Body
)
from fastapi.responses import FileResponse, Response
from sqlalchemy import select, func, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.permissions import get_current_user, check_senior_rebac_access
from app.database.connection import get_db
from app.models.family import FamilyRelationship
from app.models.users import User, SeniorProfile
from app.models.assistant import AIConversation, AIMessage, AIActionLog
from app.schemas.assistant import (
    ChatQueryRequest, AssistantChatResponse, VoiceQueryResponse,
    TranscriptionResponse, ActionConfirmationRequest, ActionExecutionResult,
    ConversationSummaryResponse, ConversationDetailResponse, MessageResponse,
    ActionCardResponse, ClearHistoryRequest
)
from app.services.ai_orchestrator import ai_orchestrator
from app.services.speech_service import speech_service
from app.services.ai_tools import execute_confirmed_action

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/assistant", tags=["Phase 5 – AI Voice Assistant"])


async def _resolve_assistant_context(
    requested_senior_id: Optional[uuid.UUID],
    current_user: User,
    db: AsyncSession,
    conversation_id: Optional[uuid.UUID] = None,
    message_text: str = "",
) -> tuple[uuid.UUID, list[dict]]:
    """
    Resolve explicit, conversational, or natural-language senior target.
    Returns (resolved_senior_id, ambiguous_candidate_seniors).
    """
    if requested_senior_id is not None:
        try:
            sp_match = (
                await db.execute(
                    select(SeniorProfile).where(
                        (SeniorProfile.id == requested_senior_id) | (SeniorProfile.user_id == requested_senior_id)
                    )
                )
            ).scalars().first()
            if sp_match:
                return sp_match.id, []
        except Exception:
            pass
        return requested_senior_id, []

    if conversation_id is not None:
        try:
            conv = (
                await db.execute(
                    select(AIConversation).where(AIConversation.id == conversation_id)
                )
            ).scalars().first()
            if conv and (conv.user_id == current_user.id or getattr(current_user, "role", "") == "admin"):
                return conv.senior_id, []
        except Exception:
            pass

    if getattr(current_user, "senior_profile", None) and getattr(current_user.senior_profile, "id", None):
        return current_user.senior_profile.id, []

    role = (getattr(current_user, "role", "") or "").lower()
    if role == "senior":
        try:
            sp = (
                await db.execute(select(SeniorProfile).where(SeniorProfile.user_id == current_user.id))
            ).scalars().first()
            if sp:
                return sp.id, []
        except Exception:
            pass
    elif role in ("family", "family_member"):
        try:
            rows = (
                await db.execute(
                    select(FamilyRelationship, SeniorProfile)
                    .join(SeniorProfile, SeniorProfile.id == FamilyRelationship.senior_id)
                    .where(
                        FamilyRelationship.family_user_id == current_user.id,
                        FamilyRelationship.status == "active",
                    )
                )
            ).all()
            if len(rows) == 1:
                return rows[0][1].id, []
            if len(rows) > 1:
                lower_msg = (message_text or "").lower()
                name_matches = []
                for _, sp in rows:
                    full_l = (sp.full_name or "").lower()
                    pref_l = (sp.preferred_name or "").lower()
                    gender_l = (sp.gender or "").lower()
                    first_token = full_l.split()[0] if full_l.split() else ""
                    if (
                        (full_l and full_l in lower_msg)
                        or (first_token and len(first_token) >= 3 and first_token in lower_msg)
                        or (pref_l and pref_l in lower_msg)
                        or (gender_l == "male" and any(w in lower_msg for w in ("father", "dad", "papa", "dadaji", "nanaji", "pita", "पिता")))
                        or (gender_l == "female" and any(w in lower_msg for w in ("mother", "mom", "mama", "dadi", "nani", "mata", "माता", "माँ")))
                    ):
                        name_matches.append(sp.id)
                if len(set(name_matches)) == 1:
                    return name_matches[0], []

                candidates = [
                    {
                        "senior_id": str(sp.id),
                        "full_name": sp.full_name,
                        "preferred_name": sp.preferred_name or "",
                        "relation_type": rel.relation_type,
                    }
                    for rel, sp in rows
                ]
                return rows[0][1].id, candidates
        except Exception:
            pass

    return current_user.id, []


async def _resolve_assistant_senior_id(
    requested_senior_id: Optional[uuid.UUID],
    current_user: User,
    db: AsyncSession,
) -> uuid.UUID:
    resolved_id, _ = await _resolve_assistant_context(requested_senior_id, current_user, db)
    return resolved_id


# ==============================================================================
# 1. TEXT CHAT INTERACTION
# ==============================================================================

@router.post(
    "/chat",
    response_model=AssistantChatResponse,
    summary="Process conversational query with AI Assistant"
)
async def chat_with_assistant(
    payload: ChatQueryRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Submits a conversational text query to SeniorCare AI.
    Handles Hindi, English, and Hinglish queries, executes authorized tools,
    stages actions requiring confirmation, and optionally synthesizes spoken audio.
    """
    conv_id = payload.conversation_id
    if not conv_id and payload.session_id:
        try:
            conv_id = uuid.UUID(payload.session_id)
        except Exception:
            pass

    target_senior_id, ambiguous_candidates = await _resolve_assistant_context(
        payload.senior_id,
        current_user,
        db,
        conversation_id=conv_id,
        message_text=payload.message,
    )

    lang_pref = payload.language_preference if (payload.language_preference and payload.language_preference != "auto") else (payload.language or "auto")

    response = await ai_orchestrator.process_chat_query(
        db=db,
        user=current_user,
        senior_id=target_senior_id,
        message_text=payload.message,
        conversation_id=conv_id,
        language_preference=lang_pref,
        include_audio=payload.include_audio or False,
        ambiguous_candidates=ambiguous_candidates,
    )

    # If audio synthesis is requested, generate speech URL and persist on last assistant AIMessage
    if payload.include_audio and response.response_text:
        audio_url = await speech_service.synthesize_speech(
            text=response.response_text,
            voice=settings.TTS_VOICE
        )
        response.audio_url = audio_url
        if audio_url:
            try:
                last_msg = (
                    await db.execute(
                        select(AIMessage)
                        .where(AIMessage.conversation_id == response.conversation_id, AIMessage.role == "assistant")
                        .order_by(AIMessage.created_at.desc())
                    )
                ).scalars().first()
                if last_msg:
                    last_msg.audio_url = audio_url
                    await db.commit()
            except Exception:
                pass

    # Populate legacy compatibility aliases without hardcoded fake URLs
    response.reply_text = response.response_text
    response.audio_tts_url = response.audio_url
    if response.detected_intent in ("check_medicines", "medicine_schedule_query"):
        response.detected_intent = "medicine_schedule_query"
    elif response.detected_intent == "check_appointments":
        response.detected_intent = "doctor_appointment_query"

    return response


# ==============================================================================
# 2. VOICE INTERACTION & TRANSCRIPTION
# ==============================================================================

@router.post(
    "/voice/interact",
    response_model=VoiceQueryResponse,
    summary="Bilingual speech-in, speech-out conversational turn"
)
async def voice_assistant_interact(
    senior_id: uuid.UUID = Form(..., description="Target Senior Citizen Profile ID"),
    audio_file: UploadFile = File(..., description="Audio recording of senior's speech (WAV/MP3/M4A)"),
    conversation_id: Optional[uuid.UUID] = Form(None, description="Existing conversation session ID"),
    language_preference: Optional[str] = Form("auto", description="'auto', 'hi', 'en', or 'hinglish'"),
    synthesize_response_audio: Optional[bool] = Form(True, description="Whether to generate audio reply"),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    End-to-end voice interaction pipeline for elder care:
    1. Verifies ReBAC permission before reading/transcribing audio.
    2. Transcribes incoming speech (Hindi / English / Hinglish).
    3. Runs AI Assistant with safety and tool execution.
    4. Synthesizes warm, clear spoken audio response.
    """
    await check_senior_rebac_access(senior_id, "health_records", "view_only", current_user, db)

    safe_upload_name = audio_file.filename or "audio.wav"
    file_bytes = await audio_file.read()
    speech_service.validate_audio_file(safe_upload_name, len(file_bytes))

    # Transcribe speech
    stt_res = await speech_service.transcribe_audio(
        audio_bytes=file_bytes,
        filename=safe_upload_name,
        language=language_preference
    )
    user_transcript = stt_res.get("transcription", "").strip()

    if not user_transcript:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Speech could not be understood or audio was silent. Please try speaking again."
        )

    # Process query
    chat_res = await ai_orchestrator.process_chat_query(
        db=db,
        user=current_user,
        senior_id=senior_id,
        message_text=user_transcript,
        conversation_id=conversation_id,
        language_preference=language_preference or "auto",
        include_audio=False
    )

    audio_url = None
    if synthesize_response_audio and chat_res.response_text:
        audio_url = await speech_service.synthesize_speech(
            text=chat_res.response_text,
            voice=settings.TTS_VOICE
        )

    voice_intent = chat_res.detected_intent
    if voice_intent in ("check_medicines", "medicine_schedule_query"):
        voice_intent = "medicine_schedule_query"
    elif voice_intent == "check_appointments":
        voice_intent = "doctor_appointment_query"

    return VoiceQueryResponse(
        transcription=user_transcript,
        conversation_id=chat_res.conversation_id,
        senior_id=chat_res.senior_id,
        response_text=chat_res.response_text,
        detected_language=chat_res.detected_language,
        detected_intent=voice_intent,
        audio_url=audio_url,
        action_card=chat_res.action_card,
        action_triggered=chat_res.action_triggered,
        navigation_target=chat_res.navigation_target,
        stt_provider=stt_res.get("provider"),
        is_mock_stt=stt_res.get("is_mock"),
        latency_ms=chat_res.latency_ms
    )


@router.post(
    "/voice/transcribe",
    response_model=TranscriptionResponse,
    summary="Transcribe spoken audio to text"
)
async def transcribe_speech_only(
    audio_file: UploadFile = File(..., description="Audio recording"),
    language: Optional[str] = Form("auto"),
    current_user: User = Depends(get_current_user)
):
    """Transcribes an uploaded audio file and returns transcription and detected language."""
    safe_upload_name = audio_file.filename or "audio.wav"
    file_bytes = await audio_file.read()
    speech_service.validate_audio_file(safe_upload_name, len(file_bytes))

    res = await speech_service.transcribe_audio(
        audio_bytes=file_bytes,
        filename=safe_upload_name,
        language=language
    )
    return TranscriptionResponse(
        transcription=res.get("transcription", ""),
        detected_language=res.get("detected_language", "hi"),
        confidence=res.get("confidence", 1.0),
        provider=res.get("provider"),
        is_mock=res.get("is_mock"),
    )


# ==============================================================================
# 3. ACTION CONFIRMATION & EXECUTION
# ==============================================================================

@router.post(
    "/actions/{action_id}/confirm",
    response_model=ActionExecutionResult,
    summary="Confirm or dismiss a staged AI action"
)
async def confirm_staged_action(
    action_id: uuid.UUID,
    payload: ActionConfirmationRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Two-step confirmation endpoint:
    Executes or cancels an action staged by the AI Assistant using a one-time token.
    """
    stmt = select(AIActionLog).where(AIActionLog.id == action_id)
    action_log = (await db.execute(stmt)).scalars().first()

    if not action_log:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Staged action record not found."
        )

    # Authorization check first: only the initiating user (or admin) may confirm/cancel
    if action_log.initiating_user_id != current_user.id and current_user.role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not authorized to confirm or cancel this action."
        )

    # Verify token (constant-time comparison)
    if not secrets.compare_digest(action_log.confirmation_token or "", payload.confirmation_token):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid confirmation token."
        )

    # Check status (one-time use / replay protection)
    if action_log.confirmation_status != "pending":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Action has already been {action_log.confirmation_status}."
        )

    # Check expiration (normalize naive datetimes if any)
    now = datetime.now(timezone.utc)
    if action_log.expires_at:
        expires_at = action_log.expires_at
        if expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if expires_at < now:
            action_log.confirmation_status = "expired"
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_410_GONE,
                detail="Confirmation token has expired. Please initiate the request again."
            )

    # Handle cancellation
    if payload.decision == "cancel":
        action_log.confirmation_status = "cancelled"
        action_log.result_summary = "Action cancelled by user."
        await db.commit()
        return ActionExecutionResult(
            action_id=action_log.id,
            action_name=action_log.action_name,
            confirmation_status="cancelled",
            result_summary="Action was dismissed.",
            executed_at=now
        )

    # Verify ReBAC permissions before claiming/executing state-changing action
    is_med_action = action_log.action_name == "log_medicine_taken"
    required_module = "medicines" if is_med_action else "health_records"
    required_level = "full_management" if is_med_action else "view_only"
    await check_senior_rebac_access(
        senior_id=action_log.senior_id,
        module=required_module,
        required_level=required_level,
        user=current_user,
        db=db
    )

    # Atomic conditional status claim prevents concurrent double-execution replay
    claim_stmt = (
        update(AIActionLog)
        .where(
            AIActionLog.id == action_id,
            AIActionLog.confirmation_status == "pending",
        )
        .values(confirmation_status="confirmed")
    )
    claim_res = await db.execute(claim_stmt)
    if getattr(claim_res, "rowcount", None) == 0:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Action has already been processed."
        )

    # Handle confirmation execution
    try:
        exec_res = await execute_confirmed_action(
            db=db,
            user=current_user,
            senior_id=action_log.senior_id,
            action_name=action_log.action_name,
            parameters=action_log.action_parameters
        )

        if exec_res.get("success"):
            action_log.confirmation_status = "executed"
            action_log.executed_at = now
            action_log.result_summary = exec_res.get("message")
        else:
            action_log.confirmation_status = "failed"
            action_log.error_message = exec_res.get("error")

        await db.commit()
        await db.refresh(action_log)

        return ActionExecutionResult(
            action_id=action_log.id,
            action_name=action_log.action_name,
            confirmation_status=action_log.confirmation_status,
            result_summary=action_log.result_summary,
            error_message=action_log.error_message,
            executed_at=action_log.executed_at
        )
    except HTTPException:
        raise
    except Exception as exc:
        action_log.confirmation_status = "failed"
        action_log.error_message = str(exc)
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to execute staged action: {str(exc)}"
        )


# ==============================================================================
# 4. CONVERSATION SESSIONS MANAGEMENT
# ==============================================================================

@router.get(
    "/conversations",
    response_model=List[ConversationSummaryResponse],
    summary="List conversational sessions for a senior"
)
async def list_conversations(
    senior_id: uuid.UUID = Query(..., description="Senior Profile ID"),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Lists past AI conversational sessions for the specified senior."""
    await check_senior_rebac_access(senior_id, "health_records", "view_only", current_user, db)

    filters = [AIConversation.senior_id == senior_id]
    if current_user.role != "admin":
        filters.append(AIConversation.user_id == current_user.id)

    stmt = (
        select(
            AIConversation,
            func.count(AIMessage.id).label("message_count")
        )
        .outerjoin(AIMessage, AIMessage.conversation_id == AIConversation.id)
        .where(*filters)
        .group_by(AIConversation.id)
        .order_by(AIConversation.updated_at.desc())
    )
    results = (await db.execute(stmt)).all()

    summaries = []
    for conv, count in results:
        summaries.append(ConversationSummaryResponse(
            id=conv.id,
            senior_id=conv.senior_id,
            title=conv.title,
            is_active=conv.is_active,
            created_at=conv.created_at,
            updated_at=conv.updated_at,
            message_count=count
        ))

    return summaries


@router.get(
    "/conversations/{conversation_id}",
    response_model=ConversationDetailResponse,
    summary="Retrieve full turn-by-turn chat history for a session"
)
async def get_conversation_history(
    conversation_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Fetches full conversational message history for a session."""
    stmt = (
        select(AIConversation)
        .where(AIConversation.id == conversation_id)
        .options(selectinload(AIConversation.messages))
    )
    conv = (await db.execute(stmt)).scalars().first()

    if not conv:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Conversation session not found."
        )

    await check_senior_rebac_access(conv.senior_id, "health_records", "view_only", current_user, db)
    if conv.user_id != current_user.id and current_user.role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not authorized to view this conversation session."
        )

    messages = [
        MessageResponse(
            id=m.id,
            role=m.role,
            content=m.content,
            detected_language=m.detected_language,
            detected_intent=m.detected_intent,
            audio_url=m.audio_url,
            latency_ms=m.latency_ms,
            created_at=m.created_at
        )
        for m in sorted(conv.messages, key=lambda x: x.created_at)
    ]

    return ConversationDetailResponse(
        id=conv.id,
        senior_id=conv.senior_id,
        title=conv.title,
        is_active=conv.is_active,
        created_at=conv.created_at,
        updated_at=conv.updated_at,
        messages=messages
    )


@router.delete(
    "/conversations/{conversation_id}",
    summary="Delete conversation session"
)
async def delete_conversation(
    conversation_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Deletes an AI conversation session and associated turns."""
    stmt = select(AIConversation).where(AIConversation.id == conversation_id)
    conv = (await db.execute(stmt)).scalars().first()

    if not conv:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Conversation session not found."
        )

    await check_senior_rebac_access(conv.senior_id, "health_records", "view_only", current_user, db)
    if conv.user_id != current_user.id and current_user.role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not authorized to view this conversation session."
        )

    await db.delete(conv)
    await db.commit()

    return {"detail": "Conversation session deleted successfully."}


# ==============================================================================
# 4b. FLUTTER HISTORY COMPATIBILITY ENDPOINTS
# ==============================================================================

@router.get(
    "/history",
    summary="Fetch latest conversation history for senior (Flutter compatibility)"
)
async def get_chat_history(
    senior_id: Optional[uuid.UUID] = None,
    session_id: Optional[str] = None,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Returns turn-by-turn chat history for the active senior session."""
    target_senior_id = await _resolve_assistant_senior_id(senior_id, current_user, db)

    await check_senior_rebac_access(target_senior_id, "health_records", "view_only", current_user, db)

    filters = [
        AIConversation.senior_id == target_senior_id,
        AIConversation.user_id == current_user.id,
        AIConversation.is_active == True,
    ]
    if session_id:
        try:
            session_uuid = uuid.UUID(session_id)
            owner_check = (
                await db.execute(select(AIConversation).where(AIConversation.id == session_uuid))
            ).scalars().first()
            if owner_check and owner_check.user_id != current_user.id and getattr(current_user, "role", None) != "admin":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="You are not authorized to view this conversation session.",
                )
            filters.append(AIConversation.id == session_uuid)
        except HTTPException:
            raise
        except Exception:
            pass

    stmt = (
        select(AIConversation)
        .where(*filters)
        .order_by(AIConversation.updated_at.desc())
        .options(selectinload(AIConversation.messages))
    )
    conv = (await db.execute(stmt)).scalars().first()

    if not conv:
        return {
            "session_id": str(session_id or target_senior_id),
            "messages": [],
            "count": 0
        }

    messages = [
        {
            "id": str(m.id),
            "role": m.role,
            "text": m.content,
            "language": m.detected_language,
            "detected_intent": m.detected_intent,
            "timestamp": m.created_at.isoformat()
        }
        for m in sorted(conv.messages, key=lambda x: x.created_at)
    ]
    return {
        "session_id": str(conv.id),
        "messages": messages,
        "count": len(messages)
    }


@router.delete(
    "/history",
    summary="Clear conversation history for senior (Flutter compatibility)"
)
async def clear_chat_history(
    senior_id: Optional[uuid.UUID] = Query(None),
    session_id: Optional[str] = Query(None),
    payload: Optional[ClearHistoryRequest] = Body(None),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Archives/clears active conversations so a fresh session is started."""
    raw_senior_id = payload.senior_id if payload and payload.senior_id else senior_id
    target_senior_id = await _resolve_assistant_senior_id(raw_senior_id, current_user, db)

    await check_senior_rebac_access(target_senior_id, "health_records", "view_only", current_user, db)

    target_session_id = (payload.session_id if payload and payload.session_id else session_id)
    filters = [
        AIConversation.senior_id == target_senior_id,
        AIConversation.user_id == current_user.id,
        AIConversation.is_active == True,
    ]
    if target_session_id:
        try:
            session_uuid = uuid.UUID(target_session_id)
            owner_check = (
                await db.execute(select(AIConversation).where(AIConversation.id == session_uuid))
            ).scalars().first()
            if owner_check and owner_check.user_id != current_user.id and getattr(current_user, "role", None) != "admin":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="You are not authorized to delete this conversation session.",
                )
            filters.append(AIConversation.id == session_uuid)
        except HTTPException:
            raise
        except Exception:
            pass

    stmt = (
        select(AIConversation)
        .where(*filters)
        .options(selectinload(AIConversation.messages))
    )
    convs = (await db.execute(stmt)).scalars().all()
    deleted_count = 0
    for c in convs:
        deleted_count += len(getattr(c, "messages", []) or [])
        c.is_active = False

    await db.commit()
    return {
        "success": True,
        "deleted_count": deleted_count,
        "message": "Conversation history cleared.",
    }


# ==============================================================================
# 5. AUDIO STREAMING & STATIC SERVING
# ==============================================================================

@router.get(
    "/audio/{filename}",
    summary="Serve generated TTS audio files"
)
async def serve_tts_audio(
    filename: str,
    token: Optional[str] = Query(None),
    authorization: Optional[str] = Header(None),
):
    """Securely streams synthesized assistant speech MP3 files to authenticated callers."""
    from app.core.security import decode_access_token

    raw_token = None
    if authorization and authorization.startswith("Bearer "):
        raw_token = authorization.split(" ")[1]
    elif token:
        raw_token = token

    if not raw_token or not decode_access_token(raw_token):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication token required to stream voice audio.",
        )

    safe_name = os.path.basename(filename)
    audio_bytes = speech_service.read_audio_bytes(safe_name)
    if audio_bytes is not None:
        return Response(
            content=audio_bytes,
            media_type="audio/mpeg",
            headers={"Content-Disposition": f'inline; filename="{safe_name}"'},
        )

    audio_path = Path(settings.AI_AUDIO_STORAGE_PATH) / safe_name

    # Prevent directory traversal attacks
    if not audio_path.resolve().is_relative_to(Path(settings.AI_AUDIO_STORAGE_PATH).resolve()):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid audio filename."
        )

    raise HTTPException(
        status_code=status.HTTP_404_NOT_FOUND,
        detail="Audio file not found or expired."
    )
