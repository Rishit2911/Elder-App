import logging
import uuid
from typing import List, Optional, Tuple
from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.emergency import EmergencyContact
from app.models.users import DoctorProfile, SeniorProfile, User
from app.schemas.consultations import DoctorAdminCreateRequest, DoctorSearchQuery

logger = logging.getLogger("doctor_directory_service")


class DoctorDirectoryService:
    """Service layer for Doctor Discovery, Directory Search, and Direct Phone Contact."""

    @staticmethod
    async def search_doctors(
        db: AsyncSession,
        params: DoctorSearchQuery
    ) -> Tuple[List[DoctorProfile], int]:
        """
        Search verified and active doctors by location (city, locality), specialization, fee, and rating.
        """
        query = select(DoctorProfile).where(
            DoctorProfile.is_active == True,
            DoctorProfile.is_verified == True
        )

        if params.city:
            query = query.where(func.lower(DoctorProfile.clinic_city) == params.city.strip().lower())

        if params.locality:
            query = query.where(
                or_(
                    DoctorProfile.clinic_locality.ilike(f"%{params.locality.strip()}%"),
                    DoctorProfile.clinic_address.ilike(f"%{params.locality.strip()}%")
                )
            )

        if params.specialization:
            query = query.where(DoctorProfile.specialization.ilike(f"%{params.specialization.strip()}%"))

        if params.min_rating is not None:
            query = query.where(DoctorProfile.rating_average >= params.min_rating)

        if params.max_fee is not None:
            query = query.where(DoctorProfile.consultation_fee <= params.max_fee)

        query = query.order_by(DoctorProfile.rating_average.desc(), DoctorProfile.created_at.asc(), DoctorProfile.full_name.asc())

        raw_results = list((await db.execute(query)).scalars().all())
        deduped: List[DoctorProfile] = []
        seen = set()
        for doc in raw_results:
            key = (
                (doc.full_name or "").strip().lower(),
                (doc.clinic_city or "").strip().lower(),
                (doc.clinic_locality or "").strip().lower(),
                (doc.clinic_address or "").strip().lower(),
            )
            if key in seen:
                continue
            seen.add(key)
            deduped.append(doc)

        total_count = len(deduped)
        offset = (params.page - 1) * params.limit
        paged_results = deduped[offset: offset + params.limit]

        return paged_results, total_count

    @staticmethod
    async def get_doctor_by_id(db: AsyncSession, doctor_id: uuid.UUID) -> Optional[DoctorProfile]:
        stmt = select(DoctorProfile).where(DoctorProfile.id == doctor_id)
        doctor = (await db.execute(stmt)).scalars().first()
        if not doctor:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Doctor not found in directory")
        return doctor

    @staticmethod
    async def get_doctor_availability(db: AsyncSession, doctor_id: uuid.UUID) -> dict:
        doctor = await DoctorDirectoryService.get_doctor_by_id(db, doctor_id)
        if not doctor.available_days or not doctor.available_hours:
            return {
                "doctor_id": str(doctor.id),
                "doctor_name": doctor.full_name,
                "availability_status": "not_provided",
                "message": "Doctor has not configured consultation hours. Please call clinic directly for appointments."
            }

        return {
            "doctor_id": str(doctor.id),
            "doctor_name": doctor.full_name,
            "availability_status": "available",
            "available_days": doctor.available_days,
            "available_hours": doctor.available_hours,
            "clinic_address": doctor.clinic_address,
            "contact_phone": doctor.contact_phone
        }

    @staticmethod
    async def get_family_doctor_for_senior(db: AsyncSession, senior_id: uuid.UUID) -> Optional[dict]:
        """
        Retrieves the senior's existing family doctor from EmergencyContact
        without altering or overwriting emergency contact data.
        """
        stmt = select(EmergencyContact).where(
            EmergencyContact.senior_id == senior_id,
            EmergencyContact.is_active == True,
            or_(
                func.lower(EmergencyContact.relationship).contains("doctor"),
                func.lower(EmergencyContact.contact_name).contains("dr.")
            )
        ).order_by(EmergencyContact.priority_order.asc())

        contact = (await db.execute(stmt)).scalars().first()
        if not contact:
            return None

        return {
            "name": contact.contact_name,
            "phone": contact.phone_number,
            "relationship": contact.relationship,
            "priority": contact.priority_order,
            "type": "designated_family_doctor"
        }

    @staticmethod
    async def admin_create_or_update_doctor(
        db: AsyncSession,
        payload: DoctorAdminCreateRequest,
        doctor_id: Optional[uuid.UUID] = None
    ) -> DoctorProfile:
        if doctor_id:
            stmt = select(DoctorProfile).where(DoctorProfile.id == doctor_id)
            doctor = (await db.execute(stmt)).scalars().first()
            if not doctor:
                raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Doctor profile not found")
        else:
            doctor = DoctorProfile(
                user_id=payload.user_id,
                full_name=payload.full_name,
                specialization=payload.specialization,
                medical_license_number=payload.medical_license_number,
                qualifications=payload.qualifications,
                consultation_fee=payload.consultation_fee
            )
            db.add(doctor)

        for key, val in payload.model_dump().items():
            if hasattr(doctor, key):
                setattr(doctor, key, val)

        await db.commit()
        await db.refresh(doctor)
        return doctor

    @staticmethod
    async def admin_toggle_doctor_verification(db: AsyncSession, doctor_id: uuid.UUID, is_verified: bool) -> DoctorProfile:
        stmt = select(DoctorProfile).where(DoctorProfile.id == doctor_id)
        doctor = (await db.execute(stmt)).scalars().first()
        if not doctor:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Doctor profile not found")
        doctor.is_verified = is_verified
        await db.commit()
        await db.refresh(doctor)
        return doctor

    @staticmethod
    async def admin_toggle_doctor_active(db: AsyncSession, doctor_id: uuid.UUID, is_active: bool) -> DoctorProfile:
        stmt = select(DoctorProfile).where(DoctorProfile.id == doctor_id)
        doctor = (await db.execute(stmt)).scalars().first()
        if not doctor:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Doctor profile not found")
        doctor.is_active = is_active
        await db.commit()
        await db.refresh(doctor)
        return doctor


doctor_directory_service = DoctorDirectoryService()
