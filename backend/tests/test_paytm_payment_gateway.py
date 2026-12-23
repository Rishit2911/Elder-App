import json
import random
import uuid
from datetime import date, timedelta
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.models.payments import Payment, PaymentWebhookEvent, Subscription
from app.services.payment_gateways import PaytmPaymentProvider, payment_orchestrator


TEST_PAYTM_MID = "TESTMERCHANT123456"
TEST_PAYTM_KEY = "PaytmSecretKey1234567890"  # 24-char test key (staging mock only)


def _register_and_login_senior(client: TestClient, tag: str = "ptm"):
    phone = f"+9196{random.randint(10000000, 99999999)}"
    email = f"paytm.{tag}.{uuid.uuid4().hex[:6]}@example.com"
    password = "PaytmTestPassword123!"
    reg = client.post(
        "/api/v1/auth/register/senior",
        json={
            "fullName": f"Paytm Test {tag}",
            "phoneNumber": phone,
            "email": email,
            "password": password,
            "dateOfBirth": "1952-05-14",
            "emergencyNotes": "None",
        },
    )
    assert reg.status_code == 201, reg.text
    uid = uuid.UUID(reg.json()["data"]["userId"])
    login = client.post(
        "/api/v1/auth/login",
        json={"emailOrPhone": phone, "password": password, "role": "senior"},
    )
    assert login.status_code == 200, login.text
    return uid, login.json()["data"]["access_token"]


def _signed_paytm_status_response(
    *,
    mid: str,
    order_id: str,
    txn_id: str,
    amount_str: str,
    status_str: str,
    payment_mode: str = "UPI",
    currency: str = "INR",
    result_msg: str = "Txn Success",
    merchant_key: str = TEST_PAYTM_KEY,
    subs_id: str | None = None,
) -> dict:
    body = {
        "resultInfo": {
            "resultStatus": status_str,
            "resultCode": "01" if status_str == "TXN_SUCCESS" else "227",
            "resultMsg": result_msg,
        },
        "mid": mid,
        "orderId": order_id,
        "txnId": txn_id,
        "txnAmount": amount_str,
        "txnCurrency": currency,
        "paymentMode": payment_mode,
    }
    if subs_id:
        body["subsId"] = subs_id
    sig = PaytmPaymentProvider.generate_checksum_for_body(body, merchant_key)
    return {"head": {"responseTimestamp": "1734000000", "version": "v1", "signature": sig}, "body": body}


def test_paytm_checksum_generation_and_verification_unit():
    provider = PaytmPaymentProvider()
    body = {"mid": TEST_PAYTM_MID, "orderId": "PTM_UNIT_1", "txnAmount": {"value": "1178.82", "currency": "INR"}}
    sig = provider.generate_checksum_for_body(body, TEST_PAYTM_KEY)
    assert sig
    assert provider.verify_checksum_for_body(body, TEST_PAYTM_KEY, sig) is True
    tampered = dict(body, orderId="PTM_HACKED")
    assert provider.verify_checksum_for_body(tampered, TEST_PAYTM_KEY, sig) is False

    cb_params = {"MID": TEST_PAYTM_MID, "ORDERID": "PTM_UNIT_1", "TXNAMOUNT": "1178.82", "STATUS": "TXN_SUCCESS"}
    import paytmchecksum
    cb_sig = paytmchecksum.generateSignature(cb_params, TEST_PAYTM_KEY)
    assert provider.verify_checksum_for_dict(cb_params, TEST_PAYTM_KEY, cb_sig) is True
    assert provider.verify_checksum_for_dict({**cb_params, "TXNAMOUNT": "1.00"}, TEST_PAYTM_KEY, cb_sig) is False


