import uuid
from datetime import date, datetime, timezone
from typing import Optional
from sqlalchemy import Boolean, Date, DateTime, DECIMAL, ForeignKey, Index, Integer, String, Text, UniqueConstraint, text
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from app.database.base import Base, UUIDMixin


class SubscriptionPlan(Base, UUIDMixin):
    __tablename__ = "subscription_plans"

    plan_code: Mapped[str] = mapped_column(String(50), unique=True, index=True, nullable=False)
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    price_inr: Mapped[float] = mapped_column(DECIMAL(10, 2), nullable=False)
    billing_interval: Mapped[str] = mapped_column(String(20), nullable=False)  # monthly, quarterly, yearly
    features_json: Mapped[dict] = mapped_column(JSONB, nullable=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)


class Subscription(Base, UUIDMixin):
    __tablename__ = "subscriptions"

    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), index=True, nullable=False)
    plan_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("subscription_plans.id", ondelete="RESTRICT"), nullable=False)
    status: Mapped[str] = mapped_column(String(30), default="active", index=True, nullable=False)  # active, past_due, cancelled, expired, superseded
    start_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date] = mapped_column(Date, nullable=False)
    auto_renew: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    provider_name: Mapped[Optional[str]] = mapped_column(String(30), index=True, nullable=True)  # razorpay, paytm
    provider_subscription_id: Mapped[Optional[str]] = mapped_column(String(120), index=True, nullable=True)
    mandate_status: Mapped[Optional[str]] = mapped_column(String(30), nullable=True)  # none, initiated, authorized, active, paused, cancelled, expired, failed
    payment_mode: Mapped[str] = mapped_column(String(30), default="one_time", server_default="one_time", nullable=False)  # one_time, recurring
    billing_interval: Mapped[str] = mapped_column(String(20), default="monthly", server_default="monthly", nullable=False)  # monthly, yearly
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
        server_default=text("now()"),
        nullable=False,
    )


class Payment(Base, UUIDMixin):
    __tablename__ = "payments"
    __table_args__ = (
        Index("ix_payments_gateway_order_id", "gateway_order_id"),
        Index("ix_payments_gateway_payment_id", "gateway_payment_id"),
        Index(
            "uq_payments_captured_provider_txn",
            "gateway_provider",
            "gateway_payment_id",
            unique=True,
            postgresql_where=text("gateway_payment_id IS NOT NULL AND status IN ('captured', 'paid')"),
        ),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), index=True, nullable=False)
    booking_id: Mapped[Optional[uuid.UUID]] = mapped_column(UUID(as_uuid=True), ForeignKey("bookings.id", ondelete="SET NULL"), nullable=True)
    subscription_id: Mapped[Optional[uuid.UUID]] = mapped_column(UUID(as_uuid=True), ForeignKey("subscriptions.id", ondelete="SET NULL"), nullable=True)
    appointment_id: Mapped[Optional[uuid.UUID]] = mapped_column(UUID(as_uuid=True), ForeignKey("doctor_appointments.id", ondelete="SET NULL"), nullable=True)
    plan_code: Mapped[Optional[str]] = mapped_column(String(50), nullable=True)
    billing_interval: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)
    internal_order_id: Mapped[Optional[str]] = mapped_column(String(80), unique=True, index=True, nullable=True)
    amount: Mapped[float] = mapped_column(DECIMAL(10, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(5), default="INR", nullable=False)
    gateway_provider: Mapped[str] = mapped_column(String(30), nullable=False)  # razorpay, paytm, cash, pay_after_service, offline
    gateway_order_id: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    gateway_payment_id: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    payment_method: Mapped[Optional[str]] = mapped_column(String(50), nullable=True)  # UPI, CC, DC, NB, WALLET, mandate, cash
    payment_flow: Mapped[str] = mapped_column(String(30), default="one_time", server_default="one_time", nullable=False)  # one_time, recurring_auth, recurring_renewal
    provider_subscription_id: Mapped[Optional[str]] = mapped_column(String(120), index=True, nullable=True)
    provider_response_ref: Mapped[Optional[str]] = mapped_column(String(255), nullable=True)
    failure_reason: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    status: Mapped[str] = mapped_column(String(30), default="created", index=True, nullable=False)  # created, pending_verification, captured, paid, failed, refunded
    receipt_url: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    verified_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
        server_default=text("now()"),
        nullable=False,
    )


class PaymentWebhookEvent(Base, UUIDMixin):
    __tablename__ = "payment_webhook_events"
    __table_args__ = (
        UniqueConstraint("provider_name", "event_key", name="uq_webhook_provider_event_key"),
    )

    provider_name: Mapped[str] = mapped_column(String(30), index=True, nullable=False)  # razorpay, paytm
    event_key: Mapped[str] = mapped_column(String(160), nullable=False)
    gateway_order_id: Mapped[Optional[str]] = mapped_column(String(100), index=True, nullable=True)
    gateway_payment_id: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    provider_subscription_id: Mapped[Optional[str]] = mapped_column(String(120), index=True, nullable=True)
    event_type: Mapped[str] = mapped_column(String(60), nullable=False)
    processing_status: Mapped[str] = mapped_column(String(30), default="processed", nullable=False)  # processed, ignored, failed
    summary_message: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    received_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)
    processed_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)


class Review(Base, UUIDMixin):
    __tablename__ = "reviews"

    reviewer_user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), index=True, nullable=False)
    target_type: Mapped[str] = mapped_column(String(30), index=True, nullable=False)  # caregiver, doctor
    target_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), index=True, nullable=False)
    booking_id: Mapped[Optional[uuid.UUID]] = mapped_column(UUID(as_uuid=True), ForeignKey("bookings.id", ondelete="SET NULL"), nullable=True)
    rating: Mapped[int] = mapped_column(Integer, nullable=False)  # 1 to 5
    review_text: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), nullable=False)


class AuditLog(Base, UUIDMixin):
    __tablename__ = "audit_logs"

    actor_user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), index=True, nullable=False)
    target_entity_type: Mapped[str] = mapped_column(String(50), index=True, nullable=False)
    target_entity_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), index=True, nullable=False)
    action: Mapped[str] = mapped_column(String(50), nullable=False)  # CREATE, READ, UPDATE, REVOKE, DELETE
    ip_address: Mapped[Optional[str]] = mapped_column(String(45), nullable=True)
    details_json: Mapped[Optional[dict]] = mapped_column(JSONB, default={}, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True, nullable=False)
