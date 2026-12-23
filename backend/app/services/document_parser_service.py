import os
import re
import uuid
import json
from datetime import date, datetime
from typing import Dict, List, Optional, Tuple
from fastapi import HTTPException, status
import pymupdf

from app.services.storage_service import storage_service


UPLOAD_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "uploads", "medical_records")
os.makedirs(UPLOAD_DIR, exist_ok=True)

MAX_FILE_SIZE_BYTES = 15 * 1024 * 1024  # 15 MB limit
MIN_FILE_SIZE_BYTES = 64               # Minimum header size
ALLOWED_EXTENSIONS = {".pdf", ".jpg", ".jpeg", ".png", ".webp"}


def validate_file_upload(file_bytes: bytes, original_filename: str) -> Tuple[str, str]:
    """
    Rigorously validates uploaded medical documents:
    1. Rejects empty (0-byte) or truncated files (<64 bytes).
    2. Rejects files exceeding 15 MB.
    3. Validates file extension against strict whitelist.
    4. DOES NOT TRUST FILENAME ALONE: inspects raw binary magic bytes / signature.
    5. Rejects disguised, spoofed, or extension-mismatched files.
    """
    file_size = len(file_bytes)

    # 1. File size validation
    if file_size == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Upload error: File is empty (0 bytes). Please upload a valid document."
        )

    if file_size < MIN_FILE_SIZE_BYTES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Upload error: File is too small ({file_size} bytes) to be a valid medical document."
        )

    if file_size > MAX_FILE_SIZE_BYTES:
        mb = file_size / (1024 * 1024)
        raise HTTPException(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE if hasattr(status, "HTTP_413_CONTENT_TOO_LARGE") else 413,
            detail=f"Upload error: File size ({mb:.1f} MB) exceeds maximum allowed limit of 15 MB."
        )

    # 2. Extension validation
    clean_name = os.path.basename(original_filename.strip())
    ext = os.path.splitext(clean_name.lower())[1]
    if not ext or ext not in ALLOWED_EXTENSIONS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Upload error: Extension '{ext}' is not permitted. Only PDF and image files (.pdf, .jpg, .jpeg, .png, .webp) are allowed."
        )

    # 3. Magic bytes / Binary signature inspection (Do not trust filename alone!)
    detected_mime: Optional[str] = None
    expected_extensions: set = set()

    if file_bytes.startswith(b"%PDF"):
        detected_mime = "application/pdf"
        expected_extensions = {".pdf"}
    elif file_bytes.startswith(b"\xff\xd8\xff"):
        detected_mime = "image/jpeg"
        expected_extensions = {".jpg", ".jpeg"}
    elif file_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        detected_mime = "image/png"
        expected_extensions = {".png"}
    elif len(file_bytes) >= 12 and file_bytes[:4] == b"RIFF" and file_bytes[8:12] == b"WEBP":
        detected_mime = "image/webp"
        expected_extensions = {".webp"}

    if not detected_mime:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Security validation error: Binary file signature does not match any valid medical format (PDF, JPEG, PNG, WEBP). Disguised or corrupted files are rejected."
        )

    # 4. Cross-verify extension with detected binary content
    if ext not in expected_extensions:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"File extension mismatch: File is named '{clean_name}' (extension {ext}), but binary content is detected as '{detected_mime}'."
        )

    # 5. Integrity check for PDF documents
    if detected_mime == "application/pdf":
        try:
            with pymupdf.open(stream=file_bytes, filetype="pdf") as test_doc:
                if len(test_doc) == 0:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail="Upload error: PDF file has 0 pages and cannot be parsed."
                    )
        except HTTPException:
            raise
        except Exception as e:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Upload error: PDF document stream is corrupted or unreadable: {e}"
            )

    return detected_mime, ext


