# UNIFIED APPLICATION ARCHITECTURE
**SeniorCare / Elderly Seva Platform**
**Auditor:** Senior Backend & Systems Integration Engineer (Person 2)  
**Date:** 01 December 2026  
**Status:** UNIFIED & STANDARDIZED

---

## 1. High-Level System Architecture

```text
┌────────────────────────────────────────────────────────────────────────┐
│                        FLUTTER CLIENT APPLICATION                      │
│                  (Android, iOS, Web & Desktop Targets)                 │
├────────────────────────────────────────────────────────────────────────┤
│  Presentation Layer:                                                   │
│    - Senior Dashboard (5 Tabs: Home, Reminders, Insights, Family, More)│
│    - RAM AI Assistant (Voice STT/TTS + Chat UI + Quick Prompts)        │
│    - Health Records & Encrypted Document Viewer                        │
│    - Medicine Reminders & Transparent Bottle Adherence Animation       │
│    - Caregiver Marketplace & Doctor Directory Screens                  │
│    - Subscriptions & Razorpay Native Checkout (3 Tiers)                │
│    - Family Member Dashboard & Senior Monitoring Views                 │
│    - Caregiver Shift Management & Visit Reports                        │
│    - Admin Control Center & Caregiver Verifications                    │
├────────────────────────────────────────────────────────────────────────┤
│  Service & Network Layer:                                              │
│    - AuthApiService (JWT token management & SharedPreferences)         │
│    - ApiService (Senior healthcare, bookings, consultations, SOS)      │
│    - HealthApiService (Documents, vital signs, medicine intake)        │
│    - SubscriptionService & PaymentService (Razorpay events & orders)   │
│    - SpeechService (Microphone STT + 42% rate TTS voice synthesis)     │
└───────────────────────────────────┬────────────────────────────────────┘
                                    │ HTTPS / REST (JSON)
                                    ▼
┌────────────────────────────────────────────────────────────────────────┐
│                          FASTAPI BACKEND CORE                          │
├────────────────────────────────────────────────────────────────────────┤
│  Security & Authorization:                                             │
│    - JWT Bearer Authentication (Access & Refresh Tokens)               │
│    - ReBAC Engine (Family-Senior relationship permission checks)       │
│    - Role Guard (Senior, Family, Caregiver, Doctor, Admin)             │
│    - AES-256-GCM Envelope Encryption (StorageService)                  │
│    - YuNet & SFace Deep Learning Biometric Inference Engine            │
├────────────────────────────────────────────────────────────────────────┤
│  Application Services:                                                 │
│    - AI Assistant Orchestrator (Session memory, intent, tool calls)    │
│    - Booking Engine (State machine + concurrency double-booking mutex) │
│    - Medicine Reminder Engine (Schedules, intake logs, skip-dose)      │
│    - Doctor Directory & Family Doctor Preservation Service             │
│    - Storage & Document OCR Parsing Service                            │
│    - Razorpay Gateway & Subscription Fulfillment Service               │
│    - FCM Push Notification & Emergency SOS Broadcast Service          │
└──────────────────┬─────────────────────────────────┬───────────────────┘
                   │                                 │
                   ▼                                 ▼
┌─────────────────────────────────────┐  ┌───────────────────────────────┐
│        POSTGRESQL 16 DATABASE       │  │         REDIS & CELERY        │
│  - 37 Core Tables (UUID PKs)        │  │  - Scheduled Reminders        │
│  - Alembic Migrations Head          │  │  - Async Notification Queue   │
│  - Foreign Keys & Indexes           │  │  - Background SMS & OCR Jobs  │
└─────────────────────────────────────┘  └───────────────────────────────┘
```

---

## 2. Flutter Architecture Standards

1. **Single Entry Point (`lib/main.dart`):**
   - Configures theme, material design, routes, and auto-session restoration.
2. **Standardized Color & Typography System (`lib/core/theme/app_colors.dart`):**
   - High-contrast color palette: Primary Navy (`#1A2B49`), Accent Yellow (`#F5A623`), Sky Blue (`#4A90E2`).
   - Minimum font size 16px on body elements for elderly vision comfort.
3. **Dual-Layer API Clients:**
   - `AuthApiService`: Manages authentication headers and persistent login tokens.
   - `ApiService` / `HealthApiService`: Strongly typed domain service clients.
   - Dynamic host resolution: `10.0.2.2:8000` for Android emulator, `localhost:8000` for Web/Desktop, or custom `--dart-define=API_URL=...`.
4. **Hardware & Permissions:**
   - Microphone: `RECORD_AUDIO` (Android), `NSMicrophoneUsageDescription` (iOS).
   - Camera & Biometrics: `CAMERA`, `USE_BIOMETRIC`.

---

## 3. FastAPI Backend Architecture Standards

1. **Modular Router Structure (`app/api/v1/router.py`):**
   - Clean route aggregation across `auth`, `face`, `family`, `users`, `healthcare`, `emergency`, `caregivers`, `bookings`, `services_catalog`, `admin_marketplace`, `assistant`, `consultations`, `activity`, `notifications`, `payments`.
2. **Relational & ReBAC Access Control:**
   - Role-Based Access Control (RBAC) validates token role (`admin`, `senior`, `family_member`, `caregiver`, `doctor`).
   - Relationship-Based Access Control (ReBAC) checks `check_senior_rebac_access(senior_id, resource, action, user, db)` ensuring family members only view seniors who have actively approved their link.
3. **AI Assistant Safety Pipeline:**
   - Multi-step validation: Emergency distress bypasses confirmation; irreversible operations (e.g. logging medicines) require two-step action confirmation tokens.
4. **Database Sessions & Transactions:**
   - AsyncSession generator (`get_db`) with automatic commit on success and rollback on exceptions.

---

## 4. Security & Cryptography Specifications

* **Passwords:** Hashed with Argon2id using unique salt.
* **Biometric Templates:** SFace 512-dimension vector embeddings encrypted with AES-256-GCM before DB insertion.
* **Medical Documents:** Encrypted at rest using AES-256-GCM envelope encryption with unique per-file initialization vectors (IV).
* **Payment Webhooks & Callbacks:** Verified using server-side HMAC-SHA256 (`order_id|payment_id`).
