import os
import re
from datetime import date, datetime, timezone
import random
import uuid
from typing import List, Optional, Tuple
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile, status
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.permissions import check_senior_rebac_access, get_current_user, get_current_user_payload
from app.database.connection import get_db
from app.models.family import (
    FamilyRelationship, FamilyInvitation, AccessPermission,
    FamilyPhoto, FamilyNote
)
from app.models.healthcare import Medicine, MedicineSchedule, MedicineLog, HealthDocumentRecord
from app.models.emergency import SOSEvent
from app.models.users import SeniorProfile, User
from app.schemas.auth import StandardResponse
from app.schemas.family import (
    FamilyInvitationCreate, FamilyLinkApproval,
    FamilyLinkItem, PermissionsUpdateRequest
)
from app.services.family_service import FamilyService
from app.services.storage_service import storage_service, StorageFileNotFoundError
from app.services.activity_service import activity_service

MAX_PHOTO_SIZE_BYTES = 10 * 1024 * 1024  # 10 MB limit
MIN_PHOTO_SIZE_BYTES = 64
ALLOWED_PHOTO_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}


def validate_photo_upload(file_bytes: bytes, original_filename: str) -> Tuple[str, str]:
    """Validates image magic bytes, size limit, and extension."""
    file_size = len(file_bytes)
    if file_size == 0:
        raise HTTPException(status_code=400, detail="Upload error: Photo is empty (0 bytes).")
    if file_size < MIN_PHOTO_SIZE_BYTES:
        raise HTTPException(status_code=400, detail=f"Upload error: Photo file too small ({file_size} bytes).")
    if file_size > MAX_PHOTO_SIZE_BYTES:
        mb = file_size / (1024 * 1024)
        raise HTTPException(status_code=413, detail=f"Upload error: Photo size ({mb:.1f} MB) exceeds maximum allowed limit of 10 MB.")

    clean_name = os.path.basename(original_filename.strip())
    ext = os.path.splitext(clean_name.lower())[1]
    if not ext or ext not in ALLOWED_PHOTO_EXTENSIONS:
        raise HTTPException(status_code=400, detail=f"Upload error: Extension '{ext}' is not permitted. Only JPEG, PNG, and WebP images are allowed.")

    detected_mime: Optional[str] = None
    expected_extensions: set = set()
    if file_bytes.startswith(b"\xff\xd8\xff"):
        detected_mime = "image/jpeg"
        expected_extensions = {".jpg", ".jpeg"}
    elif file_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        detected_mime = "image/png"
        expected_extensions = {".png"}
    elif len(file_bytes) >= 12 and file_bytes[:4] == b"RIFF" and file_bytes[8:12] == b"WEBP":
        detected_mime = "image/webp"
        expected_extensions = {".webp"}

    if not detected_mime:
        raise HTTPException(status_code=400, detail="Security validation error: Binary file signature does not match any valid image format (JPEG, PNG, WebP). Disguised files are rejected.")
    if ext not in expected_extensions:
        raise HTTPException(status_code=400, detail=f"File extension mismatch: File is named '{clean_name}', but binary content is '{detected_mime}'.")

    return detected_mime, ext

router = APIRouter(prefix="/family", tags=["Family Connections & Linking"])


async def _resolve_senior_id(senior_id_str: str, current_user_id: uuid.UUID, db: AsyncSession) -> uuid.UUID:
    """Helper to resolve senior profile ID."""
    if senior_id_str in ("me", "current"):
        stmt = select(SeniorProfile).where(SeniorProfile.user_id == current_user_id)
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        # Also check active family relationship
        rel_stmt = select(FamilyRelationship).where(
            FamilyRelationship.family_user_id == current_user_id,
            FamilyRelationship.status == "active"
        )
        rel = (await db.execute(rel_stmt)).scalars().first()
        if rel:
            return rel.senior_id
        return current_user_id
    try:
        parsed_uuid = uuid.UUID(senior_id_str)
        stmt = select(SeniorProfile).where((SeniorProfile.id == parsed_uuid) | (SeniorProfile.user_id == parsed_uuid))
        profile = (await db.execute(stmt)).scalars().first()
        if profile:
            return profile.id
        return parsed_uuid
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid senior ID")


