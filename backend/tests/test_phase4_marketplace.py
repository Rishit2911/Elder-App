import uuid
from datetime import date, datetime, time, timedelta, timezone
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi import HTTPException

from app.models.caregivers import (
    Booking, BookingStatusHistory, CaregiverAvailability,
    CaregiverUnavailableDate, CaregiverVerificationDocument,
    CaregiverVisitReport, MarketplaceDispute, Service
)
from app.models.payments import Payment, Review
from app.models.users import CaregiverProfile, DoctorProfile, SeniorProfile, User
from app.schemas.caregivers import (
    AvailabilitySlotCreate, BookingCreateRequest, BookingRescheduleRequest,
    CaregiverProfileUpdateRequest, CaregiverSearchQuery, DisputeCreateRequest,
    DisputeResolveRequest, ReviewCreateRequest, ServiceCreateRequest,
    UnavailableDateCreate, VisitCheckInRequest, VisitReportCreateRequest
)
from app.schemas.consultations import DoctorAdminCreateRequest, DoctorSearchQuery
from app.schemas.payments import PaymentConfirmRequest, PaymentCreateRequest
from app.services.booking_service import BookingService
from app.services.caregiver_service import CaregiverService
from app.services.dispute_service import DisputeService
from app.services.doctor_directory_service import DoctorDirectoryService
from app.services.payment_service import PaymentService
from app.services.review_service import ReviewService
from app.services.storage_service import StorageService
from app.services.visit_report_service import VisitReportService


# ==============================================================================
# 1. CAREGIVER PROFILE & AVAILABILITY TESTS
# ==============================================================================

