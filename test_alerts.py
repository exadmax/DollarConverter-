import base64
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
import unittest
from unittest.mock import Mock, patch

import requests

import core
from alert_engine import Alerts, check_once
from alert_server import PilotHTTPServer, PushDelivery, WithoutRedirects, clean_subscription, push_endpoint

NOW = datetime(2026, 12, 12, 16, tzinfo=timezone.utc)
ORIGIN = "https://exadmax.github.io"
TOKEN = "a" * 32
ENDPOINT = "https://fcm.googleapis.com/fcm/send/demo-fixture"


class AlertEngineTest(unittest.TestCase):
    def setUp(self):
        self.store = Alerts(":memory:")
        self.addCleanup(self.store.close)

    def create(self, symbol="JPY", direction="below", target="0.035", amount=100000):
        return self.store.create(dict(symbol=symbol, direction=direction, target=target, amount=amount))

    def check(self, price, offset=0, symbol="JPY", provider_age=0):
        now = NOW + timedelta(seconds=offset)
        fetch = Mock()
        fetch.side_effect = lambda got: (
            (Decimal(price), now - timedelta(seconds=provider_age))
            if got == symbol else (_ for _ in ()).throw(ConnectionError())
        )
        return check_once(self.store, fetch=fetch, clock=lambda: now), fetch

    def test_fires_once_when_price_crosses_and_converts_observed_quote(self):
        alert = self.create()
        self.assertEqual(self.check("0.036")[0], [])
        fired, _ = self.check("0.03499", 60)
        self.assertEqual(len(fired), 1)
        self.assertEqual(fired[0]["alert_id"], alert["id"])
        self.assertEqual(fired[0]["total_brl"], "3499.00")
        self.assertEqual(fired[0]["observed_at"], "2026-12-12T16:01:00.000000+00:00")
        self.assertEqual(self.check("0.034", 120)[0], [])
        self.assertEqual(self.store.list_alerts()[0]["status"], "triggered")
        self.assertEqual(self.store.list_events(), fired)

    def test_above_equal_and_first_read_not_a_crossing(self):
        self.create(symbol="USD", direction="above", target="5.20", amount=None)
        self.assertEqual(self.check("5.30", symbol="USD")[0], [])
        self.assertEqual(self.check("5.19", 60, "USD")[0], [])
        self.assertEqual(self.check("5.20", 120, "USD")[0][0]["price"], "5.20")

    def test_stale_future_and_reordered_prices_never_trigger(self):
        self.create()
        self.assertEqual(self.check("0.036", 50)[0], [])
        self.assertEqual(self.check("0.034", 60, provider_age=1800)[0], [])
        self.assertEqual(self.check("0.034", 65, provider_age=-40)[0], [])
        self.assertEqual(self.check("0.034", 70, provider_age=25)[0], [])
        self.assertEqual(self.check("0.034", 90, provider_age=40)[0], [])
        self.assertEqual(len(self.check("0.034", 100)[0]), 1)

    def test_pause_resets_baseline_and_resume_never_crosses_offscreen(self):
        alert = self.create()
        self.check("0.036")
        self.store.change_status(alert["id"], "paused")
        fired, fetch = self.check("0.034", 60)
        self.assertEqual(fired, [])
        fetch.assert_not_called()
        self.store.change_status(alert["id"], "active")
        self.assertEqual(self.check("0.034", 120)[0], [])
        self.assertEqual(self.check("0.036", 180)[0], [])
        self.assertEqual(len(self.check("0.035", 240)[0]), 1)
        with self.assertRaises(ValueError):
            self.store.change_status(alert["id"], "active")

    def test_provider_failure_does_not_turn_into_a_quote(self):
        self.create()
        self.check("0.036")
        self.assertEqual(check_once(
            self.store, fetch=Mock(side_effect=ConnectionError), clock=lambda: NOW
        ), [])
        self.assertEqual(self.store.list_events(), [])
        self.assertEqual(self.store.list_alerts()[0]["status"], "active")

    def test_fetches_same_symbol_once_for_many_rules(self):
        self.create()
        self.create(direction="above", target="0.040")
        _, fetch = self.check("0.036")
        fetch.assert_called_once_with("JPY")

    def test_already_fired_history_survives_deletion_and_reopen(self):
        with TemporaryDirectory() as directory:
            path = str(Path(directory) / "alerts.sqlite")
            store = Alerts(path)
            try:
                rule = store.create(dict(symbol="USD", direction="below", target="5"))
                for price, seconds in (("6", 0), ("4", 60)):
                    at = NOW + timedelta(seconds=seconds)
                    check_once(store, fetch=lambda symbol: (Decimal(price), at), clock=lambda: at)
                store.delete(rule["id"])
            finally:
                store.close()
            restored = Alerts(path)
            try:
                self.assertEqual(restored.list_alerts(), [])
                self.assertEqual(restored.list_events()[0]["price"], "4")
            finally:
                restored.close()

    def test_rejects_malformed_amounts_symbols_and_targets(self):
        for value in ([], {}, True, "NaN", "Infinity", "0", "-1", "1e999999", "1.123456789"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.create(target=value)
        with self.assertRaises(ValueError):
            self.create(symbol="BOGUS")


class QuoteTest(unittest.TestCase):
    @patch("core.requests.get")
    def test_currency_quote_keeps_bid_and_provider_time(self, get):
        get.return_value.json.return_value = {"JPYBRL": {
            "bid": "0.03542", "timestamp": str(int(NOW.timestamp())), "create_date": "ignore",
        }}
        self.assertEqual(core.fetch_observed_currency_price_brl("JPY"), (Decimal("0.03542"), NOW))
        get.assert_called_once_with("https://economia.awesomeapi.com.br/json/last/JPY-BRL", timeout=10)

    @patch("core.requests.get")
    def test_missing_timestamp_rejected_instead_of_using_now(self, get):
        get.return_value.json.return_value = {"USDBRL": {"bid": "5.20"}}
        with self.assertRaises(ValueError):
            core.fetch_observed_currency_price_brl("USD")


class PilotApiTest(unittest.TestCase):
    def setUp(self):
        self.store = Alerts(":memory:")
        self.server = PilotHTTPServer(("127.0.0.1", 0), self.store, TOKEN, ORIGIN)
        self.thread = Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.shutdown)
        self.base = "http://127.0.0.1:" + str(self.server.server_port)

    def shutdown(self):
        self.server.shutdown()
        self.thread.join(timeout=2)
        self.server.server_close()
        self.store.close()

    def req(self, method, path, *, token=TOKEN, origin=ORIGIN, **kwargs):
        headers = {"Origin": origin}
        if token is not None:
            headers["Authorization"] = "Bearer " + token
        return requests.request(method, self.base + path, headers=headers, timeout=4, **kwargs)

    def test_bearer_and_cors_enforced(self):
        self.assertEqual(self.req("GET", "/api/alerts", token=None).status_code, 401)
        self.assertEqual(self.req("GET", "/api/alerts", origin="https://evil.invalid").status_code, 403)
        allowed = self.req("OPTIONS", "/api/alerts", token=None)
        self.assertEqual(allowed.status_code, 204)
        self.assertEqual(allowed.headers.get("Access-Control-Allow-Origin"), ORIGIN)
        self.assertNotIn("Access-Control-Allow-Origin", self.req(
            "OPTIONS", "/api/alerts", origin="https://evil.invalid"
        ).headers)

    def test_create_pause_activate_delete_list_and_errors(self):
        response = self.req("POST", "/api/alerts", json={
            "symbol": "EUR", "direction": "above", "target": 6.45, "amount": 500,
        })
        self.assertEqual(response.status_code, 201, response.text)
        alert = response.json()
        self.assertEqual(alert, {"id": 1, "symbol": "EUR", "direction": "above",
                                 "target": "6.45", "amount": "500", "status": "active"})
        self.assertEqual(self.req("GET", "/api/alerts").json(), {"alerts": [alert]})
        self.assertEqual(self.req("PATCH", "/api/alerts/1", json={"status": "paused"}).json()["status"], "paused")
        self.assertEqual(self.req("PATCH", "/api/alerts/1", json={"status": "active"}).json()["status"], "active")
        self.assertEqual(self.req("DELETE", "/api/alerts/1").status_code, 204)
        self.assertEqual(self.req("DELETE", "/api/alerts/1").status_code, 404)
        self.assertEqual(self.req("GET", "/api/events").json(), {"events": []})
        self.assertEqual(self.req("POST", "/api/alerts", json=[]).status_code, 400)

    def test_push_configuration_and_subscriptions(self):
        self.assertEqual(self.req("GET", "/api/push/key").status_code, 503)
        self.server.push = Mock(public_key="a-public-key-fixture")
        self.assertEqual(self.req("GET", "/api/push/key").json(),
                         {"public_key": "a-public-key-fixture"})
        sub = make_subscription()
        self.assertEqual(self.req("POST", "/api/push/subscribe", json=sub).status_code, 204)
        self.assertEqual(self.req("POST", "/api/push/subscribe", json=sub).status_code, 204)
        self.assertEqual(self.store.subscriptions(), [sub])
        self.assertEqual(self.req("DELETE", "/api/push/subscribe", json={"endpoint": ENDPOINT}).status_code, 204)
        self.assertEqual(self.store.subscriptions(), [])


