# DATABASE AND MIGRATION AUDIT
**SeniorCare / Elderly Seva Platform**
**Auditor:** Senior Backend & Database Systems Engineer (Person 2)  
**Date:** 01 December 2026  
**Target Engine:** PostgreSQL 16 (Port 5432)  
**Database Name:** `seniorcare_db`  
**Current Alembic Head:** `7a8b9c0d1e2f`

---

## 1. Alembic Migration History & Current Head

The production database is managed exclusively via Alembic async migrations in `backend/migrations/versions`.
The migration chain is strictly linear with no forks:

```text
2026_11_07_0739 (045b65eefb24) - initial_37_tables
       │
       ▼
2026_11_10_2105 (1a2b3c4d5e6f) - add_user_consents
       │
       ▼
2026_11_17_1500 (3c4d5e6f7a8b) - phase3_health_family_tables
       │
       ▼
2026_11_25_1600 (4d5e6f7a8b9c) - phase3_person2_final
       │
       ▼
2026_11_30_2000 (5e6f7a8b9c0d) - phase4_marketplace_doctor_tables
       │
       ▼
2026_11_30_2015 (6f7a8b9c0d1e) - update_caregiver_verification_status_check
       │
       ▼
2026_11_30_2300 (7a8b9c0d1e2f) - phase5_ai_assistant_tables [HEAD]
```

---

## 2. Core Tables by Domain

### 1. User & Identity Domain
- `users` (id UUID PK, phone_number UNIQUE, email UNIQUE, hashed_password, role, is_active, is_verified, created_at, updated_at)
- `user_profiles` (user_id FK, full_name, avatar_url, date_of_birth, gender, address, city, state, postal_code)
- `senior_profiles` (id UUID PK, user_id FK, emergency_medical_notes, blood_group, mobility_level)
- `family_profiles` (id UUID PK, user_id FK, relationship_type, is_primary_caregiver)
- `user_consents` (id UUID PK, user_id FK, consent_type, is_granted, granted_at)
- `face_profiles` (id UUID PK, user_id FK, embedding_vector, model_name, created_at)

### 2. Healthcare & Medicines Domain
- `health_records` (id UUID PK, senior_id FK, title, record_type, vital_bp_systolic, vital_bp_diastolic, vital_blood_glucose, vital_heart_rate)
- `health_documents` (id UUID PK, senior_id FK, title, record_type, file_path, file_mime_type, document_date, doctor_or_hospital, diagnosis, is_family_shared)
- `senior_allergies` (id UUID PK, senior_id FK, allergy_name, severity, notes)
- `senior_conditions` (id UUID PK, senior_id FK, condition_name, diagnosis_date, notes)
- `medicines` (id UUID PK, senior_id FK, name, dosage, form, instructions, is_active)
- `medicine_schedules` (id UUID PK, medicine_id FK, senior_id FK, time_of_day, dosage_quantity, status)
- `medicine_intake_logs` (id UUID PK, schedule_id FK, status: 'taken'|'skipped', timestamp, skip_reason)

### 3. Emergency SOS & Family Domain
- `emergency_contacts` (id UUID PK, senior_id FK, name, phone_number, relationship, priority_order)
- `sos_events` (id UUID PK, senior_id FK, status: 'active'|'resolved', latitude, longitude, reason, triggered_at, resolved_at)
- `family_relationships` (id UUID PK, senior_id FK, family_user_id FK, access_level, is_confirmed)

### 4. Marketplace & Doctor Directory Domain
- `caregiver_profiles` (id UUID PK, user_id FK, full_name, bio, hourly_rate_inr, experience_years, verification_status, average_rating, total_reviews)
- `caregiver_services` (id UUID PK, caregiver_id FK, service_name, description, rate_inr)
- `caregiver_availabilities` (id UUID PK, caregiver_id FK, day_of_week, start_time, end_time)
- `bookings` (id UUID PK, senior_id FK, caregiver_id FK, service_id FK, start_datetime, end_datetime, status, total_amount_inr)
- `booking_status_histories` (id UUID PK, booking_id FK, from_status, to_status, changed_by_user_id FK, notes)
- `visit_reports` (id UUID PK, booking_id FK, check_in_time, check_out_time, tasks_completed, vitals_observed, caregiver_notes)
- `reviews` (id UUID PK, reviewer_user_id FK, target_type: 'caregiver'|'doctor', target_id UUID, rating, review_text)
- `doctor_profiles` (id UUID PK, user_id FK, full_name, specialization, clinic_name, clinic_address, clinic_city, contact_phone, is_family_doctor)
- `marketplace_disputes` (id UUID PK, booking_id FK, raised_by_user_id FK, dispute_reason, status, resolution_notes)

### 5. Payments & Subscriptions Domain
- `subscription_plans` (id UUID PK, plan_code UNIQUE, name, description, price_inr, billing_interval, features_json, is_active)
- `subscriptions` (id UUID PK, user_id FK, plan_id FK, status: 'active'|'cancelled'|'expired', start_date, end_date, auto_renew)
- `payments` (id UUID PK, user_id FK, booking_id FK NULL, subscription_id FK NULL, amount, currency, gateway_provider, gateway_order_id, gateway_payment_id, status, receipt_url)

### 6. AI Voice Assistant Domain
- `ai_conversations` (id UUID PK, senior_id FK, user_id FK, title, is_active, created_at, updated_at)
- `ai_messages` (id UUID PK, conversation_id FK, role: 'user'|'assistant'|'system', content, detected_language, detected_intent, audio_url, latency_ms)
- `ai_action_logs` (id UUID PK, conversation_id FK, senior_id FK, action_name, action_parameters, confirmation_token, confirmation_status: 'pending'|'confirmed'|'cancelled', expires_at)

---

## 3. Discrepancy Reconciliation: MySQL vs PostgreSQL

Person 1 included `database/schema.sql`, `setup_db.py`, and `setup_database.ps1` in her branch containing MySQL/MariaDB DDL (`ENGINE=InnoDB`, `TINYINT(1)`, `UUID()`).
* **Resolution:** The production platform operates strictly on **PostgreSQL 16** with SQLAlchemy 2.0 Async (`asyncpg`).
* The MySQL scripts in `database/` serve purely as reference specifications from Person 1's mock tools. No production tables were altered or dropped.
* All foreign key constraints, indexes, and UUID column types are strictly verified and enforced in PostgreSQL.
