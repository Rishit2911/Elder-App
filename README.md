# SeniorCare – AI-Powered Elderly Healthcare & Caregiving Platform

SeniorCare (Elderly Seva) is a full-stack elderly healthcare and caregiving platform connecting senior citizens with family members, verified caregivers, clinic doctors, and administrators across Phases 1–6. It provides passwordless face recognition, remote family vitals & schedule monitoring, caregiver marketplace booking, medicine adherence & missed-dose tracking, emergency SOS dispatch, GPS-backed nearby hospital discovery, in-person clinic doctor directory & consultation scheduling (no video tele-consultations), and a bilingual Hindi/English/Hinglish multi-turn AI assistant (RAM) with app-wide voice navigation.

---

## 1. Project Organization & Team Roles

* **Person 1 (Frontend Lead):** Flutter application (`Elder-App/`) covering Senior, Family, Caregiver, Doctor, and Admin portals, native Call/SMS/Maps/Document viewers, and app-wide `VoiceCommandButton` navigation.
* **Person 2 (Backend Architect & Database Designer):** FastAPI async backend (`backend/`), `50`-table PostgreSQL schema with Alembic (`7a8b9c0d1e2f`), OpenCV biometrics, multi-turn conditional LangGraph AI orchestration (`Ollama`/`OpenAI`), Overpass/Google Places hospital lookup, Razorpay subscriptions, Celery/Redis background jobs, and documentation (`docs/`).

```text
Elder Seva app/
│
├── Elder-App/                        # Person 1: Flutter Frontend Application
│   ├── lib/
│   │   ├── main.dart                 # Primary SeniorCare app entrypoint
│   │   ├── main_family.dart          # Dedicated Family Guardian app entrypoint
│   │   ├── core/utils/               # ExternalActionHelper, MobileDocumentViewer, VoiceCommandButton
│   │   ├── data/                     # ApiService, AuthApiService, HealthApiService, Models
│   │   └── features/                 # Senior, Family, Caregiver, Doctor, Admin & Emergency portals
│   ├── android/ & ios/               # Native url_launcher queries, camera/mic/GPS/biometric permissions
│   └── pubspec.yaml                  # Flutter dependencies
│
├── backend/                          # Person 2: FastAPI Async Backend
│   ├── app/
│   │   ├── api/v1/                   # 148 REST API paths (Auth, Face, Healthcare, Emergency, Family, Caregivers, Bookings, Consultations, Assistant, Activity, Notifications, Payments)
│   │   ├── core/                     # Config, Argon2id security, JWT rotation, and ReBAC permissions
│   │   ├── database/                 # SQLAlchemy 2.0 async engine and declarative base
│   │   ├── models/                   # PostgreSQL relational models (50 DB tables)
│   │   ├── schemas/                  # Pydantic v2 validation schemas
│   │   ├── services/                 # OpenCV FaceService, LangGraph AIOrchestrator, HospitalLookupService, S3/Local Encrypted Storage, FCM Push, Booking & Document Parser services
│   │   ├── workers/                  # Celery background workers and Beat reminder/missed-dose schedulers
│   │   └── main.py                   # FastAPI ASGI entrypoint
│   ├── migrations/                   # Alembic database migration environment (head: 7a8b9c0d1e2f)
│   ├── tests/                        # Pytest suite (195 automated tests)
│   ├── .env.example                  # Local / external service configuration template
│   └── requirements.txt              # Python dependencies
│
└── docs/                             # System Architecture, Completion Matrix & Audit Reports
    ├── FINAL_ZERO_GAP_AUDIT_REPORT.md
    ├── PHASE_1_TO_6_COMPLETE_IMPLEMENTATION_AND_TEST_REPORT.md
    ├── PHASE_1_TO_6_FEATURE_COMPLETION_MATRIX.md
    ├── architecture/
    ├── database/
    ├── api/
    ├── security/
    └── integration/
```

---

## 2. Technology Stack & Verified Metrics

* **Frontend:** Flutter 3.x / Dart Material 3 (`67` automated tests passed, `0` analyzer errors/warnings, Web release `build\web` verified)
* **Backend:** Python 3.13, FastAPI Async, Pydantic v2 (`155` OpenAPI paths, `199` pytest tests passed)
* **Database:** PostgreSQL (`51` tables), SQLAlchemy 2.0 Async, Alembic (`8b9c0d1e2f3a (head)`)
* **Private Storage:** AES/Fernet (`ENC1:`) encrypted local storage + S3/MinIO abstraction (`STORAGE_BACKEND=local|s3`), unconditional `401` authenticated downloads, mobile private cache viewer (`open_filex`)
* **Cache & Broker:** Redis 7 + Celery/Beat (`dispatch_emergency_sos`, `check_medicine_reminders`, overdue missed-dose evaluation)
* **AI & Voice:** Bounded multi-turn `LangGraph` `StateGraph` (`MAX_AGENT_ITERATIONS = 3`) with tool-result synthesis, verified live against local `Ollama` (`llama3.2:latest`), plus `OpenAIProvider` and bilingual deterministic fallback
* **Maps & Hospitals:** `HospitalLookupService` (OpenStreetMap Nominatim/Overpass default + optional `GOOGLE_PLACES_API_KEY`, Haversine distance sorting)
* **Push & Payments:** Firebase Cloud Messaging (FCM) with fail-closed simulation mode when unconfigured; Multi-provider **Razorpay & Paytm** 3-tier subscriptions with 18% GST, server-side status verification, and idempotent webhooks (caregiver bookings remain cash/pay-after-service only)

