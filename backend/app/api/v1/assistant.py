"""
AI Voice Assistant (RAM) – Phase 5
Provides chat endpoint + conversation history management.

The /chat endpoint currently uses rule-based intent matching as a placeholder.
Integration with an LLM/RAG pipeline (LangGraph, Gemini, OpenAI, etc.)
can be dropped in by replacing the intent-matching block below.
"""

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession
from typing import List, Optional

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db

router = APIRouter(prefix="/assistant", tags=["AI Voice Assistant"])

# ---------------------------------------------------------------------------
# In-memory conversation store (per user, session-scoped)
# Replace with DB persistence (e.g., ConversationHistory model) for production.
# ---------------------------------------------------------------------------
_conversation_store: dict[str, list] = {}


class ChatQueryRequest(BaseModel):
    message: str
    language: str = "hi"
    session_id: Optional[str] = None


class ClearHistoryRequest(BaseModel):
    session_id: Optional[str] = None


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

    Currently uses rule-based intent matching over key Hindi/English healthcare terms.
    Designed to be replaced by an LLM/RAG call without changing the response contract.

    Response contract (Flutter expects):
      reply_text: str          – primary response text (Hindi/English)
      response_text: str       – alias for reply_text
      detected_intent: str|None
      audio_tts_url: str|None  – reserved for server-side TTS (optional)
      action_triggered: str|None
    """
    user_id = str(current_user.get("user_id") or current_user.get("sub") or "anon")
    session_key = payload.session_id or user_id
    user_query = payload.message.lower()

    # --- Intent matching ---
    detected_intent = None
    if any(kw in payload.message for kw in ["दवाई", "दवा", "medicine", "tablet", "pill"]):
        reply = (
            "दादाजी, आपकी अगली दवाई Metformin 500mg आज दोपहर 2:00 बजे खाने के बाद है। "
            "Amlodipine 5mg रात 9:00 बजे लेनी है।"
        )
        detected_intent = "medicine_schedule_query"

    elif any(kw in payload.message for kw in ["बीपी", "BP", "blood pressure", "bp"]):
        reply = "दादाजी, आज सुबह आपका ब्लड प्रेशर 120/80 mmHg था, जो कि बिल्कुल सामान्य है।"
        detected_intent = "vital_signs_query"

    elif any(kw in user_query for kw in ["doctor", "डॉक्टर", "appointment", "appointment"]):
        reply = (
            "आपकी अगली डॉक्टर विजिट Dr. Ramesh Gupta (Cardiologist) के साथ "
            "5 December 2026, सुबह 10:30 बजे है।"
        )
        detected_intent = "doctor_appointment_query"

    elif any(kw in user_query for kw in ["emergency", "help", "मदद", "sos", "ambulance"]):
        reply = (
            "दादाजी, अगर आपको कोई emergency है तो तुरंत SOS बटन दबाएं। "
            "National Emergency: 112 | Ambulance: 108"
        )
        detected_intent = "emergency_query"

    elif any(kw in user_query for kw in ["family", "परिवार", "call", "बेटा", "बेटी"]):
        reply = "दादाजी, क्या आप परिवार के किसी सदस्य को कॉल करना चाहते हैं? Home tab से Family देखें।"
        detected_intent = "family_contact_query"

    elif any(kw in user_query for kw in ["reminder", "याद", "alarm", "schedule"]):
        reply = "आज के reminders: सुबह दवाई ✓, शाम की Walk 5pm, रात की दवाई 9pm। सब ठीक है दादाजी!"
        detected_intent = "reminder_query"

    else:
        reply = (
            "नमस्ते दादाजी! मैं RAM हूँ, आपका personal healthcare assistant। "
            "आप मुझसे दवाई, ब्लड प्रेशर, डॉक्टर विजिट, या emergency के बारे में पूछ सकते हैं।"
        )

    # --- Store in session history ---
    if session_key not in _conversation_store:
        _conversation_store[session_key] = []

    _conversation_store[session_key].append({
        "role": "user",
        "text": payload.message,
        "language": payload.language,
    })
    _conversation_store[session_key].append({
        "role": "assistant",
        "text": reply,
        "detected_intent": detected_intent,
    })

    # Keep last 40 turns per session to avoid unbounded memory growth
    if len(_conversation_store[session_key]) > 40:
        _conversation_store[session_key] = _conversation_store[session_key][-40:]

    return {
        "reply_text": reply,
        "response_text": reply,
        "detected_intent": detected_intent,
        "audio_tts_url": None,
        "action_triggered": None,
        "session_id": session_key,
    }


# ---------------------------------------------------------------------------
# GET /api/v1/assistant/history
# ---------------------------------------------------------------------------

@router.get("/history")
async def get_chat_history(
    current_user: dict = Depends(get_current_user_payload),
):
    """Return conversation history for the current user's session."""
    user_id = str(current_user.get("user_id") or current_user.get("sub") or "anon")
    history = _conversation_store.get(user_id, [])
    return {
        "session_id": user_id,
        "messages": history,
        "count": len(history),
    }


# ---------------------------------------------------------------------------
# DELETE /api/v1/assistant/history
# ---------------------------------------------------------------------------

@router.delete("/history")
async def clear_chat_history(
    req: ClearHistoryRequest,
    current_user: dict = Depends(get_current_user_payload),
):
    """Clear conversation history for the current user."""
    user_id = str(current_user.get("user_id") or current_user.get("sub") or "anon")
    session_key = req.session_id or user_id
    _conversation_store.pop(session_key, None)
    return {"success": True, "message": "Conversation history cleared."}
