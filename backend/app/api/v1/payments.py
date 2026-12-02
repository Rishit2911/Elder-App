"""
Payments and Subscriptions API – Combined Phase 4 & Phase 6

Phase 4: Marketplace booking cash/after-service settlement & confirmation.
Phase 6: Razorpay order creation, server-side signature verification,
         subscription plans, user subscription status, and payment history.
"""

import hashlib
import hmac
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field, model_validator
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.permissions import get_current_user, get_current_user_payload
from app.database.connection import get_db
from app.models.payments import Payment, Subscription, SubscriptionPlan
from app.schemas.payments import PaymentConfirmRequest, PaymentCreateRequest, PaymentResponse
from app.services.payment_service import payment_service

# router: mounted with prefix="" in api_router to accommodate:
# - /bookings/{booking_id}/payments
# - /payments/{payment_id}
# - /payments/create-order, /payments/verify, /payments/history
router = APIRouter(tags=["Payments & Subscriptions"])
sub_router = APIRouter(prefix="/subscriptions", tags=["Subscriptions"])


# ===========================================================================
# PHASE 4: MARKETPLACE BOOKING PAYMENTS (Cash / Post-Shift Settlement)
# ===========================================================================

@router.post("/bookings/{booking_id}/payments", response_model=PaymentResponse, status_code=status.HTTP_201_CREATED)
async def create_booking_payment(
    booking_id: uuid.UUID,
    payload: PaymentCreateRequest,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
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
    db: AsyncSession = Depends(get_db)
):
    """
    Returns payment history records for a specific booking.
    """
    return await payment_service.list_booking_payments(db, booking_id, current_user)


@router.post("/payments/{payment_id}/confirm", response_model=PaymentResponse)
async def confirm_payment(
    payment_id: uuid.UUID,
    payload: PaymentConfirmRequest,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Caregiver or administrator confirms receipt of cash settlement or post-shift payment.
    Updates booking payment status to 'paid'.
    """
    return await payment_service.confirm_payment(db, payment_id, payload, current_user)


@router.get("/payments/history")
async def get_payment_history(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return payment transaction history for the authenticated user."""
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
            "order_id": p.gateway_order_id,
            "payment_id": p.gateway_payment_id,
            "amount_inr": float(p.amount),
            "amount": float(p.amount),
            "currency": p.currency,
            "purpose": "subscription" if p.subscription_id else ("booking" if p.booking_id else "general"),
            "gateway": p.gateway_provider,
            "status": p.status,
            "receipt_url": p.receipt_url,
            "created_at": p.created_at.isoformat(),
        }
        for p in payments
    ]
    return {"transactions": transactions, "count": len(transactions)}


@router.get("/payments/{payment_id}", response_model=PaymentResponse)
async def get_payment(
    payment_id: uuid.UUID,
    current_user: dict = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieves details of a specific payment record.
    """
    return await payment_service.get_payment_by_id(db, payment_id, current_user)


# ===========================================================================
# PHASE 6: RAZORPAY SUBSCRIPTION ORDER CREATION & SIGNATURE VERIFICATION
# ===========================================================================

_GST_RATE = 0.18


class CreateOrderRequest(BaseModel):
    plan_code: str = Field(..., description="Plan code e.g. 'care_plus_monthly'")
    amount_inr: Optional[float] = Field(None, gt=0)
    currency: str = "INR"
    billing_interval: str = Field(..., pattern="^(monthly|yearly)$", description="monthly | yearly")
    purpose: str = "subscription"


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
            "Bilingual RAM AI Health Assistant",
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
            "Unlimited RAM AI Assistant Conversations",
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
    monthly_base = round(float(monthly_price_inr), 2)
    yearly_base = round(monthly_base * 10.0, 2)
    base_amount = yearly_base if billing_interval == "yearly" else monthly_base
    gst_amount = round(base_amount * _GST_RATE, 2)
    total_amount = round(base_amount + gst_amount, 2)
    return {
        "base_amount_inr": base_amount,
        "gst_amount_inr": gst_amount,
        "total_amount_inr": total_amount,
        "gst_rate": _GST_RATE,
    }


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
    key_id = getattr(settings, "RAZORPAY_KEY_ID", None)
    key_secret = getattr(settings, "RAZORPAY_KEY_SECRET", None)
    is_live = bool(
        key_id
        and key_secret
        and not key_id.startswith("rzp_test_demoKey")
        and not key_secret.startswith("rzp_secret_CONFIGURE")
    )
    return key_id, key_secret, is_live


@router.post("/payments/create-order")
async def create_payment_order(
    req: CreateOrderRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Create a Razorpay order server-side using canonical DB plan price + 18% GST.
    Persists a Payment(status='created') row linked to the authenticated user.
    """
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user identifier") from exc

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

    amount_paise = int(round(expected_total * 100))
    key_id, key_secret, has_live_creds = _has_live_razorpay_credentials()

    gateway_order_id: Optional[str] = None
    order_status = "created"
    note: Optional[str] = None

    if has_live_creds and key_id and key_secret:
        try:
            import razorpay  # type: ignore

            rz_client = razorpay.Client(auth=(key_id, key_secret))
            order_data = rz_client.order.create(
                {
                    "amount": amount_paise,
                    "currency": "INR",
                    "receipt": f"ES_{str(uid)[:8]}_{req.plan_code[:8]}",
                    "notes": {
                        "plan_code": req.plan_code,
                        "billing_interval": req.billing_interval,
                        "user_id": str(uid),
                        "base_amount_inr": str(pricing["base_amount_inr"]),
                        "gst_amount_inr": str(pricing["gst_amount_inr"]),
                    },
                }
            )
            gateway_order_id = order_data["id"]
        except ImportError:
            gateway_order_id = f"order_ES_{uuid.uuid4().hex[:14]}"
            note = "Razorpay SDK unavailable; server order tracked as unverified until live gateway configured."
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail=f"Razorpay order creation failed: {exc}",
            )
    else:
        gateway_order_id = f"order_ES_{uuid.uuid4().hex[:14]}"
        note = (
            "RAZORPAY CREDENTIALS NOT CONFIGURED: Set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET "
            "for live Razorpay verification. Unverified orders cannot activate subscriptions."
        )

    payment = Payment(
        user_id=uid,
        amount=expected_total,
        currency="INR",
        gateway_provider="razorpay",
        gateway_order_id=gateway_order_id,
        status=order_status,
    )
    db.add(payment)
    await db.commit()
    await db.refresh(payment)

    return {
        "payment_record_id": str(payment.id),
        "gateway_order_id": gateway_order_id,
        "amount_paise": amount_paise,
        "base_amount_inr": pricing["base_amount_inr"],
        "gst_amount_inr": pricing["gst_amount_inr"],
        "total_amount_inr": expected_total,
        "currency": "INR",
        "key_id": key_id if has_live_creds else "",
        "razorpay_configured": has_live_creds,
        "status": order_status if has_live_creds else "created_unconfigured",
        "note": note,
    }


