import uuid
from typing import List
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user
from app.database.connection import get_db
from app.schemas.payments import PaymentConfirmRequest, PaymentCreateRequest, PaymentResponse
from app.services.payment_service import payment_service

router = APIRouter(tags=["Marketplace Payments Foundation"])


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
