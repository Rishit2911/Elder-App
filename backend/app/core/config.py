import os
from pathlib import Path
from typing import List, Optional, Union
from pydantic import AnyHttpUrl, validator
from pydantic_settings import BaseSettings, SettingsConfigDict

BACKEND_DIR = Path(__file__).resolve().parent.parent.parent
ENV_PATH = BACKEND_DIR / ".env"

class Settings(BaseSettings):
    """
    Central Application Configuration loaded from environment variables.
    """
    model_config = SettingsConfigDict(
        env_file=str(ENV_PATH),
        env_file_encoding="utf-8",
        case_sensitive=True,
        extra="ignore"
    )

    # Core Application Settings
    PROJECT_NAME: str = "SeniorCare API"
    ENVIRONMENT: str = "development"
    DEBUG: bool = True
    API_V1_PREFIX: str = "/api/v1"
    HOST: str = "0.0.0.0"
    PORT: int = 8000

    # CORS Configuration
    ALLOWED_ORIGINS: str = "http://localhost:3000,http://localhost:8080,http://127.0.0.1:8000"

    @property
    def cors_origins(self) -> List[str]:
        return [origin.strip() for origin in self.ALLOWED_ORIGINS.split(",") if origin.strip()]

    # Security & Cryptography Keys
    SECRET_KEY: str = "c8a49e5d2b7f1a304e8d2c9b1f0a5e7d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9a8f"
    REFRESH_SECRET_KEY: str = "1f0a5e7d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9a8fc8a49e5d2b7f1a304e8d2c9b"
    BIOMETRIC_MASTER_KEY: str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 10080  # 7 days for seamless development & senior testing
    REFRESH_TOKEN_EXPIRE_DAYS: int = 7

    # Database Settings (populated from backend/.env)
    POSTGRES_USER: str = "seniorcare_admin"
    POSTGRES_PASSWORD: str = ""
    POSTGRES_HOST: str = "localhost"
    POSTGRES_PORT: int = 5432
    POSTGRES_DB: str = "seniorcare_db"
    DATABASE_URL: str = ""

    # Redis & Celery
    REDIS_URL: str = "redis://localhost:6379/0"
    CELERY_BROKER_URL: str = "redis://localhost:6379/1"
    CELERY_RESULT_BACKEND: str = "redis://localhost:6379/2"

    # S3 / MinIO Object Storage Configuration
    STORAGE_BACKEND: str = "local"  # "local" or "s3"
    S3_ENDPOINT_URL: str = "http://localhost:9000"
    S3_ACCESS_KEY: str = "minioadmin"
    S3_SECRET_KEY: str = "minioadmin"
    S3_BUCKET_NAME: str = "seniorcare-private"
    S3_REGION: str = "ap-south-1"

    # Document Encryption & Storage Security
    DOCUMENT_ENCRYPTION_KEY: str = "MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE="
    LOCAL_STORAGE_PATH: str = str(BACKEND_DIR / "uploads")

    # Firebase Cloud Messaging
    FIREBASE_CREDENTIALS_PATH: Optional[str] = None
    FIREBASE_PROJECT_ID: Optional[str] = "seniorcare-platform"

    # Phase 5: AI Assistant, Voice & Speech Configuration
    AI_PROVIDER: str = "openai"  # "openai", "ollama", or "mock"
    AI_API_KEY: Optional[str] = None
    OPENAI_API_KEY: Optional[str] = None
    OLLAMA_BASE_URL: str = "http://localhost:11434"
    OLLAMA_MODEL: str = "llama3.1"
    AI_MODEL_NAME: str = "gpt-4o-mini"
    AI_MAX_TOKENS: int = 400
    AI_TEMPERATURE: float = 0.3
    STT_PROVIDER: str = "openai"
    STT_MODEL_NAME: str = "whisper-1"
    TTS_PROVIDER: str = "openai"
    TTS_VOICE: str = "shimmer"
    TTS_MODEL_NAME: str = "tts-1"
    AI_AUDIO_STORAGE_PATH: str = str(BACKEND_DIR / "uploads" / "audio")
    AI_CONFIRMATION_TIMEOUT_MINUTES: int = 10

    # Phase 6: Subscriptions & Razorpay Payment Gateway
    RAZORPAY_KEY_ID: str = ""
    RAZORPAY_KEY_SECRET: str = ""
    RAZORPAY_WEBHOOK_SECRET: str = ""

    # Phase 6: Paytm Payment Gateway (Staging Default)
    PAYTM_MID: str = ""
    PAYTM_MERCHANT_KEY: str = ""
    PAYTM_ENVIRONMENT: str = "staging"  # "staging" or "production"
    PAYTM_WEBSITE_NAME: str = "WEBSTAGING"
    PAYTM_CALLBACK_URL: str = ""
    PAYTM_CHANNEL_ID: str = "WAP"
    PAYTM_INDUSTRY_TYPE: str = "Retail"
    PAYTM_WEBHOOK_SECRET: str = ""
    PAYTM_SUBSCRIPTION_ENABLED: bool = False

    @property
    def paytm_base_url(self) -> str:
        env = (self.PAYTM_ENVIRONMENT or "staging").strip().lower()
        return (
            "https://securegw.paytmpayments.com"
            if env in ("production", "prod", "live")
            else "https://securestage.paytmpayments.com"
        )

    @property
    def is_paytm_staging(self) -> bool:
        return (self.PAYTM_ENVIRONMENT or "staging").strip().lower() not in ("production", "prod", "live")

    # Nearby Hospital Discovery (Google Places or OpenStreetMap Overpass/Nominatim)
    HOSPITAL_PROVIDER: str = "auto"  # "auto", "google_places", or "overpass"
    GOOGLE_PLACES_API_KEY: Optional[str] = None
    OVERPASS_API_URL: str = "https://overpass-api.de/api/interpreter"
    NOMINATIM_API_URL: str = "https://nominatim.openstreetmap.org/search"



settings = Settings()

