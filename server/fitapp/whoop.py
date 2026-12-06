"""Whoop ingestion (Developer API v2): OAuth, paged fetches, and upserts into the whoop_* tables.

Setup, once Asher has a Whoop:
1. Create an app at https://developer-dashboard.whoop.com with redirect URI
   http://localhost:8765/callback and the read scopes below.
2. export FITAPP_WHOOP_CLIENT_ID=... FITAPP_WHOOP_CLIENT_SECRET=...
3. `fitapp whoop login` (opens the browser), then `fitapp whoop sync` whenever.

Tokens live in ~/.fitapp/whoop_token.json (mode 600), never in the repo or the database.
Until then, `fitapp whoop load FILE...` ingests recorded or synthetic API responses.
"""
from __future__ import annotations

import json
import os
import secrets
import sqlite3
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Callable, Iterator

from . import db as dbmod

API_BASE = "https://api.prod.whoop.com/developer"
AUTH_URL = "https://api.prod.whoop.com/oauth/oauth2/auth"
TOKEN_URL = "https://api.prod.whoop.com/oauth/oauth2/token"
SCOPES = ["offline", "read:profile", "read:body_measurement", "read:cycles", "read:recovery", "read:sleep",
          "read:workout"]
REDIRECT_URI = "http://localhost:8765/callback"
TOKEN_PATH = Path(os.environ.get("FITAPP_WHOOP_TOKEN", dbmod.DEFAULT_DB_PATH.parent / "whoop_token.json"))

# resource -> (API path, table)
RESOURCES = {
    "cycle": ("/v2/cycle", "whoop_cycles"),
    "recovery": ("/v2/recovery", "whoop_recoveries"),
    "sleep": ("/v2/activity/sleep", "whoop_sleeps"),
    "workout": ("/v2/activity/workout", "whoop_workouts"),
}
PAGE_LIMIT = 25          # the API maximum
RESYNC_OVERLAP = timedelta(days=3)   # scores can be (re)calculated after the fact
FIRST_SYNC_DAYS = 365


class WhoopError(Exception):
    pass


# --- mapping API records to rows ------------------------------------------------------------

def _ts(value):
    return None if value is None else dbmod.format_ts(dbmod.parse_ts(value))


def _common(rec: dict) -> dict:
    return {"raw": json.dumps(rec, sort_keys=True), "created_at": _ts(rec["created_at"]),
            "updated_at": _ts(rec["updated_at"]), "score_state": rec.get("score_state") or "UNKNOWN"}


def map_cycle(rec: dict) -> dict:
    s = rec.get("score") or {}
    return {"id": str(rec["id"]), "start_at": _ts(rec["start"]), "end_at": _ts(rec.get("end")),
            "timezone_offset": rec.get("timezone_offset"), "strain": s.get("strain"),
            "kilojoule": s.get("kilojoule"), "average_heart_rate": s.get("average_heart_rate"),
            "max_heart_rate": s.get("max_heart_rate"), **_common(rec)}


def map_recovery(rec: dict) -> dict:
    s = rec.get("score") or {}
    calibrating = s.get("user_calibrating")
    return {"id": str(rec["cycle_id"]), "cycle_id": str(rec["cycle_id"]), "sleep_id": rec.get("sleep_id"),
            "user_calibrating": None if calibrating is None else int(calibrating),
            "recovery_score": s.get("recovery_score"), "resting_heart_rate": s.get("resting_heart_rate"),
            "hrv_rmssd_milli": s.get("hrv_rmssd_milli"), "spo2_percentage": s.get("spo2_percentage"),
            "skin_temp_celsius": s.get("skin_temp_celsius"), **_common(rec)}


def map_sleep(rec: dict) -> dict:
    s = rec.get("score") or {}
    st = s.get("stage_summary") or {}
    return {"id": rec["id"], "cycle_id": None if rec.get("cycle_id") is None else str(rec["cycle_id"]),
            "start_at": _ts(rec["start"]), "end_at": _ts(rec["end"]), "timezone_offset": rec.get("timezone_offset"),
            "nap": int(bool(rec.get("nap"))), "in_bed_milli": st.get("total_in_bed_time_milli"),
            "awake_milli": st.get("total_awake_time_milli"), "light_milli": st.get("total_light_sleep_time_milli"),
            "slow_wave_milli": st.get("total_slow_wave_sleep_time_milli"),
            "rem_milli": st.get("total_rem_sleep_time_milli"), "disturbance_count": st.get("disturbance_count"),
            "respiratory_rate": s.get("respiratory_rate"),
            "performance_percentage": s.get("sleep_performance_percentage"),
            "consistency_percentage": s.get("sleep_consistency_percentage"),
            "efficiency_percentage": s.get("sleep_efficiency_percentage"), **_common(rec)}