def make_subscription():
    b64 = lambda raw: base64.urlsafe_b64encode(raw).decode().rstrip("=")
    return {"endpoint": ENDPOINT, "keys": {"auth": b64(bytes(16)), "p256dh": b64(b"\x04" + bytes(64))}}


class PushInputTest(unittest.TestCase):
    def test_only_known_https_push_services_are_accepted(self):
        self.assertEqual(clean_subscription(make_subscription()), make_subscription())
        for bad in ("http://fcm.googleapis.com/test", "https://127.0.0.1/test",
                    "https://fcm.googleapis.com@127.0.0.1/test",
                    "https://fcm.googleapis.com:444/test", "https://fcm.googleapis.com/test#fragment"):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                push_endpoint(bad)


class PushDeliveryTest(unittest.TestCase):
    def test_real_library_builds_encrypted_push_without_network(self):
        try:
            import pywebpush
            from cryptography.hazmat.primitives import serialization
            from cryptography.hazmat.primitives.asymmetric import ec
        except ImportError:
            self.skipTest("Instale requirements-alerts.txt para verificar a criptografia Web Push.")

        def b64(raw):
            return base64.urlsafe_b64encode(raw).decode().rstrip("=")

        def public_key(key):
            return b64(key.public_key().public_bytes(
                serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint,
            ))

        vapid = ec.generate_private_key(ec.SECP256R1())
        client = ec.generate_private_key(ec.SECP256R1())
        vapid_scalar = b64(vapid.private_numbers().private_value.to_bytes(32, "big"))
        push = PushDelivery(public_key(vapid), vapid_scalar, "mailto:dev@example.invalid")

        store = Alerts(":memory:")
        self.addCleanup(store.close)
        store.save_subscription({
            "endpoint": ENDPOINT, "keys": {"auth": b64(bytes(range(16))), "p256dh": public_key(client)},
        })
        event = {"id": 12, "symbol": "JPY", "direction": "below", "target": "0.035",
                 "price": "0.03499", "amount": "100000", "total_brl": "3499.00"}
        response = requests.Response()
        response.status_code = 201
        response._content = b""
        with patch.object(WithoutRedirects, "post", return_value=response) as post:
            push.send(store, event)
        post.assert_called_once()
        args, kwargs = post.call_args
        self.assertEqual(args, (ENDPOINT,))
        self.assertEqual(kwargs["headers"]["Content-Encoding"], "aes128gcm")
        self.assertIn("vapid", kwargs["headers"]["Authorization"])
        self.assertNotIn(b"3499.00", kwargs["data"])


if __name__ == "__main__":
    unittest.main()
