import logging
import os
import sys
from pathlib import Path

# Add backend directory to path
backend_dir = Path(__file__).resolve().parents[2]
if str(backend_dir) not in sys.path:
    sys.path.insert(0, str(backend_dir))

from app.services.storage_service import MAGIC_ENCRYPTED_HEADER, storage_service

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger("reencrypt_tool")


def reencrypt_legacy_documents(dry_run: bool = False) -> dict:
    """
    Scans the uploads directory for legacy unencrypted medical documents,
    encrypts them in-place with AES/Fernet, and prefixes the MAGIC_ENCRYPTED_HEADER.
    """
    uploads_dir = Path(storage_service.base_dir).resolve()
    if not uploads_dir.exists():
        logger.warning(f"Uploads directory {uploads_dir} does not exist.")
        return {"scanned": 0, "encrypted": 0, "already_encrypted": 0, "errors": 0}

    scanned = 0
    encrypted = 0
    already_encrypted = 0
    errors = 0

    target_subdirs = ["medical_records", "prescriptions"]
    for subdir_name in target_subdirs:
        dir_path = uploads_dir / subdir_name
        if not dir_path.exists():
            continue

        for file_path in dir_path.glob("*"):
            if not file_path.is_file():
                continue

            scanned += 1
            try:
                with open(file_path, "rb") as f:
                    raw_bytes = f.read()

                if raw_bytes.startswith(MAGIC_ENCRYPTED_HEADER):
                    already_encrypted += 1
                    continue

                logger.info(f"Encrypting legacy file: {file_path.name} ({len(raw_bytes)} bytes)")
                if not dry_run:
                    ciphertext = storage_service.encrypt_data(raw_bytes)
                    temp_file = file_path.with_suffix(file_path.suffix + ".tmp")
                    with open(temp_file, "wb") as f:
                        f.write(ciphertext)
                    # Atomically replace
                    temp_file.replace(file_path)

                encrypted += 1
            except Exception as exc:
                logger.error(f"Error encrypting {file_path.name}: {exc}")
                errors += 1

    logger.info(
        f"Migration complete: {scanned} scanned, {encrypted} encrypted, "
        f"{already_encrypted} already encrypted, {errors} errors. (dry_run={dry_run})"
    )
    return {
        "scanned": scanned,
        "encrypted": encrypted,
        "already_encrypted": already_encrypted,
        "errors": errors,
        "dry_run": dry_run
    }


if __name__ == "__main__":
    is_dry = "--dry-run" in sys.argv
    reencrypt_legacy_documents(dry_run=is_dry)
