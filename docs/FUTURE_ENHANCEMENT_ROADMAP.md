# FUTURE ENHANCEMENT ROADMAP
**SeniorCare / Elderly Seva Platform**
**Auditor:** Senior Backend & AI Systems Architect (Person 2)  
**Date:** 01 December 2026  
**Status:** PROPOSED & CATEGORIZED (NOT IMPLEMENTED IN CURRENT PHASE)

---

## 1. Governance & Categorization Criteria

All proposed enhancements are strictly categorized by priority to prevent premature scope expansion:
* **P0 — Critical Correctness / Security:** Must be addressed before production deployment.
* **P1 — Necessary Completion:** Required to complete existing partial integrations.
* **P2 — Valuable Improvement:** High-impact enhancements for future minor releases.
* **P3 — Optional / Exploratory:** Long-term roadmap considerations.

*Note: Per master instructions, P2 and P3 enhancements are strictly deferred and not implemented in this reconciliation task.*

---

## 2. Priority Classification Matrix

| ID | Enhancement Name | Category | Priority | Target Layer | Dependencies | Complexity |
|---|---|---|---|---|---|---|
| **ENH-01** | Production Razorpay Secret Configuration | Payments | **P0** | Backend `.env` | Razorpay Merchant Account | Low |
| **ENH-02** | Production OpenAI / Gemini API Key Provisioning | AI Assistant | **P0** | Backend `.env` | OpenAI / Google AI Studio Key | Low |
| **ENH-03** | Physical Android / iOS Microphone & Speaker Testing | Mobile App | **P1** | Frontend Flutter | Physical test devices | Medium |
| **ENH-04** | Live Firebase Cloud Messaging (FCM) Credentials | Notifications | **P1** | Backend & Firebase | Google Service Account JSON | Medium |
| **ENH-05** | Real-Time Geolocation Check-In Validation | Marketplace | **P2** | Backend & Mobile | Geolocator / Maps API | Medium |
| **ENH-06** | Local Voice Model Offline Cache (Vosk / On-Device TTS) | Voice Assistant | **P2** | Mobile Flutter | flutter_vosk | High |
| **ENH-07** | Automated Pill Dispenser IoT Bluetooth Integration | Healthcare | **P3** | Mobile Flutter | BLE Hardware Device | High |
| **ENH-08** | WhatsApp Status & Medicine Reminder Dispatch | Notifications | **P3** | Backend Celery | Meta WhatsApp Business API | Medium |

---

## 3. Detailed Specifications

### ENH-01: Production Razorpay Secret Configuration (P0)
* **Problem:** Backend currently operates in development mock mode (`mock_created` orders, `pending_verification`).
* **Resolution:** Add valid `RAZORPAY_KEY_ID` and `RAZORPAY_KEY_SECRET` in `backend/.env`.
* **Acceptance Criteria:** Live UPI intent links open real banking apps; server verifies HMAC signature with bank.

### ENH-02: Production OpenAI / Gemini Key Provisioning (P0)
* **Problem:** Orchestrator falls back to `MockLLMProvider` when `OPENAI_API_KEY` is not set.
* **Resolution:** Set `OPENAI_API_KEY` in `backend/.env`.
* **Acceptance Criteria:** RAM AI responses use GPT-4o-mini with rich Hindi/English conversational nuances.

### ENH-03: Physical Android & iOS Hardware Verification (P1)
* **Problem:** Voice STT and TTS are verified in automated unit and widget tests, but require physical speaker and microphone validation on elderly devices.
* **Resolution:** Deploy APK to physical Android test device; test speech recognition in quiet and noisy environments.
* **Acceptance Criteria:** Elderly speaker at 42% rate is audible; Hindi speech recognition accurately captures *"मेरी आज की दवाई बताओ"*.

### ENH-04: Live FCM Push Delivery Verification (P1)
* **Problem:** Push notifications currently log to `activity_service` with simulated FCM dispatch if service account JSON is omitted.
* **Resolution:** Supply `firebase_service_account.json` in `backend/app/core/`.
* **Acceptance Criteria:** Real Android system tray notifications pop up when senior presses Emergency SOS.

### ENH-05: Real-Time Geolocation Check-In Validation (P2)
* **Problem:** Caregiver check-in currently records submitted latitude/longitude without enforcing a radius fence against the senior's home address.
* **Resolution:** Compute haversine distance between caregiver check-in coordinates and senior's registered address. Flag if $> 500\text{m}$.
* **Acceptance Criteria:** Caregiver cannot check in remotely; prevents fraudulent shift logs.

### ENH-06: Offline Voice Model Cache (P2)
* **Problem:** Poor internet connectivity in rural India blocks cloud STT.
* **Resolution:** Integrate on-device speech recognizer for key offline emergency keywords (*"मदद"*, *"SOS"*, *"दर्द"*).
* **Acceptance Criteria:** SOS can be voice-activated even with data turned off.
