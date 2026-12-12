"""Persistent one-shot price crossing alerts. No demo or synthetic prices."""

from __future__ import annotations

import json
import logging
import sqlite3
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from threading import RLock
from typing import Callable

import core

SYMBOLS = ("USD", "EUR", "JPY")
DIRECTIONS = ("above", "below")
MAX_ALERTS = 100
MAX_SUBSCRIPTIONS = 10
LOGGER = logging.getLogger(__name__)


def positive_decimal(value: object) -> Decimal:
    if isinstance(value, bool) or not isinstance(value, (str, int, float, Decimal)):
        raise ValueError("Informe um número positivo.")
    raw = str(value)
    if len(raw) > 40:
        raise ValueError("Número fora do intervalo permitido.")
    try:
        result = Decimal(raw)
        if not result.is_finite() or not Decimal("0.00000001") <= result <= 1_000_000_000:
            raise ValueError("Número fora do intervalo permitido.")
        normalized = result.normalize()
        if normalized.as_tuple().exponent < -8:
            raise ValueError("Use até oito casas decimais.")
        return normalized
    except InvalidOperation as exc:
        raise ValueError("Número inválido.") from exc


def utc_timestamp(value: datetime) -> str:
    if value.tzinfo is None or value.utcoffset() is None:
        raise ValueError("O horário da cotação não tem fuso.")
    return value.astimezone(timezone.utc).isoformat(timespec="microseconds")


