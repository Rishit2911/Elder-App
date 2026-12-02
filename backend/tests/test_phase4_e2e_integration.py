import uuid
from datetime import date, datetime, time, timedelta, timezone

import pytest
from fastapi import HTTPException
from sqlalchemy import select

from app.core.config import settings
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool
from app.models.caregivers import (
    Booking, BookingStatusHistory, CaregiverAvailability,
    CaregiverUnavailableDate, CaregiverVerificationDocument,
    CaregiverVisitReport, MarketplaceDispute, Service
)
from app.models.emergency import EmergencyContact
from app.models.payments import Payment, Review
from app.models.users import CaregiverProfile, DoctorProfile, SeniorProfile, User
from app.schemas.caregivers import (
    AvailabilitySlotCreate, BookingCreateRequest, CaregiverProfileUpdateRequest,
    CaregiverSearchQuery, DisputeCreateRequest, DisputeResolveRequest,
    ReviewCreateRequest, UnavailableDateCreate, VisitCheckInRequest,
    VisitReportCreateRequest
)
from app.schemas.consultations import DoctorSearchQuery
from app.schemas.payments import PaymentConfirmRequest, PaymentCreateRequest
from app.services.booking_service import BookingService
from app.services.caregiver_service import CaregiverService
from app.services.dispute_service import DisputeService
from app.services.doctor_directory_service import DoctorDirectoryService
from app.services.payment_service import PaymentService
from app.services.review_service import ReviewService
from app.services.visit_report_service import VisitReportService