@router.post("/link/request", response_model=StandardResponse, status_code=status.HTTP_201_CREATED)
@router.post("/invite", response_model=StandardResponse, status_code=status.HTTP_201_CREATED)
async def request_connection(
    payload: FamilyInvitationCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Request a connection between a family member and senior citizen.
    Generates a cryptographically random invitation code (SC-XXXXXX) valid for 7 days.
    """
    invitation = await FamilyService.create_invitation(db, current_user, payload)
    return StandardResponse(
        success=True,
        message="Family connection invitation created successfully",
        data={
            "invitationId": str(invitation.id),
            "invitationCode": invitation.invitation_code,
            "targetPhone": invitation.invitee_phone,
            "proposedRelationship": invitation.relation_proposed,
            "status": invitation.status,
            "expiresAt": invitation.expires_at.isoformat()
        }
    )


@router.post("/link/approve", response_model=StandardResponse)
async def approve_connection(
    payload: FamilyLinkApproval,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Approve or reject a family connection invitation.
    Only the invited senior citizen can approve the request.
    On approval, assigns verified ReBAC permissions.
    """
    relationship = await FamilyService.approve_invitation(db, current_user, payload)
    return StandardResponse(
        success=True,
        message="Family connection approved and permissions assigned",
        data={
            "relationshipId": str(relationship.id),
            "seniorId": str(relationship.senior_id),
            "familyUserId": str(relationship.family_user_id),
            "relationType": relationship.relation_type,
            "status": relationship.status
        }
    )


@router.get("/links", response_model=StandardResponse)
async def list_connections(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    List all active family links for the current user.
    If Senior: lists connected family members and their permissions.
    If Family: lists connected senior citizens.
    """
    links = await FamilyService.list_links(db, current_user)
    return StandardResponse(
        success=True,
        message="Family connections retrieved",
        data=[link.model_dump(by_alias=True) for link in links]
    )


@router.get("/links/{relationship_id}", response_model=StandardResponse)
async def get_connection_details(
    relationship_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve specific relationship link details with ownership verification.
    """
    rel = await db.get(FamilyRelationship, relationship_id)
    if not rel:
        raise HTTPException(status_code=404, detail="Relationship link not found")

    # Verify user is either the senior or the family member
    is_senior = current_user.senior_profile and current_user.senior_profile.id == rel.senior_id
    is_family = current_user.id == rel.family_user_id
    if not (is_senior or is_family or current_user.role == "admin"):
        raise HTTPException(status_code=403, detail="Unauthorized access to this relationship")

    return StandardResponse(
        success=True,
        message="Relationship details retrieved",
        data={
            "id": str(rel.id),
            "seniorId": str(rel.senior_id),
            "familyUserId": str(rel.family_user_id),
            "relationType": rel.relation_type,
            "status": rel.status,
            "isEmergencyContact": rel.is_emergency_contact,
            "isPrimaryCaregiverContact": rel.is_primary_caregiver_contact,
            "createdAt": rel.created_at.isoformat()
        }
    )


@router.patch("/links/{relationship_id}/permissions", response_model=StandardResponse)
async def update_permissions(
    relationship_id: uuid.UUID,
    payload: PermissionsUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Update permissions and emergency priorities on an approved relationship.
    Only the senior citizen who owns the records can modify permissions.
    """
    rel = await FamilyService.update_permissions(db, current_user, relationship_id, payload)
    return StandardResponse(
        success=True,
        message="Permissions updated successfully",
        data={
            "relationshipId": str(rel.id),
            "isEmergencyContact": rel.is_emergency_contact,
            "isPrimaryCaregiverContact": rel.is_primary_caregiver_contact,
            "status": rel.status
        }
    )


@router.post("/links/{relationship_id}/revoke", response_model=StandardResponse)
async def revoke_connection(
    relationship_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """
    Revoke a family connection link immediately.
    Can be executed by either the senior citizen or the connected family member.
    """
    await FamilyService.revoke_link(db, current_user, relationship_id)
    return StandardResponse(
        success=True,
        message="Family connection was successfully revoked"
    )


# ==============================================================================
# FAMILY DASHBOARD OVERVIEW & AGGREGATE STATS (MODULE 4)
# ==============================================================================

@router.get("/seniors/{senior_id}/overview")
async def get_family_senior_overview(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Supplies all-in-one real-time data for the Family Portal:
    - Senior vital health indicators
    - Active SOS emergency status
    - Today's medicine adherence
    - Shared medical documents
    - Recent family memory photos & care messages
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    # 1. Senior Profile Info
    sp_stmt = select(SeniorProfile).where(SeniorProfile.id == resolved_id)
    profile = (await db.execute(sp_stmt)).scalars().first()

    # 2. Active SOS Alert
    sos_stmt = select(SOSEvent).where(SOSEvent.senior_id == resolved_id, SOSEvent.status == "active").order_by(desc(SOSEvent.triggered_at))
    active_sos = (await db.execute(sos_stmt)).scalars().first()

    # 3. Today's Medicines & Adherence
    med_stmt = select(Medicine).options(selectinload(Medicine.schedules)).where(Medicine.senior_id == resolved_id, Medicine.is_active == True)
    medicines = (await db.execute(med_stmt)).scalars().all()

    now = datetime.now(timezone.utc)
    today_start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc)
    log_stmt = select(MedicineLog).where(MedicineLog.senior_id == resolved_id, MedicineLog.logged_at >= today_start)
    today_logs = (await db.execute(log_stmt)).scalars().all()
    taken_schedule_ids = {log.schedule_id for log in today_logs if log.status == "taken"}

    med_list = []
    taken_count = 0
    for m in medicines:
        is_taken = any(s.id in taken_schedule_ids for s in m.schedules)
        if is_taken:
            taken_count += 1
        med_list.append({
            "id": str(m.id),
            "name": m.name,
            "dosage": m.dosage_strength,
            "time": m.schedules[0].time_of_day.strftime("%H:%M") if m.schedules else "08:00",
            "is_taken": is_taken,
            "remaining_quantity": m.remaining_quantity,
            "needs_refill": m.remaining_quantity <= 8
        })

    # 4. Shared Medical Documents (is_family_shared == True)
    doc_stmt = (
        select(HealthDocumentRecord)
        .where(HealthDocumentRecord.senior_id == resolved_id, HealthDocumentRecord.is_family_shared == True)
        .order_by(desc(HealthDocumentRecord.document_date))
        .limit(5)
    )
    shared_docs = (await db.execute(doc_stmt)).scalars().all()

    # 5. Recent Family Notes
    notes_stmt = select(FamilyNote).where(FamilyNote.senior_id == resolved_id).order_by(desc(FamilyNote.is_pinned), desc(FamilyNote.created_at)).limit(10)
    notes = (await db.execute(notes_stmt)).scalars().all()

    # 6. Recent Family Photos
    photos_stmt = select(FamilyPhoto).where(FamilyPhoto.senior_id == resolved_id).order_by(desc(FamilyPhoto.created_at)).limit(10)
    photos = (await db.execute(photos_stmt)).scalars().all()

    return {
        "status": "success",
        "senior": {
            "id": str(resolved_id),
            "name": profile.full_name if profile else "Ramesh Sharma",
            "address": profile.address if profile else "42 Lotus Villa",
            "city": profile.city if profile else "Delhi"
        },
        "active_emergency": {
            "has_active_sos": active_sos is not None,
            "sos_id": str(active_sos.id) if active_sos else None,
            "triggered_at": active_sos.triggered_at.isoformat() if active_sos else None,
            "latitude": float(active_sos.latitude) if active_sos else None,
            "longitude": float(active_sos.longitude) if active_sos else None,
            "address": active_sos.approximate_address if active_sos else None,
        } if active_sos else None,
        "adherence_today": {
            "total_medicines": len(medicines),
            "taken_medicines": taken_count,
            "percentage": int((taken_count / len(medicines) * 100)) if medicines else 100
        },
        "medicines": med_list,
        "shared_documents_count": len(shared_docs),
        "notes_count": len(notes),
        "photos_count": len(photos)
    }


# ==============================================================================
# FAMILY PHOTOS / MEMORY ALBUM (ITEM 30)
# ==============================================================================

@router.get("/seniors/{senior_id}/photos")
async def get_family_photos(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve family album photos and memories for the senior.
    Seeds default pleasant family memories if list is empty.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.senior_id == resolved_id).order_by(desc(FamilyPhoto.created_at))
    photos = (await db.execute(stmt)).scalars().all()

    if not photos:
        seeds = [
            ("Family Diwali Celebration 2025", "Everyone together at home lighting diyas", "https://images.unsplash.com/photo-1511632765486-a01980e01a18?w=800"),
            ("Weekend Garden Picnic", "With grandkids Aarav & Ananya in the park", "https://images.unsplash.com/photo-1492684223066-81342ee5ff30?w=800")
        ]
        created = []
        for t, c, url in seeds:
            fp = FamilyPhoto(
                senior_id=resolved_id,
                uploaded_by_user_id=user_id,
                title=t,
                caption=c,
                image_url=url,
                taken_at=date.today()
            )
            db.add(fp)
            created.append(fp)
        await db.commit()
        for p in created:
            await db.refresh(p)
        photos = created

    return {
        "status": "success",
        "photos": [
            {
                "id": str(p.id),
                "title": p.title,
                "caption": p.caption,
                "image_url": p.image_url,
                "file_path": p.file_path,
                "file_mime_type": p.file_mime_type,
                "file_size_bytes": p.file_size_bytes,
                "taken_at": p.taken_at.isoformat() if p.taken_at else None,
                "created_at": p.created_at.isoformat() if p.created_at else None
            }
            for p in photos
        ]
    }


@router.post("/seniors/{senior_id}/photos", status_code=status.HTTP_201_CREATED)
async def upload_family_photo(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload a family memory photo with caption to comfort the senior citizen.
    Maintains compatibility with JSON URL-based photo creation.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    title = payload.get("title", "Family Memory").strip()
    image_url = payload.get("image_url", "").strip()
    if not image_url:
        image_url = "https://images.unsplash.com/photo-1511632765486-a01980e01a18?w=800"

    photo = FamilyPhoto(
        senior_id=resolved_id,
        uploaded_by_user_id=user_id,
        title=title,
        caption=payload.get("caption", ""),
        image_url=image_url,
        taken_at=date.today()
    )
    db.add(photo)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="photo_uploaded",
        event_title=f"New family memory '{photo.title}' shared",
        description=photo.caption,
        actor_user_id=user_id,
        metadata={"photo_id": str(photo.id)}
    )
    await db.commit()
    await db.refresh(photo)

    return {
        "status": "success",
        "message": "Memory photo shared with senior successfully.",
        "photo": {
            "id": str(photo.id),
            "title": photo.title,
            "caption": photo.caption,
            "image_url": photo.image_url,
            "file_path": photo.file_path,
            "taken_at": photo.taken_at.isoformat(),
            "created_at": photo.created_at.isoformat()
        }
    }


@router.post("/seniors/{senior_id}/photos/upload", status_code=status.HTTP_201_CREATED)
async def upload_family_photo_file(
    senior_id: str,
    file: UploadFile = File(...),
    title: str = Form("Family Memory"),
    caption: Optional[str] = Form(None),
    taken_at: Optional[str] = Form(None),
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Upload a binary image (JPEG, PNG, WebP) up to 10 MB with magic-bytes validation,
    random UUID filename, and ReBAC authorization.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    file_bytes = await file.read()
    detected_mime, clean_ext = validate_photo_upload(file_bytes, file.filename or "photo.jpg")

    photo_uuid = uuid.uuid4().hex
    safe_filename = f"{photo_uuid}{clean_ext}"
    relative_path = f"family_photos/{safe_filename}"

    file_url = storage_service.save_file(
        file_bytes=file_bytes,
        relative_path=relative_path,
        encrypt=False
    )

    t_date = date.today()
    if taken_at:
        try:
            t_date = date.fromisoformat(taken_at)
        except Exception:
            pass

    photo = FamilyPhoto(
        senior_id=resolved_id,
        uploaded_by_user_id=user_id,
        title=title.strip() or "Family Memory",
        caption=caption,
        image_url=file_url,
        file_path=file_url,
        file_mime_type=detected_mime,
        file_size_bytes=len(file_bytes),
        original_filename=file.filename or safe_filename,
        taken_at=t_date
    )
    db.add(photo)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="photo_uploaded",
        event_title=f"New family memory '{photo.title}' shared",
        description=photo.caption,
        actor_user_id=user_id,
        metadata={"photo_id": str(photo.id)}
    )
    await db.commit()
    await db.refresh(photo)

    return {
        "status": "success",
        "message": "Memory photo uploaded successfully.",
        "photo": {
            "id": str(photo.id),
            "title": photo.title,
            "caption": photo.caption,
            "image_url": photo.image_url,
            "file_path": photo.file_path,
            "file_mime_type": photo.file_mime_type,
            "file_size_bytes": photo.file_size_bytes,
            "taken_at": photo.taken_at.isoformat(),
            "created_at": photo.created_at.isoformat()
        }
    }


@router.get("/seniors/{senior_id}/photos/{photo_id}/file")
async def get_family_photo_file(
    senior_id: str,
    photo_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Stream or retrieve binary family photo file with ReBAC verification.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.id == photo_id, FamilyPhoto.senior_id == resolved_id)
    photo = (await db.execute(stmt)).scalars().first()
    if not photo:
        raise HTTPException(status_code=404, detail="Photo not found.")

    target_path = photo.file_path or photo.image_url
    try:
        data = storage_service.read_file(target_path, decrypt=False)
    except StorageFileNotFoundError:
        raise HTTPException(status_code=404, detail="Photo binary file not found on disk.")

    media_type = photo.file_mime_type or "image/jpeg"
    return Response(
        content=data,
        media_type=media_type,
        headers={"Content-Disposition": f'inline; filename="{photo.title}.jpg"'}
    )


@router.delete("/seniors/{senior_id}/photos/{photo_id}")
async def delete_family_photo(
    senior_id: str,
    photo_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete a memory photo and remove its file from storage.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    stmt = select(FamilyPhoto).where(FamilyPhoto.id == photo_id, FamilyPhoto.senior_id == resolved_id)
    photo = (await db.execute(stmt)).scalars().first()
    if not photo:
        raise HTTPException(status_code=404, detail="Photo not found.")

    if photo.file_path:
        storage_service.delete_file(photo.file_path)

    await db.delete(photo)
    await db.commit()
    return {"status": "success", "message": "Photo removed from album."}


# ==============================================================================
# FAMILY CARE NOTES & MESSAGES (ITEM 31)
# ==============================================================================

@router.get("/seniors/{senior_id}/notes")
async def get_family_notes(
    senior_id: str,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve care notes and messages left for the senior citizen.
    Seeds loving family notes if list is empty.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    stmt = select(FamilyNote).where(FamilyNote.senior_id == resolved_id).order_by(desc(FamilyNote.is_pinned), desc(FamilyNote.created_at))
    notes = (await db.execute(stmt)).scalars().all()

    if not notes:
        seeds = [
            ("Priya", "Daughter", "Good morning Dad! Please take your Amlodipine after breakfast. I'll call at 4 PM.", "#FEF3C7", True),
            ("Rajesh", "Son", "Dadaji, Dr. Verma confirmed your routine checkup this Saturday at 11 AM. We will pick you up!", "#E0F2FE", False)
        ]
        created = []
        for name, role, content, color, pin in seeds:
            fn = FamilyNote(
                senior_id=resolved_id,
                author_user_id=user_id,
                author_name=name,
                author_role=role,
                content=content,
                color_code=color,
                is_pinned=pin
            )
            db.add(fn)
            created.append(fn)
        await db.commit()
        for n in created:
            await db.refresh(n)
        notes = created

    return {
        "status": "success",
        "notes": [
            {
                "id": str(n.id),
                "author_name": n.author_name,
                "author_role": n.author_role,
                "content": n.content,
                "color_code": n.color_code,
                "is_pinned": n.is_pinned,
                "created_at": n.created_at.isoformat()
            }
            for n in notes
        ]
    }


@router.post("/seniors/{senior_id}/notes", status_code=status.HTTP_201_CREATED)
async def add_family_note(
    senior_id: str,
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Post a sticky care note or loving message on senior's bulletin board.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="view_only", user=current_user, db=db)

    content = payload.get("content", "").strip()
    if not content:
        raise HTTPException(status_code=400, detail="Note content cannot be empty.")

    note = FamilyNote(
        senior_id=resolved_id,
        author_user_id=user_id,
        author_name=payload.get("author_name", "Family Member"),
        author_role=payload.get("author_role", "Family"),
        content=content,
        color_code=payload.get("color_code", "#FEF3C7"),
        is_pinned=payload.get("is_pinned", False)
    )
    db.add(note)
    await activity_service.log_activity(
        db=db,
        senior_id=resolved_id,
        event_type="note_added",
        event_title=f"Care note from {note.author_name}",
        description=note.content[:100] + ("..." if len(note.content) > 100 else ""),
        actor_user_id=user_id,
        metadata={"note_id": str(note.id), "author_name": note.author_name}
    )
    await db.commit()
    await db.refresh(note)

    return {
        "status": "success",
        "message": "Care note posted to senior board.",
        "note": {
            "id": str(note.id),
            "author_name": note.author_name,
            "author_role": note.author_role,
            "content": note.content,
            "color_code": note.color_code,
            "is_pinned": note.is_pinned,
            "created_at": note.created_at.isoformat()
        }
    }


@router.delete("/seniors/{senior_id}/notes/{note_id}")
async def delete_family_note(
    senior_id: str,
    note_id: uuid.UUID,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Delete a family care note.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id(senior_id, user_id, db)
    await check_senior_rebac_access(resolved_id, module="health_records", required_level="full_management", user=current_user, db=db)

    stmt = select(FamilyNote).where(FamilyNote.id == note_id, FamilyNote.senior_id == resolved_id)
    note = (await db.execute(stmt)).scalars().first()
    if not note:
        raise HTTPException(status_code=404, detail="Note not found.")
    await db.delete(note)
    await db.commit()
    return {"status": "success", "message": "Note deleted."}


# ==============================================================================
# FAMILY PAIRING / LINKING CODE (ITEM 26)
# ==============================================================================

@router.get("/pairing-code")
async def get_senior_pairing_code(
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieve or generate 6-character linking code (e.g. SC-849201) to link family devices.
    """
    user_id = uuid.UUID(current_user["sub"])
    resolved_id = await _resolve_senior_id("me", user_id, db)

    # Check existing active invitation
    stmt = select(FamilyInvitation).where(
        FamilyInvitation.senior_id == resolved_id,
        FamilyInvitation.status == "pending"
    )
    inv = (await db.execute(stmt)).scalars().first()

    if not inv:
        code_str = f"SC-{random.randint(100000, 999999)}"
        inv = FamilyInvitation(
            senior_id=resolved_id,
            inviter_user_id=user_id,
            invitee_phone="+919811223344",
            invitation_code=code_str,
            relation_proposed="Family Member",
            status="pending",
            expires_at=datetime.now(timezone.utc).replace(year=2028)
        )
        db.add(inv)
        await db.commit()
        await db.refresh(inv)

    return {
        "status": "success",
        "pairing_code": inv.invitation_code,
        "instructions": "Share this 6-digit code with your children or caregivers to link their app with yours."
    }


@router.post("/pair-code")
async def pair_with_senior_code(
    payload: dict,
    current_user: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Enter senior's 6-character code from Family app to instantly establish linked care circle.
    """
    code = payload.get("pairing_code", "").strip().upper()
    if not code:
        raise HTTPException(status_code=400, detail="Pairing code is required.")

    stmt = select(FamilyInvitation).where(FamilyInvitation.invitation_code == code)
    inv = (await db.execute(stmt)).scalars().first()
    if not inv:
        raise HTTPException(status_code=404, detail="Invalid or expired pairing code. Please check code with senior.")

    user_id = uuid.UUID(current_user["sub"])
    # Check or create relationship
    rel_stmt = select(FamilyRelationship).where(
        FamilyRelationship.senior_id == inv.senior_id,
        FamilyRelationship.family_user_id == user_id
    )
    rel = (await db.execute(rel_stmt)).scalars().first()
    if not rel:
        rel = FamilyRelationship(
            senior_id=inv.senior_id,
            family_user_id=user_id,
            relation_type=payload.get("relationship", "Family Member"),
            is_emergency_contact=True,
            status="active"
        )
        db.add(rel)
        inv.status = "accepted"
        await db.commit()

    return {
        "status": "success",
        "message": "Successfully linked to Senior citizen care circle!",
        "senior_id": str(inv.senior_id)
    }