@router.post("/payments/verify")
async def verify_payment(
    req: VerifyPaymentRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Verify Razorpay payment signature server-side (HMAC-SHA256).
    Strict rules:
    - Order must exist in DB and belong to the authenticated user.
    - Duplicate order/payment IDs are rejected (409 Conflict).
    - Client-reported amount must match server-calculated plan price + 18% GST.
    - Subscriptions are ONLY activated when RAZORPAY_KEY_SECRET is configured AND HMAC-SHA256 matches.
    """
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user identifier") from exc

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
    _, key_secret, _ = _has_live_razorpay_credentials()
    has_hmac_secret = bool(key_secret and not key_secret.startswith("rzp_secret_CONFIGURE"))
    if not has_hmac_secret or not key_secret:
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

    body = f"{req.razorpay_order_id}|{req.razorpay_payment_id}"
    expected_signature = hmac.new(
        key_secret.encode("utf-8"),
        body.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    if not hmac.compare_digest(expected_signature, req.razorpay_signature):
        order.gateway_payment_id = req.razorpay_payment_id
        order.status = "failed"
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail="Payment signature verification failed. Transaction rejected.",
        )

    # 5. Verified payment -> capture & create/extend subscription
    duration_days = 365 if req.billing_interval == "yearly" else 30
    today = date.today()

    existing_sub = (
        await db.execute(
            select(Subscription)
            .where(
                Subscription.user_id == uid,
                Subscription.status == "active",
                Subscription.end_date >= today,
            )
            .order_by(Subscription.end_date.desc())
        )
    ).scalars().first()

    if existing_sub is not None and existing_sub.plan_id == plan.id:
        existing_sub.end_date = existing_sub.end_date + timedelta(days=duration_days)
        existing_sub.auto_renew = True
        sub = existing_sub
    else:
        if existing_sub is not None:
            existing_sub.status = "superseded"
            existing_sub.auto_renew = False
        sub = Subscription(
            user_id=uid,
            plan_id=plan.id,
            status="active",
            start_date=today,
            end_date=today + timedelta(days=duration_days),
            auto_renew=True,
        )
        db.add(sub)
        await db.flush()

    order.subscription_id = sub.id
    order.gateway_payment_id = req.razorpay_payment_id
    order.status = "captured"
    await db.commit()

    return {
        "is_verified": True,
        "status": "captured",
        "subscription_id": str(sub.id),
        "plan_code": plan.plan_code,
        "end_date": sub.end_date.isoformat(),
        "message": "Payment verified and subscription activated.",
    }


# ===========================================================================
# PHASE 6: SUBSCRIPTION PLANS & MANAGEMENT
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
    """Return the authenticated user's latest subscription with plan details and expiry state."""
    user_id = current_user.get("user_id") or current_user.get("sub")
    if not user_id:
        raise HTTPException(status_code=401, detail="Invalid token: user_id missing")

    uid = uuid.UUID(str(user_id))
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
    """Cancel an owned subscription and disable auto-renewal."""
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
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

    sub.status = "cancelled"
    sub.auto_renew = False
    await db.commit()
    return {
        "success": True,
        "subscription_id": str(sub.id),
        "status": sub.status,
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
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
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
