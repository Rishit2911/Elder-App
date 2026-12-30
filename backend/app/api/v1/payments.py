"""
Payments and Subscriptions API – Combined Phase 4 & Phase 6 (Razorpay + Paytm)

Phase 4: Marketplace booking cash/after-service settlement & confirmation (NO online gateway).
Phase 6: Multi-provider (Razorpay & Paytm) subscription order initiation, server-side
         verification, webhooks, recurring mandate lifecycle, and unified entitlements.
"""

import hashlib
import hmac
import json
import logging
import uuid
from datetime import date, datetime, timezone
from typing import Any, Dict, List, Optional
from urllib.parse import parse_qs

from fastapi import APIRouter, Depends, Header, HTTPException, Request, status
from pydantic import BaseModel, Field, model_validator
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.permissions import get_current_user, get_current_user_payload
from app.database.connection import get_db
from app.models.payments import Payment, PaymentWebhookEvent, Subscription, SubscriptionPlan
from app.schemas.payments import (
    PaymentConfirmRequest,
    PaymentCreateRequest,
    PaymentResponse,
    PaytmInitiateRequest,
    PaytmSubscriptionInitiateRequest,
    PaytmSubscriptionRenewRequest,
    PaytmSubscriptionStatusRequest,
    PaytmVerifyRequest,
)
from app.services.payment_gateways import (
    GST_RATE,
    compute_server_pricing,
    payment_orchestrator,
)
from app.services.payment_service import payment_service

logger = logging.getLogger("payments_api")

router = APIRouter(tags=["Payments & Subscriptions"])
sub_router = APIRouter(prefix="/subscriptions", tags=["Subscriptions"])

_GST_RATE = GST_RATE


# ===========================================================================
# SHARED HELPERS
# ===========================================================================

def _extract_user_uuid(current_user: dict) -> uuid.UUID:
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        return uuid.UUID(str(user_id))
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid user identifier",
        ) from exc


# ===========================================================================
# PHASE 4: MARKETPLACE BOOKING PAYMENTS (Cash / Post-Shift Settlement ONLY)
# ===========================================================================