@pytest.mark.asyncio
async def test_paytm_initiate_handles_upstream_failures_honestly():
    provider = PaytmPaymentProvider()

    class _MockPlan:
        plan_code = "basic_monthly"

    pricing = {"base_amount_inr": 999.0, "gst_amount_inr": 179.82, "total_amount_inr": 1178.82}

    class _BrokenClient:
        async def post(self, *args, **kwargs):
            raise RuntimeError("Network timeout")

    from fastapi import HTTPException
    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
    ):
        with pytest.raises(HTTPException) as exc:
            await provider.initiate_checkout(
                user_id=uuid.uuid4(),
                plan=_MockPlan(),
                billing_interval="monthly",
                pricing=pricing,
                internal_order_id="ORD_TEST_ERR",
                http_client=_BrokenClient(),
            )
        assert exc.value.status_code == 502

        class _RejectedResp:
            status_code = 200
            def json(self):
                return {"body": {"resultInfo": {"resultStatus": "F", "resultCode": "1006", "resultMsg": "Invalid MID"}}}

        class _RejectClient:
            async def post(self, *args, **kwargs):
                return _RejectedResp()

        with pytest.raises(HTTPException) as exc2:
            await provider.initiate_checkout(
                user_id=uuid.uuid4(),
                plan=_MockPlan(),
                billing_interval="monthly",
                pricing=pricing,
                internal_order_id="ORD_TEST_REJ",
                http_client=_RejectClient(),
            )
        assert exc2.value.status_code == 400


