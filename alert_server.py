"""Single-user InvestWatch alert pilot. Run behind HTTPS for GitHub Pages."""

from __future__ import annotations

import argparse
import base64
import binascii
from datetime import timedelta
from decimal import Decimal
from hmac import compare_digest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import logging
import os
import re
from threading import Event, Thread
from urllib.parse import urlsplit

import requests

from alert_engine import Alerts, check_once

LOGGER = logging.getLogger(__name__)
PUSH_HOSTS = {
    "fcm.googleapis.com",
    "updates.push.services.mozilla.com",
    "web.push.apple.com",
}
MAX_BODY = 16_384
API_ALERT = re.compile(r"^/api/alerts/([1-9][0-9]{0,17})$")


def base64url(value: object, size: int) -> bytes:
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,100}={0,2}", value):
        raise ValueError("Chave Web Push inválida.")
    encoded = value.rstrip("=")
    try:
        decoded = base64.b64decode(encoded + "=" * (-len(encoded) % 4), altchars=b"-_", validate=True)
    except binascii.Error as exc:
        raise ValueError("Chave Web Push inválida.") from exc
    if len(decoded) != size:
        raise ValueError("Chave Web Push inválida.")
    return decoded


def push_endpoint(value: object) -> str:
    if not isinstance(value, str) or len(value) > 2048 or re.search(r"[\x00-\x20\x7f\\]", value):
        raise ValueError("Destino Web Push inválido.")
    info = urlsplit(value)
    if (
        info.scheme != "https" or info.hostname not in PUSH_HOSTS
        or info.netloc not in {info.hostname, f"{info.hostname}:443"}
        or not info.path or info.path == "/" or info.fragment
    ):
        raise ValueError("Serviço Web Push não suportado.")
    return value


def clean_subscription(body: dict) -> dict:
    endpoint = push_endpoint(body.get("endpoint"))
    keys = body.get("keys")
    if not isinstance(keys, dict):
        raise ValueError("Chaves Web Push ausentes.")
    if base64url(keys.get("p256dh"), 65)[0] != 4:
        raise ValueError("Chave Web Push inválida.")
    base64url(keys.get("auth"), 16)
    return {"endpoint": endpoint, "keys": {"p256dh": keys["p256dh"], "auth": keys["auth"]}}


class WithoutRedirects(requests.Session):
    def request(self, method, url, **kwargs):
        push_endpoint(url)
        kwargs["allow_redirects"] = False
        return super().request(method, url, **kwargs)


class PushDelivery:
    """Best-effort, once per recorded event per subscribed device."""
    def __init__(self, public_key: str, private_key: str, subject: str):
        from pywebpush import WebPushException, webpush

        if base64url(public_key, 65)[0] != 4 or not subject.startswith(("mailto:", "https://")):
            raise ValueError("Configuração VAPID inválida.")
        self.public_key = public_key.rstrip("=")
        self.private_key = private_key
        self.subject = subject
        self.webpush = webpush
        self.error_type = WebPushException

    def send(self, store: Alerts, event: dict) -> None:
        title = f"Alerta InvestWatch: {event['symbol']}/BRL"
        label = "acima" if event["direction"] == "above" else "abaixo"
        body = f"Cruzou {label} de R$ {event['target']}, a R$ {event['price']} por unidade."
        if event["total_brl"] is not None:
            body += f" {event['amount']} {event['symbol']} ≈ R$ {event['total_brl']} (sem taxas)."
        payload = json.dumps({"title": title, "body": body, "event_id": event["id"]})
        for info in store.subscriptions():
            try:
                info = clean_subscription(info)
                with WithoutRedirects() as session:
                    result = self.webpush(
                        subscription_info=info, data=payload, vapid_private_key=self.private_key,
                        vapid_claims={"sub": self.subject}, ttl=3600, timeout=10, requests_session=session,
                    )
                if not 200 <= result.status_code < 300:
                    LOGGER.warning("Serviço Web Push não confirmou o evento %s.", event["id"])
            except self.error_type as exc:
                if exc.response is not None and exc.response.status_code in (404, 410):
                    store.delete_subscription(info["endpoint"])
                else:
                    LOGGER.warning("Falha no Web Push do evento %s.", event["id"])
            except (requests.RequestException, ValueError, TypeError):
                LOGGER.warning("Falha no Web Push do evento %s.", event["id"])


class PilotHTTPServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, store: Alerts, token: str, origin: str | None, push=None):
        self.store = store
        self.token = token
        self.origin = origin
        self.push = push
        super().__init__(address, PilotHandler)


