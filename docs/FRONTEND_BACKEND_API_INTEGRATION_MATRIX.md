# FRONTEND-BACKEND API INTEGRATION MATRIX
**SeniorCare / Elderly Seva Platform**
**Auditor:** Senior Backend & Systems Integration Engineer (Person 2)  
**Date:** 01 December 2026  
**Status:** COMPLETE & VERIFIED

---

## 1. Master API Integration Matrix

| Feature | Flutter Screen | Flutter Model | Flutter Service | HTTP Method | API Endpoint | Request Schema | Response Schema | Backend Route | Backend Service | Database Model | Auth | Authorization | Status |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **User Login** | `login_screen.dart` | `UserModel` | `AuthApiService` | POST | `/api/v1/auth/login` | `{"phone_number", "password"}` | `{"access_token", "refresh_token", "user"}` | `auth.py` | `auth_service` | `User` | Public | None | **VERIFIED** |
| **User Registration** | `registration_screen.dart` | `UserModel` | `AuthApiService` | POST | `/api/v1/auth/register` | `{"phone_number", "email", "password", "role"}` | `{"access_token", "user"}` | `auth.py` | `auth_service` | `User` | Public | None | **VERIFIED** |
| **Face Biometric Login** | `face_biometric_screen.dart` | `UserModel` | `AuthApiService` | POST | `/api/v1/face/verify` | Multipart `image` + `phone_number` | `{"access_token", "similarity", "verified"}` | `face.py` | `face_service` | `FaceProfile` | Public | None | **VERIFIED** |
| **Senior Dashboard Summary** | `home_tab.dart` | `HealthRecordModel` | `ApiService` | GET | `/api/v1/healthcare/seniors/{id}/dashboard-summary` | None | `{"senior", "vitals", "today_medicines"}` | `healthcare.py` | `healthcare_service` | `SeniorProfile`, `HealthRecord` | Bearer JWT | Senior / Linked Family | **VERIFIED** |
| **Medicines Schedule** | `medicines_screen.dart` | `MedicineModel` | `HealthApiService` | GET | `/api/v1/healthcare/seniors/{id}/medicines` | Query `status`, `date` | `{"schedules": [...]}` | `healthcare.py` | `medicine_reminder_service` | `MedicineSchedule` | Bearer JWT | ReBAC (view) | **VERIFIED** |
| **Log Medicine Intake** | `medicines_screen.dart` | `MedicineModel` | `HealthApiService` | POST | `/api/v1/healthcare/intake/{id}` | `{"status": "taken"\|"skipped", "reason"}` | `{"success": true, "intake_log"}` | `healthcare.py` | `medicine_reminder_service` | `MedicineIntakeLog` | Bearer JWT | Senior / Admin | **VERIFIED** |
| **Upload Medical Document** | `health_records_screen.dart` | `HealthDocumentModel` | `HealthApiService` | POST | `/api/v1/healthcare/seniors/{id}/documents` | Multipart file + `title`, `type` | `{"document_id", "summary", "parsed_data"}` | `healthcare.py` | `storage_service`, `document_parser_service` | `HealthDocumentRecord` | Bearer JWT | ReBAC (edit) | **VERIFIED** |
| **Trigger Emergency SOS** | `emergency_sos_screen.dart` | `SosContactModel` | `ApiService` | POST | `/api/v1/emergency/sos` | `{"senior_id", "latitude", "longitude", "reason"}` | `{"sos_event_id", "alerted_contacts"}` | `emergency.py` | `fcm_service`, `activity_service` | `SosEvent` | Bearer JWT | Senior / Family | **VERIFIED** |
| **Caregiver Discovery** | `book_caregiver_screen.dart` | `CaregiverProfile` | `ApiService` | GET | `/api/v1/caregivers/search` | Query `city`, `service_type`, `max_rate` | `{"caregivers": [...]}` | `caregivers.py` | `caregiver_service` | `CaregiverProfile` | Bearer JWT | Authenticated | **VERIFIED** |
| **Create Caregiver Booking** | `book_caregiver_screen.dart` | `BookingModel` | `ApiService` | POST | `/api/v1/bookings` | `{"caregiver_id", "service_date", "start_time"}` | `{"booking_id", "status": "pending"}` | `bookings.py` | `booking_service` | `Booking` | Bearer JWT | Senior / Family | **VERIFIED** |
| **Caregiver Shift Check-In** | `caregiver_dashboard_screen.dart` | `VisitReport` | `ApiService` | POST | `/api/v1/bookings/{id}/check-in` | `{"latitude", "longitude"}` | `{"status": "in_progress", "check_in_time"}` | `bookings.py` | `visit_report_service` | `Booking` | Bearer JWT | Caregiver (assigned) | **VERIFIED** |
| **Caregiver Visit Report** | `caregiver_dashboard_screen.dart` | `VisitReport` | `ApiService` | POST | `/api/v1/bookings/{id}/visit-report` | `{"tasks_completed", "vitals", "notes"}` | `{"report_id", "status": "completed"}` | `bookings.py` | `visit_report_service` | `VisitReport` | Bearer JWT | Caregiver (assigned) | **VERIFIED** |
| **Doctor Directory** | `doctor_consultation_screen.dart` | `DoctorModel` | `ApiService` | GET | `/api/v1/consultations/doctors` | Query `specialization`, `city` | `{"doctors": [...]}` | `consultations.py` | `doctor_directory_service` | `DoctorProfile` | Bearer JWT | Authenticated | **VERIFIED** |
| **Nearby Hospitals** | `nearby_hospitals_screen.dart` | `HospitalModel` | `ApiService` | GET | `/api/v1/consultations/nearby-hospitals` | Query `lat`, `lng`, `radius_km` | `{"hospitals": [...]}` | `consultations.py` | `doctor_directory_service` | Static / GIS | Bearer JWT | Authenticated | **VERIFIED** |
| **AI Assistant Text Chat** | `ai_assistant_screen.dart` | `ChatMessage` | `ApiService` | POST | `/api/v1/assistant/chat` | `{"message", "language", "session_id"}` | `{"response_text", "reply_text", "detected_intent", "action_card"}` | `assistant.py` | `ai_orchestrator` | `AIConversation`, `AIMessage` | Bearer JWT | Senior / Linked Family + Session Owner | **VERIFIED** |
| **AI Voice Interaction & STT** | `ai_assistant_screen.dart` | `VoiceQueryResponse` | `SpeechService` | POST | `/api/v1/assistant/voice/interact`, `/voice/transcribe` | Multipart `audio_file`, `senior_id` | `{"transcription", "response_text", "provider", "is_mock"}` | `assistant.py` | `speech_service`, `ai_orchestrator` | `AIConversation`, `AIMessage` | Bearer JWT | ReBAC (before STT) | **VERIFIED (Mock Fallback)** |
| **AI Conversation History** | `ai_assistant_screen.dart` | `ChatMessage` | `ApiService` | GET | `/api/v1/assistant/history` | Query `session_id`, `senior_id` | `{"session_id", "messages": [...], "count"}` | `assistant.py` | `ai_orchestrator` | `AIConversation`, `AIMessage` | Bearer JWT | Senior / Linked Family + Session Owner | **VERIFIED** |
| **Clear AI Conversation** | `ai_assistant_screen.dart` | None | `ApiService` | DELETE | `/api/v1/assistant/history` | `{"session_id", "senior_id"}` | `{"success": true, "message"}` | `assistant.py` | `ai_orchestrator` | `AIConversation` | Bearer JWT | Senior / Linked Family + Session Owner | **VERIFIED** |
| **Confirm Staged Action** | `ai_assistant_screen.dart` | `ActionCard` | `ApiService` | POST | `/api/v1/assistant/actions/{id}/confirm` | `{"confirmation_token", "decision"}` | `{"action_id", "confirmation_status"}` | `assistant.py` | `ai_tools` | `AIActionLog` | Bearer JWT | Initiating User + ReBAC | **VERIFIED** |
| **Subscription Plans Catalog** | `subscription_plans_screen.dart` | `SubscriptionPlanModel` | `SubscriptionService` | GET | `/api/v1/subscriptions/plans` | None | `{"plans": [3 tiers], "source"}` | `payments.py` | DB Query / Catalog | `SubscriptionPlan` | Bearer JWT | Authenticated | **VERIFIED** |
| **Current User Subscription** | `subscription_management_screen.dart` | `UserSubscriptionModel` | `SubscriptionService` | GET | `/api/v1/subscriptions/current` | None | `{"is_active", "plan_name", "status"}` | `payments.py` | DB Query | `Subscription` | Bearer JWT | Authenticated | **VERIFIED** |
| **Cancel Subscription** | `subscription_management_screen.dart` | None | `SubscriptionService` | POST | `/api/v1/subscriptions/cancel` | `{"subscription_id", "reason"}` | `{"success": true, "message"}` | `payments.py` | DB Update | `Subscription` | Bearer JWT | Authenticated | **VERIFIED** |
| **Create Razorpay Order** | `payment_checkout_screen.dart` | `PaymentOrderRequest` | `SubscriptionService` | POST | `/api/v1/payments/create-order` | `{"plan_code", "amount_inr", "billing_interval"}` | `{"gateway_order_id", "amount_paise", "key_id"}` | `payments.py` | Razorpay Client / Mock | `Payment` | Bearer JWT | Authenticated | **VERIFIED** |
| **Verify Razorpay Payment** | `payment_checkout_screen.dart` | `PaymentVerificationRequest` | `SubscriptionService` | POST | `/api/v1/payments/verify` | `{"razorpay_order_id", "razorpay_payment_id", "razorpay_signature"}` | `{"is_verified", "status", "subscription_id"}` | `payments.py` | HMAC-SHA256 | `Payment`, `Subscription` | Bearer JWT | Authenticated | **VERIFIED** |
| **Payment History Ledger** | `subscription_management_screen.dart` | `PaymentTransactionModel` | `SubscriptionService` | GET | `/api/v1/payments/history` | None | `{"transactions": [...], "count"}` | `payments.py` | DB Query | `Payment` | Bearer JWT | Authenticated | **VERIFIED** |

---

## 2. API Contract Guarantees

1. **Dual Schema Compatibility:**
   - Responses support both new field names and Person 1 legacy aliases (e.g. `reply_text` + `response_text`, `audio_tts_url` + `audio_url`).
2. **ReBAC Context Enforcement:**
   - Every protected route verifies user-to-senior relationship permissions before exposing medical records or vitals.
3. **Paise-to-Rupee Currency Conversion:**
   - Orders generated in rupees (`amount_inr`) are safely converted to integer paise (`amount_paise = int(amount_inr * 100)`) for Razorpay compliance.
