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
from pydantic import BaseModel, Field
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

class CreateOrderRequest(BaseModel):
    plan_code: str = Field(..., description="Plan code e.g. 'family_monthly'")
    amount_inr: float = Field(..., gt=0)
    currency: str = "INR"
    billing_interval: str = Field(..., description="monthly | yearly")
    purpose: str = "subscription"


class VerifyPaymentRequest(BaseModel):
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str
    plan_code: str
    amount_inr: float
    billing_interval: str = "yearly"


class CancelSubscriptionRequest(BaseModel):
    subscription_id: str
    reason: Optional[str] = None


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
            "AI Health Assistant (RAM) – 50 queries/month",
            "1 Free Doctor Tele-consultation/month",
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
            "Real-time Health Monitoring Dashboard (family view)",
            "AI Health Assistant – Unlimited queries",
            "3 Free Doctor Tele-consultations/month",
            "Verified Home Nursing – 2 visits/month",
            "Medication Delivery Coordination",
            "Fall Detection Alerts",
        ],
        "is_popular": True,
    },
    {
        "plan_code": "premium_monthly",
        "name": "Premium Care",
        "billing_interval": "monthly",
        "monthly_price_inr": 3499.0,
        "yearly_price_inr": 34990.0,
        "description": "Comprehensive concierge geriatric care",
        "features": [
            "Everything in Family Care",
            "Dedicated Care Manager (Mon-Sat 8am-8pm)",
            "Unlimited Doctor Tele-consultations",
            "Verified Home Nursing – 8 visits/month",
            "Ambulance Booking Assistance",
            "Lab Test Home Collection – 2/month",
            "Hospital Appointment Coordination",
            "24x7 Doctor on Call",
        ],
        "is_popular": False,
    },
]


@router.post("/payments/create-order")
async def create_payment_order(
    req: CreateOrderRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Create a Razorpay order server-side and return the gateway_order_id.
    Requires RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET in .env.
    Without them, returns a development mock order.
    """
    user_id = current_user.get("user_id") or current_user.get("sub")
    key_id = getattr(settings, "RAZORPAY_KEY_ID", None)
    key_secret = getattr(settings, "RAZORPAY_KEY_SECRET", None)

    amount_paise = int(req.amount_inr * 100)

    if key_id and key_secret and not key_id.startswith("rzp_test_demoKey"):
        try:
            import razorpay  # type: ignore
            rz_client = razorpay.Client(auth=(key_id, key_secret))
            order_data = rz_client.order.create({
                "amount": amount_paise,
                "currency": "INR",
                "receipt": f"ES_{user_id}_{req.plan_code[:8]}",
                "notes": {
                    "plan_code": req.plan_code,
                    "billing_interval": req.billing_interval,
                    "user_id": str(user_id),
                },
            })
            gateway_order_id = order_data["id"]

            payment = Payment(
                user_id=uuid.UUID(str(user_id)),
                amount=req.amount_inr,
                currency="INR",
                gateway_provider="razorpay",
                gateway_order_id=gateway_order_id,
                status="created",
            )
            db.add(payment)
            await db.commit()

            return {
                "gateway_order_id": gateway_order_id,
                "amount_paise": amount_paise,
                "currency": "INR",
                "key_id": key_id,
                "receipt": payment.gateway_order_id,
                "status": "created",
            }
        except ImportError:
            pass
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail=f"Razorpay order creation failed: {exc}",
            )

    mock_order_id = f"order_ES_{user_id}_{int(datetime.now().timestamp())}"
    return {
        "gateway_order_id": mock_order_id,
        "amount_paise": amount_paise,
        "currency": "INR",
        "key_id": key_id or "rzp_test_CONFIGURE_IN_ENV",
        "status": "mock_created",
        "note": (
            "DEVELOPMENT MODE: Set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET "
            "in backend/.env to enable live Razorpay order creation."
        ),
    }


@router.post("/payments/verify")
async def verify_payment(
    req: VerifyPaymentRequest,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Verify Razorpay payment signature server-side (HMAC-SHA256).
    On success: activate subscription and persist payment record.
    Security: payment is NEVER activated based on client callback alone.
    """
    user_id = current_user.get("user_id") or current_user.get("sub")
    key_secret = getattr(settings, "RAZORPAY_KEY_SECRET", None)

    if key_secret and not key_secret.startswith("rzp_secret_CONFIGURE"):
        body = f"{req.razorpay_order_id}|{req.razorpay_payment_id}"
        expected_signature = hmac.new(
            key_secret.encode("utf-8"),
            body.encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()
        if not hmac.compare_digest(expected_signature, req.razorpay_signature):
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail="Payment signature verification failed. Transaction rejected.",
            )
        is_verified = True
    else:
        is_verified = False

    try:
        uid = uuid.UUID(str(user_id))
        payment = Payment(
            user_id=uid,
            amount=req.amount_inr,
            currency="INR",
            gateway_provider="razorpay",
            gateway_order_id=req.razorpay_order_id,
            gateway_payment_id=req.razorpay_payment_id,
            status="captured" if is_verified else "pending_verification",
        )
        db.add(payment)

        subscription_id = None
        if is_verified:
            plan_result = await db.execute(
                select(SubscriptionPlan).where(SubscriptionPlan.plan_code == req.plan_code)
            )
            plan = plan_result.scalars().first()

            if plan:
                duration_days = 365 if req.billing_interval == "yearly" else 30
                sub = Subscription(
                    user_id=uid,
                    plan_id=plan.id,
                    status="active",
                    start_date=date.today(),
                    end_date=date.today() + timedelta(days=duration_days),
                    auto_renew=True,
                )
                db.add(sub)
                await db.flush()
                subscription_id = str(sub.id)

        await db.commit()
    except Exception as exc:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Database error during payment recording: {exc}",
        )

    if is_verified:
        return {
            "is_verified": True,
            "status": "captured",
            "subscription_id": subscription_id,
            "message": "Payment verified and subscription activated.",
        }
    else:
        return {
            "is_verified": False,
            "status": "pending_verification",
            "subscription_id": None,
            "message": (
                "DEVELOPMENT MODE: Signature not verified (RAZORPAY_KEY_SECRET not set). "
                "Payment record saved. Subscription NOT activated. "
                "Configure RAZORPAY_KEY_SECRET in backend/.env for live verification."
            ),
        }