def map_workout(rec: dict) -> dict:
    s = rec.get("score") or {}
    return {"id": rec["id"], "start_at": _ts(rec["start"]), "end_at": _ts(rec["end"]),
            "timezone_offset": rec.get("timezone_offset"), "sport_name": rec.get("sport_name"),
            "sport_id": rec.get("sport_id"), "strain": s.get("strain"),
            "average_heart_rate": s.get("average_heart_rate"), "max_heart_rate": s.get("max_heart_rate"),
            "kilojoule": s.get("kilojoule"), "distance_meter": s.get("distance_meter"), **_common(rec)}


MAPPERS: dict[str, Callable[[dict], dict]] = {
    "cycle": map_cycle, "recovery": map_recovery, "sleep": map_sleep, "workout": map_workout}


@dataclass
class StoreStats:
    inserted: int = 0
    updated: int = 0
    unchanged: int = 0


def store(conn: sqlite3.Connection, resource: str, records: list[dict]) -> StoreStats:
    """Upsert API records; a row is replaced only when Whoop's updated_at is newer. Caller owns the transaction."""
    table = RESOURCES[resource][1]
    stats = StoreStats()
    for rec in records:
        row = MAPPERS[resource](rec)
        existing = conn.execute(f"SELECT updated_at FROM {table} WHERE id = ?", (row["id"],)).fetchone()
        cols = list(row)
        if existing is None:
            conn.execute(f"INSERT INTO {table} ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})",
                         [row[c] for c in cols])
            stats.inserted += 1
        elif row["updated_at"] > existing[0]:
            sets = [c for c in cols if c != "id"]
            conn.execute(f"UPDATE {table} SET {', '.join(f'{c} = ?' for c in sets)} WHERE id = ?",
                         [row[c] for c in sets] + [row["id"]])
            stats.updated += 1
        else:
            stats.unchanged += 1
    return stats


def load_files(conn: sqlite3.Connection, paths: list[Path]) -> dict[str, StoreStats]:
    """Ingest saved API responses. Each file is {"resource": "sleep", "records": [...]} or a raw page
    ({"records": [...], "next_token": ...}) whose resource is named in the file name (e.g. sleep-1.json)."""
    totals: dict[str, StoreStats] = {}
    conn.execute("BEGIN IMMEDIATE")
    try:
        for path in paths:
            data = json.loads(Path(path).read_text())
            resource = data.get("resource") or next((r for r in RESOURCES if Path(path).name.startswith(r)), None)
            if resource not in RESOURCES:
                raise WhoopError(f"{path}: can't tell which Whoop resource this is (add \"resource\": ...)")
            s = store(conn, resource, data.get("records", []))
            t = totals.setdefault(resource, StoreStats())
            t.inserted, t.updated, t.unchanged = t.inserted + s.inserted, t.updated + s.updated, t.unchanged + s.unchanged
        conn.execute("COMMIT")
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    return totals


# --- tokens and HTTP --------------------------------------------------------------------------

@dataclass
class Token:
    access_token: str
    refresh_token: str | None
    expires_at: float          # unix seconds

    @classmethod
    def from_response(cls, data: dict, now: float | None = None) -> "Token":
        now = time.time() if now is None else now
        return cls(data["access_token"], data.get("refresh_token"), now + float(data.get("expires_in", 3600)))

    def expired(self, now: float | None = None, margin: float = 60) -> bool:
        return (time.time() if now is None else now) >= self.expires_at - margin


def save_token(token: Token, path: Path = TOKEN_PATH) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(vars(token)))
    os.chmod(tmp, 0o600)
    tmp.replace(path)


def read_token(path: Path = TOKEN_PATH) -> Token:
    if not path.exists():
        raise WhoopError("Not logged in to Whoop. Run `fitapp whoop login` first.")
    return Token(**json.loads(path.read_text()))


# transport(method, url, headers, body) -> (status, parsed JSON)
Transport = Callable[[str, str, dict, bytes | None], tuple[int, dict]]


def urllib_transport(method: str, url: str, headers: dict, body: bytes | None) -> tuple[int, dict]:
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as exc:
        payload = exc.read()
        try:
            return exc.code, json.loads(payload or b"{}")
        except json.JSONDecodeError:
            return exc.code, {"error": payload.decode(errors="replace")}


