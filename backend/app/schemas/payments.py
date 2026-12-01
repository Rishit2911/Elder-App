import uuid
from datetime import datetime
from typing import Optional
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
    amount: float
    currency: str = "INR"
    gateway_provider: str
    gateway_order_id: Optional[str] = None
    gateway_payment_id: Optional[str] = None
    status: str
    receipt_url: Optional[str] = None
    created_at: datetime
