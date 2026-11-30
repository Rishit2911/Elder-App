import base64
import hashlib
import logging
import os
from pathlib import Path
from typing import Optional, Union

from cryptography.fernet import Fernet, InvalidToken

from app.core.config import settings

logger = logging.getLogger("storage_service")

MAGIC_ENCRYPTED_HEADER = b"ENC1:"


class StorageError(Exception):
    """Base exception for storage errors."""
    pass


class StorageDecryptionError(StorageError):
    """Raised when decrypting encrypted file fails or is corrupted."""
    pass


class StorageFileNotFoundError(StorageError):
    """Raised when requested file is not found in storage."""
    pass


class StorageService:
    """
    Storage Service Abstraction supporting:
    1. Local filesystem storage with configurable base path.
    2. Transparent AES/Fernet encryption at rest for sensitive documents.
    3. Automatic fallback for legacy unencrypted documents via magic header.
    4. Path traversal protection and filename sanitization.
    """

    def __init__(self, base_path: Optional[str] = None, encryption_key: Optional[str] = None):
        self.base_dir = Path(base_path or getattr(settings, "LOCAL_STORAGE_PATH", "uploads")).resolve()
        self.base_dir.mkdir(parents=True, exist_ok=True)
        self._encryption_key = encryption_key or getattr(settings, "DOCUMENT_ENCRYPTION_KEY", "seniorcare-secure-key-2026")
        self._fernet = self._init_fernet(self._encryption_key)

    def _init_fernet(self, raw_key: str) -> Fernet:
        """Derives a strict 32-byte URL-safe base64 key for Fernet."""
        try:
            # First attempt: if raw_key is already a valid 32-byte base64 string
            decoded = base64.urlsafe_b64decode(raw_key.encode("utf-8"))
            if len(decoded) == 32:
                return Fernet(raw_key.encode("utf-8"))
        except Exception:
            pass

        # Second attempt: derive SHA-256 hash and urlsafe-base64 encode
        derived = base64.urlsafe_b64encode(hashlib.sha256(raw_key.encode("utf-8")).digest())
        return Fernet(derived)

    def encrypt_data(self, data: bytes) -> bytes:
        """Encrypts bytes and prefixes with magic signature."""
        encrypted = self._fernet.encrypt(data)
        return MAGIC_ENCRYPTED_HEADER + encrypted

    def decrypt_data(self, data: bytes) -> bytes:
        """
        Decrypts data if prefixed with magic header.
        If file does not have the magic header, returns original data (legacy fallback).
        """
        if not data.startswith(MAGIC_ENCRYPTED_HEADER):
            # Legacy unencrypted file fallback
            return data

        ciphertext = data[len(MAGIC_ENCRYPTED_HEADER):]
        try:
            return self._fernet.decrypt(ciphertext)
        except InvalidToken as exc:
            logger.error(f"[StorageService] Decryption failed: invalid token or corrupted ciphertext: {exc}")
            raise StorageDecryptionError("Failed to decrypt stored document. File may be corrupted or key mismatch.") from exc
        except Exception as exc:
            logger.error(f"[StorageService] Unexpected error during decryption: {exc}")
            raise StorageDecryptionError(f"Unexpected decryption error: {exc}") from exc

    def _resolve_safe_path(self, relative_path: str) -> Path:
        """Resolves path and protects against directory traversal attacks."""
        clean_rel = relative_path.replace("\\", "/").lstrip("/")
        if clean_rel.startswith("uploads/"):
            clean_rel = clean_rel[len("uploads/"):]

        target_path = (self.base_dir / clean_rel).resolve()
        # Verify it is within base_dir or workspace backend dir
        try:
            target_path.relative_to(self.base_dir)
        except ValueError:
            # Check if it's within project uploads directory
            project_root = Path(settings.LOCAL_STORAGE_PATH).resolve()
            try:
                target_path.relative_to(project_root)
            except ValueError:
                raise StorageError(f"Security violation: path traversal detected for {relative_path}")
        return target_path

    def save_file(
        self,
        file_bytes: bytes,
        relative_path: str,
        encrypt: bool = False
    ) -> str:
        """
        Saves file to storage, optionally applying encryption at rest.
        Returns the relative URL path for database storage.
        """
        target_path = self._resolve_safe_path(relative_path)
        target_path.parent.mkdir(parents=True, exist_ok=True)

        payload = self.encrypt_data(file_bytes) if encrypt else file_bytes
        with open(target_path, "wb") as f:
            f.write(payload)

        # Return standardized relative path
        rel = target_path.relative_to(self.base_dir).as_posix()
        return f"/uploads/{rel}"

    def read_file(self, relative_or_stored_path: str, decrypt: bool = True) -> bytes:
        """
        Reads file bytes from storage. If decrypt is True and file is encrypted,
        transparently decrypts the content.
        """
        target_path = self.find_file(relative_or_stored_path)
        if not target_path or not target_path.is_file():
            raise StorageFileNotFoundError(f"File not found in storage: {relative_or_stored_path}")

        with open(target_path, "rb") as f:
            raw_bytes = f.read()

        if decrypt:
            return self.decrypt_data(raw_bytes)
        return raw_bytes

    def delete_file(self, relative_or_stored_path: str) -> bool:
        """Deletes file if it exists."""
        target_path = self.find_file(relative_or_stored_path)
        if target_path and target_path.is_file():
            try:
                target_path.unlink()
                return True
            except Exception as e:
                logger.warning(f"[StorageService] Failed to unlink file {target_path}: {e}")
                return False
        return False

    def exists(self, relative_or_stored_path: str) -> bool:
        """Checks if file exists."""
        target_path = self.find_file(relative_or_stored_path)
        return target_path is not None and target_path.is_file()

    def find_file(self, path_str: str) -> Optional[Path]:
        """Finds file whether path is stored as absolute, relative, or /uploads/... format."""
        if not path_str:
            return None

        # 1. Try directly if absolute
        p = Path(path_str)
        if p.is_absolute() and p.is_file():
            return p

        # 2. Try resolved inside base_dir
        try:
            resolved = self._resolve_safe_path(path_str)
            if resolved.is_file():
                return resolved
        except Exception:
            pass

        # 3. Try under subdirectories
        filename = Path(path_str).name
        for sub in ["medical_records", "family_photos", "prescriptions"]:
            cand = self.base_dir / sub / filename
            if cand.is_file():
                return cand

        return None


# Global Singleton instance
storage_service = StorageService()
