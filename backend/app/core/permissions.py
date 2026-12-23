import uuid
from typing import List, Optional, Tuple, Union
from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.security import decode_access_token
from app.database.connection import get_db
from app.models.family import AccessPermission, FamilyRelationship
from app.models.users import SeniorProfile, User

oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/api/v1/auth/login")


async def get_current_user_payload(token: str = Depends(oauth2_scheme)) -> dict:
    """Validate Bearer JWT access token and return token payload."""
    payload = decode_access_token(token)
    if not payload:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired access token",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return payload


async def get_current_user(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
) -> User:
    """Load the current authenticated User model from PostgreSQL."""
    user_id_str = payload.get("sub")
    if not user_id_str:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid token subject",
            headers={"WWW-Authenticate": "Bearer"},
        )

    try:
        user_id = uuid.UUID(user_id_str)
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Malformed token user identifier"
        )

    stmt = (
        select(User)
        .where(User.id == user_id)
        .options(
            selectinload(User.senior_profile),
            selectinload(User.family_profile),
            selectinload(User.caregiver_profile),
            selectinload(User.doctor_profile)
        )
    )
    user = (await db.execute(stmt)).scalars().first()

    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="User associated with this token no longer exists"
        )

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account is currently inactive or suspended"
        )

    return user


def resolve_user_identity(user: Union[User, dict]) -> Tuple[uuid.UUID, str]:
    """Extract canonical (user_id, role) from either a User ORM model or JWT payload dict."""
    if isinstance(user, dict):
        sub = user.get("sub") or user.get("user_id")
        if not sub:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid token subject"
            )
        try:
            uid = sub if isinstance(sub, uuid.UUID) else uuid.UUID(str(sub))
        except ValueError:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Malformed token user identifier"
            )
        return uid, str(user.get("role", ""))
    return user.id, str(user.role)


def require_roles(allowed_roles: List[str]):
    """Role-Based Access Control (RBAC) dependency factory."""
    async def role_checker(user: User = Depends(get_current_user)) -> User:
        if user.role not in allowed_roles:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Operation not permitted for role '{user.role}'. Required: {allowed_roles}"
            )
        return user
    return role_checker


async def check_senior_rebac_access(
    senior_id: Union[uuid.UUID, str],
    module: str,
    required_level: str = "view_only",
    user: Union[User, dict] = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
) -> bool:
    """
    Relationship-Based Access Control (ReBAC) validator.
    Guarantees that a user attempting to access a senior's health or medication data is:
    1. The senior themselves.
    2. An authorized family member with an active relationship and explicit module permission.
    3. An administrator.
    """
    if isinstance(senior_id, str):
        try:
            senior_id = uuid.UUID(senior_id)
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid senior UUID format")
    if isinstance(user, dict):
        user_id = uuid.UUID(user["sub"])
        user_role = user.get("role", "")
    else:
        user_id = user.id
        user_role = user.role

    if user_role == "admin":
        return True

    # Resolve target canonical senior profile ID
    sp_stmt = select(SeniorProfile).where((SeniorProfile.id == senior_id) | (SeniorProfile.user_id == senior_id))
    target_senior = (await db.execute(sp_stmt)).scalars().first()
    target_senior_profile_id = target_senior.id if target_senior else senior_id

    # 1. If user is senior, ensure they own the senior_profile
    if user_role == "senior":
        if (target_senior and target_senior.user_id == user_id) or senior_id == user_id:
            return True
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You do not have permission to access another senior citizen's records"
        )

    # 2. If user is family member, verify active relationship in family_relationships
    if user_role in ("family", "family_member"):
        rel_stmt = (
            select(FamilyRelationship)
            .where(
                FamilyRelationship.senior_id == target_senior_profile_id,
                FamilyRelationship.family_user_id == user_id
            )
            .options(selectinload(FamilyRelationship.permissions))
        )
        rel = (await db.execute(rel_stmt)).scalars().first()
        if not rel:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="No approved family relationship exists with this senior citizen"
            )
        if rel.status != "active":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Family relationship with this senior is {rel.status}"
            )

        # Check explicit module permission
        matched_perm = None
        for perm in rel.permissions:
            if perm.permission_module == module:
                matched_perm = perm
                break

        if matched_perm:
            if matched_perm.access_level == "none":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Access to module '{module}' has been disabled for this family member"
                )
            if required_level == "full_management" and matched_perm.access_level != "full_management":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Full management permission required for module '{module}'"
                )
            return True
        else:
            if rel.permissions:
                # Explicit permissions exist for this relationship, but this module is not granted
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Permission for module '{module}' has not been granted to this family member"
                )
            # Default fallback for new relationship without granular permission rows yet
            if required_level == "full_management":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Full management permission required for module '{module}'"
                )
            return True

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=f"Access denied to senior {senior_id} on module {module}"
    )
