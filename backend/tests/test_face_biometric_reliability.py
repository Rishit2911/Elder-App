import os
import time
import types
import uuid
import cv2
import numpy as np
import pytest
from fastapi import HTTPException

from app.core.security import encrypt_face_embedding
from app.models.biometrics import FaceProfile
from app.services.face_service import FaceRecognitionService


def _make_sharp_portrait_jpeg(seed: int = 7) -> bytes:
    """Create a sharp, textured portrait JPEG that passes quality and YCrCb checks cleanly."""
    rng = np.random.default_rng(seed)
    img = np.full((360, 280, 3), 210, dtype=np.uint8)
    # Subtle wall texture (never featureless)
    noise = rng.integers(-6, 7, size=img.shape, dtype=np.int16)
    img = np.clip(img.astype(np.int16) + noise, 0, 255).astype(np.uint8)

    # Skin-toned ellipse + sharp high-contrast facial landmarks
    cv2.ellipse(img, (140, 180), (75, 95), 0, 0, 360, (145, 175, 225), -1)
    cv2.circle(img, (112, 155), 11, (30, 30, 30), -1)
    cv2.circle(img, (168, 155), 11, (30, 30, 30), -1)
    cv2.circle(img, (112, 155), 4, (240, 240, 240), -1)
    cv2.circle(img, (168, 155), 4, (240, 240, 240), -1)
    cv2.line(img, (140, 165), (140, 200), (80, 95, 130), 3)
    cv2.ellipse(img, (140, 224), (26, 10), 0, 0, 180, (60, 60, 150), 3)
    ok, buf = cv2.imencode(".jpg", img)
    assert ok
    return buf.tobytes()


def test_select_single_yunet_face_filters_background_artifacts_and_rejects_two_people():
    svc = FaceRecognitionService()

    # 1 prominent face + 1 tiny low-confidence background artifact + 1 overlapping NMS duplicate
    primary = np.array([180, 100, 260, 320, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.94], dtype=np.float32)
    wall_artifact = np.array([20, 25, 32, 36, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.64], dtype=np.float32)
    overlapping_dup = np.array([192, 112, 240, 295, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.72], dtype=np.float32)
    faces_single = np.vstack([primary, wall_artifact, overlapping_dup])

    chosen = svc._select_single_yunet_face(faces_single, img_w=800, img_h=600)
    assert float(chosen[-1]) == pytest.approx(0.94, abs=1e-4)

    # 2 large high-confidence faces side by side MUST still trigger HTTP 400
    second_person = np.array([480, 110, 220, 280, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.89], dtype=np.float32)
    faces_multi = np.vstack([primary, second_person])
    with pytest.raises(HTTPException) as exc:
        svc._select_single_yunet_face(faces_multi, img_w=800, img_h=600)
    assert exc.value.status_code == 400
    assert "Multiple faces detected" in exc.value.detail


def test_sface_real_threshold_accepts_long_term_same_person_and_rejects_stranger():
    svc = FaceRecognitionService()

    base_vec = np.zeros(128, dtype=np.float32)
    base_vec[0] = 1.0

    # Simulate same person months later with cosine similarity = 0.45 (< old 0.75, >= 0.38)
    same_person_aging = np.zeros(128, dtype=np.float32)
    same_person_aging[0] = 0.45
    same_person_aging[1] = float(np.sqrt(1.0 - 0.45 ** 2))

    # Simulate stranger with cosine similarity = 0.18
    stranger = np.zeros(128, dtype=np.float32)
    stranger[0] = 0.18
    stranger[2] = float(np.sqrt(1.0 - 0.18 ** 2))

    current_probe = {"vec": same_person_aging}

    def fake_detect(_self, _frame):
        face = np.array([[40, 40, 180, 220, 90, 110, 160, 110, 125, 150, 100, 190, 150, 190, 0.95]], dtype=np.float32)
        return None, face

    svc.detector = types.SimpleNamespace(setInputSize=lambda _sz: None, detect=lambda f: (1, fake_detect(svc, f)[1]))
    svc.recognizer = types.SimpleNamespace(
        alignCrop=lambda frame, _face: cv2.resize(frame, (112, 112)),
        feature=lambda _crop: current_probe["vec"].reshape(1, 128),
    )

    c, iv, tag = encrypt_face_embedding(base_vec.tobytes())
    profile = FaceProfile(
        id=uuid.uuid4(),
        user_id=uuid.uuid4(),
        encrypted_embedding=c,
        encryption_iv=iv,
        encryption_tag=tag,
        model_version="sface_2021dec",
        is_active=True,
    )

    jpeg = _make_sharp_portrait_jpeg()
    is_match, sim, _, _, used_yunet = svc.process_and_verify_detailed(jpeg, profile)
    assert used_yunet is True
    assert sim == pytest.approx(0.45, abs=1e-3)
    assert is_match is True

    # Stranger must still fail
    current_probe["vec"] = stranger
    is_match_stranger, sim_stranger, _, _, _ = svc.process_and_verify_detailed(jpeg, profile)
    assert sim_stranger == pytest.approx(0.18, abs=1e-3)
    assert is_match_stranger is False