@router.post("/bookings/{booking_id}/payments", response_model=PaymentResponse, status_code=status.HTTP_201_CREATED)
async def create_booking_payment(
    booking_id: uuid.UUID,
    payload: PaymentCreateRequest,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """
    Initializes a cash or pay-after-service payment record linked to an accepted/in-progress booking.
    Validates that the amount matches the agreed booking total.
    """
    return await payment_service.create_booking_payment(db, booking_id, payload, current_user)


@router.get("/bookings/{booking_id}/payments", response_model=List[PaymentResponse])
async def list_booking_payments(
    booking_id: uuid.UUID,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Returns payment history records for a specific booking."""
    return await payment_service.list_booking_payments(db, booking_id, current_user)


@router.post("/payments/{payment_id}/confirm", response_model=PaymentResponse)
async def confirm_payment(
    payment_id: uuid.UUID,
    payload: PaymentConfirmRequest,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Caregiver or administrator confirms receipt of cash settlement or post-shift payment."""
    return await payment_service.confirm_payment(db, payment_id, payload, current_user)


@router.get("/payments/providers")
async def get_payment_providers(
    _: dict = Depends(get_current_user_payload),
):
    """
    Returns non-sensitive capabilities and configuration readiness for supported
    subscription payment providers (Razorpay & Paytm).
    """
    rzp_configured = payment_orchestrator.razorpay.is_configured(cfg=settings)
    mid, _, website, _, env_name, paytm_configured = payment_orchestrator.paytm._credentials(cfg=settings)
    return {
        "providers": [
            {
                "provider": "razorpay",
                "display_name": "Razorpay",
                "configured": rzp_configured,
                "supports_one_time": True,
                "supports_recurring": True,
                "supports_mobile": True,
                "supports_web": False,
            },
            {
                "provider": "paytm",
                "display_name": "Paytm",
                "configured": paytm_configured,
                "environment": env_name,
                "website_name": website,
                "mid_configured": bool(mid),
                "supports_one_time": True,
                "supports_recurring": bool(getattr(settings, "PAYTM_SUBSCRIPTION_ENABLED", False)),
                "supports_mobile": True,
                "supports_web": True,
            },
        ]
    }


@router.get("/payments/history")
async def get_payment_history(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return payment transaction history across all gateways for the authenticated user."""
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
        result = await db.execute(
            select(Payment)
            .where(Payment.user_id == uid)
            .order_by(Payment.created_at.desc())
        )
        payments = result.scalars().all()
    except Exception:
        payments = []

    transactions = [
        {
            "id": str(p.id),
            "internal_order_id": p.internal_order_id,
            "order_id": p.gateway_order_id,
            "gateway_order_id": p.gateway_order_id,
            "payment_id": p.gateway_payment_id,
            "gateway_payment_id": p.gateway_payment_id,
            "amount_inr": float(p.amount),
            "amount": float(p.amount),
            "currency": p.currency,
            "purpose": "subscription" if (p.subscription_id or p.plan_code) else ("booking" if p.booking_id else "general"),
            "plan_code": p.plan_code,
            "billing_interval": p.billing_interval,
            "gateway": p.gateway_provider,
            "gateway_provider": p.gateway_provider,
            "payment_method": p.payment_method,
            "payment_flow": p.payment_flow,
            "provider_subscription_id": p.provider_subscription_id,
            "failure_reason": p.failure_reason,
            "status": p.status,
            "receipt_url": p.receipt_url,
            "verified_at": p.verified_at.isoformat() if p.verified_at else None,
            "created_at": p.created_at.isoformat(),
        }
        for p in payments
    ]
    return {"transactions": transactions, "count": len(transactions)}


@router.get("/payments/{payment_id}", response_model=PaymentResponse)
async def get_payment(
    payment_id: uuid.UUID,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Retrieves details of a specific payment record."""
    return await payment_service.get_payment_by_id(db, payment_id, current_user)


# ===========================================================================
# SHARED SUBSCRIPTION CATALOG & PRICING
# ===========================================================================

class CreateOrderRequest(BaseModel):
    plan_code: str = Field(..., description="Plan code e.g. 'family_monthly'")
    amount_inr: Optional[float] = Field(None, gt=0)
    currency: str = "INR"
    billing_interval: str = Field(..., pattern="^(monthly|yearly)$", description="monthly | yearly")
    purpose: str = "subscription"
    provider: str = Field("razorpay", pattern="^(razorpay|paytm)$")


class VerifyPaymentRequest(BaseModel):
    razorpay_order_id: str = Field(..., min_length=3)
    razorpay_payment_id: str = Field(..., min_length=3)
    razorpay_signature: str = Field(..., min_length=3)
    plan_code: str
    amount_inr: Optional[float] = Field(None, gt=0)
    billing_interval: str = Field("monthly", pattern="^(monthly|yearly)$")

    @model_validator(mode="before")
    @classmethod
    def normalize_gateway_aliases(cls, data):
        if isinstance(data, dict):
            mapped = dict(data)
            if "razorpay_order_id" not in mapped and "gateway_order_id" in mapped:
                mapped["razorpay_order_id"] = mapped["gateway_order_id"]
            if "razorpay_payment_id" not in mapped and "gateway_payment_id" in mapped:
                mapped["razorpay_payment_id"] = mapped["gateway_payment_id"]
            if "razorpay_signature" not in mapped and "gateway_signature" in mapped:
                mapped["razorpay_signature"] = mapped["gateway_signature"]
            return mapped
        return data


class CancelSubscriptionRequest(BaseModel):
    subscription_id: str
    reason: Optional[str] = None


class AutoRenewRequest(BaseModel):
    subscription_id: str
    auto_renew: bool


_CATALOG = [
    {
        "plan_code": "basic_monthly",
        "name": "Basic Care",
        "billing_interval": "monthly",
        "monthly_price_inr": 999.0,
        "yearly_price_inr": 9990.0,
        "description": "Essential senior healthcare companion",
        "features": [
            "24x7 Emergency SOS Alert",
            "Medicine Reminders & Adherence Tracking",
            "Bilingual Beta AI Health Assistant",
            "Doctor Clinic Directory & Family Doctor Info",
            "Emergency Contact Notification",
        ],
        "is_popular": False,
    },
    {
        "plan_code": "family_monthly",
        "name": "Family Care",
        "billing_interval": "monthly",
        "monthly_price_inr": 1999.0,
        "yearly_price_inr": 19990.0,
        "description": "Complete family-connected geriatric care",
        "features": [
            "Everything in Basic Care",
            "Unlimited Family Member Linking",
            "Real-time Family Health Monitoring Dashboard",
            "Encrypted Health Vault & Prescription Archive",
            "Verified Caregiver Marketplace Access",
            "Doctor Clinic Directory & Hours",
            "Priority SOS Family Notifications",
        ],
        "is_popular": True,
    },
    {
        "plan_code": "premium_monthly",
        "name": "Premium Care",
        "billing_interval": "monthly",
        "monthly_price_inr": 3499.0,
        "yearly_price_inr": 34990.0,
        "description": "Comprehensive geriatric care & support",
        "features": [
            "Everything in Family Care",
            "Priority Caregiver Matching & Scheduling",
            "Unlimited Beta AI Assistant Conversations",
            "Dedicated Emergency Helpline Guidance",
            "Visit Reports & Vitals Trend History",
            "Multi-Device Family Dashboard Sync",
        ],
        "is_popular": False,
    },
]


def _normalize_features(raw_features) -> List[str]:
    if isinstance(raw_features, list):
        return [str(f) for f in raw_features]
    if isinstance(raw_features, dict):
        return [f"{k.replace('_', ' ').title()}: {v}" for k, v in raw_features.items() if v]
    return []


async def ensure_catalog_plans_seeded(db: AsyncSession) -> None:
    """Ensure the canonical 3 active tiers exist in PostgreSQL."""
    for entry in _CATALOG:
        existing = (
            await db.execute(
                select(SubscriptionPlan).where(SubscriptionPlan.plan_code == entry["plan_code"])
            )
        ).scalars().first()
        if existing is None:
            db.add(
                SubscriptionPlan(
                    plan_code=entry["plan_code"],
                    name=entry["name"],
                    description=entry["description"],
                    billing_interval=entry["billing_interval"],
                    price_inr=entry["monthly_price_inr"],
                    features_json=entry["features"],
                    is_active=True,
                )
            )
    await db.commit()


def _compute_server_pricing(monthly_price_inr: float, billing_interval: str) -> dict:
    return compute_server_pricing(monthly_price_inr, billing_interval)


async def _get_active_plan_or_404(db: AsyncSession, plan_code: str) -> SubscriptionPlan:
    result = await db.execute(
        select(SubscriptionPlan).where(
            SubscriptionPlan.plan_code == plan_code,
            SubscriptionPlan.is_active == True,
        )
    )
    plan = result.scalars().first()
    if plan is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Subscription plan '{plan_code}' not found or inactive.",
        )
    return plan


def _has_live_razorpay_credentials() -> tuple[Optional[str], Optional[str], bool]:
    return payment_orchestrator.razorpay._credentials(cfg=settings)


# ===========================================================================
# PHASE 6A: RAZORPAY ORDER CREATION, VERIFICATION & WEBHOOK (PRESERVED)
# ===========================================================================

@router.post("/payments/create-order")
async def create_payment_order(
    req: CreateOrderRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Create a subscription payment order server-side using canonical DB plan price + 18% GST.
    Defaults to Razorpay for backwards compatibility; supports provider='paytm'.
    """
    if req.provider == "paytm":
        return await initiate_paytm_payment(
            PaytmInitiateRequest(
                plan_code=req.plan_code,
                billing_interval=req.billing_interval,
                amount_inr=req.amount_inr,
                currency="INR",
            ),
            current_user=current_user,
            db=db,
        )

    uid = _extract_user_uuid(current_user)
    plan = await _get_active_plan_or_404(db, req.plan_code)
    pricing = _compute_server_pricing(float(plan.price_inr), req.billing_interval)
    if pricing["base_amount_inr"] <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Paid order creation is not valid for a free plan.",
        )

    expected_total = pricing["total_amount_inr"]
    if req.amount_inr is not None and abs(float(req.amount_inr) - expected_total) > 1.0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Amount mismatch. Expected INR {expected_total:.2f} (including 18% GST).",
        )

    internal_order_id = f"ORD_{uuid.uuid4().hex[:20].upper()}"
    init_res = await payment_orchestrator.razorpay.initiate_checkout(
        user_id=uid,
        plan=plan,
        billing_interval=req.billing_interval,
        pricing=pricing,
        internal_order_id=internal_order_id,
        cfg=settings,
    )

    payment = Payment(
        user_id=uid,
        plan_code=plan.plan_code,
        billing_interval=req.billing_interval,
        internal_order_id=internal_order_id,
        amount=expected_total,
        currency="INR",
        gateway_provider="razorpay",
        gateway_order_id=init_res.gateway_order_id,
        payment_flow="one_time",
        status="created",
    )
    db.add(payment)
    await db.commit()
    await db.refresh(payment)

    return {
        "payment_record_id": str(payment.id),
        "internal_order_id": internal_order_id,
        "provider": "razorpay",
        "gateway_order_id": init_res.gateway_order_id,
        "amount_paise": init_res.checkout_payload["amount_paise"],
        "base_amount_inr": pricing["base_amount_inr"],
        "gst_amount_inr": pricing["gst_amount_inr"],
        "total_amount_inr": expected_total,
        "currency": "INR",
        "key_id": init_res.checkout_payload["key_id"],
        "razorpay_configured": init_res.is_configured,
        "status": init_res.status,
        "note": init_res.note,
    }


@router.post("/payments/verify")
async def verify_payment(
    req: VerifyPaymentRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Verify Razorpay payment signature server-side (HMAC-SHA256).
    """
    uid = _extract_user_uuid(current_user)

    # 1. Order ownership check
    order = (
        await db.execute(
            select(Payment).where(Payment.gateway_order_id == req.razorpay_order_id)
        )
    ).scalars().first()
    if order is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Payment order not found.")
    if order.user_id != uid:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized to verify this order.")

    # 2. Duplicate payment prevention
    if order.status == "captured":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Payment order has already been verified and captured.",
        )

    dup_payment = (
        await db.execute(
            select(Payment).where(
                Payment.gateway_payment_id == req.razorpay_payment_id,
                Payment.status == "captured",
            )
        )
    ).scalars().first()
    if dup_payment is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Duplicate payment ID has already been processed.",
        )

    # 3. Server-side plan & GST price validation
    plan = await _get_active_plan_or_404(db, req.plan_code)
    pricing = _compute_server_pricing(float(plan.price_inr), req.billing_interval)
    expected_total = pricing["total_amount_inr"]
    reported_amount = float(req.amount_inr) if req.amount_inr is not None else expected_total
    if abs(float(order.amount) - expected_total) > 1.0 or abs(reported_amount - expected_total) > 1.0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Amount mismatch with plan pricing (expected INR {expected_total:.2f} including 18% GST).",
        )

    # 4. Server-side Razorpay HMAC-SHA256 verification
    has_hmac_secret, sig_valid = payment_orchestrator.razorpay.verify_signature(
        order_id=req.razorpay_order_id,
        payment_id=req.razorpay_payment_id,
        signature=req.razorpay_signature,
        cfg=settings,
    )
    if not has_hmac_secret:
        order.gateway_payment_id = req.razorpay_payment_id
        order.status = "pending_verification"
        await db.commit()
        return {
            "is_verified": False,
            "status": "pending_verification",
            "subscription_id": None,
            "message": (
                "Razorpay verification credentials (RAZORPAY_KEY_SECRET) are not configured. "
                "Subscription NOT activated."
            ),
        }

    if not sig_valid:
        order.gateway_payment_id = req.razorpay_payment_id
        order.status = "failed"
        order.failure_reason = "Invalid Razorpay signature"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Payment signature verification failed. Transaction rejected.",
        )

    # 5. Verified payment -> capture & create/extend unified subscription
    sub = await payment_orchestrator.activate_or_extend_subscription(
        db,
        user_id=uid,
        plan=plan,
        billing_interval=req.billing_interval,
        provider_name="razorpay",
        payment_mode="one_time",
    )

    order.subscription_id = sub.id
    order.plan_code = plan.plan_code
    order.billing_interval = req.billing_interval
    order.gateway_payment_id = req.razorpay_payment_id
    order.status = "captured"
    order.verified_at = datetime.now(timezone.utc)
    await db.commit()

    return {
        "is_verified": True,
        "provider": "razorpay",
        "status": "captured",
        "subscription_id": str(sub.id),
        "plan_code": plan.plan_code,
        "end_date": sub.end_date.isoformat(),
        "message": "Payment verified and subscription activated.",
    }


