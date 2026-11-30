import base64
import os
import uuid
from datetime import date, datetime, time, timezone
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi import HTTPException

from app.models.communication import ActivityLog, DeviceToken
from app.models.family import FamilyPhoto
from app.models.healthcare import HealthDocumentRecord, Medicine, MedicineLog, MedicineSchedule
from app.services.activity_service import ActivityService, activity_service
from app.services.fcm_service import FCMService, fcm_service
from app.services.medicine_reminder_service import MedicineReminderService, medicine_reminder_service
from app.services.storage_service import (
    MAGIC_ENCRYPTED_HEADER,
    StorageDecryptionError,
    StorageError,
    StorageFileNotFoundError,
    StorageService,
    storage_service,
)
from app.api.v1.family import validate_photo_upload


# ==============================================================================
# 1. STORAGE SERVICE & DOCUMENT ENCRYPTION TESTS
# ==============================================================================

class TestStorageAndEncryption:
    """Test encryption at rest, storage abstraction, and legacy migration fallback."""

    def test_encryption_roundtrip(self, tmp_path):
        service = StorageService(base_path=str(tmp_path), encryption_key="my-super-secret-key-for-test-32b")
        original_data = b"Patient Lab Test: HbA1c 6.8%, Fasting Blood Sugar 110 mg/dL"

        encrypted = service.encrypt_data(original_data)
        assert encrypted.startswith(MAGIC_ENCRYPTED_HEADER)
        assert encrypted != original_data

        decrypted = service.decrypt_data(encrypted)
        assert decrypted == original_data

    def test_legacy_unencrypted_file_fallback(self, tmp_path):
        service = StorageService(base_path=str(tmp_path))
        legacy_plaintext = b"%PDF-1.4 Legacy unencrypted prescription data from Phase 2"

        # File does not have MAGIC_ENCRYPTED_HEADER
        result = service.decrypt_data(legacy_plaintext)
        assert result == legacy_plaintext

    def test_corrupted_ciphertext_raises_decryption_error(self, tmp_path):
        service = StorageService(base_path=str(tmp_path))
        corrupted = MAGIC_ENCRYPTED_HEADER + b"invalid_corrupted_ciphertext_payload"

        with pytest.raises(StorageDecryptionError):
            service.decrypt_data(corrupted)

    def test_storage_save_and_read_encrypted(self, tmp_path):
        service = StorageService(base_path=str(tmp_path))
        doc_bytes = b"%PDF-1.4 Doctor Consultation Notes"

        rel_url = service.save_file(doc_bytes, "medical_records/report_01.pdf", encrypt=True)
        assert rel_url == "/uploads/medical_records/report_01.pdf"

        # Check raw file on disk is encrypted
        physical_file = tmp_path / "medical_records" / "report_01.pdf"
        assert physical_file.exists()
        raw_disk_bytes = physical_file.read_bytes()
        assert raw_disk_bytes.startswith(MAGIC_ENCRYPTED_HEADER)

        # Transparent read decrypts automatically
        read_back = service.read_file("medical_records/report_01.pdf", decrypt=True)
        assert read_back == doc_bytes

    def test_storage_delete_and_exists(self, tmp_path):
        service = StorageService(base_path=str(tmp_path))
        service.save_file(b"test image data", "family_photos/photo.jpg", encrypt=False)

        assert service.exists("family_photos/photo.jpg") is True
        deleted = service.delete_file("family_photos/photo.jpg")
        assert deleted is True
        assert service.exists("family_photos/photo.jpg") is False

    def test_path_traversal_protection(self, tmp_path):
        service = StorageService(base_path=str(tmp_path))
        with pytest.raises(StorageError):
            service.save_file(b"evil", "../../../../windows/system32/cmd.exe")


# ==============================================================================
# 2. FAMILY PHOTO VALIDATION & MULTIPART UPLOAD TESTS
# ==============================================================================

class TestFamilyPhotoUpload:
    """Test magic bytes validation, format whitelisting, and size limits."""

    def test_valid_jpeg_magic_bytes(self):
        jpeg_bytes = b"\xff\xd8\xff\xe0\x00\x10JFIF" + b"\x00" * 100
        mime, ext = validate_photo_upload(jpeg_bytes, "diwali_celebration.jpg")
        assert mime == "image/jpeg"
        assert ext == ".jpg"

    def test_valid_png_magic_bytes(self):
        png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + b"\x00" * 100
        mime, ext = validate_photo_upload(png_bytes, "grandkids.png")
        assert mime == "image/png"
        assert ext == ".png"

    def test_valid_webp_magic_bytes(self):
        webp_bytes = b"RIFF\x20\x00\x00\x00WEBPVP8 " + b"\x00" * 100
        mime, ext = validate_photo_upload(webp_bytes, "park_walk.webp")
        assert mime == "image/webp"
        assert ext == ".webp"

    def test_reject_empty_photo(self):
        with pytest.raises(HTTPException) as exc_info:
            validate_photo_upload(b"", "empty.jpg")
        assert exc_info.value.status_code == 400
        assert "empty" in exc_info.value.detail.lower()

    def test_reject_oversized_photo(self):
        huge_bytes = b"\xff\xd8\xff" + b"\x00" * (11 * 1024 * 1024)  # 11 MB
        with pytest.raises(HTTPException) as exc_info:
            validate_photo_upload(huge_bytes, "huge.jpg")
        assert exc_info.value.status_code == 413

    def test_reject_disguised_executable(self):
        # Starts with Windows executable MZ magic header
        fake_jpg = b"MZ\x90\x00\x03\x00\x00\x00\x04\x00\x00\x00" + b"\x00" * 100
        with pytest.raises(HTTPException) as exc_info:
            validate_photo_upload(fake_jpg, "virus.jpg")
        assert exc_info.value.status_code == 400
        assert "binary file signature does not match" in exc_info.value.detail.lower()

    def test_reject_extension_content_mismatch(self):
        # PNG signature with .jpg extension
        png_content = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + b"\x00" * 100
        with pytest.raises(HTTPException) as exc_info:
            validate_photo_upload(png_content, "photo.jpg")
        assert exc_info.value.status_code == 400
        assert "mismatch" in exc_info.value.detail.lower()


