import hashlib
import re
import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional, Tuple
from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import (
    create_access_token, create_refresh_token, hash_password, verify_password
)
from app.models.biometrics import Device, LoginSession, RefreshToken
from app.models.payments import AuditLog
from app.models.users import (
    CaregiverProfile, DoctorProfile, FamilyProfile, SeniorProfile, User, UserConsent
)
from app.schemas.auth import (
    CaregiverRegisterRequest, DoctorRegisterRequest, FamilyRegisterRequest, LoginRequest,
    SeniorRegisterRequest, TokenResponse, UserRegisterRequest
)


def _normalize_email(email: Optional[str]) -> Optional[str]:
    """Return trimmed lowercase email or None if blank."""
    if not email:
        return None
    cleaned = email.strip().lower()
    return cleaned or None


def _user_profile_options():
    """Eager-load user role profiles for async sessions."""
    return (
        selectinload(User.senior_profile),
        selectinload(User.family_profile),
        selectinload(User.caregiver_profile),
        selectinload(User.doctor_profile),
    )


class AuthService:
    """
    Production-grade Authentication Service implementing:
    - Argon2id password hashing
    - Unique login identifier lookups
    - JWT access & rotating refresh tokens
    - Audit & login session logging
    - Multi-role profile bootstrapping
    """

    @staticmethod
    async def _ensure_unique_user(
        db: AsyncSession,
        phone_number: str,
        email_clean: Optional[str],
    ) -> None:
        stmt_phone = select(User).where(User.phone_number == phone_number)
        if (await db.execute(stmt_phone)).scalars().first():
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="A user with this mobile number is already registered"
            )

        if email_clean:
            stmt_email = select(User).where(func.lower(User.email) == email_clean)
            if (await db.execute(stmt_email)).scalars().first():
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="A user with this email address is already registered"
                )

    @staticmethod
    def _record_login_session(
        db: AsyncSession,
        user_id: uuid.UUID,
        *,
        is_successful: bool,
        auth_method: str = "password",
        ip_address: Optional[str] = None,
        user_agent: Optional[str] = None,
        failure_reason: Optional[str] = None,
    ) -> None:
        session_entry = LoginSession(
            user_id=user_id,
            auth_method=auth_method,
            ip_address=ip_address,
            user_agent=user_agent,
            is_successful=is_successful,
            failure_reason=failure_reason,
        )
        db.add(session_entry)

    @staticmethod
    async def get_user_by_identifier(db: AsyncSession, identifier: str) -> Optional[User]:
        """Find user by email or phone number using indexed columns and eager-loaded profiles."""
        clean_id = identifier.strip()
        email_id = clean_id.lower()
        if "@" in clean_id:
            condition = func.lower(User.email) == email_id
        else:
            norm_phone = re.sub(r"[^\d+]", "", clean_id)
            digits_only = re.sub(r"\D", "", clean_id)
            phone_candidates = {c for c in (clean_id, norm_phone, digits_only) if c}
            if len(digits_only) == 10:
                phone_candidates.update({f"+91{digits_only}", f"91{digits_only}", f"0{digits_only}"})
            elif len(digits_only) == 11 and digits_only.startswith("0"):
                tail10 = digits_only[1:]
                phone_candidates.update({tail10, f"+91{tail10}", f"91{tail10}"})
            elif len(digits_only) == 12 and digits_only.startswith("91"):
                tail10 = digits_only[2:]
                phone_candidates.update({f"+{digits_only}", tail10, f"0{tail10}"})
            elif digits_only and not norm_phone.startswith("+"):
                phone_candidates.add(f"+{digits_only}")
            condition = or_(
                User.phone_number.in_(list(phone_candidates)),
                func.lower(User.email) == email_id,
            )
        stmt = (
            select(User)
            .options(*_user_profile_options())
            .where(condition)
        )
        result = await db.execute(stmt)
        return result.scalars().first()

    @classmethod
    async def register_user(
        cls,
        db: AsyncSession,
        payload: UserRegisterRequest,
        ip_address: Optional[str] = None
    ) -> User:
        """Register a user across any persona role."""
        email_clean = _normalize_email(payload.email)
        await cls._ensure_unique_user(db, payload.phone_number, email_clean)

        hashed_pw = hash_password(payload.password) if payload.password else None

        user = User(
            phone_number=payload.phone_number,
            email=email_clean,
            hashed_password=hashed_pw,
            role=payload.role,
            is_active=True,
            is_verified=False
        )
        db.add(user)
        await db.flush()

        # Create corresponding persona profile
        if payload.role == "senior":
            senior_profile = SeniorProfile(
                user_id=user.id,
                full_name=payload.full_name,
                preferred_name="दादाजी",
                date_of_birth=datetime(1950, 1, 1).date(),
                gender="other",
                address="Not Specified",
                city="Delhi",
                postal_code="110001",
                primary_language="hi"
            )
            db.add(senior_profile)
        elif payload.role == "family":
            family_profile = FamilyProfile(
                user_id=user.id,
                full_name=payload.full_name,
                relationship_description="Family Member"
            )
            db.add(family_profile)
        elif payload.role == "caregiver":
            caregiver_profile = CaregiverProfile(
                user_id=user.id,
                full_name=payload.full_name,
                gender="other",
                hourly_rate=250.00,
                service_city="Delhi"
            )
            db.add(caregiver_profile)

        # Log security event
        audit = AuditLog(
            actor_user_id=user.id,
            target_entity_type="user",
            target_entity_id=user.id,
            action="REGISTER",
            ip_address=ip_address,
            details_json={"role": user.role, "phone": user.phone_number}
        )
        db.add(audit)

        await db.commit()
        await db.refresh(user)
        return user

    @classmethod
    async def register_senior(
        cls,
        db: AsyncSession,
        payload: SeniorRegisterRequest,
        ip_address: Optional[str] = None
    ) -> Tuple[User, SeniorProfile]:
        """Register a senior citizen with full profile details."""
        email_clean = _normalize_email(payload.email)
        await cls._ensure_unique_user(db, payload.phone_number, email_clean)

        hashed_pw = hash_password(payload.password) if payload.password else None

        user = User(
            phone_number=payload.phone_number,
            email=email_clean,
            hashed_password=hashed_pw,
            role="senior",
            is_active=True,
            is_verified=False
        )
        db.add(user)
        await db.flush()

        dob = payload.date_of_birth or datetime(1950, 1, 1).date()
        profile = SeniorProfile(
            user_id=user.id,
            full_name=payload.full_name,
            preferred_name=payload.preferred_name or "दादाजी",
            date_of_birth=dob,
            gender=payload.gender or "other",
            blood_group=payload.blood_group,
            address=payload.address or "Not Specified",
            city=payload.city or "Delhi",
            postal_code=payload.postal_code or "110001",
            primary_language=payload.primary_language or "hi",
            emergency_notes=payload.emergency_notes
        )
        db.add(profile)

        # Audit assisted registration if applicable
        audit_details = {"assisted_by": str(payload.assisted_by_user_id)} if payload.assisted_by_user_id else {}
        audit = AuditLog(
            actor_user_id=payload.assisted_by_user_id or user.id,
            target_entity_type="senior_profile",
            target_entity_id=user.id,
            action="REGISTER_SENIOR",
            ip_address=ip_address,
            details_json=audit_details
        )
        db.add(audit)

        await db.commit()
        await db.refresh(user)
        await db.refresh(profile)
        return user, profile

    @classmethod
    async def register_family(
        cls,
        db: AsyncSession,
        payload: FamilyRegisterRequest,
        ip_address: Optional[str] = None
    ) -> Tuple[User, FamilyProfile]:
        """Register a remote family member."""
        email_clean = _normalize_email(payload.email)
        await cls._ensure_unique_user(db, payload.phone_number, email_clean)

        hashed_pw = hash_password(payload.password)
        user = User(
            phone_number=payload.phone_number,
            email=email_clean,
            hashed_password=hashed_pw,
            role="family",
            is_active=True,
            is_verified=False
        )
        db.add(user)
        await db.flush()

        profile = FamilyProfile(
            user_id=user.id,
            full_name=payload.full_name,
            alternate_phone=payload.alternate_phone,
            relationship_description=payload.relationship_type or "Family Member"
        )
        db.add(profile)

        audit = AuditLog(
            actor_user_id=user.id,
            target_entity_type="family_profile",
            target_entity_id=user.id,
            action="REGISTER_FAMILY",
            ip_address=ip_address,
            details_json={"relationship": payload.relationship_type}
        )
        db.add(audit)

        await db.commit()
        await db.refresh(user)
        await db.refresh(profile)
        return user, profile

    @classmethod
    async def register_caregiver(
        cls,
        db: AsyncSession,
        payload: CaregiverRegisterRequest,
        ip_address: Optional[str] = None
    ) -> Tuple[User, CaregiverProfile]:
        """Register a professional in-home caregiver / caretaker."""
        email_clean = _normalize_email(payload.email)
        await cls._ensure_unique_user(db, payload.phone_number, email_clean)

        hashed_pw = hash_password(payload.password)
        user = User(
            phone_number=payload.phone_number,
            email=email_clean,
            hashed_password=hashed_pw,
            role="caregiver",
            is_active=True,
            is_verified=False
        )
        db.add(user)
        await db.flush()

        profile = CaregiverProfile(
            user_id=user.id,
            full_name=payload.full_name,
            gender=payload.gender or "other",
            hourly_rate=payload.hourly_rate or 250.0,
            service_city=payload.service_city or "Delhi NCR",
            experience_years=payload.experience_years or 1,
            bio=payload.bio or "Certified elder care specialist"
        )
        db.add(profile)

        audit = AuditLog(
            actor_user_id=user.id,
            target_entity_type="caregiver_profile",
            target_entity_id=user.id,
            action="REGISTER_CAREGIVER",
            ip_address=ip_address,
            details_json={"city": payload.service_city, "rate": payload.hourly_rate}
        )
        db.add(audit)

        await db.commit()
        await db.refresh(user)
        await db.refresh(profile)
        return user, profile

    @classmethod
    async def register_doctor(
        cls, db: AsyncSession, payload: DoctorRegisterRequest, ip_address: Optional[str] = None
    ) -> Tuple[User, DoctorProfile]:
        """Register a Doctor account with verified profile metadata."""
        norm_email = _normalize_email(payload.email)
        await cls._ensure_unique_user(db, payload.phone_number, norm_email)

        existing_lic = await db.execute(
            select(DoctorProfile).where(DoctorProfile.medical_license_number == payload.medical_license_number.strip())
        )
        if existing_lic.scalars().first():
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Medical license number is already registered",
            )

        user = User(
            phone_number=payload.phone_number,
            email=norm_email,
            hashed_password=hash_password(payload.password),
            role="doctor",
            is_active=True,
            is_verified=False,
        )
        db.add(user)
        await db.flush()

        profile = DoctorProfile(
            user_id=user.id,
            full_name=payload.full_name,
            specialization=payload.specialization,
            medical_license_number=payload.medical_license_number.strip(),
            qualifications=payload.qualifications,
            hospital_affiliation=payload.hospital_affiliation,
            consultation_fee=payload.consultation_fee,
            clinic_address=payload.clinic_address,
            clinic_city=payload.clinic_city,
            clinic_locality=payload.clinic_locality,
            contact_phone=payload.phone_number,
            available_days=payload.available_days,
            available_hours=payload.available_hours,
            is_verified=False,
            is_active=True,
        )
        db.add(profile)
        db.add(
            AuditLog(
                actor_user_id=user.id,
                target_entity_type="doctor_profile",
                target_entity_id=user.id,
                action="REGISTER_DOCTOR",
                ip_address=ip_address,
                details_json={"specialization": payload.specialization, "city": payload.clinic_city},
            )
        )
        await db.commit()
        await db.refresh(user)
        await db.refresh(profile)
        return user, profile

    @classmethod
    async def authenticate(
        cls,
        db: AsyncSession,
        identifier: str,
        password: str,
        expected_role: Optional[str] = None,
        ip_address: Optional[str] = None,
        user_agent: Optional[str] = None,
    ) -> User:
        """Authenticate user with Argon2id verification and persist LoginSession."""
        user = await cls.get_user_by_identifier(db, identifier)
        if not user:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid login credentials",
                headers={"WWW-Authenticate": "Bearer"}
            )

        if not user.is_active:
            cls._record_login_session(
                db, user.id, is_successful=False,
                ip_address=ip_address, user_agent=user_agent,
                failure_reason="account_inactive"
            )
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Account is inactive or disabled. Please contact support."
            )

        if expected_role and user.role != expected_role:
            cls._record_login_session(
                db, user.id, is_successful=False,
                ip_address=ip_address, user_agent=user_agent,
                failure_reason="role_mismatch"
            )
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"This account is registered as '{user.role}', not '{expected_role}'."
            )

        if not user.hashed_password:
            cls._record_login_session(
                db, user.id, is_successful=False,
                ip_address=ip_address, user_agent=user_agent,
                failure_reason="password_not_configured"
            )
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="This account does not have a password configured. Please use biometric face login."
            )

        if not verify_password(password, user.hashed_password):
            cls._record_login_session(
                db, user.id, is_successful=False,
                ip_address=ip_address, user_agent=user_agent,
                failure_reason="bad_password"
            )
            audit = AuditLog(
                actor_user_id=user.id,
                target_entity_type="user",
                target_entity_id=user.id,
                action="LOGIN_FAILED",
                ip_address=ip_address,
                details_json={"reason": "bad_password"}
            )
            db.add(audit)
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid login credentials",
                headers={"WWW-Authenticate": "Bearer"}
            )

        # Persist successful login session & audit log
        cls._record_login_session(
            db, user.id, is_successful=True,
            ip_address=ip_address, user_agent=user_agent
        )
        audit = AuditLog(
            actor_user_id=user.id,
            target_entity_type="user",
            target_entity_id=user.id,
            action="LOGIN_SUCCESS",
            ip_address=ip_address,
            details_json={"method": "password"}
        )
        db.add(audit)
        await db.commit()
        return user

    @classmethod
    async def create_tokens(
        cls,
        db: AsyncSession,
        user: User,
        device_uuid: str = "default-device",
        platform: str = "android"
    ) -> TokenResponse:
        """Issue access JWT and store hashed rotating refresh token."""
        clean_platform = platform if platform in ("android", "ios", "web") else "android"
        # Ensure device record exists with accurate platform
        stmt_dev = select(Device).where(Device.user_id == user.id, Device.device_uuid == device_uuid)
        device = (await db.execute(stmt_dev)).scalars().first()
        if not device:
            device = Device(
                user_id=user.id,
                device_uuid=device_uuid,
                platform=clean_platform
            )
            db.add(device)
            await db.flush()
        else:
            device.platform = clean_platform
            device.last_active_at = datetime.now(timezone.utc).replace(tzinfo=None)

        # Generate Access Token
        access_token = create_access_token(
            subject=str(user.id),
            role=user.role
        )

        # Generate Refresh Token (7 days)
        raw_refresh, token_hash = create_refresh_token(str(user.id), device_uuid)
        expires_at = datetime.now(timezone.utc) + timedelta(days=settings.REFRESH_TOKEN_EXPIRE_DAYS)

        refresh_record = RefreshToken(
            user_id=user.id,
            device_id=device.id,
            token_hash=token_hash,
            expires_at=expires_at,
            is_revoked=False
        )
        db.add(refresh_record)
        await db.commit()

        # Resolve display name from eagerly loaded role profile
        profile_map = {
            "senior": user.senior_profile,
            "family": user.family_profile,
            "caregiver": user.caregiver_profile,
            "doctor": user.doctor_profile,
        }
        role_profile = profile_map.get(user.role)
        display_name = role_profile.full_name if role_profile and getattr(role_profile, "full_name", None) else user.phone_number

        return TokenResponse(
            access_token=access_token,
            refresh_token=raw_refresh,
            token_type="bearer",
            expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
            user={
                "id": str(user.id),
                "fullName": display_name,
                "email": user.email,
                "phoneNumber": user.phone_number,
                "role": user.role
            }
        )

    @classmethod
    async def rotate_refresh_token(
        cls,
        db: AsyncSession,
        raw_refresh_token: str,
        device_uuid: str = "default-device",
        platform: str = "android"
    ) -> TokenResponse:
        """Rotate a refresh token, invalidating the old token and generating a new pair."""
        token_hash = hashlib.sha256(raw_refresh_token.encode("utf-8")).hexdigest()
        stmt = select(RefreshToken).where(RefreshToken.token_hash == token_hash)
        record = (await db.execute(stmt)).scalars().first()

        now = datetime.now(timezone.utc)
        if not record or record.is_revoked or record.expires_at < now:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Refresh token is invalid, expired, or has already been revoked",
                headers={"WWW-Authenticate": "Bearer"}
            )

        # Revoke old token
        record.is_revoked = True

        # Load user with eager-loaded role profiles
        stmt_user = (
            select(User)
            .options(*_user_profile_options())
            .where(User.id == record.user_id)
        )
        user = (await db.execute(stmt_user)).scalars().first()
        if not user or not user.is_active:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="User account is no longer active"
            )

        await db.commit()
        # Create fresh token pair
        return await cls.create_tokens(db, user, device_uuid, platform=platform)

    @classmethod
    async def logout(
        cls,
        db: AsyncSession,
        user_id: uuid.UUID,
        raw_refresh_token: Optional[str] = None
    ) -> None:
        """Revoke refresh token and log out user."""
        if raw_refresh_token:
            token_hash = hashlib.sha256(raw_refresh_token.encode("utf-8")).hexdigest()
            stmt = select(RefreshToken).where(RefreshToken.token_hash == token_hash)
            record = (await db.execute(stmt)).scalars().first()
            if record:
                record.is_revoked = True

        audit = AuditLog(
            actor_user_id=user_id,
            target_entity_type="user",
            target_entity_id=user_id,
            action="LOGOUT"
        )
        db.add(audit)
        await db.commit()

    @classmethod
    async def request_password_reset(
        cls,
        db: AsyncSession,
        identifier: str,
        ip_address: Optional[str] = None,
    ) -> None:
        """
        Generates a single-use SHA-256 hashed password reset token (15-min TTL)
        persisted in audit_logs. Non-enumerating when account does not exist.
        """
        user = await cls.get_user_by_identifier(db, identifier)
        if not user or not user.is_active:
            return

        raw_token = f"{secrets.randbelow(900000) + 100000}"
        token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        expires_at = (datetime.now(timezone.utc) + timedelta(minutes=15)).isoformat()
        audit = AuditLog(
            actor_user_id=user.id,
            target_entity_type="password_reset",
            target_entity_id=user.id,
            action="PASSWORD_RESET_REQUEST",
            ip_address=ip_address,
            details_json={
                "token_hash": token_hash,
                "expires_at": expires_at,
                "used": False,
            },
        )
        db.add(audit)
        await db.commit()

    @classmethod
    async def confirm_password_reset(
        cls,
        db: AsyncSession,
        identifier: str,
        reset_token: str,
        new_password: str,
        ip_address: Optional[str] = None,
    ) -> None:
        """
        Verifies a single-use password reset token, updates password with Argon2id,
        marks the reset request used, and revokes active refresh tokens.
        """
        user = await cls.get_user_by_identifier(db, identifier)
        if not user or not user.is_active:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid or expired password reset request",
            )

        res = await db.execute(
            select(AuditLog)
            .where(
                AuditLog.target_entity_type == "password_reset",
                AuditLog.target_entity_id == user.id,
                AuditLog.action == "PASSWORD_RESET_REQUEST",
            )
            .order_by(AuditLog.created_at.desc())
            .limit(5)
        )
        requests = res.scalars().all()
        provided_hash = hashlib.sha256(reset_token.strip().encode("utf-8")).hexdigest()
        now = datetime.now(timezone.utc)
        matched_log: Optional[AuditLog] = None
        for req_log in requests:
            details = dict(req_log.details_json or {})
            if details.get("used"):
                continue
            exp_str = details.get("expires_at")
            if not exp_str:
                continue
            try:
                exp_dt = datetime.fromisoformat(exp_str)
            except ValueError:
                continue
            if exp_dt >= now and secrets.compare_digest(details.get("token_hash", ""), provided_hash):
                matched_log = req_log
                break

        if not matched_log:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid or expired password reset code",
            )

        updated_details = dict(matched_log.details_json or {})
        updated_details["used"] = True
        updated_details["used_at"] = now.isoformat()
        matched_log.details_json = updated_details

        user.hashed_password = hash_password(new_password)

        # Revoke existing refresh tokens after password reset
        rt_res = await db.execute(
            select(RefreshToken).where(RefreshToken.user_id == user.id, RefreshToken.is_revoked == False)
        )
        for rt in rt_res.scalars().all():
            rt.is_revoked = True

        db.add(
            AuditLog(
                actor_user_id=user.id,
                target_entity_type="user",
                target_entity_id=user.id,
                action="PASSWORD_RESET_COMPLETED",
                ip_address=ip_address,
            )
        )
        await db.commit()
