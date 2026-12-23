# SeniorCare / Elderly Seva — Paytm Payment Gateway Integration Report

**Repository:** `https://github.com/Rishit2911/Elder-App.git`  
**Local Project Directory:** `D:\Elder Seva app`  
**Branch / Local HEAD:** `main` @ `7637d3f` (`7637d3fad38381e220bab6851389cb9252ffdf6f`)  
**Safety Compliance:** Zero commits created, zero pushes to GitHub, zero production deployments, zero edits to real `backend/.env` credentials, caregiver marketplace remains cash/pay-after-service only, subscription prices unchanged (`₹999` / `₹1,999` / `₹3,499` + 18% GST).

---

## 1. Existing Razorpay Architecture (Preserved Intact)

- **Pricing & Order Creation (`POST /api/v1/payments/create-order`):** Resolves authenticated user UUID (`_extract_user_uuid`), fetches canonical active `SubscriptionPlan` from PostgreSQL (`basic_monthly`, `family_monthly`, `premium_monthly`), calculates base + 18% GST server-side (`compute_server_pricing`, rejecting tampered client totals), persists `Payment(gateway_provider="razorpay", status="created")`, and uses `razorpay.Client` when `RAZORPAY_KEY_ID` & `RAZORPAY_KEY_SECRET` are configured (otherwise fails closed as `created_unconfigured`).
- **Verification (`POST /api/v1/payments/verify`):** Enforces order ownership (`403`), prevents duplicate capture (`409`), recomputes expected amount, verifies HMAC-SHA256 (`order_id|payment_id`), and activates/extends a unified `Subscription` row ONLY on verified signature match.
- **Webhook (`POST /api/v1/payments/webhook`):** Enforces `X-Razorpay-Signature` HMAC-SHA256 verification and idempotent handling of `payment.captured`, `payment.failed`, and `subscription.cancelled`.
- **Flutter Flow:** `PaymentCheckoutScreen` -> `SubscriptionService.createPaymentOrder` -> `PaymentService.openCheckout` (`razorpay_flutter`, mobile only) -> `SubscriptionService.verifyPayment` -> `PaymentSuccessScreen` / `PaymentFailureScreen`.

---

## 2. New Provider-Independent & Paytm Architecture