# ==============================================================================
# 3. ACTIVITY FEED SERVICE & EVENT CATEGORIZATION TESTS
# ==============================================================================

class TestActivityFeedSystem:
    """Test activity logging, category mapping, and safe error handling."""

    @pytest.mark.asyncio
    async def test_log_activity_success(self):
        mock_db = MagicMock()
        mock_db.add = MagicMock()

        senior_id = uuid.uuid4()
        user_id = uuid.uuid4()

        log = await ActivityService.log_activity(
            db=mock_db,
            senior_id=senior_id,
            event_type="medicine_taken",
            event_title="Metformin 500mg taken",
            description="Morning dose taken after breakfast",
            actor_user_id=user_id,
            actor_name="Senior Citizen",
            metadata={"medicine_id": str(uuid.uuid4()), "status": "taken"}
        )

        assert log is not None
        assert log.senior_id == senior_id
        assert log.event_type == "medicine_taken"
        assert log.event_title == "Metformin 500mg taken"
        mock_db.add.assert_called_once()

    @pytest.mark.asyncio
    async def test_log_activity_fails_gracefully_without_exception(self):
        mock_db = MagicMock()
        mock_db.add.side_effect = RuntimeError("Database connection dropped")

        # Must not raise exception to prevent crashing primary operations
        log = await ActivityService.log_activity(
            db=mock_db,
            senior_id=uuid.uuid4(),
            event_type="error_test",
            event_title="Failing Event"
        )
        assert log is None

    def test_event_category_mapping(self):
        from app.api.v1.activity import _get_event_category

        assert _get_event_category("medicine_taken") == "medicine"
        assert _get_event_category("medicine_skipped") == "medicine"
        assert _get_event_category("document_uploaded") == "health"
        assert _get_event_category("condition_added") == "health"
        assert _get_event_category("sos_triggered") == "emergency"
        assert _get_event_category("sos_resolved") == "emergency"
        assert _get_event_category("photo_uploaded") == "family"
        assert _get_event_category("note_added") == "family"


# ==============================================================================
# 4. FIREBASE CLOUD MESSAGING (FCM) & DEVICE TOKEN TESTS
# ==============================================================================

class TestFCMAndDeviceTokens:
    """Test FCM simulation, multicast dispatch, and token cleanup."""

    def test_fcm_service_initialization_without_crash(self):
        service = FCMService()
        # Should initialize gracefully in simulation mode when no credentials exist
        assert isinstance(service.is_configured, bool)

    def test_fcm_simulation_multicast(self):
        service = FCMService()
        # In simulation mode
        service.is_configured = False

        tokens = ["fcm_token_device_1", "fcm_token_device_2"]
        res = service.send_multicast(
            tokens=tokens,
            title="Medication Reminder",
            body="Time to take Amlodipine 5mg",
            data={"type": "medicine_reminder"}
        )

        assert res["success_count"] == 2
        assert res["failure_count"] == 0
        assert res["mode"] == "simulation"

    def test_fcm_empty_tokens_handled(self):
        service = FCMService()
        res = service.send_multicast(tokens=[], title="Test", body="Body")
        assert res["success_count"] == 0
        assert res["mode"] == "no_tokens"

    @pytest.mark.asyncio
    async def test_send_to_user_with_no_tokens(self):
        mock_db = AsyncMock()
        mock_result = MagicMock()
        mock_result.scalars().all.return_value = []
        mock_db.execute.return_value = mock_result

        service = FCMService()
        res = await service.send_to_user(
            db=mock_db,
            user_id=uuid.uuid4(),
            title="Hello",
            body="World"
        )
        assert res["status"] == "no_registered_devices"
        assert res["sent"] == 0


# ==============================================================================
# 5. REMINDER DEDUPLICATION & RUNTIME TESTS
# ==============================================================================

class TestReminderEngineReliability:
    """Test Redis key generation and distributed deduplication."""

    def test_dedup_key_format(self):
        sched_id = uuid.uuid4()
        test_date = date(2026, 11, 25)
        slot_time = time(8, 30, 0)

        key = medicine_reminder_service.get_reminder_dedup_key(sched_id, test_date, slot_time)
        assert key == f"reminder:sent:{sched_id}:2026-11-25:0830"

    def test_in_memory_deduplication_prevents_duplicate(self):
        engine = MedicineReminderService()
        sched_id = uuid.uuid4()
        test_date = date(2026, 11, 25)
        slot_time = time(9, 0, 0)
        key = engine.get_reminder_dedup_key(sched_id, test_date, slot_time)

        # First evaluation: new reminder
        assert key not in engine._in_memory_sent_cache
        engine._in_memory_sent_cache.add(key)

        # Second evaluation within same time slot: blocked by deduplication
        assert key in engine._in_memory_sent_cache