@pytest.mark.asyncio
async def test_paytm_full_flow_s2s_verification_security_and_entitlement(client: TestClient):
    uid, token = _register_and_login_senior(client, "flow")
    uid2, token2 = _register_and_login_senior(client, "other")
    headers = {"Authorization": f"Bearer {token}"}
    headers2 = {"Authorization": f"Bearer {token2}"}

    # 1. Providers endpoint shows both Razorpay & Paytm without exposing merchant keys
    prov = client.get("/api/v1/payments/providers", headers=headers)
    assert prov.status_code == 200
    prov_map = {p["provider"]: p for p in prov.json()["providers"]}
    assert set(prov_map.keys()) == {"razorpay", "paytm"}
    assert TEST_PAYTM_KEY not in prov.text

    # 2. Tampered client price & unknown plan rejected
    assert client.post(
        "/api/v1/payments/paytm/initiate",
        json={"plan_code": "basic_free", "billing_interval": "monthly", "amount_inr": 100.0},
        headers=headers,
    ).status_code == 404

    assert client.post(
        "/api/v1/payments/paytm/initiate",
        json={"plan_code": "basic_monthly", "billing_interval": "monthly", "amount_inr": 5.0},
        headers=headers,
    ).status_code == 400

    # 3. Unconfigured staging fail-closed check (never activates)
    unconf = client.post(
        "/api/v1/payments/paytm/initiate",
        json={"plan_code": "basic_monthly", "billing_interval": "monthly", "amount_inr": 1178.82},
        headers=headers,
    )
    assert unconf.status_code == 200
    assert unconf.json()["paytm_configured"] is False
    unconf_order_id = unconf.json()["gateway_order_id"]

    # Even if client sends TXN_SUCCESS in callback_payload, unconfigured backend refuses activation
    ver_unconf = client.post(
        "/api/v1/payments/paytm/verify",
        json={
            "order_id": unconf_order_id,
            "plan_code": "basic_monthly",
            "callback_payload": {"ORDERID": unconf_order_id, "STATUS": "TXN_SUCCESS"},
        },
        headers=headers,
    )
    assert ver_unconf.status_code == 200
    assert ver_unconf.json()["is_verified"] is False
    assert ver_unconf.json()["status"] == "pending_verification"
    assert client.get("/api/v1/subscriptions/entitlement", headers=headers).status_code == 403

    # 4. Configured staging initiate + S2S status flows (pending -> tamper -> captured -> duplicate)
    captured_init_url = []

    class _FakeResp:
        def __init__(self, payload):
            self.status_code = 200
            self._payload = payload
        def json(self):
            return self._payload

    class _FakeHttpClient:
        def __init__(self, handler):
            self._handler = handler
        async def __aenter__(self):
            return self
        async def __aexit__(self, *args):
            return False
        async def post(self, url, json=None, timeout=15.0):
            return _FakeResp(self._handler(url, json))

    def _init_handler(url, body):
        captured_init_url.append((url, body))
        return {
            "head": {"responseTimestamp": "1734000000", "version": "v1"},
            "body": {
                "resultInfo": {"resultStatus": "S", "resultCode": "0000", "resultMsg": "Success"},
                "txnToken": "paytm_txn_token_staging_123",
                "isPromoCodeValid": False,
                "authenticated": False,
            },
        }

    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
        patch.object(settings, "PAYTM_ENVIRONMENT", "staging"),
        patch("app.services.payment_gateways.httpx.AsyncClient", return_value=_FakeHttpClient(_init_handler)),
    ):
        init_res = client.post(
            "/api/v1/payments/paytm/initiate",
            json={"plan_code": "family_monthly", "billing_interval": "monthly"},
            headers=headers,
        )
        assert init_res.status_code == 200, init_res.text
        idata = init_res.json()
        assert idata["provider"] == "paytm"
        assert idata["paytm_configured"] is True
        assert idata["txn_token"] == "paytm_txn_token_staging_123"
        assert idata["total_amount_inr"] == 2358.82
        assert TEST_PAYTM_KEY not in init_res.text
        order_id = idata["gateway_order_id"]

    # Cross-user cannot verify this order
    assert client.post(
        "/api/v1/payments/paytm/verify",
        json={"order_id": order_id},
        headers=headers2,
    ).status_code == 403

    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
        patch.object(settings, "PAYTM_ENVIRONMENT", "staging"),
    ):
        # Spoofed callback claiming TXN_SUCCESS while S2S returns PENDING must stay pending
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid=TEST_PAYTM_MID,
                    order_id=order_id,
                    txn_id="TXN_PEND_1",
                    amount_str="2358.82",
                    status_str="PENDING",
                    result_msg="Pending UPI approval",
                )
            ),
        ):
            pend = client.post(
                "/api/v1/payments/paytm/verify",
                json={
                    "order_id": order_id,
                    "callback_payload": {"ORDERID": order_id, "STATUS": "TXN_SUCCESS"},
                },
                headers=headers,
            )
            assert pend.status_code == 200, pend.text
            assert pend.json()["is_verified"] is False
            assert pend.json()["status"] == "pending_verification"
            assert client.get("/api/v1/subscriptions/entitlement", headers=headers).status_code == 403

        # Wrong MID in S2S status rejected cleanly (and must not activate)
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid="EVIL_MID_999",
                    order_id=order_id,
                    txn_id="TXN_MID_BAD",
                    amount_str="2358.82",
                    status_str="TXN_SUCCESS",
                )
            ),
        ):
            bad_mid = client.post("/api/v1/payments/paytm/verify", json={"order_id": order_id}, headers=headers)
            assert bad_mid.status_code == 422

        # Wrong amount in S2S status rejected cleanly
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid=TEST_PAYTM_MID,
                    order_id=order_id,
                    txn_id="TXN_AMT_BAD",
                    amount_str="10.00",
                    status_str="TXN_SUCCESS",
                )
            ),
        ):
            bad_amt = client.post("/api/v1/payments/paytm/verify", json={"order_id": order_id}, headers=headers)
            assert bad_amt.status_code == 422

        # Verified S2S TXN_SUCCESS activates subscription cleanly & grants entitlement
        verified_txn_id = f"20261212PAYTM{uuid.uuid4().hex[:8].upper()}"
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid=TEST_PAYTM_MID,
                    order_id=order_id,
                    txn_id=verified_txn_id,
                    amount_str="2358.82",
                    status_str="TXN_SUCCESS",
                    payment_mode="UPI",
                )
            ),
        ):
            ok_ver = client.post("/api/v1/payments/paytm/verify", json={"order_id": order_id}, headers=headers)
            assert ok_ver.status_code == 200, ok_ver.text
            vbody = ok_ver.json()
            assert vbody["is_verified"] is True
            assert vbody["provider"] == "paytm"
            assert vbody["status"] == "captured"
            assert vbody["payment_method"] == "UPI"
            assert vbody["plan_code"] == "family_monthly"

        # Duplicate verification on already captured order rejected 409
        assert client.post("/api/v1/payments/paytm/verify", json={"order_id": order_id}, headers=headers).status_code == 409

    # Entitlement & Current subscription reflect Paytm activation accurately
    ent = client.get("/api/v1/subscriptions/entitlement", headers=headers)
    assert ent.status_code == 200, ent.text
    assert ent.json()["entitled"] is True
    assert ent.json()["provider_name"] == "paytm"
    assert ent.json()["plan_code"] == "family_monthly"

    cur = client.get("/api/v1/subscriptions/current", headers=headers)
    assert cur.status_code == 200
    assert cur.json()["is_active"] is True
    assert cur.json()["provider_name"] == "paytm"

    hist = client.get("/api/v1/payments/history", headers=headers)
    assert hist.status_code == 200
    paytm_rows = [t for t in hist.json()["transactions"] if t["order_id"] == order_id]
    assert len(paytm_rows) == 1
    assert paytm_rows[0]["gateway_provider"] == "paytm"
    assert paytm_rows[0]["payment_method"] == "UPI"
    assert paytm_rows[0]["status"] == "captured"