class PilotHandler(BaseHTTPRequestHandler):
    server_version = "InvestWatch"
    sys_version = ""

    def setup(self):
        self.request.settimeout(10)
        super().setup()

    def log_message(self, fmt, *args):
        # No tokens, subscription URLs or request bodies in logs.
        return

    def _origin_allowed(self):
        origins = self.headers.get_all("Origin", [])
        return not origins or (len(origins) == 1 and origins[0] == self.server.origin)

    def _send(self, code, body=None):
        raw = b"" if body is None else json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Vary", "Origin")
        if self.headers.get("Origin") and self._origin_allowed():
            self.send_header("Access-Control-Allow-Origin", self.server.origin)
            self.send_header("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        if raw:
            self.send_header("Content-Type", "application/json; charset=utf-8")
        self.end_headers()
        if raw:
            self.wfile.write(raw)

    def _error(self, status, message):
        self._send(status, {"error": message})

    def _json(self):
        raw_size = self.headers.get_all("Content-Length", [])
        if self.headers.get("Transfer-Encoding") or len(raw_size) != 1 or not raw_size[0].isdigit():
            raise ValueError("Tamanho inválido.")
        size = int(raw_size[0])
        if not 0 < size <= MAX_BODY:
            raise ValueError("Tamanho inválido.")
        if self.headers.get_content_type() != "application/json":
            raise ValueError("Envie dados em JSON.")
        # Keep fractional targets exact when the client chooses JSON numbers.
        body = json.loads(self.rfile.read(size).decode("utf-8"), parse_float=Decimal)
        if not isinstance(body, dict):
            raise ValueError("Envie um objeto JSON.")
        return body

    def do_OPTIONS(self):
        if not self._origin_allowed():
            return self._error(403, "Origem não permitida.")
        self._send(204)

    def _process(self):
        if not self._origin_allowed():
            return self._error(403, "Origem não permitida.")
        auth = self.headers.get_all("Authorization", [])
        if len(auth) != 1 or not compare_digest(
            auth[0].encode("utf-8"), f"Bearer {self.server.token}".encode("utf-8")
        ):
            return self._error(401, "Token inválido.")
        try:
            path = urlsplit(self.path).path
            store = self.server.store
            resource = API_ALERT.fullmatch(path)
            if self.command == "GET" and path == "/api/alerts":
                return self._send(200, {"alerts": store.list_alerts()})
            if self.command == "GET" and path == "/api/events":
                return self._send(200, {"events": store.list_events()})
            if self.command == "POST" and path == "/api/alerts":
                return self._send(201, store.create(self._json()))
            if self.command == "PATCH" and resource:
                return self._send(200, store.change_status(int(resource[1]), self._json().get("status")))
            if self.command == "DELETE" and resource:
                store.delete(int(resource[1]))
                return self._send(204)
            if path == "/api/push/key" and self.command == "GET":
                if self.server.push is None:
                    return self._error(503, "Web Push não configurado.")
                return self._send(200, {"public_key": self.server.push.public_key})
            if path == "/api/push/subscribe" and self.command == "POST":
                if self.server.push is None:
                    return self._error(503, "Web Push não configurado.")
                store.save_subscription(clean_subscription(self._json()))
                return self._send(204)
            if path == "/api/push/subscribe" and self.command == "DELETE":
                store.delete_subscription(push_endpoint(self._json().get("endpoint")))
                return self._send(204)
            return self._error(404, "Rota não encontrada.")
        except ValueError as exc:
            if isinstance(exc, (json.JSONDecodeError, UnicodeError)):
                return self._error(400, "JSON inválido.")
            return self._error(400, str(exc))
        except LookupError as exc:
            return self._error(404, str(exc))
        except (TimeoutError, BrokenPipeError, ConnectionResetError):
            return
        except Exception:
            LOGGER.exception("Falha interna na API de alertas.")
            return self._error(500, "Falha interna.")

    do_GET = do_POST = do_PATCH = do_DELETE = _process


def _poll(store, stop, interval, max_age, push):
    while not stop.is_set():
        try:
            for event in check_once(store, max_age=timedelta(seconds=max_age)):
                if push is not None:
                    push.send(store, event)
        except Exception:
            LOGGER.exception("Erro na rodada de cotações.")
        stop.wait(interval)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--db", default="investwatch-alerts.sqlite3")
    parser.add_argument("--interval", type=int, default=60)
    parser.add_argument("--max-age", type=int, default=900)
    args = parser.parse_args()
    token = os.environ.get("INVESTWATCH_ALERT_TOKEN", "")
    if not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", token):
        parser.error("Configure INVESTWATCH_ALERT_TOKEN, um token aleatório de 32–128 caracteres.")
    origin = os.environ.get("INVESTWATCH_ALERT_ORIGIN") or None
    if origin is not None:
        try:
            parts = urlsplit(origin)
            valid = (
                parts.hostname and not parts.username and not parts.password
                and origin == f"{parts.scheme}://{parts.netloc}"
                and (parts.scheme == "https" or
                     (parts.scheme == "http" and parts.hostname in ("localhost", "127.0.0.1", "::1")))
            )
        except ValueError:
            valid = False
        if not valid:
            parser.error("INVESTWATCH_ALERT_ORIGIN deve ser uma origem única sem caminho.")
    if not 30 <= args.interval <= 3600 or not args.interval <= args.max_age <= 3600:
        parser.error("Use um intervalo de 30–3600 s e idade máxima entre o intervalo e 3600 s.")
    vapid = tuple(os.environ.get(f"INVESTWATCH_VAPID_{key}", "") for key in ("PUBLIC_KEY", "PRIVATE_KEY", "SUBJECT"))
    push = None
    if any(vapid):
        if not all(vapid):
            parser.error("Configure as três variáveis VAPID ou nenhuma.")
        try:
            push = PushDelivery(*vapid)
        except ImportError:
            parser.error("Instale os extras: pip install -r requirements-alerts.txt")
        except ValueError as exc:
            parser.error(str(exc))
    logging.basicConfig(level=logging.INFO, format="%(levelname)s: %(message)s")
    store = Alerts(args.db)
    stop = Event()
    with PilotHTTPServer((args.host, args.port), store, token, origin, push) as server:
        worker = Thread(target=_poll, args=(store, stop, args.interval, args.max_age, push), daemon=True)
        worker.start()
        LOGGER.info("Piloto em %s:%s; Web Push %s.", args.host, args.port, "ativo" if push else "desativado")
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            stop.set()
            worker.join(timeout=2)


if __name__ == "__main__":
    main()