class Alerts:
    def __init__(self, path: str):
        self.lock = RLock()
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS alerts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                symbol TEXT NOT NULL,
                direction TEXT NOT NULL,
                target TEXT NOT NULL,
                amount TEXT,
                status TEXT NOT NULL DEFAULT 'active',
                last_price TEXT,
                last_observed_at TEXT
            );
            CREATE TABLE IF NOT EXISTS events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                alert_id INTEGER NOT NULL UNIQUE,
                symbol TEXT NOT NULL,
                direction TEXT NOT NULL,
                target TEXT NOT NULL,
                price TEXT NOT NULL,
                amount TEXT,
                total_brl TEXT,
                observed_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS subscriptions (
                endpoint TEXT PRIMARY KEY,
                info TEXT NOT NULL
            );
        """)
        self.db.commit()

    def close(self) -> None:
        with self.lock:
            self.db.close()

    def create(self, payload: dict) -> dict:
        symbol, direction = payload.get("symbol"), payload.get("direction")
        if symbol not in SYMBOLS or direction not in DIRECTIONS:
            raise ValueError("Use USD, EUR ou JPY e escolha acima ou abaixo.")
        target = format(positive_decimal(payload.get("target")), "f")
        raw_amount = payload.get("amount")
        amount = None if raw_amount is None else format(positive_decimal(raw_amount), "f")
        with self.lock, self.db:
            if self.db.execute("SELECT COUNT(*) FROM alerts").fetchone()[0] >= MAX_ALERTS:
                raise ValueError("Limite de alertas atingido.")
            row_id = self.db.execute(
                "INSERT INTO alerts(symbol,direction,target,amount) VALUES (?,?,?,?)",
                (symbol, direction, target, amount),
            ).lastrowid
            return self._get(row_id)

    def _get(self, row_id: int) -> dict:
        row = self.db.execute(
            "SELECT id,symbol,direction,target,amount,status FROM alerts WHERE id=?", (row_id,)
        ).fetchone()
        if row is None:
            raise LookupError("Alerta não encontrado.")
        return dict(row)

    def list_alerts(self) -> list[dict]:
        with self.lock:
            return [dict(row) for row in self.db.execute(
                "SELECT id,symbol,direction,target,amount,status FROM alerts ORDER BY id DESC"
            )]

    def change_status(self, row_id: int, status: str) -> dict:
        if status not in ("active", "paused"):
            raise ValueError("Status inválido.")
        with self.lock, self.db:
            old = self._get(row_id)
            if old["status"] == "triggered":
                raise ValueError("Este alerta já disparou. Crie outro para acompanhar de novo.")
            if old["status"] != status:
                self.db.execute(
                    "UPDATE alerts SET status=?, last_price=NULL,last_observed_at=NULL WHERE id=?",
                    (status, row_id),
                )
            return self._get(row_id)

    def delete(self, row_id: int) -> None:
        with self.lock, self.db:
            if not self.db.execute("DELETE FROM alerts WHERE id=?", (row_id,)).rowcount:
                raise LookupError("Alerta não encontrado.")

    def list_events(self) -> list[dict]:
        with self.lock:
            return [dict(row) for row in self.db.execute("SELECT * FROM events ORDER BY id DESC LIMIT 200")]

    def active_by_symbol(self) -> dict[str, tuple[int, ...]]:
        with self.lock:
            grouped = {}
            for row in self.db.execute("SELECT id,symbol FROM alerts WHERE status='active'"):
                grouped.setdefault(row["symbol"], []).append(row["id"])
            return {symbol: tuple(ids) for symbol, ids in grouped.items()}

    def observe(
        self, symbol: str, price: Decimal, observed_at: datetime, *,
        now: datetime, max_age: timedelta, eligible_ids: tuple[int, ...],
    ) -> list[dict]:
        if not eligible_ids:
            return []
        if not isinstance(price, Decimal) or not price.is_finite() or not Decimal("0.00000001") <= price <= 1_000_000_000:
            raise ValueError("Preço inválido.")
        stamp = utc_timestamp(observed_at)
        if observed_at < now - max_age or observed_at > now + timedelta(seconds=30):
            return []
        events = []
        with self.lock, self.db:
            for row in self.db.execute(
                "SELECT * FROM alerts WHERE symbol=? AND status='active'", (symbol,)
            ).fetchall():
                if row["id"] not in eligible_ids:
                    continue
                previous_stamp = row["last_observed_at"]
                if previous_stamp is not None and stamp <= previous_stamp:
                    continue
                previous = Decimal(row["last_price"]) if previous_stamp is not None else None
                target = Decimal(row["target"])
                crossed = previous is not None and (
                    previous < target <= price if row["direction"] == "above"
                    else previous > target >= price
                )
                price_text = format(price, "f")
                self.db.execute(
                    "UPDATE alerts SET last_price=?,last_observed_at=?,status=? WHERE id=?",
                    (price_text, stamp, "triggered" if crossed else "active", row["id"]),
                )
                if not crossed:
                    continue
                amount = row["amount"]
                total_brl = None if amount is None else format(
                    (Decimal(amount) * price).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP), "f"
                )
                row_id = self.db.execute("""
                    INSERT INTO events(alert_id,symbol,direction,target,price,amount,total_brl,observed_at)
                    VALUES (?,?,?,?,?,?,?,?)
                """, (row["id"], symbol, row["direction"], row["target"], price_text, amount, total_brl, stamp)).lastrowid
                events.append(dict(self.db.execute("SELECT * FROM events WHERE id=?", (row_id,)).fetchone()))
        return events

    def save_subscription(self, info: dict) -> None:
        with self.lock, self.db:
            endpoint = info["endpoint"]
            known = self.db.execute("SELECT 1 FROM subscriptions WHERE endpoint=?", (endpoint,)).fetchone()
            if not known and self.db.execute("SELECT COUNT(*) FROM subscriptions").fetchone()[0] >= MAX_SUBSCRIPTIONS:
                raise ValueError("Limite de dispositivos atingido.")
            self.db.execute("INSERT OR REPLACE INTO subscriptions VALUES (?,?)", (endpoint, json.dumps(info)))

    def subscriptions(self) -> list[dict]:
        with self.lock:
            return [json.loads(row[0]) for row in self.db.execute("SELECT info FROM subscriptions")]

    def delete_subscription(self, endpoint: str) -> None:
        with self.lock, self.db:
            self.db.execute("DELETE FROM subscriptions WHERE endpoint=?", (endpoint,))


def check_once(
    store: Alerts,
    *,
    fetch: Callable[[str], tuple[Decimal, datetime]] = core.fetch_observed_currency_price_brl,
    clock: Callable[[], datetime] = lambda: datetime.now(timezone.utc),
    max_age: timedelta = timedelta(minutes=15),
) -> list[dict]:
    """Fetch at most once per active currency; seed on the first valid observation."""
    events = []
    for symbol, alert_ids in store.active_by_symbol().items():
        try:
            price, provider_at = fetch(symbol)
            events.extend(store.observe(
                symbol, price, provider_at, now=clock(), max_age=max_age, eligible_ids=alert_ids,
            ))
        except (ValueError, ConnectionError, TypeError, KeyError) as exc:
            LOGGER.warning("Cotação ignorada: %s (%s)", symbol, type(exc).__name__)
    return events
