"""
Provider-independent payment gateway abstraction supporting Razorpay and Paytm.

Strict security principles:
1. Merchant secrets / keys NEVER leave the backend.
2. Pricing (base + 18% GST) is always computed server-side from SubscriptionPlan.
3. No card numbers, CVV, or sensitive credentials are stored or logged.
4. Client callbacks NEVER activate a subscription on their own; server-side
   signature verification and server-to-server status confirmation are mandatory.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import logging
import uuid
from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Optional

import httpx
import paytmchecksum
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.models.payments import Payment, PaymentWebhookEvent, Subscription, SubscriptionPlan

logger = logging.getLogger("payment_gateways")

GST_RATE = 0.18


@dataclass
class CheckoutInitResult:
    provider_name: str
    gateway_order_id: str
    internal_order_id: str
    amount_inr: float
    currency: str
    is_configured: bool
    status: str
    checkout_payload: Dict[str, Any] = field(default_factory=dict)
    note: Optional[str] = None


@dataclass
class VerificationOutcome:
    is_verified: bool
    status: str  # captured, pending_verification, failed
    gateway_order_id: str
    gateway_payment_id: Optional[str] = None
    payment_method: Optional[str] = None
    provider_response_ref: Optional[str] = None
    failure_reason: Optional[str] = None
    provider_subscription_id: Optional[str] = None
    mandate_status: Optional[str] = None
    message: str = ""


def compute_server_pricing(monthly_price_inr: float, billing_interval: str) -> Dict[str, Any]:
    monthly_base = round(float(monthly_price_inr), 2)
    yearly_base = round(monthly_base * 10.0, 2)
    base_amount = yearly_base if billing_interval == "yearly" else monthly_base
    gst_amount = round(base_amount * GST_RATE, 2)
    total_amount = round(base_amount + gst_amount, 2)
    return {
        "base_amount_inr": base_amount,
        "gst_amount_inr": gst_amount,
        "total_amount_inr": total_amount,
        "gst_rate": GST_RATE,
    }


def _generate_internal_order_id(prefix: str = "ORD") -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20].upper()}"


class PaymentProvider(ABC):
    provider_name: str

    @abstractmethod
    def is_configured(self) -> bool:
        ...

    @abstractmethod
    async def initiate_checkout(
        self,
        *,
        user_id: uuid.UUID,
        plan: SubscriptionPlan,
        billing_interval: str,
        pricing: Dict[str, Any],
        internal_order_id: str,
        channel_id: str = "WAP",
        http_client: Optional[httpx.AsyncClient] = None,
    ) -> CheckoutInitResult:
        ...


class RazorpayPaymentProvider(PaymentProvider):
    provider_name = "razorpay"

    def _credentials(self, cfg: Any = None) -> tuple[Optional[str], Optional[str], bool]:
        src = cfg or settings
        key_id = (getattr(src, "RAZORPAY_KEY_ID", None) or "").strip()
        key_secret = (getattr(src, "RAZORPAY_KEY_SECRET", None) or "").strip()
        is_live = bool(
            key_id
            and key_secret
            and not key_id.startswith("rzp_test_demoKey")
            and not key_secret.startswith("rzp_secret_CONFIGURE")
        )
        return key_id or None, key_secret or None, is_live

    def is_configured(self, cfg: Any = None) -> bool:
        _, _, live = self._credentials(cfg)
        return live

    async def initiate_checkout(
        self,
        *,
        user_id: uuid.UUID,
        plan: SubscriptionPlan,
        billing_interval: str,
        pricing: Dict[str, Any],
        internal_order_id: str,
        channel_id: str = "WAP",
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> CheckoutInitResult:
        expected_total = pricing["total_amount_inr"]
        amount_paise = int(round(expected_total * 100))
        key_id, key_secret, has_live_creds = self._credentials(cfg)

        note: Optional[str] = None
        if has_live_creds and key_id and key_secret:
            try:
                import razorpay  # type: ignore

                rz_client = razorpay.Client(auth=(key_id, key_secret))
                order_data = rz_client.order.create(
                    {
                        "amount": amount_paise,
                        "currency": "INR",
                        "receipt": f"ES_{str(user_id)[:8]}_{plan.plan_code[:8]}",
                        "notes": {
                            "plan_code": plan.plan_code,
                            "billing_interval": billing_interval,
                            "user_id": str(user_id),
                            "base_amount_inr": str(pricing["base_amount_inr"]),
                            "gst_amount_inr": str(pricing["gst_amount_inr"]),
                        },
                    }
                )
                gateway_order_id = order_data["id"]
                status_str = "created"
            except ImportError:
                gateway_order_id = f"order_ES_{uuid.uuid4().hex[:14]}"
                status_str = "created"
                note = "Razorpay SDK unavailable; server order tracked as unverified until live gateway configured."
            except Exception as exc:
                raise HTTPException(
                    status_code=status.HTTP_502_BAD_GATEWAY,
                    detail=f"Razorpay order creation failed: {exc}",
                ) from exc
        else:
            gateway_order_id = f"order_ES_{uuid.uuid4().hex[:14]}"
            status_str = "created_unconfigured"
            note = (
                "RAZORPAY CREDENTIALS NOT CONFIGURED: Set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET "
                "for live Razorpay verification. Unverified orders cannot activate subscriptions."
            )

        return CheckoutInitResult(
            provider_name="razorpay",
            gateway_order_id=gateway_order_id,
            internal_order_id=internal_order_id,
            amount_inr=expected_total,
            currency="INR",
            is_configured=has_live_creds,
            status=status_str,
            checkout_payload={
                "key_id": key_id if has_live_creds else "",
                "amount_paise": amount_paise,
            },
            note=note,
        )

    def verify_signature(
        self,
        *,
        order_id: str,
        payment_id: str,
        signature: str,
        cfg: Any = None,
    ) -> tuple[bool, bool]:
        """Returns (has_secret, signature_matches)."""
        _, key_secret, _ = self._credentials(cfg)
        if not key_secret:
            return False, False
        body = f"{order_id}|{payment_id}"
        expected = hmac.new(key_secret.encode("utf-8"), body.encode("utf-8"), hashlib.sha256).hexdigest()
        return True, hmac.compare_digest(expected, signature)


class PaytmPaymentProvider(PaymentProvider):
    provider_name = "paytm"

    def _credentials(self, cfg: Any = None) -> tuple[str, str, str, str, str, bool]:
        src = cfg or settings
        mid = (getattr(src, "PAYTM_MID", None) or "").strip()
        merchant_key = (getattr(src, "PAYTM_MERCHANT_KEY", None) or "").strip()
        env = (getattr(src, "PAYTM_ENVIRONMENT", None) or "staging").strip().lower()
        is_staging = env not in ("production", "prod", "live")
        default_website = "WEBSTAGING" if is_staging else "DEFAULT"
        website = (getattr(src, "PAYTM_WEBSITE_NAME", None) or default_website).strip()
        base_url = (
            "https://securestage.paytmpayments.com"
            if is_staging
            else "https://securegw.paytmpayments.com"
        )
        placeholders = {"", "replace", "your_paytm_mid", "your_paytm_merchant_key"}
        is_live = (
            mid.lower() not in placeholders
            and merchant_key.lower() not in placeholders
            and len(mid) >= 6
            and len(merchant_key) >= 16
        )
        return mid, merchant_key, website, base_url, ("staging" if is_staging else "production"), is_live

    def is_configured(self, cfg: Any = None) -> bool:
        _, _, _, _, _, is_live = self._credentials(cfg)
        return is_live

    @staticmethod
    def generate_checksum_for_body(body: Dict[str, Any], merchant_key: str) -> str:
        body_json = json.dumps(body, separators=(",", ":"))
        return paytmchecksum.generateSignature(body_json, merchant_key)

    @staticmethod
    def verify_checksum_for_dict(params: Dict[str, Any], merchant_key: str, checksum: str) -> bool:
        if not checksum or not merchant_key:
            return False
        sanitized = {str(k): str(v) for k, v in params.items() if k != "CHECKSUMHASH" and v is not None}
        try:
            return bool(paytmchecksum.verifySignature(sanitized, merchant_key, checksum))
        except Exception:
            return False

    @staticmethod
    def verify_checksum_for_body(body: Dict[str, Any], merchant_key: str, checksum: str) -> bool:
        if not checksum or not merchant_key:
            return False
        try:
            body_json = json.dumps(body, separators=(",", ":"))
            return bool(paytmchecksum.verifySignature(body_json, merchant_key, checksum))
        except Exception:
            return False

    @staticmethod
    def default_callback_url(base_url: str, order_id: str, cfg: Any = None) -> str:
        src = cfg or settings
        configured_cb = (getattr(src, "PAYTM_CALLBACK_URL", None) or "").strip()
        if configured_cb:
            if "{order_id}" in configured_cb:
                return configured_cb.format(order_id=order_id)
            return configured_cb
        # Paytm All-in-One SDK staging/production default callback URL convention
        return f"{base_url}/theia/paytmCallback?ORDER_ID={order_id}"

    async def initiate_checkout(
        self,
        *,
        user_id: uuid.UUID,
        plan: SubscriptionPlan,
        billing_interval: str,
        pricing: Dict[str, Any],
        internal_order_id: str,
        channel_id: str = "WAP",
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> CheckoutInitResult:
        mid, merchant_key, website, base_url, env_name, is_live = self._credentials(cfg)
        expected_total = pricing["total_amount_inr"]
        # Unique Paytm-compatible Order ID (<= 50 chars, alphanumeric/underscore)
        order_id = f"PTM_{uuid.uuid4().hex[:20].upper()}"
        callback_url = self.default_callback_url(base_url, order_id, cfg=cfg)
        txn_amount_str = f"{expected_total:.2f}"

        if not is_live:
            return CheckoutInitResult(
                provider_name="paytm",
                gateway_order_id=order_id,
                internal_order_id=internal_order_id,
                amount_inr=expected_total,
                currency="INR",
                is_configured=False,
                status="created_unconfigured",
                checkout_payload={
                    "mid": "",
                    "order_id": order_id,
                    "txn_token": "",
                    "amount": txn_amount_str,
                    "callback_url": callback_url,
                    "website_name": website,
                    "environment": env_name,
                    "is_staging": env_name == "staging",
                    "checkout_host": base_url,
                },
                note=(
                    "PAYTM CREDENTIALS NOT CONFIGURED: Set PAYTM_MID and PAYTM_MERCHANT_KEY "
                    "(staging or production) for live Paytm checkout and verification."
                ),
            )

        req_body = {
            "requestType": "Payment",
            "mid": mid,
            "websiteName": website,
            "orderId": order_id,
            "callbackUrl": callback_url,
            "txnAmount": {
                "value": txn_amount_str,
                "currency": "INR",
            },
            "userInfo": {
                "custId": str(user_id),
            },
            "extendInfo": {
                "udf1": plan.plan_code,
                "udf2": billing_interval,
                "udf3": internal_order_id,
            },
        }
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {
            "body": req_body,
            "head": {
                "channelId": (channel_id or getattr(cfg or settings, "PAYTM_CHANNEL_ID", "WAP") or "WAP").strip(),
                "signature": signature,
            },
        }
        endpoint = f"{base_url}/theia/api/v1/initiateTransaction?mid={mid}&orderId={order_id}"

        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
        except Exception as exc:
            logger.error("[Paytm] InitiateTransaction network error for order=%s: %s", order_id, type(exc).__name__)
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Unable to reach Paytm gateway to initiate transaction. Please try again.",
            ) from exc

        if resp.status_code >= 500:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail=f"Paytm gateway unavailable (HTTP {resp.status_code}).",
            )

        try:
            resp_json = resp.json()
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Paytm gateway returned invalid JSON response.",
            ) from exc

        resp_body = resp_json.get("body") or {}
        result_info = resp_body.get("resultInfo") or {}
        result_status = str(result_info.get("resultStatus", "")).upper()
        result_code = str(result_info.get("resultCode", ""))
        result_msg = str(result_info.get("resultMsg", "Paytm transaction initiation failed."))
        txn_token = str(resp_body.get("txnToken") or "").strip()

        if result_status != "S" or not txn_token:
            logger.warning(
                "[Paytm] InitiateTransaction rejected for order=%s status=%s code=%s",
                order_id,
                result_status,
                result_code,
            )
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY if resp.status_code >= 500 else status.HTTP_400_BAD_REQUEST,
                detail=f"Paytm initiation failed ({result_code or 'ERR'}): {result_msg}",
            )

        return CheckoutInitResult(
            provider_name="paytm",
            gateway_order_id=order_id,
            internal_order_id=internal_order_id,
            amount_inr=expected_total,
            currency="INR",
            is_configured=True,
            status="created",
            checkout_payload={
                "mid": mid,
                "order_id": order_id,
                "txn_token": txn_token,
                "amount": txn_amount_str,
                "callback_url": callback_url,
                "website_name": website,
                "environment": env_name,
                "is_staging": env_name == "staging",
                "checkout_host": base_url,
            },
        )

    async def fetch_transaction_status(
        self,
        *,
        order_id: str,
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> Dict[str, Any]:
        mid, merchant_key, _, base_url, _, is_live = self._credentials(cfg)
        if not is_live:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Paytm credentials (PAYTM_MID / PAYTM_MERCHANT_KEY) are not configured.",
            )

        req_body = {"mid": mid, "orderId": order_id}
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {"body": req_body, "head": {"signature": signature}}
        endpoint = f"{base_url}/v3/order/status"

        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
        except Exception as exc:
            logger.error("[Paytm] OrderStatus network error for order=%s: %s", order_id, type(exc).__name__)
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Unable to verify transaction status with Paytm server.",
            ) from exc

        try:
            resp_json = resp.json()
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Paytm order status endpoint returned invalid JSON.",
            ) from exc

        resp_body = resp_json.get("body") or {}
        resp_head = resp_json.get("head") or {}
        resp_sig = resp_head.get("signature")
        # If Paytm returned a head.signature, verify it cleanly
        if resp_sig:
            if not self.verify_checksum_for_body(resp_body, merchant_key, str(resp_sig)):
                raise HTTPException(
                    status_code=status.HTTP_502_BAD_GATEWAY,
                    detail="Paytm order status response signature mismatch.",
                )
        return resp_body

    async def initiate_subscription(
        self,
        *,
        user_id: uuid.UUID,
        plan: SubscriptionPlan,
        billing_interval: str,
        pricing: Dict[str, Any],
        internal_order_id: str,
        channel_id: str = "WAP",
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> Dict[str, Any]:
        src = cfg or settings
        sub_enabled = bool(getattr(src, "PAYTM_SUBSCRIPTION_ENABLED", False))
        mid, merchant_key, website, base_url, env_name, is_live = self._credentials(src)
        if not sub_enabled:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    "Paytm recurring subscription mandates require merchant approval and PAYTM_SUBSCRIPTION_ENABLED=true. "
                    "Use one-time Paytm checkout (POST /api/v1/payments/paytm/initiate) until recurring approval is active."
                ),
            )
        if not is_live:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Paytm credentials (PAYTM_MID / PAYTM_MERCHANT_KEY) are not configured.",
            )

        order_id = f"PTMSUB_{uuid.uuid4().hex[:18].upper()}"
        callback_url = self.default_callback_url(base_url, order_id, cfg=src)
        txn_amount_str = f"{pricing['total_amount_inr']:.2f}"
        start_d = date.today()
        expiry_d = start_d + timedelta(days=365 * 5)

        req_body = {
            "requestType": "NATIVE_SUBSCRIPTION",
            "mid": mid,
            "websiteName": website,
            "orderId": order_id,
            "callbackUrl": callback_url,
            "subscriptionAmountType": "FIX",
            "subscriptionMaxAmount": txn_amount_str,
            "subscriptionFrequency": "YEAR" if billing_interval == "yearly" else "MONTH",
            "subscriptionFrequencyUnit": "1",
            "subscriptionStartDate": start_d.isoformat(),
            "subscriptionExpiryDate": expiry_d.isoformat(),
            "subscriptionGraceDays": 3,
            "subscriptionRetryCount": 2,
            "txnAmount": {
                "value": txn_amount_str,
                "currency": "INR",
            },
            "userInfo": {
                "custId": str(user_id),
            },
        }
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {
            "body": req_body,
            "head": {"channelId": channel_id or "WAP", "signature": signature},
        }
        endpoint = f"{base_url}/subscription/create?mid={mid}&orderId={order_id}"
        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
            resp_json = resp.json()
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail=f"Paytm subscription initiation failed: {exc}",
            ) from exc

        resp_body = resp_json.get("body") or {}
        result_info = resp_body.get("resultInfo") or {}
        if str(result_info.get("resultStatus", "")).upper() != "S" or not resp_body.get("txnToken"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=result_info.get("resultMsg") or "Paytm subscription mandate initiation rejected.",
            )

        return {
            "gateway_order_id": order_id,
            "internal_order_id": internal_order_id,
            "mid": mid,
            "txn_token": resp_body["txnToken"],
            "subscription_id": resp_body.get("subscriptionId"),
            "amount": txn_amount_str,
            "callback_url": callback_url,
            "environment": env_name,
            "is_staging": env_name == "staging",
            "website_name": website,
            "checkout_host": base_url,
        }

    async def renew_subscription(
        self,
        *,
        subs_id: str,
        order_id: str,
        amount_inr: float,
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> Dict[str, Any]:
        src = cfg or settings
        if not bool(getattr(src, "PAYTM_SUBSCRIPTION_ENABLED", False)):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Paytm recurring subscriptions are not enabled (PAYTM_SUBSCRIPTION_ENABLED=false).",
            )
        mid, merchant_key, _, base_url, _, is_live = self._credentials(src)
        if not is_live:
            raise HTTPException(status_code=503, detail="Paytm credentials are not configured.")

        req_body = {
            "mid": mid,
            "orderId": order_id,
            "subsId": subs_id,
            "txnAmount": {"value": f"{amount_inr:.2f}", "currency": "INR"},
        }
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {"body": req_body, "head": {"signature": signature}}
        endpoint = f"{base_url}/subscription/renew?mid={mid}&orderId={order_id}"
        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
            return resp.json().get("body") or {}
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Paytm subscription renew failed: {exc}") from exc

    async def check_subscription_status(
        self,
        *,
        subs_id: str,
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> Dict[str, Any]:
        src = cfg or settings
        mid, merchant_key, _, base_url, _, is_live = self._credentials(src)
        if not is_live:
            raise HTTPException(status_code=503, detail="Paytm credentials are not configured.")
        req_body = {"mid": mid, "subsId": subs_id}
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {"body": req_body, "head": {"signature": signature}}
        endpoint = f"{base_url}/subscription/checkStatus"
        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
            return resp.json().get("body") or {}
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Paytm subscription status failed: {exc}") from exc

    async def cancel_subscription(
        self,
        *,
        subs_id: str,
        http_client: Optional[httpx.AsyncClient] = None,
        cfg: Any = None,
    ) -> Dict[str, Any]:
        src = cfg or settings
        mid, merchant_key, _, base_url, _, is_live = self._credentials(src)
        if not is_live:
            return {"resultInfo": {"resultStatus": "LOCAL_ONLY", "resultMsg": "Cancelled locally (Paytm credentials unconfigured)."}}
        req_body = {"mid": mid, "subsId": subs_id}
        signature = self.generate_checksum_for_body(req_body, merchant_key)
        payload = {"body": req_body, "head": {"signature": signature}}
        endpoint = f"{base_url}/subscription/cancel"
        try:
            if http_client is not None:
                resp = await http_client.post(endpoint, json=payload, timeout=15.0)
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.post(endpoint, json=payload)
            return resp.json().get("body") or {}
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Paytm subscription cancel failed: {exc}") from exc


class PaymentOrchestrator:
    def __init__(self) -> None:
        self._providers: Dict[str, PaymentProvider] = {
            "razorpay": RazorpayPaymentProvider(),
            "paytm": PaytmPaymentProvider(),
        }

    def get_provider(self, provider_name: str) -> PaymentProvider:
        key = (provider_name or "").strip().lower()
        provider = self._providers.get(key)
        if provider is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Unsupported payment provider '{provider_name}'. Supported: razorpay, paytm.",
            )
        return provider

    @property
    def razorpay(self) -> RazorpayPaymentProvider:
        return self._providers["razorpay"]  # type: ignore[return-value]

    @property
    def paytm(self) -> PaytmPaymentProvider:
        return self._providers["paytm"]  # type: ignore[return-value]

    async def activate_or_extend_subscription(
        self,
        db: AsyncSession,
        *,
        user_id: uuid.UUID,
        plan: SubscriptionPlan,
        billing_interval: str,
        provider_name: str,
        payment_mode: str = "one_time",
        provider_subscription_id: Optional[str] = None,
        mandate_status: Optional[str] = None,
    ) -> Subscription:
        duration_days = 365 if billing_interval == "yearly" else 30
        today = date.today()

        existing_sub = (
            await db.execute(
                select(Subscription)
                .where(
                    Subscription.user_id == user_id,
                    Subscription.status == "active",
                    Subscription.end_date >= today,
                )
                .order_by(Subscription.end_date.desc())
            )
        ).scalars().first()

        if existing_sub is not None and existing_sub.plan_id == plan.id:
            existing_sub.end_date = existing_sub.end_date + timedelta(days=duration_days)
            existing_sub.auto_renew = True
            existing_sub.provider_name = provider_name
            existing_sub.billing_interval = billing_interval
            if provider_subscription_id:
                existing_sub.provider_subscription_id = provider_subscription_id
            if payment_mode:
                existing_sub.payment_mode = payment_mode
            if mandate_status:
                existing_sub.mandate_status = mandate_status
            return existing_sub

        if existing_sub is not None:
            existing_sub.status = "superseded"
            existing_sub.auto_renew = False

        sub = Subscription(
            user_id=user_id,
            plan_id=plan.id,
            status="active",
            start_date=today,
            end_date=today + timedelta(days=duration_days),
            auto_renew=True,
            provider_name=provider_name,
            provider_subscription_id=provider_subscription_id,
            mandate_status=mandate_status,
            payment_mode=payment_mode,
            billing_interval=billing_interval,
        )
        db.add(sub)
        await db.flush()
        return sub


payment_orchestrator = PaymentOrchestrator()
