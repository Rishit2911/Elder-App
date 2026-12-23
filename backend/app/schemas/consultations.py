import uuid
from datetime import datetime
from typing import Optional
from pydantic import BaseModel, ConfigDict, Field


class DoctorDirectoryResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    user_id: uuid.UUID
    full_name: str
    specialization: str
    medical_license_number: str
    qualifications: str
    hospital_affiliation: Optional[str] = None
    consultation_fee: float
    is_verified: bool
    rating_average: float
    clinic_address: Optional[str] = None
    clinic_city: Optional[str] = None
    clinic_locality: Optional[str] = None
    contact_phone: Optional[str] = None
    available_days: Optional[str] = None
    available_hours: Optional[str] = None
    is_active: bool


class DoctorSearchQuery(BaseModel):
    city: Optional[str] = None
    locality: Optional[str] = None
    specialization: Optional[str] = None
    min_rating: Optional[float] = None
    max_fee: Optional[float] = None
    page: int = Field(1, ge=1)
    limit: int = Field(20, ge=1, le=100)


class DoctorAdminCreateRequest(BaseModel):
    user_id: uuid.UUID
    full_name: str
    specialization: str
    medical_license_number: str
    qualifications: str
    hospital_affiliation: Optional[str] = None
    consultation_fee: float = Field(..., ge=0)
    clinic_address: Optional[str] = None
    clinic_city: Optional[str] = None
    clinic_locality: Optional[str] = None
    contact_phone: Optional[str] = None
    available_days: Optional[str] = None
    available_hours: Optional[str] = None
    is_verified: bool = True
    is_active: bool = True


class DoctorAppointmentCreateRequest(BaseModel):
    doctor_id: uuid.UUID
    senior_id: Optional[uuid.UUID] = None
    scheduled_time: datetime
    appointment_type: str = Field("clinic_visit", pattern="^(clinic_visit|home_visit)$")
    reason_for_consultation: str = Field(..., min_length=3, max_length=1000)


class DoctorAppointmentStatusUpdateRequest(BaseModel):
    status: str = Field(..., pattern="^(scheduled|completed|cancelled|no_show|rescheduled)$")
    scheduled_time: Optional[datetime] = None
    doctor_notes: Optional[str] = Field(None, max_length=2000)
