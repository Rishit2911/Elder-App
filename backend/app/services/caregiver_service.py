import logging
import uuid
from datetime import date, datetime, time, timezone
from typing import Any, Dict, List, Optional, Tuple
from fastapi import HTTPException, status
from sqlalchemy import and_, func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.payments import AuditLog
from app.models.caregivers import (
    CaregiverAvailability, CaregiverQualification,
    CaregiverUnavailableDate, CaregiverVerificationDocument, Service
)
from app.models.users import CaregiverProfile, User
from app.schemas.caregivers import (
    AvailabilitySlotCreate, CaregiverProfileUpdateRequest, CaregiverSearchQuery,
    ServiceCreateRequest, UnavailableDateCreate
)
from app.services.storage_service import storage_service

logger = logging.getLogger("caregiver_service")


class CaregiverService:
    """Service layer for Caregiver profile, availability, verification, and service catalog."""

    @staticmethod
    async def get_profile_by_user_id(db: AsyncSession, user_id: uuid.UUID) -> Optional[CaregiverProfile]:
        stmt = select(CaregiverProfile).where(CaregiverProfile.user_id == user_id)
        return (await db.execute(stmt)).scalars().first()

    @staticmethod
    async def get_profile_by_id(db: AsyncSession, caregiver_id: uuid.UUID) -> Optional[CaregiverProfile]:
        stmt = select(CaregiverProfile).where(CaregiverProfile.id == caregiver_id)
        return (await db.execute(stmt)).scalars().first()

    @staticmethod
    async def update_profile(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        payload: CaregiverProfileUpdateRequest
    ) -> CaregiverProfile:
        profile = await CaregiverService.get_profile_by_id(db, caregiver_id)
        if not profile:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

        update_data = payload.model_dump(exclude_unset=True)
        for key, val in update_data.items():
            setattr(profile, key, val)

        await db.commit()
        await db.refresh(profile)
        return profile

    # ==========================================================================
    # AVAILABILITY MANAGEMENT
    # ==========================================================================

    @staticmethod
    async def list_availability_slots(db: AsyncSession, caregiver_id: uuid.UUID) -> List[CaregiverAvailability]:
        stmt = (
            select(CaregiverAvailability)
            .where(CaregiverAvailability.caregiver_id == caregiver_id, CaregiverAvailability.is_active == True)
            .order_by(CaregiverAvailability.day_of_week, CaregiverAvailability.start_time)
        )
        return list((await db.execute(stmt)).scalars().all())

    @staticmethod
    async def add_availability_slot(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        payload: AvailabilitySlotCreate
    ) -> CaregiverAvailability:
        # Check for overlapping active slots for the same day
        existing_stmt = select(CaregiverAvailability).where(
            CaregiverAvailability.caregiver_id == caregiver_id,
            CaregiverAvailability.day_of_week == payload.day_of_week,
            CaregiverAvailability.is_active == True,
            and_(
                CaregiverAvailability.start_time < payload.end_time,
                CaregiverAvailability.end_time > payload.start_time
            )
        )
        overlap = (await db.execute(existing_stmt)).scalars().first()
        if overlap:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Overlapping availability slot exists for day {payload.day_of_week} ({overlap.start_time}-{overlap.end_time})"
            )

        slot = CaregiverAvailability(
            caregiver_id=caregiver_id,
            day_of_week=payload.day_of_week,
            start_time=payload.start_time,
            end_time=payload.end_time,
            is_active=True
        )
        db.add(slot)
        await db.commit()
        await db.refresh(slot)
        return slot

    @staticmethod
    async def delete_availability_slot(db: AsyncSession, caregiver_id: uuid.UUID, slot_id: uuid.UUID) -> bool:
        stmt = select(CaregiverAvailability).where(
            CaregiverAvailability.id == slot_id,
            CaregiverAvailability.caregiver_id == caregiver_id
        )
        slot = (await db.execute(stmt)).scalars().first()
        if not slot:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Availability slot not found")

        await db.delete(slot)
        await db.commit()
        return True

    @staticmethod
    async def update_availability_slot(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        slot_id: uuid.UUID,
        payload: AvailabilitySlotCreate
    ) -> CaregiverAvailability:
        stmt = select(CaregiverAvailability).where(
            CaregiverAvailability.id == slot_id,
            CaregiverAvailability.caregiver_id == caregiver_id
        )
        slot = (await db.execute(stmt)).scalars().first()
        if not slot:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Availability slot not found")

        overlap_stmt = select(CaregiverAvailability).where(
            CaregiverAvailability.caregiver_id == caregiver_id,
            CaregiverAvailability.id != slot_id,
            CaregiverAvailability.day_of_week == payload.day_of_week,
            CaregiverAvailability.is_active == True,
            and_(
                CaregiverAvailability.start_time < payload.end_time,
                CaregiverAvailability.end_time > payload.start_time
            )
        )
        overlap = (await db.execute(overlap_stmt)).scalars().first()
        if overlap:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Overlapping availability slot exists for day {payload.day_of_week} ({overlap.start_time}-{overlap.end_time})"
            )

        slot.day_of_week = payload.day_of_week
        slot.start_time = payload.start_time
        slot.end_time = payload.end_time
        await db.commit()
        await db.refresh(slot)
        return slot

    @staticmethod
    async def list_unavailable_dates(db: AsyncSession, caregiver_id: uuid.UUID) -> List[CaregiverUnavailableDate]:
        stmt = (
            select(CaregiverUnavailableDate)
            .where(CaregiverUnavailableDate.caregiver_id == caregiver_id)
            .order_by(CaregiverUnavailableDate.unavailable_date)
        )
        return list((await db.execute(stmt)).scalars().all())

    @staticmethod
    async def add_unavailable_date(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        payload: UnavailableDateCreate
    ) -> CaregiverUnavailableDate:
        # Check duplicate date
        existing_stmt = select(CaregiverUnavailableDate).where(
            CaregiverUnavailableDate.caregiver_id == caregiver_id,
            CaregiverUnavailableDate.unavailable_date == payload.unavailable_date
        )
        if (await db.execute(existing_stmt)).scalars().first():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Unavailable date {payload.unavailable_date} already marked."
            )

        unavail = CaregiverUnavailableDate(
            caregiver_id=caregiver_id,
            unavailable_date=payload.unavailable_date,
            reason=payload.reason
        )
        db.add(unavail)
        await db.commit()
        await db.refresh(unavail)
        return unavail

    @staticmethod
    async def delete_unavailable_date(db: AsyncSession, caregiver_id: uuid.UUID, date_id: uuid.UUID) -> bool:
        stmt = select(CaregiverUnavailableDate).where(
            CaregiverUnavailableDate.id == date_id,
            CaregiverUnavailableDate.caregiver_id == caregiver_id
        )
        entry = (await db.execute(stmt)).scalars().first()
        if not entry:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Unavailable date entry not found")

        await db.delete(entry)
        await db.commit()
        return True

    @staticmethod
    async def is_caregiver_available(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        target_start: datetime,
        target_end: datetime
    ) -> bool:
        """
        Verifies if caregiver is available on the specified datetime interval:
        1. Checks profile is active and verified.
        2. Checks caregiver is not on leave/holiday on target date.
        3. Checks recurring weekly availability slot covers start and end time.
        """
        profile = await CaregiverService.get_profile_by_id(db, caregiver_id)
        if not profile or not profile.is_available_for_hire or profile.verification_status != "approved":
            return False

        target_date = target_start.date()
        unavail_stmt = select(CaregiverUnavailableDate).where(
            CaregiverUnavailableDate.caregiver_id == caregiver_id,
            CaregiverUnavailableDate.unavailable_date == target_date
        )
        if (await db.execute(unavail_stmt)).scalars().first():
            return False

        # day_of_week in python: Monday is 0 or ISO 1=Monday, 7=Sunday
        iso_day = target_start.isoweekday()
        start_time_val = target_start.time()
        end_time_val = target_end.time()

        slot_stmt = select(CaregiverAvailability).where(
            CaregiverAvailability.caregiver_id == caregiver_id,
            CaregiverAvailability.day_of_week == iso_day,
            CaregiverAvailability.is_active == True,
            CaregiverAvailability.start_time <= start_time_val,
            CaregiverAvailability.end_time >= end_time_val
        )
        slot = (await db.execute(slot_stmt)).scalars().first()
        return slot is not None

    # ==========================================================================
    # VERIFICATION DOCUMENTS & ADMIN APPROVAL
    # ==========================================================================

    @staticmethod
    async def upload_verification_document(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        document_type: str,
        document_number: str,
        file_bytes: bytes,
        filename: str
    ) -> CaregiverVerificationDocument:
        # Validate file size (max 10MB)
        if not file_bytes:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Verification file cannot be empty")
        if len(file_bytes) > 10 * 1024 * 1024:
            raise HTTPException(status_code=status.HTTP_413_CONTENT_TOO_LARGE, detail="File exceeds 10MB limit")

        # Validate magic bytes
        is_pdf = file_bytes.startswith(b"%PDF")
        is_jpeg = file_bytes.startswith(b"\xff\xd8\xff")
        is_png = file_bytes.startswith(b"\x89PNG\r\n\x1a\n")
        if not (is_pdf or is_jpeg or is_png):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid file type. Only PDF, JPEG, and PNG documents are allowed for verification."
            )

        # Store with AES/Fernet encryption via StorageService
        ext = filename.split(".")[-1].lower() if "." in filename else "dat"
        safe_name = f"cg_verif_{caregiver_id}_{uuid.uuid4()}.{ext}"
        rel_path = f"caregivers/verification/{safe_name}"

        storage_service.save_file(file_bytes, rel_path, encrypt=True)

        doc = CaregiverVerificationDocument(
            caregiver_id=caregiver_id,
            document_type=document_type,
            document_number=document_number,
            document_s3_key=rel_path,
            verification_status="pending"
        )
        db.add(doc)

        # Update caregiver profile status to under_review if currently pending
        profile = await CaregiverService.get_profile_by_id(db, caregiver_id)
        if profile and profile.verification_status == "pending":
            profile.verification_status = "under_review"

        await db.commit()
        await db.refresh(doc)
        return doc

    @staticmethod
    async def list_verification_documents(
        db: AsyncSession,
        caregiver_id: uuid.UUID
    ) -> List[CaregiverVerificationDocument]:
        stmt = (
            select(CaregiverVerificationDocument)
            .where(CaregiverVerificationDocument.caregiver_id == caregiver_id)
            .order_by(CaregiverVerificationDocument.created_at.desc())
        )
        return list((await db.execute(stmt)).scalars().all())

    @staticmethod
    async def admin_review_document(
        db: AsyncSession,
        doc_id: uuid.UUID,
        admin_id: uuid.UUID,
        decision: str,  # approve, reject, request_resubmission
        reason: Optional[str] = None
    ) -> CaregiverVerificationDocument:
        stmt = select(CaregiverVerificationDocument).where(CaregiverVerificationDocument.id == doc_id)
        doc = (await db.execute(stmt)).scalars().first()
        if not doc:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Verification document not found")

        doc.reviewed_by_admin_id = admin_id
        doc.reviewed_at = datetime.now(timezone.utc)
        doc.rejection_reason = reason

        if decision == "approve":
            doc.verification_status = "approved"
        elif decision == "reject":
            doc.verification_status = "rejected"
        elif decision == "request_resubmission":
            doc.verification_status = "resubmission_required"

        await db.commit()
        await db.refresh(doc)
        return doc

    @staticmethod
    async def admin_update_caregiver_status(
        db: AsyncSession,
        caregiver_id: uuid.UUID,
        admin_id: uuid.UUID,
        decision: str,  # approve, reject, request_resubmission, suspend
        reason: Optional[str] = None
    ) -> CaregiverProfile:
        profile = await CaregiverService.get_profile_by_id(db, caregiver_id)
        if not profile:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Caregiver profile not found")

        if decision in ("approve", "reinstate"):
            profile.verification_status = "approved"
            profile.police_clearance_verified = True
            profile.medical_training_verified = True
            profile.is_available_for_hire = True
        elif decision == "reject":
            profile.verification_status = "rejected"
            profile.is_available_for_hire = False
        elif decision == "request_resubmission":
            profile.verification_status = "resubmission_required"
        elif decision == "suspend":
            profile.verification_status = "suspended"
            profile.is_available_for_hire = False

        db.add(
            AuditLog(
                actor_user_id=admin_id,
                target_entity_type="caregiver_profile",
                target_entity_id=profile.id,
                action=f"ADMIN_CAREGIVER_{decision.upper()}",
                details_json={"reason": reason} if reason else None,
            )
        )
        await db.commit()
        await db.refresh(profile)
        return profile

    # ==========================================================================
    # SEARCH & DISCOVERY ENGINE
    # ==========================================================================

    @staticmethod
    async def search_caregivers(
        db: AsyncSession,
        params: CaregiverSearchQuery
    ) -> Tuple[List[CaregiverProfile], int]:
        """
        Executes an indexed multi-criteria search for approved caregivers.
        Filters by city, locality/service_area, minimum rating, maximum rate, and language.
        Supports pagination and sorting.
        """
        query = select(CaregiverProfile).where(
            CaregiverProfile.verification_status == "approved",
            CaregiverProfile.is_available_for_hire == True
        )

        if params.city:
            query = query.where(func.lower(CaregiverProfile.service_city) == params.city.strip().lower())

        if params.locality:
            query = query.where(
                or_(
                    CaregiverProfile.service_area.ilike(f"%{params.locality.strip()}%"),
                    CaregiverProfile.service_city.ilike(f"%{params.locality.strip()}%")
                )
            )

        if params.min_rating is not None:
            query = query.where(CaregiverProfile.rating_average >= params.min_rating)

        if params.max_hourly_rate is not None:
            query = query.where(CaregiverProfile.hourly_rate <= params.max_hourly_rate)

        if params.language:
            query = query.where(CaregiverProfile.languages.ilike(f"%{params.language.strip()}%"))

        # Sorting
        if params.sort_by == "rating":
            query = query.order_by(CaregiverProfile.rating_average.desc(), CaregiverProfile.total_reviews.desc())
        elif params.sort_by == "price_asc":
            query = query.order_by(CaregiverProfile.hourly_rate.asc())
        elif params.sort_by == "price_desc":
            query = query.order_by(CaregiverProfile.hourly_rate.desc())
        elif params.sort_by == "experience":
            query = query.order_by(CaregiverProfile.experience_years.desc())

        # Total count
        count_stmt = select(func.count()).select_from(query.subquery())
        total_count = (await db.execute(count_stmt)).scalar() or 0

        # Pagination
        offset = (params.page - 1) * params.limit
        paged_query = query.offset(offset).limit(params.limit)
        results = list((await db.execute(paged_query)).scalars().all())

        # If date is supplied, filter caregivers available on that date
        if params.date and results:
            filtered = []
            for cg in results:
                # check unavail dates
                unavail = await db.execute(
                    select(CaregiverUnavailableDate).where(
                        CaregiverUnavailableDate.caregiver_id == cg.id,
                        CaregiverUnavailableDate.unavailable_date == params.date
                    )
                )
                if unavail.scalars().first():
                    continue

                # check weekly availability slot
                iso_day = params.date.isoweekday()
                slot = await db.execute(
                    select(CaregiverAvailability).where(
                        CaregiverAvailability.caregiver_id == cg.id,
                        CaregiverAvailability.day_of_week == iso_day,
                        CaregiverAvailability.is_active == True
                    )
                )
                if slot.scalars().first():
                    filtered.append(cg)
            return filtered, len(filtered)

        return results, total_count

    # ==========================================================================
    # SERVICE CATALOG
    # ==========================================================================

    @staticmethod
    async def list_services(db: AsyncSession, category: Optional[str] = None) -> List[Service]:
        query = select(Service).where(Service.is_active == True)
        if category:
            query = query.where(func.lower(Service.category) == category.strip().lower())
        query = query.order_by(Service.category, Service.base_hourly_rate)
        return list((await db.execute(query)).scalars().all())

    @staticmethod
    async def get_service_by_id(db: AsyncSession, service_id: uuid.UUID) -> Optional[Service]:
        stmt = select(Service).where(Service.id == service_id)
        return (await db.execute(stmt)).scalars().first()

    @staticmethod
    async def create_service(db: AsyncSession, payload: ServiceCreateRequest) -> Service:
        service = Service(
            title=payload.title,
            category=payload.category,
            description=payload.description,
            base_hourly_rate=payload.base_hourly_rate,
            icon_key=payload.icon_key,
            is_active=payload.is_active
        )
        db.add(service)
        await db.commit()
        await db.refresh(service)
        return service


caregiver_service = CaregiverService()