# ===========================================================================
# PHASE 6B: PAYTM PAYMENT INITIATION, VERIFICATION, WEBHOOK & RECURRING
# ===========================================================================

@router.post("/payments/paytm/initiate")
async def initiate_paytm_payment(
    req: PaytmInitiateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Create a backend-calculated subscription order and invoke Paytm's Initiate
    Transaction API to obtain a checkout txnToken. Never returns merchant key to client.
    """
    uid = _extract_user_uuid(current_user)
    plan = await _get_active_plan_or_404(db, req.plan_code)
    pricing = _compute_server_pricing(float(plan.price_inr), req.billing_interval)
    if pricing["base_amount_inr"] <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Paid order creation is not valid for a free plan.",
        )

    expected_total = pricing["total_amount_inr"]
    if req.amount_inr is not None and abs(float(req.amount_inr) - expected_total) > 1.0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Amount mismatch. Expected INR {expected_total:.2f} (including 18% GST).",
        )

    internal_order_id = f"ORD_{uuid.uuid4().hex[:20].upper()}"
    init_res = await payment_orchestrator.paytm.initiate_checkout(
        user_id=uid,
        plan=plan,
        billing_interval=req.billing_interval,
        pricing=pricing,
        internal_order_id=internal_order_id,
        channel_id=req.channel_id,
        cfg=settings,
    )

    payment = Payment(
        user_id=uid,
        plan_code=plan.plan_code,
        billing_interval=req.billing_interval,
        internal_order_id=internal_order_id,
        amount=expected_total,
        currency="INR",
        gateway_provider="paytm",
        gateway_order_id=init_res.gateway_order_id,
        payment_flow="one_time",
        status="created",
        provider_response_ref=f"env:{init_res.checkout_payload.get('environment', 'staging')}",
    )
    db.add(payment)
    await db.commit()
    await db.refresh(payment)

    cp = init_res.checkout_payload
    return {
        "payment_record_id": str(payment.id),
        "internal_order_id": internal_order_id,
        "provider": "paytm",
        "gateway_order_id": init_res.gateway_order_id,
        "mid": cp.get("mid", ""),
        "txn_token": cp.get("txn_token", ""),
        "amount": cp.get("amount", f"{expected_total:.2f}"),
        "base_amount_inr": pricing["base_amount_inr"],
        "gst_amount_inr": pricing["gst_amount_inr"],
        "total_amount_inr": expected_total,
        "currency": "INR",
        "callback_url": cp.get("callback_url", ""),
        "website_name": cp.get("website_name", "WEBSTAGING"),
        "environment": cp.get("environment", "staging"),
        "is_staging": bool(cp.get("is_staging", True)),
        "checkout_host": cp.get("checkout_host", ""),
        "paytm_configured": init_res.is_configured,
        "status": init_res.status,
        "note": init_res.note,
    }


async def _apply_paytm_status_result(
    db: AsyncSession,
    *,
    order: Payment,
    status_body: Dict[str, Any],
    expected_mid: str,
    plan: Optional[SubscriptionPlan],
    source: str,
) -> Dict[str, Any]:
    """
    Strict shared Paytm transaction verification against server-to-server Transaction
    Status response. Enforces MID, ORDERID, amount, currency, TXNID, and idempotency.
    """
    resp_mid = str(status_body.get("mid") or status_body.get("MID") or "").strip()
    if not resp_mid or resp_mid != expected_mid:
        order.status = "failed"
        order.failure_reason = "Paytm merchant ID mismatch"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Paytm merchant ID mismatch during verification.",
        )

    resp_order_id = str(status_body.get("orderId") or status_body.get("ORDERID") or "").strip()
    if not resp_order_id or resp_order_id != order.gateway_order_id:
        order.status = "failed"
        order.failure_reason = "Paytm order ID mismatch"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Paytm order ID mismatch during verification.",
        )

    raw_amount = status_body.get("txnAmount") or status_body.get("TXNAMOUNT")
    try:
        verified_amount = float(raw_amount)
    except (TypeError, ValueError) as exc:
        order.status = "failed"
        order.failure_reason = "Invalid Paytm transaction amount"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Missing or invalid Paytm transaction amount.",
        ) from exc

    expected_order_amount = float(order.amount)
    if abs(verified_amount - expected_order_amount) > 0.05:
        order.status = "failed"
        order.failure_reason = f"Amount mismatch (expected {expected_order_amount:.2f}, got {verified_amount:.2f})"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Paytm transaction amount mismatch.",
        )

    resp_currency = str(status_body.get("txnCurrency") or status_body.get("CURRENCY") or "INR").strip().upper()
    if resp_currency != (order.currency or "INR").upper():
        order.status = "failed"
        order.failure_reason = f"Currency mismatch ({resp_currency})"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Paytm transaction currency mismatch.",
        )

    result_info = status_body.get("resultInfo") or {}
    txn_status = str(
        result_info.get("resultStatus")
        or status_body.get("STATUS")
        or ""
    ).strip().upper()
    result_code = str(result_info.get("resultCode") or status_body.get("RESPCODE") or "")
    result_msg = str(result_info.get("resultMsg") or status_body.get("RESPMSG") or "")
    txn_id = str(status_body.get("txnId") or status_body.get("TXNID") or "").strip()
    payment_mode = str(status_body.get("paymentMode") or status_body.get("PAYMENTMODE") or "").strip() or None
    subs_id = str(status_body.get("subsId") or status_body.get("SUBS_ID") or order.provider_subscription_id or "").strip() or None
    sanitized_ref = f"{source}:{txn_status}:{result_code}"[:250]

    if txn_status in ("TXN_SUCCESS", "SUCCESS"):
        if not txn_id:
            order.status = "failed"
            order.failure_reason = "Missing Paytm transaction ID"
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail="Paytm success response did not include a transaction ID.",
            )

        dup = (
            await db.execute(
                select(Payment).where(
                    Payment.gateway_provider == "paytm",
                    Payment.gateway_payment_id == txn_id,
                    Payment.status == "captured",
                    Payment.id != order.id,
                )
            )
        ).scalars().first()
        if dup is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Duplicate Paytm transaction ID has already been processed.",
            )

        if plan is None and order.plan_code:
            plan = await _get_active_plan_or_404(db, order.plan_code)

        sub_id_str: Optional[str] = str(order.subscription_id) if order.subscription_id else None
        end_date_iso: Optional[str] = None
        if plan is not None:
            interval = order.billing_interval or "monthly"
            is_recurring = order.payment_flow in ("recurring_auth", "recurring_renewal")
            sub = await payment_orchestrator.activate_or_extend_subscription(
                db,
                user_id=order.user_id,
                plan=plan,
                billing_interval=interval,
                provider_name="paytm",
                payment_mode="recurring" if is_recurring else "one_time",
                provider_subscription_id=subs_id,
                mandate_status="active" if is_recurring else None,
            )
            order.subscription_id = sub.id
            sub_id_str = str(sub.id)
            end_date_iso = sub.end_date.isoformat()

        order.gateway_payment_id = txn_id
        order.payment_method = payment_mode
        order.provider_subscription_id = subs_id
        order.provider_response_ref = sanitized_ref
        order.failure_reason = None
        order.status = "captured"
        order.verified_at = datetime.now(timezone.utc)
        await db.commit()

        return {
            "is_verified": True,
            "provider": "paytm",
            "status": "captured",
            "order_id": order.gateway_order_id,
            "payment_id": txn_id,
            "payment_method": payment_mode,
            "subscription_id": sub_id_str,
            "plan_code": plan.plan_code if plan else order.plan_code,
            "end_date": end_date_iso,
            "message": "Paytm payment verified server-side and subscription activated.",
        }

    if txn_status == "PENDING":
        if txn_id:
            order.gateway_payment_id = txn_id
        if payment_mode:
            order.payment_method = payment_mode
        order.provider_response_ref = sanitized_ref
        order.status = "pending_verification"
        await db.commit()
        return {
            "is_verified": False,
            "provider": "paytm",
            "status": "pending_verification",
            "order_id": order.gateway_order_id,
            "payment_id": txn_id or None,
            "subscription_id": None,
            "message": "Paytm transaction is pending confirmation from bank/UPI. Subscription NOT activated yet.",
        }

    # Explicit failure / cancellation / unknown terminal status
    if txn_id:
        order.gateway_payment_id = txn_id
    if payment_mode:
        order.payment_method = payment_mode
    order.provider_response_ref = sanitized_ref
    order.failure_reason = (result_msg or f"Paytm transaction {txn_status or 'FAILED'}")[:480]
    order.status = "failed"
    await db.commit()

    if source == "verify_api":
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail=f"Paytm payment failed or was not completed: {order.failure_reason}",
        )

    return {
        "is_verified": False,
        "provider": "paytm",
        "status": "failed",
        "order_id": order.gateway_order_id,
        "subscription_id": None,
        "message": order.failure_reason,
    }


@router.post("/payments/paytm/verify")
async def verify_paytm_payment(
    req: PaytmVerifyRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Server-side Paytm verification endpoint.
    Never trusts client TXN_SUCCESS flags: validates optional callback CHECKSUMHASH
    and performs authoritative server-to-server Paytm Order Status API check.
    """
    uid = _extract_user_uuid(current_user)

    order = (
        await db.execute(
            select(Payment).where(
                Payment.gateway_order_id == req.order_id,
                Payment.gateway_provider == "paytm",
            )
        )
    ).scalars().first()
    if order is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Paytm payment order not found.")
    if order.user_id != uid:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized to verify this Paytm order.")
    if order.status == "captured":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Paytm payment order has already been verified and captured.",
        )

    resolved_plan_code = req.plan_code or order.plan_code
    if req.plan_code and order.plan_code and req.plan_code != order.plan_code:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Plan code does not match initiated order.")

    resolved_interval = req.billing_interval or order.billing_interval or "monthly"
    plan = await _get_active_plan_or_404(db, resolved_plan_code) if resolved_plan_code else None
    if plan is not None:
        pricing = _compute_server_pricing(float(plan.price_inr), resolved_interval)
        expected_total = pricing["total_amount_inr"]
        reported_amount = float(req.amount_inr) if req.amount_inr is not None else expected_total
        if abs(float(order.amount) - expected_total) > 1.0 or abs(reported_amount - expected_total) > 1.0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Amount mismatch with plan pricing (expected INR {expected_total:.2f} including 18% GST).",
            )

    mid, merchant_key, _, _, _, is_live = payment_orchestrator.paytm._credentials(cfg=settings)

    # Validate callback CHECKSUMHASH first if client forwarded SDK callback dictionary
    if req.callback_payload:
        cb = dict(req.callback_payload)
        cb_order_id = str(cb.get("ORDERID") or cb.get("orderId") or "").strip()
        if cb_order_id and cb_order_id != order.gateway_order_id:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Callback ORDERID mismatch.")
        cb_checksum = str(cb.get("CHECKSUMHASH") or "").strip()
        if cb_checksum:
            if not is_live:
                order.status = "pending_verification"
                await db.commit()
                return {
                    "is_verified": False,
                    "provider": "paytm",
                    "status": "pending_verification",
                    "subscription_id": None,
                    "message": "Paytm credentials are not configured; verification pending.",
                }
            if not payment_orchestrator.paytm.verify_checksum_for_dict(cb, merchant_key, cb_checksum):
                order.status = "failed"
                order.failure_reason = "Invalid Paytm callback checksum"
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                    detail="Paytm callback checksum verification failed.",
                )

    if not is_live:
        order.status = "pending_verification"
        await db.commit()
        return {
            "is_verified": False,
            "provider": "paytm",
            "status": "pending_verification",
            "order_id": order.gateway_order_id,
            "subscription_id": None,
            "message": (
                "Paytm credentials (PAYTM_MID / PAYTM_MERCHANT_KEY) are not configured. "
                "Subscription NOT activated."
            ),
        }

    # Authoritative server-to-server Paytm Order Status query
    status_body = await payment_orchestrator.paytm.fetch_transaction_status(
        order_id=order.gateway_order_id,
        cfg=settings,
    )
    return await _apply_paytm_status_result(
        db,
        order=order,
        status_body=status_body,
        expected_mid=mid,
        plan=plan,
        source="verify_api",
    )


