import pytest
from fastapi import HTTPException
from app.services.document_parser_service import validate_file_upload, MedicalDocumentParserService
import pymupdf

def make_minimal_pdf() -> bytes:
    doc = pymupdf.open()
    doc.new_page()
    return doc.tobytes()

def make_minimal_png() -> bytes:
    # 8-byte signature + empty IHDR chunk + IEND chunk
    sig = b"\x89PNG\r\n\x1a\n"
    ihdr = b"\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15c4"
    iend = b"\x00\x00\x00\x00IEND\xaeB`\x82"
    padding = b"\x00" * 40  # ensure > 64 bytes
    return sig + ihdr + iend + padding

def make_minimal_jpeg() -> bytes:
    # JPEG SOI + APP0 marker + EOI + padding > 64 bytes
    return b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00" + (b"\x00" * 50) + b"\xff\xd9"

def test_valid_pdf_passes():
    pdf_bytes = make_minimal_pdf()
    mime, ext = validate_file_upload(pdf_bytes, "prescription.pdf")
    assert mime == "application/pdf"
    assert ext == ".pdf"

def test_valid_png_passes():
    png_bytes = make_minimal_png()
    mime, ext = validate_file_upload(png_bytes, "lab_report.png")
    assert mime == "image/png"
    assert ext == ".png"

def test_valid_jpeg_passes():
    jpeg_bytes = make_minimal_jpeg()
    mime, ext = validate_file_upload(jpeg_bytes, "scan.jpg")
    assert mime == "image/jpeg"
    assert ext in (".jpg", ".jpeg")

def test_reject_empty_file():
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(b"", "empty.pdf")
    assert exc.value.status_code == 400
    assert "empty" in exc.value.detail.lower()

def test_reject_truncated_file():
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(b"too_short", "short.pdf")
    assert exc.value.status_code == 400
    assert "too small" in exc.value.detail.lower()

def test_reject_oversized_file():
    oversized = b"A" * (16 * 1024 * 1024)  # 16 MB
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(oversized, "huge.pdf")
    assert exc.value.status_code == 413
    assert "15 mb" in exc.value.detail.lower()

def test_reject_disallowed_extension():
    data = b"%PDF" + (b"\x00" * 100)
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(data, "malware.exe")
    assert exc.value.status_code == 400
    assert "not permitted" in exc.value.detail.lower()

def test_reject_spoofed_file_not_trusting_filename():
    # File named .pdf but containing plain text / shell script
    spoofed = b"#!/bin/bash\necho 'hello world'\n" + (b"x" * 60)
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(spoofed, "disguised.pdf")
    assert exc.value.status_code == 400
    assert "binary file signature does not match" in exc.value.detail.lower()

def test_reject_extension_mismatch():
    # PNG bytes but named .pdf
    png_bytes = make_minimal_png()
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(png_bytes, "wrong_ext.pdf")
    assert exc.value.status_code == 400
    assert "mismatch" in exc.value.detail.lower()

def test_reject_corrupted_pdf():
    # Starts with %PDF but corrupted content
    corrupted = b"%PDF-1.4\n" + (b"\x00\xff" * 40)
    with pytest.raises(HTTPException) as exc:
        validate_file_upload(corrupted, "corrupt.pdf")
    assert exc.value.status_code == 400
    assert "corrupted" in exc.value.detail.lower()

if __name__ == "__main__":
    test_valid_pdf_passes()
    test_valid_png_passes()
    test_valid_jpeg_passes()
    test_reject_empty_file()
    test_reject_truncated_file()
    test_reject_oversized_file()
    test_reject_disallowed_extension()
    test_reject_spoofed_file_not_trusting_filename()
    test_reject_extension_mismatch()
    test_reject_corrupted_pdf()
    print("ALL 10 SECURITY VALIDATION TESTS PASSED PERFECTLY!")
