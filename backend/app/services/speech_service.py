import os
import uuid
import logging
from pathlib import Path
from typing import Any, Dict, Optional
import httpx
from fastapi import HTTPException, UploadFile, status

from app.core.config import settings
from app.services.storage_service import storage_service

logger = logging.getLogger(__name__)

ALLOWED_AUDIO_EXTENSIONS = {".wav", ".mp3", ".m4a", ".ogg", ".aac", ".webm", ".flac"}
MAX_AUDIO_SIZE_BYTES = 25 * 1024 * 1024  # 25 MB


class SpeechService:
    """
    Speech Processing Service supporting:
    - Audio format validation
    - Speech-to-Text (STT) transcription (Whisper / Mock)
    - Text-to-Speech (TTS) audio synthesis (OpenAI TTS / Mock)
    """

    def __init__(self):
        self.audio_dir = Path(settings.AI_AUDIO_STORAGE_PATH)
        self.audio_dir.mkdir(parents=True, exist_ok=True)

    def validate_audio_file(self, filename: str, file_size: int) -> None:
        """Validates that uploaded file is non-empty, has an allowed audio extension, and fits size limit."""
        if file_size <= 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Uploaded audio file is empty."
            )
        ext = Path(filename).suffix.lower()
        if ext not in ALLOWED_AUDIO_EXTENSIONS:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Unsupported audio format '{ext}'. Allowed: {', '.join(sorted(ALLOWED_AUDIO_EXTENSIONS))}"
            )
        if file_size > MAX_AUDIO_SIZE_BYTES:
            raise HTTPException(
                status_code=status.HTTP_413_CONTENT_TOO_LARGE,
                detail=f"Audio file size exceeds limit of 25MB."
            )

    async def transcribe_audio(
        self,
        audio_bytes: bytes,
        filename: str,
        language: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        Transcribes speech audio into text using OpenAI Whisper API or deterministic fallback.
        """
        api_key = settings.AI_API_KEY or settings.OPENAI_API_KEY

        if api_key and settings.STT_PROVIDER.lower() == "openai":
            try:
                ext = Path(filename or "audio.wav").suffix.lower()
                mime_map = {
                    ".wav": "audio/wav",
                    ".mp3": "audio/mpeg",
                    ".m4a": "audio/mp4",
                    ".ogg": "audio/ogg",
                    ".aac": "audio/aac",
                    ".webm": "audio/webm",
                    ".flac": "audio/flac",
                }
                headers = {"Authorization": f"Bearer {api_key}"}
                files = {
                    "file": (filename or "audio.wav", audio_bytes, mime_map.get(ext, "audio/mpeg"))
                }
                data: Dict[str, Any] = {
                    "model": settings.STT_MODEL_NAME,
                    "response_format": "verbose_json"
                }
                if language and language.lower() != "auto":
                    data["language"] = "hi" if language.lower() == "hinglish" else language

                async with httpx.AsyncClient(timeout=30.0) as client:
                    resp = await client.post(
                        "https://api.openai.com/v1/audio/transcriptions",
                        headers=headers,
                        files=files,
                        data=data
                    )
                    if resp.status_code == 200:
                        res_json = resp.json()
                        text = res_json.get("text", "").strip()
                        detected_lang = res_json.get("language", "hi")
                        return {
                            "transcription": text,
                            "detected_language": detected_lang,
                            "confidence": 0.95,
                            "provider": "openai",
                            "is_mock": False
                        }
                    else:
                        logger.warning(f"Whisper API error {resp.status_code}: {resp.text}")
            except Exception as e:
                logger.warning(f"Whisper transcription failed ({e}); falling back to deterministic mock STT.")

        # Deterministic offline fallback when OpenAI Whisper is unavailable
        mock_text = "आज मेरी दवाइयाँ कौन सी हैं?"
        # Simple heuristic if filename hints at intent
        lower_fn = filename.lower()
        if "bp" in lower_fn or "vital" in lower_fn:
            mock_text = "मेरा बीपी और शुगर चेक करो"
        elif "sos" in lower_fn or "emergency" in lower_fn:
            mock_text = "मदद करो, चक्कर आ रहा है"
        elif "doctor" in lower_fn:
            mock_text = "डॉक्टर का फोन नंबर बताओ"
        elif "booking" in lower_fn or "caregiver" in lower_fn:
            mock_text = "केयरगिवर कब आएगा?"

        return {
            "transcription": mock_text,
            "detected_language": "hi",
            "confidence": 1.0,
            "provider": "mock",
            "is_mock": True
        }

    async def synthesize_speech(
        self,
        text: str,
        voice: Optional[str] = None,
        speed: float = 1.0
    ) -> Optional[str]:
        """
        Synthesizes text into spoken audio (TTS).
        Returns accessible relative URL to synthesized MP3 file.
        """
        if not text:
            return None

        file_id = uuid.uuid4().hex
        filename = f"tts_{file_id}.mp3"
        file_path = self.audio_dir / filename

        api_key = settings.AI_API_KEY or settings.OPENAI_API_KEY
        chosen_voice = voice or settings.TTS_VOICE or "shimmer"

        audio_bytes: Optional[bytes] = None
        if api_key and settings.TTS_PROVIDER.lower() == "openai":
            try:
                headers = {
                    "Authorization": f"Bearer {api_key}",
                    "Content-Type": "application/json"
                }
                payload = {
                    "model": settings.TTS_MODEL_NAME,
                    "input": text[:4000],
                    "voice": chosen_voice,
                    "response_format": "mp3",
                    "speed": speed
                }
                async with httpx.AsyncClient(timeout=30.0) as client:
                    resp = await client.post(
                        "https://api.openai.com/v1/audio/speech",
                        headers=headers,
                        json=payload
                    )
                    if resp.status_code == 200:
                        audio_bytes = resp.content
                    else:
                        logger.warning(f"TTS API error {resp.status_code}: {resp.text}")
            except Exception as e:
                logger.warning(f"TTS generation failed ({e}); falling back to mock audio generator.")

        if audio_bytes is None:
            # Mock fallback: Write a small valid MP3 silent frame so frontend can fetch without 404
            silent_mp3_bytes = (
                b"\xff\xfb\x90\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
                b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
            )
            audio_bytes = silent_mp3_bytes * 10

        if getattr(storage_service, "backend_mode", "local") == "s3":
            storage_service.save_file(audio_bytes, f"ai_audio/{filename}", encrypt=False)
        else:
            with open(file_path, "wb") as f:
                f.write(audio_bytes)

        return f"/api/v1/assistant/audio/{filename}"

    def read_audio_bytes(self, safe_filename: str) -> Optional[bytes]:
        if getattr(storage_service, "backend_mode", "local") == "s3":
            try:
                return storage_service.read_file(f"ai_audio/{safe_filename}", decrypt=False)
            except Exception:
                return None
        audio_path = self.audio_dir / safe_filename
        if not audio_path.resolve().is_relative_to(self.audio_dir.resolve()):
            return None
        if not audio_path.exists() or not audio_path.is_file():
            return None
        with open(audio_path, "rb") as f:
            return f.read()


speech_service = SpeechService()