# ===========================================================================
# PHASE 6: SUBSCRIPTION PLANS & MANAGEMENT
# ===========================================================================

@sub_router.get("/plans")
async def get_subscription_plans(
    _: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return available subscription plans (DB-first, catalogue fallback)."""
    try:
        result = await db.execute(
            select(SubscriptionPlan).where(SubscriptionPlan.is_active == True)
        )
        db_plans = result.scalars().all()

        if db_plans:
            plans = []
            for p in db_plans:
                features = p.features_json if isinstance(p.features_json, list) else []
                plans.append({
                    "plan_code": p.plan_code,
                    "name": p.name,
                    "description": p.description,
                    "billing_interval": p.billing_interval,
                    "monthly_price_inr": float(p.price_inr),
                    "yearly_price_inr": round(float(p.price_inr) * 10, 2),
                    "features": features,
                    "is_popular": "family" in p.plan_code,
                })
            return {"plans": plans, "source": "database"}
    except Exception:
        pass

    return {"plans": _CATALOG, "source": "catalogue"}


@sub_router.get("/current")
async def get_current_subscription(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Return the authenticated user's active subscription."""
    user_id = current_user.get("user_id") or current_user.get("sub")
    if not user_id:
        raise HTTPException(status_code=401, detail="Invalid token: user_id missing")

    try:
        uid = uuid.UUID(str(user_id))
        result = await db.execute(
            select(Subscription)
            .where(Subscription.user_id == uid)
            .order_by(Subscription.created_at.desc())
        )
        sub = result.scalars().first()
    except Exception:
        sub = None

    if sub is None:
        return {
            "is_active": False,
            "plan_code": None,
            "plan_name": None,
            "status": "none",
            "start_date": None,
            "end_date": None,
            "auto_renew": False,
        }

    is_active = (
        sub.status == "active"
        and sub.end_date >= date.today()
    )
    return {
        "id": str(sub.id),
        "user_id": str(sub.user_id),
        "plan_id": str(sub.plan_id),
        "plan_code": None,
        "plan_name": None,
        "is_active": is_active,
        "status": sub.status,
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
    """Mark a subscription as cancelled."""
    user_id = current_user.get("user_id") or current_user.get("sub")
    try:
        uid = uuid.UUID(str(user_id))
        result = await db.execute(
            select(Subscription)
            .where(Subscription.user_id == uid)
            .where(Subscription.id == uuid.UUID(req.subscription_id))
        )
        sub = result.scalars().first()
    except Exception:
        sub = None

    if sub is None:
        raise HTTPException(status_code=404, detail="Subscription not found")

    sub.status = "cancelled"
    sub.auto_renew = False
    sub.updated_at = datetime.now(timezone.utc)
    await db.commit()
    return {"success": True, "message": "Subscription cancelled successfully."}
