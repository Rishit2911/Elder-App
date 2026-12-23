import uuid
from datetime import datetime
from typing import Any, Dict, Optional
from pydantic import BaseModel, ConfigDict, Field


class PaymentCreateRequest(BaseModel):
    amount: float = Field(..., gt=0)
    payment_method: str = Field("cash", pattern="^(cash|pay_after_service|offline)$")
    notes: Optional[str] = Field(None, max_length=500)


class PaymentConfirmRequest(BaseModel):
    payment_method: Optional[str] = Field("cash", pattern="^(cash|pay_after_service|offline)$")
    transaction_reference: Optional[str] = Field(None, max_length=100)
    notes: Optional[str] = Field(None, max_length=500)


class PaymentResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    user_id: uuid.UUID
    booking_id: Optional[uuid.UUID] = None
    subscription_id: Optional[uuid.UUID] = None
    plan_code: Optional[str] = None
    billing_interval: Optional[str] = None
    internal_order_id: Optional[str] = None
    amount: float
    currency: str = "INR"
    gateway_provider: str
    gateway_order_id: Optional[str] = None
    gateway_payment_id: Optional[str] = None
    payment_method: Optional[str] = None
    payment_flow: str = "one_time"
    provider_subscription_id: Optional[str] = None
    status: str
    failure_reason: Optional[str] = None
    receipt_url: Optional[str] = None
    verified_at: Optional[datetime] = None
    created_at: datetime


class PaytmInitiateRequest(BaseModel):
    plan_code: str = Field(..., min_length=2, max_length=50)
    billing_interval: str = Field(..., pattern="^(monthly|yearly)$")
    amount_inr: Optional[float] = Field(None, gt=0)
    currency: str = Field("INR", pattern="^INR$")
    channel_id: str = Field("WAP", pattern="^(WAP|WEB)$")


class PaytmVerifyRequest(BaseModel):
    order_id: str = Field(..., min_length=3, max_length=100)
    plan_code: Optional[str] = Field(None, max_length=50)
    billing_interval: Optional[str] = Field(None, pattern="^(monthly|yearly)$")
    amount_inr: Optional[float] = Field(None, gt=0)
    callback_payload: Optional[Dict[str, Any]] = None


class PaytmSubscriptionInitiateRequest(BaseModel):
    plan_code: str = Field(..., min_length=2, max_length=50)
    billing_interval: str = Field(..., pattern="^(monthly|yearly)$")
    amount_inr: Optional[float] = Field(None, gt=0)
    channel_id: str = Field("WAP", pattern="^(WAP|WEB)$")


class PaytmSubscriptionRenewRequest(BaseModel):
    subscription_id: uuid.UUID
    order_id: Optional[str] = Field(None, max_length=100)


class PaytmSubscriptionStatusRequest(BaseModel):
    subscription_id: uuid.UUID
