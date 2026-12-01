import uuid
from datetime import datetime, timezone
from typing import Optional, List, Dict, Any
from sqlalchemy import Boolean, CheckConstraint, DateTime, ForeignKey, Integer, String, Text
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base, TimestampMixin, UUIDMixin


class AIConversation(Base, UUIDMixin, TimestampMixin):
    """
    Persistent conversational session for a senior citizen.
    Maintains history across multimodal voice and text interactions.
    """
    __tablename__ = "ai_conversations"

    senior_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("senior_profiles.id", ondelete="CASCADE"),
        index=True,
        nullable=False
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        index=True,
        nullable=False
    )
    title: Mapped[Optional[str]] = mapped_column(String(200), nullable=True, default="Conversation")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)

    # Relationships
    messages: Mapped[List["AIMessage"]] = relationship(
        "AIMessage",
        back_populates="conversation",
        cascade="all, delete-orphan",
        order_by="AIMessage.created_at"
    )
    actions: Mapped[List["AIActionLog"]] = relationship(
        "AIActionLog",
        back_populates="conversation",
        cascade="all, delete-orphan"
    )


class AIMessage(Base, UUIDMixin):
    """
    Individual turn within an AI Assistant conversation.
    Tracks user input, assistant output, detected language, and tool invocations.
    """
    __tablename__ = "ai_messages"

    conversation_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("ai_conversations.id", ondelete="CASCADE"),
        index=True,
        nullable=False
    )
    role: Mapped[str] = mapped_column(
        String(20),
        nullable=False
    )  # 'user', 'assistant', 'system', 'tool'
    content: Mapped[str] = mapped_column(Text, nullable=False)
    detected_language: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)  # 'hi', 'en', 'hinglish'
    detected_intent: Mapped[Optional[str]] = mapped_column(String(50), nullable=True)
    tool_calls_json: Mapped[Optional[Dict[str, Any]]] = mapped_column(JSONB, nullable=True)
    audio_url: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    latency_ms: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    # Relationships
    conversation: Mapped["AIConversation"] = relationship("AIConversation", back_populates="messages")
    actions: Mapped[List["AIActionLog"]] = relationship("AIActionLog", back_populates="message")


class AIActionLog(Base, UUIDMixin, TimestampMixin):
    """
    Audit and lifecycle tracking for tool-based actions initiated or staged by the AI.
    Enforces human-in-the-loop confirmation before sensitive or state-changing executions.
    """
    __tablename__ = "ai_action_logs"
    __table_args__ = (
        CheckConstraint(
            "confirmation_status IN ('pending', 'confirmed', 'cancelled', 'executed', 'failed', 'expired')",
            name="ai_action_logs_confirmation_status_check"
        ),
    )

    conversation_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("ai_conversations.id", ondelete="CASCADE"),
        index=True,
        nullable=False
    )
    message_id: Mapped[Optional[uuid.UUID]] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("ai_messages.id", ondelete="SET NULL"),
        nullable=True
    )
    senior_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("senior_profiles.id", ondelete="CASCADE"),
        index=True,
        nullable=False
    )
    initiating_user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False
    )
    action_name: Mapped[str] = mapped_column(String(60), nullable=False)
    action_parameters: Mapped[Dict[str, Any]] = mapped_column(JSONB, default=dict, nullable=False)
    confirmation_required: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    confirmation_status: Mapped[str] = mapped_column(String(30), default="pending", nullable=False)
    confirmation_token: Mapped[Optional[str]] = mapped_column(String(64), index=True, nullable=True)
    expires_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    executed_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    result_summary: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    error_message: Mapped[Optional[str]] = mapped_column(Text, nullable=True)

    # Relationships
    conversation: Mapped["AIConversation"] = relationship("AIConversation", back_populates="actions")
    message: Mapped[Optional["AIMessage"]] = relationship("AIMessage", back_populates="actions")
