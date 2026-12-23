import uuid
from datetime import datetime
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, ConfigDict, Field


# ==============================================================================
# 1. ASSISTANT CHAT & QUERY SCHEMAS
# ==============================================================================

class ChatQueryRequest(BaseModel):
    senior_id: Optional[uuid.UUID] = Field(None, description="Target senior citizen ID for ReBAC context")
    message: str = Field(..., min_length=1, max_length=2000, description="User query in English, Hindi, or Hinglish")
    conversation_id: Optional[uuid.UUID] = Field(None, description="Existing conversation session ID, if continuing")
    session_id: Optional[str] = Field(None, description="Session ID alias for conversation_id")
    language_preference: Optional[str] = Field("auto", description="'auto', 'hi', 'en', or 'hinglish'")
    language: Optional[str] = Field(None, description="Legacy alias for language_preference")
    include_audio: Optional[bool] = Field(False, description="Whether to generate TTS audio response")


class ClearHistoryRequest(BaseModel):
    senior_id: Optional[uuid.UUID] = None
    session_id: Optional[str] = None


class ActionCardResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    action_id: uuid.UUID
    action_name: str
    action_parameters: Dict[str, Any]
    confirmation_required: bool
    confirmation_token: Optional[str] = None
    confirmation_status: str  # 'pending', 'confirmed', 'cancelled', 'executed', 'failed', 'expired'
    title: str
    description: str
    confirm_label: str = "Confirm"
    cancel_label: str = "Cancel"
    expires_at: Optional[datetime] = None


class MessageResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    role: str
    content: str
    detected_language: Optional[str] = None
    detected_intent: Optional[str] = None
    audio_url: Optional[str] = None
    latency_ms: Optional[int] = None
    created_at: datetime


class AssistantChatResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    conversation_id: uuid.UUID
    senior_id: uuid.UUID
    response_text: str
    reply_text: Optional[str] = None  # Legacy compatibility alias
    detected_language: str
    detected_intent: str
    audio_url: Optional[str] = None
    audio_tts_url: Optional[str] = None  # Legacy compatibility alias
    action_card: Optional[ActionCardResponse] = None
    action_triggered: Optional[str] = None  # Legacy compatibility alias
    navigation_target: Optional[str] = None  # Voice-first screen routing target
    session_id: Optional[str] = None  # Frontend convenience alias
    provider_used: Optional[str] = None
    fallback_used: bool = False
    requires_clarification: bool = False
    candidate_seniors: List[Dict[str, Any]] = Field(default_factory=list)
    tools_executed: List[str] = Field(default_factory=list)
    latency_ms: int


class VoiceQueryResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    transcription: str
    conversation_id: uuid.UUID
    senior_id: uuid.UUID
    response_text: str
    detected_language: str
    detected_intent: str
    audio_url: Optional[str] = None
    action_card: Optional[ActionCardResponse] = None
    action_triggered: Optional[str] = None
    navigation_target: Optional[str] = None
    stt_provider: Optional[str] = None
    is_mock_stt: Optional[bool] = None
    provider_used: Optional[str] = None
    fallback_used: bool = False
    requires_clarification: bool = False
    latency_ms: int


class TranscriptionResponse(BaseModel):
    transcription: str
    detected_language: str
    confidence: float = 1.0
    provider: Optional[str] = None
    is_mock: Optional[bool] = None


# ==============================================================================
# 2. ACTION CONFIRMATION SCHEMAS
# ==============================================================================

class ActionConfirmationRequest(BaseModel):
    confirmation_token: str = Field(..., min_length=16, description="Cryptographic one-time confirmation token")
    decision: str = Field(..., pattern="^(confirm|cancel)$", description="'confirm' to execute, 'cancel' to dismiss")


class ActionExecutionResult(BaseModel):
    action_id: uuid.UUID
    action_name: str
    confirmation_status: str
    result_summary: Optional[str] = None
    error_message: Optional[str] = None
    executed_at: Optional[datetime] = None


# ==============================================================================
# 3. CONVERSATION MANAGEMENT SCHEMAS
# ==============================================================================

class ConversationSummaryResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    senior_id: uuid.UUID
    title: Optional[str] = None
    is_active: bool
    created_at: datetime
    updated_at: datetime
    message_count: int = 0


class ConversationDetailResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    senior_id: uuid.UUID
    title: Optional[str] = None
    is_active: bool
    created_at: datetime
    updated_at: datetime
    messages: List[MessageResponse]