class TestCaregiverProfileAndAvailability:
    @pytest.mark.asyncio
    async def test_update_profile_success(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_id = uuid.uuid4()
        profile = CaregiverProfile(
            id=caregiver_id,
            user_id=uuid.uuid4(),
            full_name="Sunita Devi",
            gender="female",
            bio="Old bio",
            experience_years=5,
            hourly_rate=250.0,
            verification_status="approved",
            service_city="Jaipur"
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = profile
        mock_db.execute.return_value = mock_res

        payload = CaregiverProfileUpdateRequest(
            bio="Senior mobility and dementia companion",
            hourly_rate=300.0,
            languages="Hindi, English, Marwari",
            specializations="Dementia, Mobility"
        )
        updated = await CaregiverService.update_profile(mock_db, caregiver_id, payload)
        assert updated.bio == "Senior mobility and dementia companion"
        assert updated.hourly_rate == 300.0
        assert updated.languages == "Hindi, English, Marwari"
        mock_db.commit.assert_called_once()

    def test_availability_end_time_before_start_rejected(self):
        with pytest.raises(ValueError):
            AvailabilitySlotCreate(
                day_of_week=1,
                start_time=time(17, 0),
                end_time=time(9, 0)
            )

    @pytest.mark.asyncio
    async def test_add_overlapping_availability_slot_rejected(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_id = uuid.uuid4()
        existing = CaregiverAvailability(
            id=uuid.uuid4(),
            caregiver_id=caregiver_id,
            day_of_week=1,
            start_time=time(9, 0),
            end_time=time(13, 0),
            is_active=True
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = existing
        mock_db.execute.return_value = mock_res

        # Overlapping slot: 11:00 - 15:00 on day 1
        payload = AvailabilitySlotCreate(
            day_of_week=1,
            start_time=time(11, 0),
            end_time=time(15, 0)
        )
        with pytest.raises(HTTPException) as exc_info:
            await CaregiverService.add_availability_slot(mock_db, caregiver_id, payload)
        assert exc_info.value.status_code == 400
        assert "Overlapping" in exc_info.value.detail


# ==============================================================================
# 2. VERIFICATION DOCUMENTS & ADMIN APPROVAL TESTS
# ==============================================================================

class TestCaregiverVerificationWorkflow:
    @pytest.mark.asyncio
    async def test_upload_invalid_magic_bytes_rejected(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        fake_exe = b"MZ\x90\x00\x03\x00" + b"\x00" * 50
        with pytest.raises(HTTPException) as exc_info:
            await CaregiverService.upload_verification_document(
                db=mock_db,
                caregiver_id=uuid.uuid4(),
                document_type="aadhaar",
                document_number="1234-5678-9012",
                file_bytes=fake_exe,
                filename="document.pdf"
            )
        assert exc_info.value.status_code == 400
        assert "Invalid file type" in exc_info.value.detail

    @pytest.mark.asyncio
    async def test_admin_approve_and_suspend_caregiver(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_id = uuid.uuid4()
        profile = CaregiverProfile(
            id=caregiver_id,
            user_id=uuid.uuid4(),
            full_name="Rohan Verma",
            gender="male",
            hourly_rate=350.0,
            experience_years=4,
            service_city="Jaipur",
            verification_status="under_review",
            is_available_for_hire=False
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = profile
        mock_db.execute.return_value = mock_res

        # 1. Approve
        approved = await CaregiverService.admin_update_caregiver_status(
            mock_db, caregiver_id, uuid.uuid4(), "approve"
        )
        assert approved.verification_status == "approved"
        assert approved.is_available_for_hire is True
        assert approved.police_clearance_verified is True

        # 2. Suspend
        suspended = await CaregiverService.admin_update_caregiver_status(
            mock_db, caregiver_id, uuid.uuid4(), "suspend", "Policy breach"
        )
        assert suspended.verification_status == "suspended"
        assert suspended.is_available_for_hire is False


# ==============================================================================
# 3. DISCOVERY & SEARCH TESTS
# ==============================================================================

class TestCaregiverDiscoveryAndSearch:
    @pytest.mark.asyncio
    async def test_search_filters_and_sorting(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        cg1 = CaregiverProfile(
            id=uuid.uuid4(), user_id=uuid.uuid4(), full_name="Caregiver A",
            gender="female", experience_years=6, hourly_rate=250.0,
            verification_status="approved", rating_average=4.9, total_reviews=15,
            is_available_for_hire=True, service_city="Jaipur", languages="Hindi, English"
        )
        mock_scalars = MagicMock()
        mock_scalars.all.return_value = [cg1]
        mock_res = MagicMock()
        mock_res.scalars.return_value = mock_scalars
        mock_res.scalar.return_value = 1
        mock_db.execute.return_value = mock_res

        query_params = CaregiverSearchQuery(
            city="Jaipur",
            min_rating=4.5,
            max_hourly_rate=300.0,
            sort_by="rating"
        )
        results, count = await CaregiverService.search_caregivers(mock_db, query_params)
        assert len(results) == 1
        assert results[0].full_name == "Caregiver A"
        assert results[0].hourly_rate == 250.0


# ==============================================================================
# 4. BOOKING ENGINE & CONCURRENCY TESTS
# ==============================================================================

class TestBookingEngineAndConcurrency:
    @pytest.mark.asyncio
    async def test_create_booking_success(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        senior_id = uuid.uuid4()
        user_id = uuid.uuid4()
        caregiver_id = uuid.uuid4()
        service_id = uuid.uuid4()

        caregiver = CaregiverProfile(
            id=caregiver_id, user_id=uuid.uuid4(), full_name="Sunita Devi",
            gender="female", hourly_rate=250.0, experience_years=5,
            verification_status="approved", is_available_for_hire=True, service_city="Jaipur"
        )
        service = Service(
            id=service_id, title="Daily Mobility Assistance", category="mobility",
            description="Daily assistance", base_hourly_rate=250.0, is_active=True
        )

        senior_prof = SeniorProfile(
            id=senior_id, user_id=user_id, full_name="Ramesh",
            date_of_birth=date(1950, 1, 1), gender="male", address="123 St",
            city="Jaipur", postal_code="302001"
        )

        # Mock sequential queries: senior profile, caregiver, service, overlap check
        def exec_side_effect(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "senior_profiles" in sql_str:
                res.scalars().first.return_value = senior_prof
            elif "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = caregiver
            elif "services" in sql_str:
                res.scalars().first.return_value = service
            elif "bookings" in sql_str and "FOR UPDATE" in sql_str:
                res.scalars().first.return_value = None  # No overlap!
            else:
                res.scalars().first.return_value = None
            return res

        mock_db.execute.side_effect = exec_side_effect

        with patch("app.services.booking_service.check_senior_rebac_access", new=AsyncMock(return_value=True)):
            with patch("app.services.booking_service.activity_service.log_activity", new=AsyncMock()):
                with patch("app.services.booking_service.fcm_service.send_to_user", new=AsyncMock()):
                    now = datetime.now(timezone.utc) + timedelta(days=1)
                    payload = BookingCreateRequest(
                        senior_id=senior_id,
                        caregiver_id=caregiver_id,
                        service_id=service_id,
                        booking_type="hourly",
                        start_datetime=now,
                        end_datetime=now + timedelta(hours=3),
                        service_address="Flat 201, Sunrise Heights, Jaipur"
                    )
                    booking = await BookingService.create_booking(mock_db, payload, {"sub": str(user_id), "role": "senior"})
                    assert booking.status == "requested"
                    assert booking.total_hours == 3.0
                    assert booking.total_amount == 750.0

    @pytest.mark.asyncio
    async def test_double_booking_concurrency_overlap_rejected(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_id = uuid.uuid4()
        now = datetime.now(timezone.utc) + timedelta(days=1)

        caregiver = CaregiverProfile(
            id=caregiver_id, user_id=uuid.uuid4(), full_name="Sunita Devi",
            hourly_rate=250.0, verification_status="approved", is_available_for_hire=True,
            gender="female", experience_years=5, service_city="Jaipur"
        )
        service = Service(id=uuid.uuid4(), title="Care", category="daily", description="Desc", base_hourly_rate=250.0, is_active=True)
        conflicting_booking = Booking(
            id=uuid.uuid4(), caregiver_id=caregiver_id, senior_id=uuid.uuid4(),
            booked_by_user_id=uuid.uuid4(), service_id=service.id, booking_type="hourly",
            start_datetime=now, end_datetime=now + timedelta(hours=3),
            total_hours=3.0, hourly_rate_agreed=250.0, total_amount=750.0,
            payment_status="unpaid", status="confirmed"
        )

        senior_id = uuid.uuid4()
        user_id = uuid.uuid4()
        senior_prof = SeniorProfile(
            id=senior_id, user_id=user_id, full_name="Ramesh",
            date_of_birth=date(1950, 1, 1), gender="male", address="123 St",
            city="Jaipur", postal_code="302001"
        )

        def exec_side_effect(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "senior_profiles" in sql_str:
                res.scalars().first.return_value = senior_prof
            elif "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = caregiver
            elif "services" in sql_str:
                res.scalars().first.return_value = service
            elif "bookings" in sql_str:
                res.scalars().first.return_value = conflicting_booking
            return res

        mock_db.execute.side_effect = exec_side_effect

        with patch("app.services.booking_service.check_senior_rebac_access", new=AsyncMock(return_value=True)):
            payload = BookingCreateRequest(
                senior_id=senior_id,
                caregiver_id=caregiver_id,
                service_id=service.id,
                booking_type="hourly",
                start_datetime=now + timedelta(hours=1),  # Overlapping!
                end_datetime=now + timedelta(hours=4)
            )
            with pytest.raises(HTTPException) as exc_info:
                await BookingService.create_booking(mock_db, payload, {"sub": str(user_id), "role": "senior"})
            assert exc_info.value.status_code == 409
            assert "overlapping" in exc_info.value.detail.lower()

    @pytest.mark.asyncio
    async def test_caregiver_accept_and_reject_transitions(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_user_id = uuid.uuid4()
        caregiver = CaregiverProfile(id=uuid.uuid4(), user_id=caregiver_user_id, full_name="CG", gender="f", hourly_rate=200, experience_years=2, service_city="Jaipur")
        booking = Booking(
            id=uuid.uuid4(), caregiver_id=caregiver.id, senior_id=uuid.uuid4(),
            booked_by_user_id=uuid.uuid4(), service_id=uuid.uuid4(), booking_type="hourly",
            start_datetime=datetime.now(timezone.utc), end_datetime=datetime.now(timezone.utc) + timedelta(hours=2),
            total_hours=2.0, hourly_rate_agreed=200.0, total_amount=400.0,
            payment_status="unpaid", status="requested"
        )

        def exec_mock(stmt):
            res = MagicMock()
            if "caregiver_profiles" in str(stmt):
                res.scalars().first.return_value = caregiver
            else:
                res.scalars().first.return_value = booking
            return res
        mock_db.execute.side_effect = exec_mock

        with patch("app.services.booking_service.activity_service.log_activity", new=AsyncMock()):
            with patch("app.services.booking_service.fcm_service.send_to_user", new=AsyncMock()):
                # Accept: requested -> confirmed
                accepted = await BookingService.accept_booking(mock_db, booking.id, caregiver_user_id)
                assert accepted.status == "confirmed"

                # Reject on already confirmed booking should raise 400
                with pytest.raises(HTTPException):
                    await BookingService.reject_booking(mock_db, booking.id, caregiver_user_id, "Cannot attend")


# ==============================================================================
# 5. VISIT CHECK-IN & HEALTH VITALS REPORTS
# ==============================================================================

class TestVisitReportExecution:
    @pytest.mark.asyncio
    async def test_check_in_and_visit_report_submission(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        caregiver_user_id = uuid.uuid4()
        caregiver = CaregiverProfile(id=uuid.uuid4(), user_id=caregiver_user_id, full_name="CG", gender="f", hourly_rate=200, experience_years=2, service_city="Jaipur")
        booking = Booking(
            id=uuid.uuid4(), caregiver_id=caregiver.id, senior_id=uuid.uuid4(),
            booked_by_user_id=uuid.uuid4(), service_id=uuid.uuid4(), booking_type="hourly",
            start_datetime=datetime.now(timezone.utc), end_datetime=datetime.now(timezone.utc) + timedelta(hours=2),
            total_hours=2.0, hourly_rate_agreed=200.0, total_amount=400.0,
            payment_status="unpaid", status="confirmed"
        )

        def exec_mock(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = caregiver
            elif "caregiver_visit_reports" in sql_str:
                res.scalars().first.return_value = None  # No existing report
            else:
                res.scalars().first.return_value = booking
            return res
        mock_db.execute.side_effect = exec_mock

        with patch("app.services.visit_report_service.activity_service.log_activity", new=AsyncMock()):
            with patch("app.services.visit_report_service.fcm_service.send_to_user", new=AsyncMock()):
                # 1. Check in: confirmed -> in_progress
                checked_in = await VisitReportService.check_in(
                    mock_db, booking.id, caregiver_user_id, VisitCheckInRequest(latitude=26.9124, longitude=75.7873)
                )
                assert checked_in.status == "in_progress"

                # 2. Submit visit report with vitals
                report_payload = VisitReportCreateRequest(
                    activities_performed=["Assisted morning walk", "Prepared herbal tea", "Checked BP"],
                    vital_blood_pressure="120/80",
                    vital_pulse=74,
                    vital_sugar=112.5,
                    mood_observation="Cheerful and active",
                    caregiver_notes="Senior had a healthy morning. Blood pressure is normal."
                )
                report = await VisitReportService.submit_visit_report(mock_db, booking.id, caregiver_user_id, report_payload)
                assert report.vital_blood_pressure == "120/80"
                assert report.vital_pulse == 74
                assert report.vital_sugar == 112.5
                assert booking.status == "completed"


# ==============================================================================
# 6. RATINGS & REVIEWS TESTS
# ==============================================================================

class TestReviewsAndRatingAggregation:
    @pytest.mark.asyncio
    async def test_review_submission_updates_caregiver_rating_average(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        booker_id = uuid.uuid4()
        caregiver_id = uuid.uuid4()
        caregiver = CaregiverProfile(
            id=caregiver_id, user_id=uuid.uuid4(), full_name="CG", gender="f",
            hourly_rate=200, experience_years=2, service_city="Jaipur",
            rating_average=4.0, total_reviews=1
        )
        booking = Booking(
            id=uuid.uuid4(), caregiver_id=caregiver_id, senior_id=uuid.uuid4(),
            booked_by_user_id=booker_id, service_id=uuid.uuid4(), booking_type="hourly",
            start_datetime=datetime.now(timezone.utc), end_datetime=datetime.now(timezone.utc) + timedelta(hours=2),
            total_hours=2.0, hourly_rate_agreed=200.0, total_amount=400.0,
            payment_status="unpaid", status="completed"
        )

        def exec_mock(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = caregiver
            elif "reviews" in sql_str and "SELECT" in sql_str and "avg" not in sql_str.lower():
                res.scalars().first.return_value = None  # No prior review
            elif "avg" in sql_str.lower():
                res.first.return_value = (4.5, 2)  # New aggregate avg 4.5 across 2 reviews
            else:
                res.scalars().first.return_value = booking
            return res
        mock_db.execute.side_effect = exec_mock

        with patch("app.services.review_service.activity_service.log_activity", new=AsyncMock()):
            with patch("app.services.review_service.fcm_service.send_to_user", new=AsyncMock()):
                payload = ReviewCreateRequest(rating=5, review_text="Excellent care and punctuality!")
                review = await ReviewService.create_booking_review(
                    mock_db, booking.id, payload, {"sub": str(booker_id), "role": "senior"}
                )
                assert review.rating == 5
                assert caregiver.rating_average == 4.5
                assert caregiver.total_reviews == 2


# ==============================================================================
# 7. DOCTOR DIRECTORY & DIRECT PHONE CONTACT TESTS
# ==============================================================================

class TestDoctorDirectoryAndDirectContact:
    @pytest.mark.asyncio
    async def test_search_doctors_and_direct_phone_number(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        doc = DoctorProfile(
            id=uuid.uuid4(),
            user_id=uuid.uuid4(),
            full_name="Dr. Arvind Sharma",
            specialization="Geriatric Specialist & Senior Physician",
            medical_license_number="MCI-129481",
            qualifications="MBBS, MD (Medicine)",
            hospital_affiliation="SMS Medical College & Hospital",
            consultation_fee=500.0,
            is_verified=True,
            rating_average=4.95,
            clinic_address="Sector 8, Malviya Nagar, Jaipur",
            clinic_city="Jaipur",
            clinic_locality="Malviya Nagar",
            contact_phone="+91 98290 11223",
            available_days="Mon,Tue,Wed,Thu,Fri",
            available_hours="09:00 - 13:00, 17:00 - 20:00",
            is_active=True
        )
        mock_scalars = MagicMock()
        mock_scalars.all.return_value = [doc]
        mock_res = MagicMock()
        mock_res.scalars.return_value = mock_scalars
        mock_res.scalar.return_value = 1
        mock_db.execute.return_value = mock_res

        params = DoctorSearchQuery(city="Jaipur", specialization="Geriatric")
        doctors, total = await DoctorDirectoryService.search_doctors(mock_db, params)
        assert total == 1
        assert doctors[0].full_name == "Dr. Arvind Sharma"
        assert doctors[0].contact_phone == "+91 98290 11223"
        assert doctors[0].available_days == "Mon,Tue,Wed,Thu,Fri"

    @pytest.mark.asyncio
    async def test_doctor_availability_response_when_not_provided(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        doc_no_hours = DoctorProfile(
            id=uuid.uuid4(), user_id=uuid.uuid4(), full_name="Dr. Unknown",
            specialization="General", medical_license_number="LIC-1",
            qualifications="MBBS", consultation_fee=300.0, is_verified=True,
            rating_average=4.0, available_days=None, available_hours=None, is_active=True
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = doc_no_hours
        mock_db.execute.return_value = mock_res

        avail = await DoctorDirectoryService.get_doctor_availability(mock_db, doc_no_hours.id)
        assert avail["availability_status"] == "not_provided"
        assert "call clinic directly" in avail["message"].lower()


# ==============================================================================
# 8. DISPUTES & COMPLAINT WORKFLOW TESTS
# ==============================================================================

class TestMarketplaceDisputesWorkflow:
    @pytest.mark.asyncio
    async def test_file_and_resolve_dispute(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        user_id = uuid.uuid4()
        booking = Booking(
            id=uuid.uuid4(), caregiver_id=uuid.uuid4(), senior_id=uuid.uuid4(),
            booked_by_user_id=user_id, service_id=uuid.uuid4(), booking_type="hourly",
            start_datetime=datetime.now(timezone.utc), end_datetime=datetime.now(timezone.utc) + timedelta(hours=2),
            total_hours=2.0, hourly_rate_agreed=200.0, total_amount=400.0,
            payment_status="unpaid", status="completed"
        )
        dispute = MarketplaceDispute(
            id=uuid.uuid4(),
            booking_id=booking.id,
            complainant_user_id=user_id,
            category="late_arrival",
            description="Caregiver arrived 45 minutes late without prior notice",
            status="open"
        )

        def exec_mock(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "bookings" in sql_str:
                res.scalars().first.return_value = booking
            elif "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = None
            elif "marketplace_disputes" in sql_str:
                res.scalars().first.return_value = dispute
            return res
        mock_db.execute.side_effect = exec_mock

        # 1. Create dispute
        create_payload = DisputeCreateRequest(
            booking_id=booking.id,
            category="late_arrival",
            description="Caregiver arrived 45 minutes late without prior notice"
        )
        new_disp = await DisputeService.create_dispute(mock_db, create_payload, {"sub": str(user_id), "role": "senior"})
        assert new_disp.status == "open"

        # 2. Admin resolve dispute
        resolve_payload = DisputeResolveRequest(
            status="resolved",
            resolution_notes="Issued warning to caregiver and refunded 1 hour service fee."
        )
        resolved = await DisputeService.resolve_dispute(mock_db, dispute.id, uuid.uuid4(), resolve_payload)
        assert resolved.status == "resolved"
        assert "refunded" in resolved.resolution_notes


# ==============================================================================
# 8. PAYMENT FOUNDATION TESTS
# ==============================================================================

class TestMarketplacePaymentFoundation:
    @pytest.mark.asyncio
    async def test_create_payment_amount_mismatch_rejected(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        booking_id = uuid.uuid4()
        user_id = uuid.uuid4()
        booking = Booking(
            id=booking_id,
            caregiver_id=uuid.uuid4(),
            senior_id=user_id,
            booked_by_user_id=user_id,
            service_id=uuid.uuid4(),
            booking_type="hourly",
            start_datetime=datetime.now(timezone.utc),
            end_datetime=datetime.now(timezone.utc) + timedelta(hours=2),
            total_hours=2.0,
            hourly_rate_agreed=250.0,
            total_amount=500.0,
            payment_status="unpaid",
            status="confirmed"
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = booking
        mock_db.execute.return_value = mock_res

        # Attempting payment with 400.0 instead of 500.0
        payload = PaymentCreateRequest(amount=400.0, payment_method="cash")
        with pytest.raises(HTTPException) as exc:
            await PaymentService.create_booking_payment(
                mock_db, booking_id, payload, {"sub": str(user_id), "role": "senior"}
            )
        assert exc.value.status_code == 400
        assert "does not match" in exc.value.detail

    @pytest.mark.asyncio
    async def test_create_and_confirm_cash_payment_success(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        booking_id = uuid.uuid4()
        senior_id = uuid.uuid4()
        caregiver_user_id = uuid.uuid4()
        caregiver_profile_id = uuid.uuid4()

        booking = Booking(
            id=booking_id,
            caregiver_id=caregiver_profile_id,
            senior_id=senior_id,
            booked_by_user_id=senior_id,
            service_id=uuid.uuid4(),
            booking_type="hourly",
            start_datetime=datetime.now(timezone.utc),
            end_datetime=datetime.now(timezone.utc) + timedelta(hours=3),
            total_hours=3.0,
            hourly_rate_agreed=300.0,
            total_amount=900.0,
            payment_status="unpaid",
            status="confirmed"
        )
        cg_profile = CaregiverProfile(id=caregiver_profile_id, user_id=caregiver_user_id, full_name="Asha")
        payment = Payment(
            id=uuid.uuid4(),
            user_id=senior_id,
            booking_id=booking_id,
            amount=900.0,
            currency="INR",
            gateway_provider="cash",
            status="pending"
        )

        call_count = {"payments": 0}
        def exec_mock(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = cg_profile
            elif "bookings" in sql_str:
                res.scalars().first.return_value = booking
            elif "payments" in sql_str:
                call_count["payments"] += 1
                if call_count["payments"] == 1:
                    res.scalars().first.return_value = None
                else:
                    res.scalars().first.return_value = payment
            return res

        mock_db.execute.side_effect = exec_mock

        # 1. Create payment
        create_payload = PaymentCreateRequest(amount=900.0, payment_method="cash", notes="Cash settlement on arrival")
        new_payment = await PaymentService.create_booking_payment(
            mock_db, booking_id, create_payload, {"sub": str(senior_id), "role": "senior"}
        )
        assert new_payment.amount == 900.0
        assert new_payment.status == "pending"

        # 2. Caregiver confirms cash payment
        confirm_payload = PaymentConfirmRequest(payment_method="cash", notes="Full cash received")
        confirmed_payment = await PaymentService.confirm_payment(
            mock_db, payment.id, confirm_payload, {"sub": str(caregiver_user_id), "role": "caregiver"}
        )
        assert confirmed_payment.status == "paid"
        assert booking.payment_status == "paid"

    @pytest.mark.asyncio
    async def test_unauthorized_user_cannot_confirm_payment(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        booking = Booking(
            id=uuid.uuid4(),
            caregiver_id=uuid.uuid4(),
            senior_id=uuid.uuid4(),
            booked_by_user_id=uuid.uuid4(),
            service_id=uuid.uuid4(),
            booking_type="hourly",
            start_datetime=datetime.now(timezone.utc),
            end_datetime=datetime.now(timezone.utc) + timedelta(hours=1),
            total_hours=1.0,
            hourly_rate_agreed=200.0,
            total_amount=200.0,
            payment_status="unpaid",
            status="confirmed"
        )
        payment = Payment(
            id=uuid.uuid4(),
            user_id=uuid.uuid4(),
            booking_id=booking.id,
            amount=200.0,
            status="pending"
        )
        def exec_mock(stmt):
            res = MagicMock()
            sql_str = str(stmt)
            if "payments" in sql_str:
                res.scalars().first.return_value = payment
            elif "bookings" in sql_str:
                res.scalars().first.return_value = booking
            elif "caregiver_profiles" in sql_str:
                res.scalars().first.return_value = None
            return res
        mock_db.execute.side_effect = exec_mock

        # Random user with senior role attempts to confirm payment receipt
        with pytest.raises(HTTPException) as exc:
            await PaymentService.confirm_payment(
                mock_db, payment.id, PaymentConfirmRequest(payment_method="cash"),
                {"sub": str(uuid.uuid4()), "role": "senior"}
            )
        assert exc.value.status_code == 403


# ==============================================================================
# 9. DOCTOR DIRECTORY ADMIN CONTROLS TESTS
# ==============================================================================

class TestDoctorDirectoryAdminControls:
    @pytest.mark.asyncio
    async def test_admin_toggle_doctor_verification_and_active(self):
        mock_db = AsyncMock()
        mock_db.add = MagicMock()
        doc_id = uuid.uuid4()
        doctor = DoctorProfile(
            id=doc_id,
            user_id=uuid.uuid4(),
            full_name="Dr. Alok Verma",
            specialization="Cardiology",
            medical_license_number="CARD-1002",
            qualifications="MBBS, MD",
            consultation_fee=700.0,
            is_verified=False,
            is_active=True
        )
        mock_res = MagicMock()
        mock_res.scalars().first.return_value = doctor
        mock_db.execute.return_value = mock_res

        # Admin verifies doctor
        verified_doc = await DoctorDirectoryService.admin_toggle_doctor_verification(mock_db, doc_id, True)
        assert verified_doc.is_verified is True

        # Admin deactivates doctor
        deactivated_doc = await DoctorDirectoryService.admin_toggle_doctor_active(mock_db, doc_id, False)
        assert deactivated_doc.is_active is False
