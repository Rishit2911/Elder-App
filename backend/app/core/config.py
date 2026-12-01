import os
from pathlib import Path
from typing import List, Optional
from pydantic import model_validator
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
    ALLOWED_ORIGINS: str = "http://localhost:3000,http://localhost:8080,http://127.0.0.1:8000,http://10.0.2.2:8000"

    @property
    def cors_origins(self) -> List[str]:
        return [origin.strip() for origin in self.ALLOWED_ORIGINS.split(",") if origin.strip()]

    # Security & Cryptography Keys
    SECRET_KEY: str = "c8a49e5d2b7f1a304e8d2c9b1f0a5e7d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9a8f"
    REFRESH_SECRET_KEY: str = "1f0a5e7d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9a8fc8a49e5d2b7f1a304e8d2c9b"
    BIOMETRIC_MASTER_KEY: str = ""
    ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 10080  # 7 days for seamless development & senior testing
    REFRESH_TOKEN_EXPIRE_DAYS: int = 7

    # PostgreSQL Database Settings
    POSTGRES_USER: str = "seniorcare_admin"
    POSTGRES_PASSWORD: str = ""
    POSTGRES_HOST: str = "localhost"
    POSTGRES_PORT: int = 5432
    POSTGRES_DB: str = "seniorcare_db"

    # Fully assembled or overridden async database URL
    DATABASE_URL: Optional[str] = None

    @model_validator(mode="after")
    def assemble_database_url(self) -> "Settings":
        if not self.DATABASE_URL:
            if not self.POSTGRES_PASSWORD:
                raise ValueError(
                    "PostgreSQL password missing: please configure POSTGRES_PASSWORD or DATABASE_URL in backend/.env"
                )
            self.DATABASE_URL = (
                f"postgresql+asyncpg://{self.POSTGRES_USER}:{self.POSTGRES_PASSWORD}"
                f"@{self.POSTGRES_HOST}:{self.POSTGRES_PORT}/{self.POSTGRES_DB}"
            )
        return self

    # Redis & Celery (optional – not required for core auth/data features)
    REDIS_URL: str = "redis://localhost:6379/0"
    CELERY_BROKER_URL: str = "redis://localhost:6379/1"
    CELERY_RESULT_BACKEND: str = "redis://localhost:6379/2"

    # S3 Object Storage (optional)
    S3_ENDPOINT_URL: str = "http://localhost:9000"
    S3_ACCESS_KEY: str = "minioadmin"
    S3_SECRET_KEY: str = "minioadmin"
    S3_BUCKET_NAME: str = "seniorcare-private"
    S3_REGION: str = "ap-south-1"

    # Document Encryption & Storage Security (Phase 4)
    DOCUMENT_ENCRYPTION_KEY: str = "MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE="
    LOCAL_STORAGE_PATH: str = str(BACKEND_DIR / "uploads")

    # Firebase Cloud Messaging & Push Notifications
    FCM_SERVER_KEY: Optional[str] = ""
    FIREBASE_PROJECT_ID: Optional[str] = "seniorcare-platform"
    FIREBASE_CREDENTIALS_PATH: Optional[str] = None

    # Twilio (optional – for emergency SMS)
    TWILIO_ACCOUNT_SID: str = ""
    TWILIO_AUTH_TOKEN: str = ""
    TWILIO_PHONE_NUMBER: str = ""

    # Razorpay (Phase 6 – for payment processing)
    RAZORPAY_KEY_ID: str = ""
    RAZORPAY_KEY_SECRET: str = ""

    # Phase 5: AI Assistant, Voice & Speech Configuration
    AI_PROVIDER: str = "openai"
    AI_API_KEY: Optional[str] = None
    OPENAI_API_KEY: Optional[str] = None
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



settings = Settings()