@pytest.mark.asyncio
async def test_paytm_webhook_checksum_idempotency_replay_and_recurring(client: TestClient):
    uid, token = _register_and_login_senior(client, "wh")
    headers = {"Authorization": f"Bearer {token}"}

    class _FakeResp:
        def __init__(self, payload):
            self.status_code = 200
            self._payload = payload
        def json(self):
            return self._payload

    class _FakeHttpClient:
        def __init__(self, fn):
            self._fn = fn
        async def __aenter__(self):
            return self
        async def __aexit__(self, *args):
            return False
        async def post(self, url, json=None, timeout=15.0):
            return _FakeResp(self._fn(url, json))

    # 1. Initiate order
    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
        patch("app.services.payment_gateways.httpx.AsyncClient", return_value=_FakeHttpClient(
            lambda u, b: {"body": {"resultInfo": {"resultStatus": "S"}, "txnToken": "tok_wh_1"}}
        )),
    ):
        init_res = client.post(
            "/api/v1/payments/paytm/initiate",
            json={"plan_code": "basic_monthly", "billing_interval": "monthly"},
            headers=headers,
        )
        assert init_res.status_code == 200
        order_id = init_res.json()["gateway_order_id"]

    import paytmchecksum
    wh_txn_id = f"PTM_WH_{uuid.uuid4().hex[:8].upper()}"
    wh_params = {
        "MID": TEST_PAYTM_MID,
        "ORDERID": order_id,
        "TXNID": wh_txn_id,
        "TXNAMOUNT": "1178.82",
        "CURRENCY": "INR",
        "STATUS": "TXN_SUCCESS",
    }
    valid_sig = paytmchecksum.generateSignature(wh_params, TEST_PAYTM_KEY)

    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
    ):
        # Missing / tampered webhook signature rejected
        assert client.post("/api/v1/payments/paytm/webhook", data=wh_params).status_code == 400
        assert client.post(
            "/api/v1/payments/paytm/webhook",
            data={**wh_params, "CHECKSUMHASH": "bad_checksum"},
        ).status_code == 400

        # Valid form-urlencoded webhook triggers S2S check & activates entitlement
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid=TEST_PAYTM_MID,
                    order_id=order_id,
                    txn_id=wh_txn_id,
                    amount_str="1178.82",
                    status_str="TXN_SUCCESS",
                    payment_mode="DC",
                )
            ),
        ):
            wh_ok = client.post(
                "/api/v1/payments/paytm/webhook",
                data={**wh_params, "CHECKSUMHASH": valid_sig},
            )
            assert wh_ok.status_code == 200, wh_ok.text
            assert wh_ok.json()["status"] == "processed"
            assert wh_ok.json()["payment_status"] == "captured"

        # Replay exact same webhook -> idempotent_duplicate (does NOT re-extend end_date)
        wh_replay = client.post(
            "/api/v1/payments/paytm/webhook",
            data={**wh_params, "CHECKSUMHASH": valid_sig},
        )
        assert wh_replay.status_code == 200
        assert wh_replay.json()["status"] == "idempotent_duplicate"

        # Out-of-order late failure webhook for same order does NOT downgrade captured order
        late_fail = {"MID": TEST_PAYTM_MID, "ORDERID": order_id, "TXNID": wh_txn_id, "STATUS": "TXN_FAILURE"}
        late_sig = paytmchecksum.generateSignature(late_fail, TEST_PAYTM_KEY)
        wh_late = client.post("/api/v1/payments/paytm/webhook", data={**late_fail, "CHECKSUMHASH": late_sig})
        assert wh_late.status_code == 200
        assert wh_late.json()["status"] == "idempotent_duplicate"

    # 2. Recurring subscription disabled gate vs enabled flow + renewal + cancellation
    assert client.post(
        "/api/v1/payments/paytm/subscription/initiate",
        json={"plan_code": "premium_monthly", "billing_interval": "monthly"},
        headers=headers,
    ).status_code == 400

    with (
        patch.object(settings, "PAYTM_MID", TEST_PAYTM_MID),
        patch.object(settings, "PAYTM_MERCHANT_KEY", TEST_PAYTM_KEY),
        patch.object(settings, "PAYTM_SUBSCRIPTION_ENABLED", True),
    ):
        subs_id = f"SUBS_{uuid.uuid4().hex[:10].upper()}"
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: {
                    "body": {
                        "resultInfo": {"resultStatus": "S", "resultCode": "0000", "resultMsg": "Success"},
                        "txnToken": "subs_tok_123",
                        "subscriptionId": subs_id,
                    }
                }
            ),
        ):
            sinit = client.post(
                "/api/v1/payments/paytm/subscription/initiate",
                json={"plan_code": "premium_monthly", "billing_interval": "monthly"},
                headers=headers,
            )
            assert sinit.status_code == 200, sinit.text
            sub_order_id = sinit.json()["gateway_order_id"]
            assert sinit.json()["subscription_id"] == subs_id

        # Verify recurring authorization via S2S
        sub_txn_id = f"PTMSUB_{uuid.uuid4().hex[:8].upper()}"
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: _signed_paytm_status_response(
                    mid=TEST_PAYTM_MID,
                    order_id=sub_order_id,
                    txn_id=sub_txn_id,
                    amount_str="4128.82",
                    status_str="TXN_SUCCESS",
                    subs_id=subs_id,
                )
            ),
        ):
            sver = client.post("/api/v1/payments/paytm/verify", json={"order_id": sub_order_id}, headers=headers)
            assert sver.status_code == 200
            active_sub_id = sver.json()["subscription_id"]

        # Renewal collection failure updates subscription past_due cleanly
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: {"body": {"resultInfo": {"resultStatus": "TXN_FAILURE", "resultCode": "401", "resultMsg": "Insufficient balance"}}}
            ),
        ):
            rfail = client.post(
                "/api/v1/payments/paytm/subscription/renew",
                json={"subscription_id": active_sub_id},
                headers=headers,
            )
            assert rfail.status_code == 200
            assert rfail.json()["success"] is False
            assert rfail.json()["subscription_status"] == "past_due"
            assert rfail.json()["mandate_status"] == "failed"

        # Cancel subscription invokes Paytm cancel API & clears mandate
        with patch(
            "app.services.payment_gateways.httpx.AsyncClient",
            return_value=_FakeHttpClient(
                lambda u, b: {"body": {"resultInfo": {"resultStatus": "S", "resultMsg": "Cancelled"}}}
            ),
        ):
            creq = client.post(
                "/api/v1/subscriptions/cancel",
                json={"subscription_id": active_sub_id, "reason": "User test cancel"},
                headers=headers,
            )
            assert creq.status_code == 200
            assert creq.json()["provider_name"] == "paytm"
            assert creq.json()["mandate_status"] == "cancelled"
            assert creq.json()["status"] == "cancelled"