async def _parse_paytm_webhook_payload(request: Request) -> tuple[Dict[str, Any], str, bool]:
    """
    Parse Paytm JSON or form-urlencoded webhook/callback payload safely without logging credentials.
    Returns (params_dict, checksum, is_nested_json_body).
    """
    raw_body = await request.body()
    content_type = (request.headers.get("content-type") or "").lower()
    if "application/json" in content_type or raw_body.lstrip().startswith(b"{"):
        try:
            data = json.loads(raw_body.decode("utf-8"))
        except Exception as exc:
            raise HTTPException(status_code=400, detail="Invalid JSON Paytm webhook payload.") from exc
        if isinstance(data, dict) and isinstance(data.get("body"), dict):
            head = data.get("head") or {}
            sig = str(head.get("signature") or data.get("CHECKSUMHASH") or "").strip()
            return data["body"], sig, True
        if isinstance(data, dict):
            sig = str(data.get("CHECKSUMHASH") or "").strip()
            return data, sig, False
        raise HTTPException(status_code=400, detail="Unsupported Paytm webhook JSON structure.")

    # Form-urlencoded callback
    parsed = parse_qs(raw_body.decode("utf-8"), keep_blank_values=True)
    flat: Dict[str, Any] = {k: (vals[0] if vals else "") for k, vals in parsed.items()}
    sig = str(flat.get("CHECKSUMHASH") or "").strip()
    return flat, sig, False