@pytest.mark.asyncio
async def test_phase4_end_to_end_marketplace_and_doctor_directory_workflow():
    """
    Exhaustive End-to-End Runtime Integration Test against live PostgreSQL database.
    Tests full lifecycle:
    1. Caregiver registration & profile update
    2. Verification document upload & admin approval
    3. Availability slot & unavailable date configuration
    4. Service catalog seeding
    5. Caregiver discovery search & filtering
    6. Booking request creation (senior self-booking)
    7. Double-booking conflict (409) prevention on live DB
    8. Caregiver acceptance (requested -> confirmed)
    9. Caregiver check-in (confirmed -> in_progress)
    10. Visit report submission with vitals (in_progress -> completed)
    11. Post-service review & automated rating aggregation
    12. Doctor directory discovery & direct phone contact lookup
    13. Designated family doctor preservation lookup
    14. Dispute creation & administrative resolution
    """
    test_engine = create_async_engine(settings.DATABASE_URL, poolclass=NullPool)
    test_session_factory = async_sessionmaker(bind=test_engine, class_=AsyncSession, expire_on_commit=False, autoflush=False)
    async with test_session_factory() as db:
        uid_cg = uuid.uuid4()
        uid_sn = uuid.uuid4()
        uid_adm = uuid.uuid4()
        uid_doc = uuid.uuid4()

        phone_cg = f"+9198{str(uuid.uuid4().int)[:8]}"
        phone_sn = f"+9199{str(uuid.uuid4().int)[:8]}"
        phone_adm = f"+9197{str(uuid.uuid4().int)[:8]}"
        phone_doc = f"+9196{str(uuid.uuid4().int)[:8]}"

        # Setup users
        user_cg = User(id=uid_cg, phone_number=phone_cg, role="caregiver", hashed_password="dummy_hash")
        user_sn = User(id=uid_sn, phone_number=phone_sn, role="senior", hashed_password="dummy_hash")
        user_adm = User(id=uid_adm, phone_number=phone_adm, role="admin", hashed_password="dummy_hash")
        user_doc = User(id=uid_doc, phone_number=phone_doc, role="doctor", hashed_password="dummy_hash")
        db.add_all([user_cg, user_sn, user_adm, user_doc])

        senior_prof = SeniorProfile(
            user_id=uid_sn,
            full_name="Ramesh Ji",
            date_of_birth=date(1950, 5, 10),
            gender="male",
            address="123 Civil Lines",
            city="Jaipur",
            postal_code="302001"
        )
        db.add(senior_prof)
        await db.flush()

        # Step 1: Caregiver Profile
        cg_prof = CaregiverProfile(
            user_id=uid_cg,
            full_name="Pooja Sharma",
            gender="female",
            bio="Certified nurse and senior attendant",
            experience_years=4,
            hourly_rate=300.0,
            verification_status="under_review",
            is_available_for_hire=False,
            service_city="Jaipur",
            service_area=f"Vaishali Nagar {uid_cg.hex[:6]}",
            languages="Hindi, English"
        )
        db.add(cg_prof)
        await db.flush()

        # Update profile
        await CaregiverService.update_profile(
            db, cg_prof.id,
            CaregiverProfileUpdateRequest(bio="Updated bio: Experienced geriatric companion", hourly_rate=350.0)
        )
        assert cg_prof.hourly_rate == 350.0

        # Step 2: Verification Document & Admin Approval
        test_pdf_content = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF"
        verif_doc = await CaregiverService.upload_verification_document(
            db, cg_prof.id, "nursing_cert", "NUR-2024-9988", test_pdf_content, "nursing_certificate.pdf"
        )
        assert verif_doc.verification_status == "pending"

        # Admin approves caregiver
        approved_cg = await CaregiverService.admin_update_caregiver_status(
            db, cg_prof.id, uid_adm, "approve"
        )
        assert approved_cg.verification_status == "approved"
        assert approved_cg.is_available_for_hire is True

        # Step 3: Availability & Unavailable Leave Date
        slot = await CaregiverService.add_availability_slot(
            db, cg_prof.id,
            AvailabilitySlotCreate(day_of_week=1, start_time=time(8, 0), end_time=time(18, 0))
        )
        assert slot.day_of_week == 1

        leave = await CaregiverService.add_unavailable_date(
            db, cg_prof.id,
            UnavailableDateCreate(unavailable_date=date(2026, 12, 25), reason="Christmas Holiday")
        )
        assert leave.unavailable_date == date(2026, 12, 25)

        # Step 4: Service Catalog Seeding
        service = Service(
            title="Post-Hospital Recovery Care",
            category="nursing_care",
            description="Comprehensive vital monitoring and mobility aid post-discharge",
            base_hourly_rate=350.0,
            is_active=True
        )
        db.add(service)
        await db.flush()

        # Step 5: Discovery Search
        search_res, total = await CaregiverService.search_caregivers(
            db, CaregiverSearchQuery(city="Jaipur", locality=cg_prof.service_area, min_rating=0.0, max_hourly_rate=400.0)
        )
        assert total >= 1
        found_cg = [c for c in search_res if c.id == cg_prof.id]
        assert len(found_cg) == 1

        # Step 6: Booking Request Creation (Senior)
        start_time_val = datetime.now(timezone.utc) + timedelta(days=2)
        end_time_val = start_time_val + timedelta(hours=3)

        booking_req = BookingCreateRequest(
            senior_id=senior_prof.id,
            caregiver_id=cg_prof.id,
            service_id=service.id,
            booking_type="hourly",
            start_datetime=start_time_val,
            end_datetime=end_time_val,
            service_address="Plot 45, Gandhi Path, Jaipur",
            special_instructions="Assistance with daily walk and blood sugar checks."
        )
        booking = await BookingService.create_booking(
            db, booking_req, {"sub": str(uid_sn), "role": "senior"}
        )
        assert booking.status == "requested"
        assert booking.total_hours == 3.0
        assert booking.total_amount == 1050.0

        # Step 7: Double-Booking Conflict Protection (HTTP 409)
        with pytest.raises(HTTPException) as exc_overlap:
            await BookingService.create_booking(
                db,
                BookingCreateRequest(
                    senior_id=senior_prof.id,
                    caregiver_id=cg_prof.id,
                    service_id=service.id,
                    booking_type="hourly",
                    start_datetime=start_time_val + timedelta(hours=1),
                    end_datetime=start_time_val + timedelta(hours=4)
                ),
                {"sub": str(uid_sn), "role": "senior"}
            )
        assert exc_overlap.value.status_code == 409

        # Step 8: Caregiver Accepts Booking
        accepted_bk = await BookingService.accept_booking(db, booking.id, uid_cg)
        assert accepted_bk.status == "confirmed"

        # Step 9: Caregiver Check-In
        checked_in_bk = await VisitReportService.check_in(
            db, booking.id, uid_cg, VisitCheckInRequest(latitude=26.9124, longitude=75.7873)
        )
        assert checked_in_bk.status == "in_progress"

        # Step 10: Submit Visit Report with Vitals
        report = await VisitReportService.submit_visit_report(
            db, booking.id, uid_cg,
            VisitReportCreateRequest(
                activities_performed=["Vital check", "Walking support", "Medication reminder"],
                vital_blood_pressure="125/82",
                vital_pulse=76,
                vital_sugar=108.0,
                mood_observation="Alert and joyful",
                caregiver_notes="Senior had a pleasant afternoon with normal vital parameters."
            )
        )
        assert report.vital_blood_pressure == "125/82"
        assert report.vital_sugar == 108.0
        assert checked_in_bk.status == "completed"

        # Step 11: Review & Rating Aggregation
        rev = await ReviewService.create_booking_review(
            db, booking.id,
            ReviewCreateRequest(rating=5, review_text="Excellent, attentive, and very respectful caregiver!"),
            {"sub": str(uid_sn), "role": "senior"}
        )
        assert rev.rating == 5
        # Verify caregiver average updated
        await db.refresh(cg_prof)
        assert cg_prof.rating_average == 5.0
        assert cg_prof.total_reviews == 1

        # Step 12: Doctor Directory Discovery
        doc_prof = DoctorProfile(
            user_id=uid_doc,
            full_name="Dr. Arvind Sharma",
            specialization="Geriatric Medicine",
            medical_license_number=f"MCI-{str(uuid.uuid4().int)[:6]}",
            qualifications="MBBS, MD (Geriatrics)",
            hospital_affiliation="Fortis Escorts Jaipur",
            consultation_fee=600.0,
            is_verified=True,
            rating_average=4.9,
            clinic_address="Sector 5, Malviya Nagar, Jaipur",
            clinic_city="Jaipur",
            clinic_locality=f"Malviya Nagar {uid_doc.hex[:6]}",
            contact_phone="+91 98290 55443",
            available_days="Mon,Wed,Fri",
            available_hours="10:00 - 13:00, 17:00 - 19:30",
            is_active=True
        )
        db.add(doc_prof)
        await db.flush()

        docs, doc_total = await DoctorDirectoryService.search_doctors(
            db, DoctorSearchQuery(city="Jaipur", locality=doc_prof.clinic_locality, specialization="Geriatric")
        )
        assert doc_total >= 1
        found_doc = [d for d in docs if d.id == doc_prof.id]
        assert len(found_doc) == 1
        assert found_doc[0].contact_phone == "+91 98290 55443"

        # Step 13: Designated Family Doctor Preservation Lookup
        family_doc_contact = EmergencyContact(
            senior_id=senior_prof.id,
            contact_name="Dr. Suresh Verma (Family Physician)",
            phone_number="+91 98222 33445",
            relationship="Family Doctor",
            priority_order=1,
            is_active=True
        )
        db.add(family_doc_contact)
        await db.flush()

        fam_doc = await DoctorDirectoryService.get_family_doctor_for_senior(db, senior_prof.id)
        assert fam_doc is not None
        assert "Suresh Verma" in fam_doc["name"]
        assert fam_doc["phone"] == "+91 98222 33445"

        # Step 14: Dispute Creation & Administrative Resolution
        dispute = await DisputeService.create_dispute(
            db,
            DisputeCreateRequest(
                booking_id=booking.id,
                category="other",
                description="Billing query regarding travel allowance on completed shift."
            ),
            {"sub": str(uid_sn), "role": "senior"}
        )
        assert dispute.status == "open"

        resolved_disp = await DisputeService.resolve_dispute(
            db, dispute.id, uid_adm,
            DisputeResolveRequest(
                status="resolved",
                resolution_notes="Clarified standard platform hourly rates without travel surcharges."
            )
        )
        assert resolved_disp.status == "resolved"
        assert "travel" in resolved_disp.resolution_notes

        # Step 15: Payment Foundation (Cash / Pay-After-Service settlement)
        payment = await PaymentService.create_booking_payment(
            db,
            booking.id,
            PaymentCreateRequest(amount=booking.total_amount, payment_method="cash", notes="Cash settlement on shift completion"),
            {"sub": str(uid_sn), "role": "senior"}
        )
        assert payment.amount == 1050.0
        assert payment.status == "pending"

        confirmed_pay = await PaymentService.confirm_payment(
            db,
            payment.id,
            PaymentConfirmRequest(payment_method="cash", notes="Received full cash payment from senior"),
            {"sub": str(uid_cg), "role": "caregiver"}
        )
        assert confirmed_pay.status == "paid"
        assert booking.payment_status == "paid"

        # Cleanup test records
        await db.rollback()
    await test_engine.dispose()