def test_horizontal_flip_probe_matches_mirrored_vs_unmirrored_selfie():
    svc = FaceRecognitionService()

    # Build an asymmetric crisp image (bright left half, dark right half)
    img = np.full((320, 240, 3), 80, dtype=np.uint8)
    img[:, :120] = 200
    cv2.ellipse(img, (120, 160), (60, 80), 0, 0, 360, (140, 170, 210), -1)
    cv2.circle(img, (95, 140), 10, (25, 25, 25), -1)
    cv2.circle(img, (145, 140), 10, (25, 25, 25), -1)
    ok, buf = cv2.imencode(".jpg", img)
    assert ok
    jpeg = buf.tobytes()

    enrolled_vec = np.zeros(128, dtype=np.float32)
    enrolled_vec[0] = 1.0
    unmatched_vec = np.zeros(128, dtype=np.float32)
    unmatched_vec[1] = 1.0

    # Recognizer returns enrolled_vec only when the bright half is on the right (horizontally flipped probe!)
    def fake_feature(crop):
        left_mean = float(np.mean(crop[:, :56]))
        right_mean = float(np.mean(crop[:, 56:]))
        return (enrolled_vec if right_mean > left_mean else unmatched_vec).reshape(1, 128)

    svc.detector = types.SimpleNamespace(
        setInputSize=lambda _sz: None,
        detect=lambda _f: (
            1,
            np.array([[40, 40, 160, 200, 95, 140, 145, 140, 120, 165, 100, 200, 140, 200, 0.93]], dtype=np.float32),
        ),
    )
    svc.recognizer = types.SimpleNamespace(
        alignCrop=lambda frame, _face: cv2.resize(frame, (112, 112)),
        feature=fake_feature,
    )

    c, iv, tag = encrypt_face_embedding(enrolled_vec.tobytes())
    profile = FaceProfile(
        id=uuid.uuid4(),
        user_id=uuid.uuid4(),
        encrypted_embedding=c,
        encryption_iv=iv,
        encryption_tag=tag,
        model_version="sface_2021dec",
        is_active=True,
    )

    is_match, sim, _, matched_emb, used_yunet = svc.process_and_verify_detailed(jpeg, profile)
    assert used_yunet is True
    assert sim == pytest.approx(1.0, abs=1e-4)
    assert is_match is True
    assert len(matched_emb) == 512  # 128 * 4 bytes


def test_legacy_512d_profile_matches_and_returns_sface_upgrade_embedding():
    svc = FaceRecognitionService()
    jpeg = _make_sharp_portrait_jpeg(seed=19)
    decoded = svc.validate_and_decode_image(jpeg)
    enrolled_crop, _ = svc.detect_face(decoded)
    legacy_emb = svc._extract_fallback_512d_embedding(enrolled_crop)
    assert len(legacy_emb) == 2048  # 512 float32s

    c, iv, tag = encrypt_face_embedding(legacy_emb)
    profile = FaceProfile(
        id=uuid.uuid4(),
        user_id=uuid.uuid4(),
        encrypted_embedding=c,
        encryption_iv=iv,
        encryption_tag=tag,
        model_version="arcface-512-v1",
        is_active=True,
    )

    is_match, sim, _, upgrade_emb, _ = svc.process_and_verify_detailed(jpeg, profile)
    assert is_match is True
    assert sim >= svc.legacy_real_match_threshold
    # Active extractor yields 128-D SFace bytes ready to upgrade legacy 512-D profiles
    if svc.recognizer is not None:
        assert len(upgrade_emb) == 512


def test_face_verify_matches_registered_e164_phone_across_formats(client):
    suffix = str(int(time.time() * 1000))[-8:]
    digits10 = f"9{suffix}1"
    e164_phone = f"+91{digits10}"
    email = f"face_norm_{suffix}@example.com"

    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "full_name": "Face Norm Tester",
            "phone_number": e164_phone,
            "email": email,
            "password": "Password123!",
            "preferred_language": "en",
        },
    )
    assert reg.status_code in (200, 201), reg.text

    login = client.post(
        "/api/v1/auth/login",
        json={
            "identifier": digits10,
            "password": "Password123!",
            "role": "senior",
        },
    )
    assert login.status_code == 200, login.text
    token = login.json()["data"]["access_token"]

    jpeg = _make_sharp_portrait_jpeg(seed=42)
    enroll = client.post(
        "/api/v1/auth/face/enroll",
        headers={"Authorization": f"Bearer {token}"},
        files={"face_image": ("enroll.jpg", jpeg, "image/jpeg")},
    )
    assert enroll.status_code == 201, enroll.text

    # Verify with 10-digit phone (no +91), 0-prefixed phone, spaced +91 phone, and email
    for variant in (digits10, f"0{digits10}", f"+91 {digits10[:5]} {digits10[5:]}", email):
        verify = client.post(
            "/api/v1/auth/face/verify",
            data={"identifier": variant, "device_uuid": "test-device"},
            files={"face_image": ("verify.jpg", jpeg, "image/jpeg")},
        )
        assert verify.status_code == 200, f"Failed for identifier variant '{variant}': {verify.text}"
        assert verify.json()["data"]["access_token"]
