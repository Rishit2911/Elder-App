import uuid
from datetime import date, datetime, time
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, ConfigDict, Field, field_validator


# ==============================================================================
# 1. CAREGIVER PROFILE SCHEMAS
# ==============================================================================

class CaregiverProfileUpdateRequest(BaseModel):
    bio: Optional[str] = None
    experience_years: Optional[int] = Field(None, ge=0, le=60)
    hourly_rate: Optional[float] = Field(None, gt=0)
    daily_rate: Optional[float] = Field(None, gt=0)
    service_city: Optional[str] = None
    service_area: Optional[str] = None
    languages: Optional[str] = None
    specializations: Optional[str] = None
    is_available_for_hire: Optional[bool] = None


class CaregiverPublicProfileResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    user_id: uuid.UUID
    full_name: str
    gender: str
    bio: Optional[str] = None
    experience_years: int
    hourly_rate: float
    daily_rate: Optional[float] = None
    verification_status: str
    police_clearance_verified: bool
    medical_training_verified: bool
    rating_average: float
    total_reviews: int
    is_available_for_hire: bool
    service_city: str
    service_area: Optional[str] = None
    languages: Optional[str] = None
    specializations: Optional[str] = None
    created_at: Optional[datetime] = None


class CaregiverSearchQuery(BaseModel):
    city: Optional[str] = None
    locality: Optional[str] = None
    service_category: Optional[str] = None
    min_rating: Optional[float] = Field(None, ge=0, le=5)
    max_hourly_rate: Optional[float] = Field(None, gt=0)
    language: Optional[str] = None
    date: Optional[date] = None
    page: int = Field(1, ge=1)
    limit: int = Field(20, ge=1, le=100)
    sort_by: Optional[str] = Field("rating", pattern="^(rating|price_asc|price_desc|experience)$")


# ==============================================================================
# 2. AVAILABILITY SCHEMAS
# ==============================================================================

class AvailabilitySlotCreate(BaseModel):
    day_of_week: int = Field(..., ge=1, le=7, description="1=Monday, 7=Sunday")
    start_time: time
    end_time: time

    @field_validator("end_time")
    def validate_times(cls, end_time, info):
        start = info.data.get("start_time")
        if start and end_time <= start:
            raise ValueError("end_time must be strictly after start_time")
        return end_time


class AvailabilitySlotResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    caregiver_id: uuid.UUID
    day_of_week: int
    start_time: time
    end_time: time
    is_active: bool


class UnavailableDateCreate(BaseModel):
    unavailable_date: date
    reason: Optional[str] = None


class UnavailableDateResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    caregiver_id: uuid.UUID
    unavailable_date: date
    reason: Optional[str] = None
    created_at: datetime


# ==============================================================================
# 3. VERIFICATION & ADMIN SCHEMAS
# ==============================================================================

class VerificationDocumentResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    caregiver_id: uuid.UUID
    document_type: str
    document_number: str
    verification_status: str
    reviewed_by_admin_id: Optional[uuid.UUID] = None
    rejection_reason: Optional[str] = None
    reviewed_at: Optional[datetime] = None
    created_at: datetime


class AdminReviewDecision(BaseModel):
    decision: str = Field(..., pattern="^(approve|reject|request_resubmission|suspend)$")
    reason: Optional[str] = None


# ==============================================================================
# 4. SERVICE CATALOG SCHEMAS
# ==============================================================================

class ServiceCreateRequest(BaseModel):
    title: str = Field(..., min_length=2, max_length=150)
    category: str = Field(..., min_length=2, max_length=50)
    description: str = Field(..., min_length=5)
    base_hourly_rate: float = Field(..., gt=0)
    icon_key: Optional[str] = None
    is_active: bool = True


class ServiceResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    title: str
    category: str
    description: str
    base_hourly_rate: float
    icon_key: Optional[str] = None
    is_active: bool


# ==============================================================================
# 5. BOOKING SCHEMAS
# ==============================================================================

class BookingCreateRequest(BaseModel):
    senior_id: Optional[uuid.UUID] = None
    caregiver_id: uuid.UUID
    service_id: uuid.UUID
    booking_type: str = Field("hourly", pattern="^(hourly|daily|weekly|monthly)$")
    start_datetime: datetime
    end_datetime: datetime
    service_address: Optional[str] = None
    special_instructions: Optional[str] = None

    @field_validator("end_datetime")
    def validate_booking_duration(cls, end_datetime, info):
        start = info.data.get("start_datetime")
        if start and end_datetime <= start:
            raise ValueError("end_datetime must be strictly after start_datetime")
        return end_datetime


