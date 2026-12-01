import uuid
from datetime import datetime, timezone
from typing import Optional
from sqlalchemy import Boolean, DECIMAL, DateTime, ForeignKey, Integer, JSON, String, Text
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column, synonym

from app.database.base import Base, UUIDMixin


class SosEvent(Base, UUIDMixin):
    __tablename__ = "sos_events"

    senior_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("senior_profiles.id", ondelete="RESTRICT"), index=True, nullable=False)
    triggered_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True, nullable=False)
    trigger_source: Mapped[str] = mapped_column(String(30), nullable=False)  # in_app_button, voice_assistant_keyword
    latitude: Mapped[float] = mapped_column(DECIMAL(10, 8), nullable=False)
    longitude: Mapped[float] = mapped_column(DECIMAL(11, 8), nullable=False)
    approximate_address: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    battery_level_percent: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    status: Mapped[str] = mapped_column(String(30), default="active", index=True, nullable=False)  # active, acknowledged, resolved, false_alarm
    acknowledged_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    resolved_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    resolved_by_user_id: Mapped[Optional[uuid.UUID]] = mapped_column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), nullable=True)
    resolution_notes: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    broadcast_payload: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)


# Backward compatibility alias
SOSEvent = SosEvent


class EmergencyContact(Base, UUIDMixin):
    __tablename__ = "emergency_contacts"

    senior_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("senior_profiles.id", ondelete="CASCADE"), index=True, nullable=False)
    contact_name: Mapped[str] = mapped_column(String(150), nullable=False)
    relationship: Mapped[str] = mapped_column(String(50), nullable=False)  # actual DB column
    # Backward‑compatible alias – keep old attribute name used in code
    relation: Mapped[str] = synonym('relationship')
    # Alias for backward compatibility – code may still reference .relation

    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    priority_order: Mapped[int] = mapped_column(Integer, default=1, nullable=False)
    phone_number: Mapped[str] = mapped_column(String(20), nullable=False)
    is_primary: bool = False  # not persisted, kept for backward compatibility
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