class MedicalDocumentParserService:
    """
    Intelligent Medical Document Parser for Senior Citizens.
    Extracts dates, doctors, and clean actionable bullet points from PDFs and images.
    """

    def parse_and_store_document(
        self,
        file_bytes: bytes,
        original_filename: str,
        content_type: str,
        record_type: str = "prescription"
    ) -> Dict:
        # 1. Rigorous security & content validation
        detected_mime, clean_ext = validate_file_upload(file_bytes, original_filename)

        # 2. Secure encrypted file persistence with UUID prefix and sanitized filename
        file_id = str(uuid.uuid4())
        safe_base = re.sub(r"[^a-zA-Z0-9_.-]", "_", os.path.basename(original_filename))
        safe_filename = f"{file_id}_{safe_base}"
        relative_storage_path = f"medical_records/{safe_filename}"

        file_relative_url = storage_service.save_file(
            file_bytes=file_bytes,
            relative_path=relative_storage_path,
            encrypt=True
        )
        file_size = len(file_bytes)

        # 3. Extract text if PDF or process as image
        is_pdf = detected_mime == "application/pdf"
        extracted_text = ""
        if is_pdf:
            try:
                doc = pymupdf.open(stream=file_bytes, filetype="pdf")
                for page in doc:
                    extracted_text += page.get_text() + "\n"
            except Exception as e:
                print(f"[PARSER WARNING] PDF text extraction error: {e}")

        # 4. Parse fields honestly without fabricating clinic or diagnosis defaults
        has_extracted_text = bool(extracted_text and extracted_text.strip())
        parsed_date = self._extract_date(extracted_text) if has_extracted_text else date.today()
        doctor_name = self._extract_doctor(extracted_text) if has_extracted_text else None
        bullet_points = self._extract_bullet_points(extracted_text, is_pdf, original_filename)

        # Determine readable title
        if is_pdf:
            title = "Doctor Medical Report" if "report" in original_filename.lower() or "test" in original_filename.lower() else "Doctor Prescription"
        else:
            title = "Scanned Prescription Image"

        return {
            "title": title,
            "record_type": record_type,
            "document_date": parsed_date,
            "doctor_or_hospital": doctor_name,
            "diagnosis": None,
            "key_points": bullet_points,
            "parse_status": "parsed" if has_extracted_text else "ocr_unavailable",
            "file_path": file_relative_url,
            "file_mime_type": detected_mime,
            "file_size_bytes": file_size,
        }

    def _extract_date(self, text: str) -> date:
        """Extracts date from text (DD/MM/YYYY, YYYY-MM-DD, or DD Mon YYYY)."""
        if not text:
            return date.today()

        # Match DD Mon YYYY (e.g. 14 Nov 2026, 13 November 2026)
        match_mon = re.search(r"\b(\d{1,2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+(\d{4})\b", text, re.IGNORECASE)
        if match_mon:
            try:
                day = int(match_mon.group(1))
                mon_str = match_mon.group(2)[:3].capitalize()
                year = int(match_mon.group(3))
                month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].index(mon_str) + 1
                return date(year, month, day)
            except Exception:
                pass

        # Match DD/MM/YYYY or DD-MM-YYYY
        match = re.search(r"\b(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})\b", text)
        if match:
            try:
                day, month, year = int(match.group(1)), int(match.group(2)), int(match.group(3))
                if year < 100:
                    year += 2000
                if 1 <= month <= 12 and 1 <= day <= 31:
                    return date(year, month, day)
            except Exception:
                pass

        # Match YYYY-MM-DD
        match_iso = re.search(r"\b(\d{4})[/-](\d{1,2})[/-](\d{1,2})\b", text)
        if match_iso:
            try:
                year, month, day = int(match_iso.group(1)), int(match_iso.group(2)), int(match_iso.group(3))
                if 1 <= month <= 12 and 1 <= day <= 31:
                    return date(year, month, day)
            except Exception:
                pass

        return date.today()

    def _extract_doctor(self, text: str) -> Optional[str]:
        """Detects Doctor, Clinic, or Hospital names in text."""
        if not text:
            return None

        # Check explicit Doctor / Referring Doctor
        doc_match = re.search(r"(?:Doctor|Referring doctor|Physician|Dr\.)[:\s\n]+(Dr\.?\s+[A-Za-z\s]+)", text, re.IGNORECASE)
        if doc_match:
            doc_name = re.sub(r"\(.*?\)", "", doc_match.group(1)).strip()
            # Clean up newlines or excessive spaces
            doc_name = " ".join(doc_name.split())
            if len(doc_name) > 3:
                return doc_name

        for line in text.splitlines():
            line_clean = line.strip()
            if re.search(r"\b(Dr\.|Doctor|Hospital|Clinic|Pathology|Laboratory|Health Center)\b", line_clean, re.IGNORECASE):
                # Clean up line
                if 4 < len(line_clean) < 80 and not line_clean.lower().startswith("demo"):
                    return line_clean

        return None

    def _extract_bullet_points(self, text: str, is_pdf: bool, filename: str) -> List[str]:
        """
        Synthesizes legible, high-value bullet points from extracted medical text.
        Focuses on Medications, Dosages, Test Results, and Doctor Advice.
        """
        bullets = []

        if text and len(text.strip()) > 10:
            lines = [l.strip() for l in text.splitlines() if len(l.strip()) > 1]

            # 1. Structured Lab Tests (multi-line table pattern)
            common_lab_params = [
                'hemoglobin', 'total wbc count', 'platelet count', 'fasting blood glucose',
                'blood sugar', 'total cholesterol', 'serum creatinine', 'blood urea',
                'hba1c', 'tsh', 'uric acid', 'sgpt', 'sgot', 'bilirubin'
            ]
            for param in common_lab_params:
                for i, line in enumerate(lines):
                    if line.lower() == param:
                        val = lines[i + 1] if i + 1 < len(lines) else ''
                        unit = lines[i + 2] if i + 2 < len(lines) else ''
                        if re.match(r'^[0-9,.<>=-]+$', val):
                            point = f"Lab Result: {line.title()} - {val} {unit}".strip()
                            if point not in bullets:
                                bullets.append(point)

            # 2. Prescriptions / Medications
            for i, line in enumerate(lines):
                if re.match(r"^(?:Medicine|Tab|Tablet|Cap|Capsule|Syp|Syrup|Inj)\b", line, re.IGNORECASE):
                    nearby = " ".join(lines[i:min(i + 4, len(lines))])
                    med_match = re.search(r'((?:Medicine|Tab|Tablet|Cap|Capsule|Syp|Syrup)\s+[A-Za-z0-9\s-]+?)(?:\s*—|\s*\(|\s+)(Morning.*?food|Evening.*?user|once daily|twice daily|bedtime|after meals|before meals|daily|SOS)', nearby, re.IGNORECASE)
                    if med_match:
                        med_name = med_match.group(1).strip()
                        schedule = med_match.group(2).strip()
                        pt = f"Rx: {med_name} ({schedule})"
                        if pt not in bullets:
                            bullets.append(pt)
                    else:
                        # Fallback for standard single-line Rx
                        if line not in bullets and len(line) < 70:
                            bullets.append(f"Rx: {line}")

            # 3. Standard inline medications & lab results
            med_keywords = ["tablet", "capsule", "daily morning", "daily evening", "after breakfast", "after lunch", "after dinner"]
            ignore_exact = ["mg/dl", "g/dl", "cells/µl", "test", "result", "unit", "reference interval*", "sample only", "fictional demo"]

            for line in lines:
                l_lower = line.lower()
                if any(ign in l_lower for ign in ignore_exact):
                    continue
                if any(kw in l_lower for kw in med_keywords) and not any(line in b for b in bullets):
                    cleaned = re.sub(r"^\d+[\.\)]\s*", "", line)
                    if len(cleaned) > 5 and len(cleaned) < 90:
                        bullets.append(f"Rx: {cleaned}")

            # 4. Doctor's Advice & Lifestyle
            advice_keywords = ["low sodium", "diet", "walk", "exercise", "review after", "next review", "avoid oily", "drink water"]
            for line in lines:
                l_lower = line.lower()
                if any(kw in l_lower for kw in advice_keywords) and not any(line in b for b in bullets):
                    cleaned = re.sub(r"^\d+[\.\)]\s*", "", line)
                    if len(cleaned) > 5 and len(cleaned) < 90:
                        bullets.append(f"Advice: {cleaned}")

        # Honest note if text layer is unavailable (e.g. image upload without OCR)
        if not bullets:
            now_str = date.today().strftime("%d %b %Y")
            bullets = [
                f"Document archived in encrypted vault on {now_str}",
                "Automatic text/OCR extraction was unavailable for this file",
            ]

        return bullets[:7]  # Clean points for senior readability


document_parser_service = MedicalDocumentParserService()