---

## 3. Setup, Migration & Run Guide

### Backend Setup & Migrations
```powershell
cd backend
python -m venv venv
.\venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env
# Edit backend/.env with PostgreSQL DATABASE_URL and secret keys
.\venv\Scripts\alembic.exe upgrade head
.\venv\Scripts\uvicorn.exe app.main:app --reload --port 8000
```
API docs: `http://localhost:8000/docs`, ReDoc: `http://localhost:8000/redoc`, Health: `http://localhost:8000/health`.

### Optional External Daemons & Keys
- **Ollama (local AI):** Run `ollama serve` with `OLLAMA_BASE_URL=http://localhost:11434` and `OLLAMA_MODEL=llama3.2:latest`.
- **OpenAI / Whisper / TTS:** Set `OPENAI_API_KEY` in `backend/.env`.
- **Redis & Celery Beat:** Start Redis on `localhost:6379` and run `celery -A app.workers.celery_app worker -B --loglevel=info`.
- **Firebase FCM:** Supply service-account path in `FIREBASE_CREDENTIALS_PATH`.
- **Razorpay, Paytm & Google Places:** Supply `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, or Paytm staging/live `PAYTM_MID`, `PAYTM_MERCHANT_KEY`, `PAYTM_ENVIRONMENT`, `PAYTM_WEBSITE_NAME`, `PAYTM_CALLBACK_URL`, plus optional `GOOGLE_PLACES_API_KEY`.

### Flutter Build & Test Commands
```powershell
cd Elder-App
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub
flutter build web --no-pub
# Mobile (requires Android SDK / macOS Xcode on physical build machine):
# flutter build apk --release
```

### Physical-Device Mobile QA Checklist
Before production sign-off on Android/iOS hardware, verify:
1. Native `tel:`, `sms:`, Google Maps, and `OpenFilex` PDF/image viewing on `EmergencySosScreen`, `FamilyDashboardScreen`, `NearbyHospitalsScreen`, and `HealthRecordsScreen`.
2. Physical GPS coordinates (`geolocator`), hardware camera face scan (`FaceBiometricScreen`), biometric `local_auth`, microphone STT + TTS speaker audio, Razorpay native SDK checkout, and FCM push banner receipt.

---

## 4. Reference Deliverables

1. Zero-Gap Audit Report: [`docs/FINAL_ZERO_GAP_AUDIT_REPORT.md`](file:///d:/Elder%20Seva%20app/docs/FINAL_ZERO_GAP_AUDIT_REPORT.md)
2. Paytm Payment Gateway Integration Report: [`docs/PAYTM_PAYMENT_GATEWAY_INTEGRATION_REPORT.md`](file:///d:/Elder%20Seva%20app/docs/PAYTM_PAYMENT_GATEWAY_INTEGRATION_REPORT.md)
3. Phase 1–6 Test & Implementation Report: [`docs/PHASE_1_TO_6_COMPLETE_IMPLEMENTATION_AND_TEST_REPORT.md`](file:///d:/Elder%20Seva%20app/docs/PHASE_1_TO_6_COMPLETE_IMPLEMENTATION_AND_TEST_REPORT.md)
3. Feature Completion Matrix: [`docs/PHASE_1_TO_6_FEATURE_COMPLETION_MATRIX.md`](file:///d:/Elder%20Seva%20app/docs/PHASE_1_TO_6_FEATURE_COMPLETION_MATRIX.md)
4. System Architecture: [`docs/architecture/backend_architecture.md`](file:///d:/Elder%20Seva%20app/docs/architecture/backend_architecture.md)
5. Database & ER Diagrams: [`docs/database/database_design.md`](file:///d:/Elder%20Seva%20app/docs/database/database_design.md), [`docs/database/er_diagram.md`](file:///d:/Elder%20Seva%20app/docs/database/er_diagram.md)
6. Security & RBAC/ReBAC: [`docs/security/user_roles_and_permissions.md`](file:///d:/Elder%20Seva%20app/docs/security/user_roles_and_permissions.md), [`docs/security/security_architecture.md`](file:///d:/Elder%20Seva%20app/docs/security/security_architecture.md)
7. API & Frontend Mapping: [`docs/api/api_documentation.md`](file:///d:/Elder%20Seva%20app/docs/api/api_documentation.md), [`docs/integration/frontend_backend_mapping.md`](file:///d:/Elder%20Seva%20app/docs/integration/frontend_backend_mapping.md)