@router.post("/payments/paytm/webhook")
async def paytm_webhook(
    request: Request,
    x_paytm_signature: Optional[str] = Header(None, alias="X-Paytm-Signature"),
    db: AsyncSession = Depends(get_db),
):
    """
    Paytm callback & webhook receiver with mandatory PaytmChecksum verification,
    MID validation, replay protection via PaymentWebhookEvent, out-of-order safety,
    and server-to-server status confirmation before activating or renewing subscriptions.
    """
    mid, merchant_key, _, _, _, is_live = payment_orchestrator.paytm._credentials(cfg=settings)
    if not is_live:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Paytm credentials (PAYTM_MID / PAYTM_MERCHANT_KEY) are not configured.",
        )

    params, body_sig, is_nested_body = await _parse_paytm_webhook_payload(request)
    checksum = body_sig or (x_paytm_signature or "").strip()
    if not checksum:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Missing Paytm CHECKSUMHASH/signature.")

    sig_ok = (
        payment_orchestrator.paytm.verify_checksum_for_body(params, merchant_key, checksum)
        if is_nested_body
        else payment_orchestrator.paytm.verify_checksum_for_dict(params, merchant_key, checksum)
    )
    if not sig_ok:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid Paytm webhook checksum.")

    incoming_mid = str(params.get("MID") or params.get("mid") or "").strip()
    if not incoming_mid or incoming_mid != mid:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Paytm webhook MID mismatch.")

    order_id = str(params.get("ORDERID") or params.get("orderId") or "").strip() or None
    subs_id = str(params.get("SUBS_ID") or params.get("subscriptionId") or "").strip() or None
    txn_id = str(params.get("TXNID") or params.get("txnId") or "").strip() or None
    event_status = str(
        params.get("STATUS")
        or (params.get("resultInfo") or {}).get("resultStatus")
        or params.get("subscriptionStatus")
        or "UNKNOWN"
    ).strip().upper()
    event_type = str(params.get("eventType") or ("SUBSCRIPTION" if subs_id and not order_id else "TRANSACTION"))
    event_key = f"paytm:{order_id or '-'}:{subs_id or '-'}:{txn_id or '-'}:{event_status}"[:155]

    existing_evt = (
        await db.execute(
            select(PaymentWebhookEvent).where(
                PaymentWebhookEvent.provider_name == "paytm",
                PaymentWebhookEvent.event_key == event_key,
            )
        )
    ).scalars().first()
    if existing_evt is not None:
        return {"status": "idempotent_duplicate", "order_id": order_id, "subscription_id": subs_id}

    webhook_row = PaymentWebhookEvent(
        provider_name="paytm",
        event_key=event_key,
        gateway_order_id=order_id,
        gateway_payment_id=txn_id,
        provider_subscription_id=subs_id,
        event_type=event_type,
        processing_status="processed",
        processed_at=datetime.now(timezone.utc),
    )
    db.add(webhook_row)

    # 1. Handle subscription mandate lifecycle webhook events when subsId is present
    if subs_id:
        sub_obj = (
            await db.execute(
                select(Subscription).where(
                    Subscription.provider_name == "paytm",
                    Subscription.provider_subscription_id == subs_id,
                )
            )
        ).scalars().first()
        if sub_obj is not None:
            if event_status in ("ACTIVE", "AUTHORIZED"):
                sub_obj.mandate_status = "active"
                sub_obj.status = "active"
                sub_obj.auto_renew = True
            elif event_status in ("CANCELLED", "REJECT", "REJECTED", "CLOSED"):
                sub_obj.mandate_status = "cancelled"
                sub_obj.status = "cancelled"
                sub_obj.auto_renew = False
            elif event_status in ("EXPIRED",):
                sub_obj.mandate_status = "expired"
                sub_obj.status = "expired"
                sub_obj.auto_renew = False
            elif event_status in ("SUSPENDED", "PAUSED"):
                sub_obj.mandate_status = "paused"
                sub_obj.status = "past_due"
                sub_obj.auto_renew = False

    if not order_id:
        webhook_row.summary_message = f"Paytm subscription mandate event={event_status}"
        await db.commit()
        return {"status": "processed", "event": event_status, "subscription_id": subs_id}

    # 2. Match internal payment order & enforce out-of-order safety
    order = (
        await db.execute(
            select(Payment).where(
                Payment.gateway_order_id == order_id,
                Payment.gateway_provider == "paytm",
            )
        )
    ).scalars().first()
    if order is None:
        webhook_row.processing_status = "ignored"
        webhook_row.summary_message = "Order not found in SeniorCare ledger"
        await db.commit()
        return {"status": "ignored", "reason": "order_not_found", "order_id": order_id}

    if order.status == "captured":
        webhook_row.summary_message = "Order already captured (out-of-order/duplicate safe)"
        await db.commit()
        return {"status": "idempotent_duplicate", "order_id": order_id}

    # Server-to-server status verification before activating entitlement
    status_body = await payment_orchestrator.paytm.fetch_transaction_status(
        order_id=order_id,
        cfg=settings,
    )
    plan = await _get_active_plan_or_404(db, order.plan_code) if order.plan_code else None
    result = await _apply_paytm_status_result(
        db,
        order=order,
        status_body=status_body,
        expected_mid=mid,
        plan=plan,
        source="webhook",
    )
    webhook_row.summary_message = f"Verified via S2S status={result.get('status')}"
    await db.commit()
    return {"status": "processed", "order_id": order_id, "payment_status": result.get("status")}