@dataclass
class Client:
    client_id: str
    client_secret: str
    token: Token | None = None
    transport: Transport = urllib_transport
    on_token: Callable[[Token], None] = save_token
    sleep: Callable[[float], None] = time.sleep
    calls: int = field(default=0, init=False)

    @classmethod
    def from_env(cls, **kwargs) -> "Client":
        cid, secret = os.environ.get("FITAPP_WHOOP_CLIENT_ID"), os.environ.get("FITAPP_WHOOP_CLIENT_SECRET")
        if not cid or not secret:
            raise WhoopError("Set FITAPP_WHOOP_CLIENT_ID and FITAPP_WHOOP_CLIENT_SECRET (from the Whoop developer dashboard).")
        return cls(cid, secret, **kwargs)

    # OAuth
    def authorize_url(self, state: str) -> str:
        q = {"response_type": "code", "client_id": self.client_id, "redirect_uri": REDIRECT_URI,
             "scope": " ".join(SCOPES), "state": state}
        return f"{AUTH_URL}?{urllib.parse.urlencode(q)}"

    def _token_request(self, form: dict) -> Token:
        body = urllib.parse.urlencode({**form, "client_id": self.client_id,
                                       "client_secret": self.client_secret}).encode()
        status, data = self.transport("POST", TOKEN_URL, {"Content-Type": "application/x-www-form-urlencoded"}, body)
        if status != 200 or "access_token" not in data:
            raise WhoopError(f"Whoop token request failed ({status}): {data}")
        token = Token.from_response(data)
        if token.refresh_token is None and self.token is not None:
            token.refresh_token = self.token.refresh_token
        self.token = token
        self.on_token(token)
        return token

    def exchange_code(self, code: str) -> Token:
        return self._token_request({"grant_type": "authorization_code", "code": code, "redirect_uri": REDIRECT_URI})

    def refresh(self) -> Token:
        if not self.token or not self.token.refresh_token:
            raise WhoopError("Whoop session expired and there's no refresh token. Run `fitapp whoop login` again.")
        return self._token_request({"grant_type": "refresh_token", "refresh_token": self.token.refresh_token,
                                    "scope": "offline"})

    # API
    def get(self, path: str, params: dict | None = None, _retries: int = 3) -> dict:
        if self.token is None:
            raise WhoopError("Not logged in to Whoop. Run `fitapp whoop login` first.")
        if self.token.expired():
            self.refresh()
        url = API_BASE + path + (f"?{urllib.parse.urlencode(params)}" if params else "")
        for attempt in range(_retries + 1):
            self.calls += 1
            status, data = self.transport("GET", url, {"Authorization": f"Bearer {self.token.access_token}"}, None)
            if status == 200:
                return data
            if status == 401 and attempt == 0:
                self.refresh()
                continue
            if status == 429 or status >= 500:
                self.sleep(min(60, 2 ** attempt * 5))
                continue
            break
        raise WhoopError(f"GET {path} failed ({status}): {data}")

    def collection(self, resource: str, start: datetime, end: datetime | None = None) -> Iterator[dict]:
        """Every record of a resource from `start`, following next_token pages."""
        params = {"limit": PAGE_LIMIT, "start": _api_time(start)}
        if end is not None:
            params["end"] = _api_time(end)
        while True:
            page = self.get(RESOURCES[resource][0], params)
            yield from page.get("records", [])
            token = page.get("next_token")
            if not token:
                return
            params = {**params, "nextToken": token}


def _api_time(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def new_state() -> str:
    return secrets.token_urlsafe(16)


# --- sync --------------------------------------------------------------------------------------

def sync(conn: sqlite3.Connection, client: Client, now: datetime | None = None,
         resources=tuple(RESOURCES)) -> dict[str, StoreStats]:
    """Fetch everything new since the last sync (minus an overlap) and upsert it, one transaction per resource."""
    now = now or datetime.now(timezone.utc)
    results = {}
    for resource in resources:
        row = conn.execute("SELECT synced_until FROM whoop_sync_state WHERE id = ?", (resource,)).fetchone()
        start = (dbmod.parse_ts(row[0]) - RESYNC_OVERLAP) if row else now - timedelta(days=FIRST_SYNC_DAYS)
        records = list(client.collection(resource, start))
        conn.execute("BEGIN IMMEDIATE")
        try:
            results[resource] = store(conn, resource, records)
            stamp = dbmod.format_ts(now)
            conn.execute("INSERT INTO whoop_sync_state (id, synced_until, created_at, updated_at) VALUES (?, ?, ?, ?) "
                         "ON CONFLICT(id) DO UPDATE SET synced_until = excluded.synced_until, "
                         "updated_at = excluded.updated_at", (resource, stamp, stamp, stamp))
            conn.execute("COMMIT")
        except BaseException:
            conn.execute("ROLLBACK")
            raise
    return results


def login(client: Client, open_browser: Callable[[str], object] | None = None, port: int = 8765) -> Token:
    """Browser OAuth: open the consent page, catch the redirect on localhost, exchange the code."""
    import http.server
    import webbrowser

    state = new_state()
    caught: dict = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            caught.update({k: v[0] for k, v in q.items()})
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(b"fitApp: Whoop connected. You can close this tab.")

        def log_message(self, *args):
            pass

    server = http.server.HTTPServer(("127.0.0.1", port), Handler)
    (open_browser or webbrowser.open)(client.authorize_url(state))
    while "code" not in caught and "error" not in caught:
        server.handle_request()
    server.server_close()
    if caught.get("state") != state:
        raise WhoopError("OAuth state mismatch; try `fitapp whoop login` again.")
    if "error" in caught:
        raise WhoopError(f"Whoop login failed: {caught['error']}")
    return client.exchange_code(caught["code"])