class BookingActionRequest(BaseModel):
    reason: Optional[str] = None


class BookingRescheduleRequest(BaseModel):
    new_start_datetime: datetime
    new_end_datetime: datetime
    reason: Optional[str] = None

    @field_validator("new_end_datetime")
    def validate_reschedule(cls, new_end, info):
        start = info.data.get("new_start_datetime")
        if start and new_end <= start:
            raise ValueError("new_end_datetime must be strictly after new_start_datetime")
        return new_end


class BookingResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    senior_id: uuid.UUID
    booked_by_user_id: uuid.UUID
    caregiver_id: uuid.UUID
    service_id: uuid.UUID
    booking_type: str
    start_datetime: datetime
    end_datetime: datetime
    service_address: Optional[str] = None
    special_instructions: Optional[str] = None
    total_hours: float
    hourly_rate_agreed: float
    total_amount: float
    payment_status: str
    status: str
    created_at: datetime
    updated_at: datetime


class BookingStatusHistoryResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    booking_id: uuid.UUID
    previous_status: Optional[str] = None
    new_status: str
    changed_by_user_id: uuid.UUID
    reason_or_notes: Optional[str] = None
    created_at: datetime


# ==============================================================================
# 6. VISIT REPORT SCHEMAS
# ==============================================================================

class VisitCheckInRequest(BaseModel):
    latitude: Optional[float] = None
    longitude: Optional[float] = None


class VisitReportCreateRequest(BaseModel):
    check_in_time: Optional[datetime] = None
    check_out_time: Optional[datetime] = None
    activities_performed: List[str] = Field(default_factory=list)
    vital_blood_pressure: Optional[str] = Field(None, pattern=r"^\d{2,3}/\d{2,3}$")
    vital_pulse: Optional[int] = Field(None, ge=30, le=220)
    vital_sugar: Optional[float] = Field(None, ge=20.0, le=800.0)
    mood_observation: str = Field(..., min_length=2, max_length=50)
    caregiver_notes: str = Field(..., min_length=5)


class CaregiverVisitReportResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    booking_id: uuid.UUID
    caregiver_id: uuid.UUID
    senior_id: uuid.UUID
    check_in_time: datetime
    check_out_time: datetime
    check_in_latitude: Optional[float] = None
    check_in_longitude: Optional[float] = None
    activities_performed: Any
    vital_blood_pressure: Optional[str] = None
    vital_pulse: Optional[int] = None
    vital_sugar: Optional[float] = None
    mood_observation: str
    caregiver_notes: str
    report_photo_s3_key: Optional[str] = None
    created_at: datetime


# ==============================================================================
# 7. REVIEW & RATING SCHEMAS
# ==============================================================================

class ReviewCreateRequest(BaseModel):
    rating: int = Field(..., ge=1, le=5)
    review_text: Optional[str] = Field(None, max_length=1000)


class ReviewResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    reviewer_user_id: uuid.UUID
    target_type: str
    target_id: uuid.UUID
    booking_id: Optional[uuid.UUID] = None
    rating: int
    review_text: Optional[str] = None
    created_at: datetime


# ==============================================================================
# 8. DISPUTES & COMPLAINTS SCHEMAS
# ==============================================================================

class DisputeCreateRequest(BaseModel):
    booking_id: uuid.UUID
    category: str = Field(..., pattern="^(no_show|late_arrival|misconduct|poor_service|billing|other)$")
    description: str = Field(..., min_length=10, max_length=2000)


class DisputeResolveRequest(BaseModel):
    status: str = Field(..., pattern="^(under_review|resolved|rejected|closed)$")
    resolution_notes: str = Field(..., min_length=5, max_length=2000)


class DisputeResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    booking_id: uuid.UUID
    complainant_user_id: uuid.UUID
    category: str
    description: str
    status: str
    resolution_notes: Optional[str] = None
    resolved_by_admin_id: Optional[uuid.UUID] = None
    created_at: datetime
    resolved_at: Optional[datetime] = None
