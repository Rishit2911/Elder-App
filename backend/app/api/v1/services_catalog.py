import uuid
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.permissions import get_current_user_payload
from app.database.connection import get_db
from app.schemas.caregivers import ServiceResponse
from app.services.caregiver_service import caregiver_service

router = APIRouter(prefix="/services", tags=["Service Catalog"])


@router.get("", response_model=List[ServiceResponse])
async def list_marketplace_services(
    category: Optional[str] = Query(None, description="Category filter (e.g. daily_companion, nursing_care)"),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    List all active services in the senior care marketplace catalog.
    """
    return await caregiver_service.list_services(db, category)


@router.get("/{service_id}", response_model=ServiceResponse)
async def get_service_details(
    service_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Fetch details for a specific service by ID.
    """
    service = await caregiver_service.get_service_by_id(db, service_id)
    if not service:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Service not found")
    return service