- **Gateway Abstraction ([payment_gateways.py](file:///d:/Elder%20Seva%20app/backend/app/services/payment_gateways.py)):**
  - `PaymentProvider` abstract base class defining provider-agnostic checkout initiation & configuration checks.
  - `RazorpayPaymentProvider` preserving 100% of existing Razorpay logic & test compatibility.
  - `PaytmPaymentProvider` implementing official Paytm Payments Gateway REST APIs (`https://securestage.paytmpayments.com` in staging, `https://securegw.paytmpayments.com` in production) with official `paytmchecksum` (`1.7.0` + `pycryptodome`) signatures.
  - `PaymentOrchestrator` selecting `"razorpay"` vs `"paytm"`, managing canonical pricing, and providing shared atomic subscription activation/extension (`activate_or_extend_subscription`) powering `GET /api/v1/subscriptions/entitlement` across both gateways.

### Provider Comparison & Feature Matrix

| Capability | Razorpay (`razorpay`) | Paytm (`paytm`) | Booking Cash (`cash` / `pay_after_service`) |
| :--- | :--- | :--- | :--- |
| **Usage Scope** | Subscriptions (`one_time`) | Subscriptions (`one_time` + guarded `recurring`) | Caregiver shifts ONLY (Phase 4) |
| **Server-Side Pricing (Base + 18% GST)** | Yes (`compute_server_pricing`) | Yes (`compute_server_pricing`) | Booking rate-based (unchanged) |
| **Cryptographic Verification** | HMAC-SHA256 (`order\|payment`) | `PaytmChecksum` AES-128 + SHA-256 (`CHECKSUMHASH` / `head.signature`) | Role-based confirm (`Caregiver` / `Admin`) |
| **Authoritative Server Status Check** | HMAC + webhook `payment.captured` | Mandatory S2S `POST /v3/order/status` | DB booking status |
| **Android / iOS Flutter SDK** | `razorpay_flutter ^1.4.7` | `paytmpayments_allinonesdk ^1.0.5` | N/A |
| **Flutter Web Support** | Explicit Web unsupported failure notice | Supported via `Paytm.CheckoutJS` ([paytm_checkout_bridge_web.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/core/utils/paytm_checkout_bridge_web.dart)) | Yes |
| **Pending Verification UX** | DB `pending_verification` | Dedicated `PaymentPendingScreen` + live re-verify | Pending settlement |
| **Webhook Replay Protection** | `payment.status == 'captured'` | `PaymentWebhookEvent` DB unique index (`provider_name`, `event_key`) | N/A |
| **Recurring / Auto-Renewal** | Subscription cancellation / webhook sync | `NATIVE_SUBSCRIPTION`, `renew`, `checkStatus`, `cancel` (gated by `PAYTM_SUBSCRIPTION_ENABLED`) | N/A |

---

## 3. Backend Files Added & Updated

- **Added:**
  - [payment_gateways.py](file:///d:/Elder%20Seva%20app/backend/app/services/payment_gateways.py) — `PaymentProvider`, `RazorpayPaymentProvider`, `PaytmPaymentProvider`, `PaymentOrchestrator`
  - [2026_12_12_2245-8b9c0d1e2f3a_add_paytm_gateway_and_webhooks.py](file:///d:/Elder%20Seva%20app/backend/migrations/versions/2026_12_12_2245-8b9c0d1e2f3a_add_paytm_gateway_and_webhooks.py) — Single linear Alembic migration (`7a8b9c0d1e2f -> 8b9c0d1e2f3a`)
  - [test_paytm_payment_gateway.py](file:///d:/Elder%20Seva%20app/backend/tests/test_paytm_payment_gateway.py) — Paytm unit, integration, webhook replay, security & recurring tests
- **Modified:**
  - [config.py](file:///d:/Elder%20Seva%20app/backend/app/core/config.py) & [.env.example](file:///d:/Elder%20Seva%20app/backend/.env.example) — Staging-default Paytm configuration (`PAYTM_MID`, `PAYTM_MERCHANT_KEY`, `PAYTM_ENVIRONMENT`, `PAYTM_WEBSITE_NAME`, `PAYTM_CALLBACK_URL`, `PAYTM_CHANNEL_ID`, `PAYTM_INDUSTRY_TYPE`, `PAYTM_WEBHOOK_SECRET`, `PAYTM_SUBSCRIPTION_ENABLED`)
  - [requirements.txt](file:///d:/Elder%20Seva%20app/backend/requirements.txt) — Added `paytmchecksum>=1.7.0` and `pycryptodome>=3.20.0`
  - [payments.py (models)](file:///d:/Elder%20Seva%20app/backend/app/models/payments.py) & [\_\_init\_\_.py](file:///d:/Elder%20Seva%20app/backend/app/models/__init__.py) — Extended `Subscription` & `Payment`; added `PaymentWebhookEvent`
  - [payments.py (schemas)](file:///d:/Elder%20Seva%20app/backend/app/schemas/payments.py) — Added Paytm initiation, verification & recurring subscription schemas
  - [payments.py (API router)](file:///d:/Elder%20Seva%20app/backend/app/api/v1/payments.py) — Added Paytm routes, provider capability endpoint, and multi-provider subscription cancellation/history

---

## 4. Flutter Files Added & Updated

- **Added:**
  - [paytm_checkout_bridge.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/core/utils/paytm_checkout_bridge.dart), [paytm_checkout_bridge_stub.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/core/utils/paytm_checkout_bridge_stub.dart) (`paytmpayments_allinonesdk` for Android/iOS), [paytm_checkout_bridge_web.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/core/utils/paytm_checkout_bridge_web.dart) (`Paytm.CheckoutJS` Web interop)
  - [payment_pending_screen.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/features/senior/subscriptions/payment_pending_screen.dart) — Honest `pending_verification` UI with live `"Verify Status Now"` server recheck
  - [paytm_payment_test.dart](file:///d:/Elder%20Seva%20app/Elder-App/test/paytm_payment_test.dart) — Provider selection, unconfigured fail-closed, cancellation, pending -> verified transition, and multi-provider ledger widget tests
- **Modified:**
  - [pubspec.yaml](file:///d:/Elder%20Seva%20app/Elder-App/pubspec.yaml) & [pubspec.lock](file:///d:/Elder%20Seva%20app/Elder-App/pubspec.lock) — Added `paytmpayments_allinonesdk: ^1.0.5` and `web: ^1.1.2`
  - [subscription_model.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/data/models/subscription_model.dart) — Added `providerName`, `providerSubscriptionId`, `mandateStatus`, `paymentMode`, `billingInterval`, `internalOrderId`, `paymentMethod`, `paymentFlow`, `failureReason`, `verifiedAt`
  - [subscription_service.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/data/services/subscription_service.dart) — Added `getPaymentProviders()`, `initiatePaytmPayment()`, `verifyPaytmPayment()`, `checkEntitlement()`
  - [payment_service.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/data/services/payment_service.dart) — Preserved Razorpay `openCheckout()` and added `openPaytmCheckout()`
  - [payment_checkout_screen.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/features/senior/subscriptions/payment_checkout_screen.dart) — Gateway selector (`Razorpay` / `Paytm`), double-tap lock, loading overlay, Paytm initiate -> checkout -> verify -> entitlement refresh
  - [payment_success_screen.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/features/senior/subscriptions/payment_success_screen.dart), [payment_failure_screen.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/features/senior/subscriptions/payment_failure_screen.dart), [subscription_management_screen.dart](file:///d:/Elder%20Seva%20app/Elder-App/lib/features/senior/subscriptions/subscription_management_screen.dart) — Gateway labels, retry gateway preservation, and multi-provider payment history badges

---

## 5. Database Schema & Migration Details

- **Revision:** `8b9c0d1e2f3a` (`down_revision = 7a8b9c0d1e2f`, single linear head verified).
- **Columns Added to `subscriptions`:** `provider_name` (indexed), `provider_subscription_id` (indexed), `mandate_status`, `payment_mode`, `billing_interval`, `updated_at`.
- **Columns Added to `payments`:** `plan_code`, `billing_interval`, `internal_order_id` (unique index), `payment_method`, `payment_flow`, `provider_subscription_id` (indexed), `provider_response_ref`, `failure_reason`, `verified_at`, `updated_at`, plus indexes on `gateway_order_id`, `gateway_payment_id`, and partial unique constraint `uq_payments_captured_provider_txn` (`(gateway_provider, gateway_payment_id)` where `gateway_payment_id IS NOT NULL AND status IN ('captured', 'paid')`).
- **New Table `payment_webhook_events` (`51` total PostgreSQL tables):** `id`, `provider_name`, `event_key`, `gateway_order_id`, `gateway_payment_id`, `provider_subscription_id`, `event_type`, `processing_status`, `summary_message`, `received_at`, `processed_at`, unique `(provider_name, event_key)`.
- **Isolated Rollback Check:** Verified on temporary database `seniorcare_mig_verify` (cloned schema -> `downgrade 7a8b9c0d1e2f` -> `upgrade 8b9c0d1e2f3a` -> `51` tables intact -> dropped cleanly).

---

## 6. API Endpoints Added / Updated

- `GET /api/v1/payments/providers` — Non-sensitive gateway capabilities & readiness (`razorpay`, `paytm`).
- `POST /api/v1/payments/create-order` — Razorpay default (unchanged) + optional `provider="paytm"` delegation.
- `POST /api/v1/payments/paytm/initiate` — Initiate one-time Paytm order & `txnToken`.
- `POST /api/v1/payments/paytm/verify` — Authoritative server-to-server Paytm Transaction Status check + checksum validation + activation.
- `POST /api/v1/payments/paytm/webhook` — Paytm callback & webhook receiver (`CHECKSUMHASH`/`signature` verified, replay-safe, out-of-order safe).
- `POST /api/v1/payments/paytm/subscription/initiate` — Paytm recurring mandate authorization (`NATIVE_SUBSCRIPTION`, gated by `PAYTM_SUBSCRIPTION_ENABLED`).
- `POST /api/v1/payments/paytm/subscription/renew` — Merchant-triggered subscription renewal collection (`subsId`).
- `POST /api/v1/payments/paytm/subscription/status` — Subscription mandate status synchronization (`subsId`).
- Updated `GET /api/v1/payments/history`, `GET /api/v1/subscriptions/current`, `POST /api/v1/subscriptions/cancel`, and `GET /api/v1/subscriptions/entitlement` (`155` total OpenAPI paths).

---

## 7 & 8. Staging Configuration & Merchant Credential Requirements

Set these variables in `backend/.env` (never commit `.env` or put `PAYTM_MERCHANT_KEY` in Flutter):
- `PAYTM_MID`: Merchant ID from Paytm Dashboard -> Developer Settings -> API Keys (Staging Test Key or Production Live Key).
- `PAYTM_MERCHANT_KEY`: Secret Merchant Key (kept strictly on FastAPI backend).
- `PAYTM_ENVIRONMENT`: `"staging"` (uses `https://securestage.paytmpayments.com`) or `"production"` (uses `https://securegw.paytmpayments.com`).
- `PAYTM_WEBSITE_NAME`: `"WEBSTAGING"` for staging; assigned merchant website name (typically `"DEFAULT"`) in production.
- `PAYTM_CALLBACK_URL`: Public HTTPS webhook/callback URL (leave empty in dev to use Paytm's default `/theia/paytmCallback?ORDER_ID={order_id}`).
- `PAYTM_SUBSCRIPTION_ENABLED`: `"false"` by default; set `"true"` only after Paytm approves recurring/UPI AutoPay/e-Mandate permissions on the MID.

---

## 9, 10 & 11. Initiation, Verification & Webhook Workflows

1. **Initiation:** User chooses Paytm -> Flutter calls `POST /api/v1/payments/paytm/initiate` -> Backend validates plan, calculates base + 18% GST, creates internal `Payment(status="created")`, signs body with `paytmchecksum.generateSignature`, calls Paytm `/theia/api/v1/initiateTransaction`, returns `mid`, `gateway_order_id`, `txn_token`, `amount`, and `callback_url` (no key secret!).
2. **Checkout & S2S Verification:** Flutter launches `PaytmPaymentsAllinonesdk.startTransaction` (Android/iOS) or `Paytm.CheckoutJS` (Web). On completion, Flutter calls `POST /api/v1/payments/paytm/verify`. Backend verifies optional `CHECKSUMHASH`, ALWAYS calls Paytm `POST /v3/order/status`, validates `mid`, `orderId`, `txnAmount`, `currency == "INR"`, and non-empty `txnId`. Only verified `TXN_SUCCESS` activates/extends `Subscription` and updates `status = "captured"`. `PENDING` stays `"pending_verification"` without entitlement; `TXN_FAILURE` stores `failure_reason` and returns `422`.
3. **Webhook (`POST /api/v1/payments/paytm/webhook`):** Exposed over HTTPS port `443` in staging/production. Accepts `application/x-www-form-urlencoded` or JSON, validates `CHECKSUMHASH` + `MID`, inserts unique `(provider_name, event_key)` in `payment_webhook_events`, prevents late `PENDING`/`FAILURE` webhooks from downgrading captured orders, and runs server-to-server status verification before activating or renewing entitlements.

---

## 12. Recurring Payments & Merchant Approval Requirements

Paytm recurring subscriptions (`NATIVE_SUBSCRIPTION`, `renew`, `checkStatus`, `cancel`) are implemented with dedicated DB mandate columns (`provider_name`, `provider_subscription_id`, `mandate_status`, `payment_mode`, `billing_interval`) cleanly isolated from Razorpay. **Notice:** Paytm requires explicit merchant onboarding/KYC approval for recurring instruments (UPI AutoPay, Cards standing instructions, e-Mandate). Therefore `PAYTM_SUBSCRIPTION_ENABLED` defaults to `false` so unapproved merchants receive an honest `400` directing them to one-time Paytm payments until approval is granted. **Live recurring debits have NOT been run without staging credentials.**

---

## 13. Security Controls Audited

- Merchant keys (`PAYTM_MERCHANT_KEY`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`) exist only server-side and are never returned in API responses or logs.
- Plan pricing and 18% GST are enforced server-side (`400` on mismatch).
- Every order is bound to authenticated `user_id` (`403` cross-user isolation).
- Client-reported `TXN_SUCCESS` values are never trusted; authoritative `POST /v3/order/status` verification is mandatory.
- Replay, duplicate capture (`409`), duplicate `txnId` (`uq_payments_captured_provider_txn`), and webhook replay (`uq_webhook_provider_event_key`) are enforced at both application and PostgreSQL levels.
- No card numbers, CVVs, or raw credential payloads are stored or logged.

---

## 14, 15, 16 & 17. Automated Test & Verification Results

| Verification Check | Observed Result |
| :--- | :--- |
| **Backend Compile** (`python -m compileall -q app tests`) | **Exit `0`** |
| **Full Backend Pytest Suite** (`pytest tests\ -q`) | **`199 passed, 1 warning in 30.25s`** (`0` failures; includes new `test_paytm_payment_gateway.py` + all Razorpay suites in `test_phase6_payments_subscriptions.py` & `test_phase6_subscriptions_payments.py`) |
| **Flutter Static Analyzer** (`flutter analyze --no-pub --no-fatal-infos`) | **`0 errors, 0 warnings, 125 info issues`** |
| **Full Flutter Test Suite** (`flutter test --no-pub`) | **`67 passed, 0 failed`** (`All tests passed!`, includes `paytm_payment_test.dart` & `phase6_subscriptions_payments_test.dart`) |
| **Flutter Web Release Build** (`flutter build web --no-pub`) | **`√ Built build\web` in `26.6s`** (`exit 0`) |
| **Isolated Migration Downgrade & Re-Upgrade** | `8b9c0d1e2f3a -> 7a8b9c0d1e2f -> 8b9c0d1e2f3a` **PASS** (`51` PG tables, single linear head) |
| **Paytm Staging Live API Calls** | **Not executed** (`PAYTM_MID` & `PAYTM_MERCHANT_KEY` unset on local workstation; HTTP flows verified with signed checksum & mocked Paytm server responses) |

---

## 18. Known Limitations

1. Live Paytm staging/production API roundtrips (`initiateTransaction`, `/v3/order/status`, webhook delivery, and Android/iOS All-in-One SDK UI) await merchant staging credentials (`PAYTM_MID`, `PAYTM_MERCHANT_KEY`) and physical device / HTTPS webhook tunnel setup.
2. Paytm Web `CheckoutJS` compiled cleanly inside `flutter build web`, and browser execution requires valid staging `PAYTM_MID` + whitelisted domain/localhost in Paytm Dashboard.
3. Recurring mandate collection (`PAYTM_SUBSCRIPTION_ENABLED=true`) awaits Paytm recurring merchant approval.
4. Caregiver marketplace bookings remain intentionally excluded from Razorpay and Paytm (cash / pay-after-service only).

---

## 19. Production Activation Checklist

- [ ] Obtain Production `PAYTM_MID`, `PAYTM_MERCHANT_KEY`, and `PAYTM_WEBSITE_NAME` (from Paytm Merchant Dashboard after KYC).
- [ ] Set `PAYTM_ENVIRONMENT=production` and HTTPS webhook URL (`https://<domain>/api/v1/payments/paytm/webhook`) in production secrets (never in Git).
- [ ] Whitelist production Web domain & mobile app package (`com.example.elderly_seva`) on Paytm Dashboard if using CheckoutJS / All-in-One SDK.
- [ ] Execute staging E2E test purchase (UPI/Card success, cancellation, pending -> captured, webhook replay) using Paytm test credentials before switching to production keys.
- [ ] Verify Paytm recurring approval before setting `PAYTM_SUBSCRIPTION_ENABLED=true`.
- [ ] Run `alembic upgrade head` (`8b9c0d1e2f3a`) against production PostgreSQL.