@router.post("/payments/paytm/subscription/initiate")
async def initiate_paytm_recurring_subscription(
    req: PaytmSubscriptionInitiateRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Initiate Paytm recurring mandate subscription authorization (`NATIVE_SUBSCRIPTION`).
    Requires merchant approval and PAYTM_SUBSCRIPTION_ENABLED=true.
    """
    uid = _extract_user_uuid(current_user)
    plan = await _get_active_plan_or_404(db, req.plan_code)
    pricing = _compute_server_pricing(float(plan.price_inr), req.billing_interval)
    if pricing["base_amount_inr"] <= 0:
        raise HTTPException(status_code=400, detail="Paid recurring mandate requires a paid plan.")
    if req.amount_inr is not None and abs(float(req.amount_inr) - pricing["total_amount_inr"]) > 1.0:
        raise HTTPException(status_code=400, detail="Amount mismatch with plan pricing.")

    internal_order_id = f"ORDSUB_{uuid.uuid4().hex[:17].upper()}"
    init_sub = await payment_orchestrator.paytm.initiate_subscription(
        user_id=uid,
        plan=plan,
        billing_interval=req.billing_interval,
        pricing=pricing,
        internal_order_id=internal_order_id,
        channel_id=req.channel_id,
        cfg=settings,
    )

    payment = Payment(
        user_id=uid,
        plan_code=plan.plan_code,
        billing_interval=req.billing_interval,
        internal_order_id=internal_order_id,
        amount=pricing["total_amount_inr"],
        currency="INR",
        gateway_provider="paytm",
        gateway_order_id=init_sub["gateway_order_id"],
        payment_flow="recurring_auth",
        provider_subscription_id=init_sub.get("subscription_id"),
        status="created",
    )
    db.add(payment)
    await db.commit()
    await db.refresh(payment)

    return {
        "payment_record_id": str(payment.id),
        "provider": "paytm",
        "payment_flow": "recurring_auth",
        **init_sub,
        "total_amount_inr": pricing["total_amount_inr"],
        "currency": "INR",
    }


@router.post("/payments/paytm/subscription/renew")
async def renew_paytm_subscription(
    req: PaytmSubscriptionRenewRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Collect a recurring renewal payment against an active Paytm subscription mandate (`subsId`).
    """
    uid = _extract_user_uuid(current_user)
    sub = (
        await db.execute(
            select(Subscription).where(Subscription.id == req.subscription_id, Subscription.user_id == uid)
        )
    ).scalars().first()
    if sub is None:
        raise HTTPException(status_code=404, detail="Subscription not found.")
    if sub.provider_name != "paytm" or not sub.provider_subscription_id:
        raise HTTPException(status_code=400, detail="Subscription does not have an active Paytm recurring mandate.")

    plan = (await db.execute(select(SubscriptionPlan).where(SubscriptionPlan.id == sub.plan_id))).scalars().first()
    if plan is None:
        raise HTTPException(status_code=404, detail="Associated subscription plan not found.")

    interval = sub.billing_interval or "monthly"
    pricing = _compute_server_pricing(float(plan.price_inr), interval)
    renewal_order_id = req.order_id or f"PTMREN_{uuid.uuid4().hex[:18].upper()}"
    internal_order_id = f"ORDREN_{uuid.uuid4().hex[:17].upper()}"

    renew_body = await payment_orchestrator.paytm.renew_subscription(
        subs_id=sub.provider_subscription_id,
        order_id=renewal_order_id,
        amount_inr=pricing["total_amount_inr"],
        cfg=settings,
    )
    rinfo = renew_body.get("resultInfo") or {}
    rstatus = str(rinfo.get("resultStatus") or "").upper()
    txn_id = str(renew_body.get("txnId") or "").strip() or None

    payment = Payment(
        user_id=uid,
        subscription_id=sub.id,
        plan_code=plan.plan_code,
        billing_interval=interval,
        internal_order_id=internal_order_id,
        amount=pricing["total_amount_inr"],
        currency="INR",
        gateway_provider="paytm",
        gateway_order_id=renewal_order_id,
        gateway_payment_id=txn_id,
        payment_method="mandate",
        payment_flow="recurring_renewal",
        provider_subscription_id=sub.provider_subscription_id,
        provider_response_ref=f"renew:{rstatus}:{rinfo.get('resultCode', '')}"[:250],
        status="pending_verification" if rstatus in ("S", "ACCEPTED", "PENDING") else "failed",
        failure_reason=None if rstatus in ("S", "ACCEPTED", "PENDING", "TXN_SUCCESS") else (rinfo.get("resultMsg") or "Renewal collection failed"),
    )
    db.add(payment)

    if rstatus in ("TXN_FAILURE", "F"):
        sub.status = "past_due"
        sub.mandate_status = "failed"
    elif rstatus == "TXN_SUCCESS":
        payment.status = "captured"
        payment.verified_at = datetime.now(timezone.utc)
        sub = await payment_orchestrator.activate_or_extend_subscription(
            db,
            user_id=uid,
            plan=plan,
            billing_interval=interval,
            provider_name="paytm",
            payment_mode="recurring",
            provider_subscription_id=sub.provider_subscription_id,
            mandate_status="active",
        )

    await db.commit()
    return {
        "success": rstatus not in ("TXN_FAILURE", "F"),
        "provider": "paytm",
        "order_id": renewal_order_id,
        "payment_status": payment.status,
        "subscription_status": sub.status,
        "mandate_status": sub.mandate_status,
        "message": rinfo.get("resultMsg") or "Paytm renewal request processed.",
    }


@router.post("/payments/paytm/subscription/status")
async def check_paytm_subscription_status(
    req: PaytmSubscriptionStatusRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Synchronize a Paytm recurring subscription mandate state from Paytm's CheckStatus API."""
    uid = _extract_user_uuid(current_user)
    sub = (
        await db.execute(
            select(Subscription).where(Subscription.id == req.subscription_id, Subscription.user_id == uid)
        )
    ).scalars().first()
    if sub is None:
        raise HTTPException(status_code=404, detail="Subscription not found.")
    if sub.provider_name != "paytm" or not sub.provider_subscription_id:
        raise HTTPException(status_code=400, detail="Not a Paytm recurring subscription.")

    status_body = await payment_orchestrator.paytm.check_subscription_status(
        subs_id=sub.provider_subscription_id,
        cfg=settings,
    )
    mstatus = str(status_body.get("subscriptionStatus") or status_body.get("STATUS") or "").strip().upper()
    if mstatus in ("ACTIVE", "AUTHORIZED"):
        sub.mandate_status = "active"
    elif mstatus in ("CANCELLED", "CLOSED", "REJECTED"):
        sub.mandate_status = "cancelled"
        sub.status = "cancelled"
        sub.auto_renew = False
    elif mstatus in ("EXPIRED",):
        sub.mandate_status = "expired"
        sub.status = "expired"
        sub.auto_renew = False
    await db.commit()
    return {
        "subscription_id": str(sub.id),
        "provider_subscription_id": sub.provider_subscription_id,
        "subscription_status": sub.status,
        "mandate_status": sub.mandate_status,
    }


# ===========================================================================
# PHASE 6: UNIFIED SUBSCRIPTION PLANS, ENTITLEMENT & MANAGEMENT
# ===========================================================================

@sub_router.get("/plans")
async def get_subscription_plans(
    _: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return available active subscription plans from PostgreSQL (with GST totals)."""
    result = await db.execute(
        select(SubscriptionPlan)
        .where(SubscriptionPlan.is_active == True)
        .order_by(SubscriptionPlan.price_inr.asc())
    )
    db_plans = result.scalars().all()

    if not db_plans:
        await ensure_catalog_plans_seeded(db)
        result = await db.execute(
            select(SubscriptionPlan)
            .where(SubscriptionPlan.is_active == True)
            .order_by(SubscriptionPlan.price_inr.asc())
        )
        db_plans = result.scalars().all()

    if db_plans:
        plans = []
        for p in db_plans:
            features = _normalize_features(p.features_json)
            monthly_pricing = _compute_server_pricing(float(p.price_inr), "monthly")
            yearly_pricing = _compute_server_pricing(float(p.price_inr), "yearly")
            plans.append(
                {
                    "id": str(p.id),
                    "plan_code": p.plan_code,
                    "name": p.name,
                    "description": p.description,
                    "billing_interval": p.billing_interval,
                    "monthly_price_inr": monthly_pricing["base_amount_inr"],
                    "yearly_price_inr": yearly_pricing["base_amount_inr"],
                    "gst_rate": _GST_RATE,
                    "monthly_total_with_gst_inr": monthly_pricing["total_amount_inr"],
                    "yearly_total_with_gst_inr": yearly_pricing["total_amount_inr"],
                    "features": features,
                    "is_popular": ("family" in p.plan_code) or ("plus" in p.plan_code),
                }
            )
        return {"plans": plans, "source": "database"}

    return {"plans": _CATALOG, "source": "catalogue"}


@sub_router.get("/current")
async def get_current_subscription(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return the authenticated user's latest subscription with plan, provider, and expiry state."""
    uid = _extract_user_uuid(current_user)
    result = await db.execute(
        select(Subscription, SubscriptionPlan)
        .join(SubscriptionPlan, Subscription.plan_id == SubscriptionPlan.id)
        .where(Subscription.user_id == uid)
        .order_by(Subscription.created_at.desc())
        .limit(1)
    )
    row = result.first()

    if row is None:
        return {
            "is_active": False,
            "plan_code": None,
            "plan_name": None,
            "price_inr": 0.0,
            "features": [],
            "status": "none",
            "provider_name": None,
            "provider_subscription_id": None,
            "mandate_status": None,
            "payment_mode": "one_time",
            "billing_interval": "monthly",
            "start_date": None,
            "end_date": None,
            "auto_renew": False,
        }

    sub, plan = row
    today = date.today()
    effective_status = sub.status
    if sub.status == "active" and sub.end_date < today:
        effective_status = "expired"
        sub.status = "expired"
        sub.auto_renew = False
        await db.commit()

    is_active = effective_status == "active" and sub.end_date >= today
    features = plan.features_json if isinstance(plan.features_json, list) else []

    return {
        "id": str(sub.id),
        "user_id": str(sub.user_id),
        "plan_id": str(sub.plan_id),
        "plan_code": plan.plan_code,
        "plan_name": plan.name,
        "price_inr": float(plan.price_inr),
        "features": features,
        "is_active": is_active,
        "status": effective_status,
        "provider_name": sub.provider_name,
        "provider_subscription_id": sub.provider_subscription_id,
        "mandate_status": sub.mandate_status,
        "payment_mode": sub.payment_mode,
        "billing_interval": sub.billing_interval,
        "start_date": sub.start_date.isoformat(),
        "end_date": sub.end_date.isoformat(),
        "auto_renew": sub.auto_renew,
    }


@sub_router.post("/cancel")
async def cancel_subscription(
    req: CancelSubscriptionRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Cancel an owned subscription and revoke provider mandate where applicable."""
    uid = _extract_user_uuid(current_user)
    try:
        sub_id = uuid.UUID(req.subscription_id)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail="Invalid subscription ID") from exc

    sub = (
        await db.execute(
            select(Subscription).where(
                Subscription.user_id == uid,
                Subscription.id == sub_id,
            )
        )
    ).scalars().first()

    if sub is None:
        raise HTTPException(status_code=404, detail="Subscription not found")
    if sub.status == "cancelled":
        raise HTTPException(status_code=400, detail="Subscription is already cancelled")

    if sub.provider_name == "paytm" and sub.payment_mode == "recurring" and sub.provider_subscription_id:
        await payment_orchestrator.paytm.cancel_subscription(
            subs_id=sub.provider_subscription_id,
            cfg=settings,
        )
        sub.mandate_status = "cancelled"

    sub.status = "cancelled"
    sub.auto_renew = False
    await db.commit()
    return {
        "success": True,
        "subscription_id": str(sub.id),
        "provider_name": sub.provider_name,
        "status": sub.status,
        "mandate_status": sub.mandate_status,
        "end_date": sub.end_date.isoformat(),
        "message": "Subscription cancelled successfully.",
    }


@sub_router.post("/auto-renew")
async def update_auto_renew(
    req: AutoRenewRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Toggle auto-renewal on an active owned subscription."""
    uid = _extract_user_uuid(current_user)
    try:
        sub_id = uuid.UUID(req.subscription_id)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail="Invalid subscription ID") from exc

    sub = (
        await db.execute(
            select(Subscription).where(
                Subscription.user_id == uid,
                Subscription.id == sub_id,
            )
        )
    ).scalars().first()

    if sub is None:
        raise HTTPException(status_code=404, detail="Subscription not found")
    if sub.status != "active":
        raise HTTPException(status_code=400, detail="Auto-renew can only be updated on active subscriptions")

    sub.auto_renew = req.auto_renew
    await db.commit()
    return {
        "success": True,
        "subscription_id": str(sub.id),
        "auto_renew": sub.auto_renew,
    }


async def require_active_subscription(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
) -> Subscription:
    """FastAPI dependency enforcing an active, non-expired paid subscription (Razorpay or Paytm)."""
    uid = _extract_user_uuid(current_user)
    today = date.today()
    sub = (
        await db.execute(
            select(Subscription)
            .where(Subscription.user_id == uid)
            .order_by(Subscription.created_at.desc())
            .limit(1)
        )
    ).scalars().first()
    if sub is None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="An active SeniorCare subscription plan is required for this feature.",
        )
    if sub.status == "active" and sub.end_date < today:
        sub.status = "expired"
        sub.auto_renew = False
        await db.commit()
    if sub.status != "active" or sub.end_date < today:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Subscription is {sub.status}. Renew or upgrade a plan to continue.",
        )
    return sub


@sub_router.get("/entitlement")
async def check_subscription_entitlement(
    sub: Subscription = Depends(require_active_subscription),
    db: AsyncSession = Depends(get_db),
):
    """Server-verified active subscription entitlement check across Razorpay & Paytm."""
    plan = (
        await db.execute(select(SubscriptionPlan).where(SubscriptionPlan.id == sub.plan_id))
    ).scalars().first()
    return {
        "entitled": True,
        "subscription_id": str(sub.id),
        "plan_code": plan.plan_code if plan else None,
        "plan_name": plan.name if plan else None,
        "provider_name": sub.provider_name,
        "payment_mode": sub.payment_mode,
        "status": sub.status,
        "end_date": sub.end_date.isoformat(),
    }


# ===========================================================================
# RAZORPAY WEBHOOK HANDLER (PRESERVED + IDEMPOTENT)
# ===========================================================================

@router.post("/payments/webhook")
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: Optional[str] = Header(None, alias="X-Razorpay-Signature"),
    db: AsyncSession = Depends(get_db),
):
    """
    Razorpay Webhook receiver with strict HMAC-SHA256 X-Razorpay-Signature verification
    and idempotent event replay handling.
    """
    webhook_secret = (getattr(settings, "RAZORPAY_WEBHOOK_SECRET", None) or "").strip()
    if not webhook_secret:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Razorpay webhook secret (RAZORPAY_WEBHOOK_SECRET) is not configured.",
        )
    if not x_razorpay_signature:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Missing X-Razorpay-Signature header.",
        )

    raw_body = await request.body()
    expected_sig = hmac.new(
        webhook_secret.encode("utf-8"),
        raw_body,
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, x_razorpay_signature.strip()):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid Razorpay webhook signature.",
        )

    try:
        event_data = json.loads(raw_body.decode("utf-8"))
    except Exception as exc:
        raise HTTPException(status_code=400, detail="Invalid JSON webhook payload") from exc

    event_name = event_data.get("event", "")
    payment_entity = (
        event_data.get("payload", {})
        .get("payment", {})
        .get("entity", {})
    )
    order_id = payment_entity.get("order_id")
    gateway_pay_id = payment_entity.get("id")

    if event_name == "payment.captured" and order_id:
        payment = (
            await db.execute(select(Payment).where(Payment.gateway_order_id == order_id))
        ).scalars().first()
        if payment is None:
            return {"status": "ignored", "reason": "order_not_found"}
        if payment.status == "captured":
            return {"status": "idempotent_duplicate", "order_id": order_id}
        payment.gateway_payment_id = gateway_pay_id or payment.gateway_payment_id
        payment.status = "captured"
        payment.verified_at = datetime.now(timezone.utc)
        await db.commit()
        return {"status": "processed", "event": event_name, "order_id": order_id}

    if event_name == "payment.failed" and order_id:
        payment = (
            await db.execute(select(Payment).where(Payment.gateway_order_id == order_id))
        ).scalars().first()
        if payment is not None and payment.status != "captured":
            payment.gateway_payment_id = gateway_pay_id or payment.gateway_payment_id
            payment.status = "failed"
            await db.commit()
        return {"status": "processed", "event": event_name, "order_id": order_id}

    if event_name == "subscription.cancelled" and order_id:
        payment = (
            await db.execute(select(Payment).where(Payment.gateway_order_id == order_id))
        ).scalars().first()
        if payment and payment.subscription_id:
            sub = (
                await db.execute(select(Subscription).where(Subscription.id == payment.subscription_id))
            ).scalars().first()
            if sub and sub.status != "cancelled":
                sub.status = "cancelled"
                sub.auto_renew = False
                await db.commit()
        return {"status": "processed", "event": event_name, "order_id": order_id}

    return {"status": "acknowledged", "event": event_name}
