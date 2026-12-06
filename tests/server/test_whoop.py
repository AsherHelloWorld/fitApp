"""Whoop ingestion: record mapping, upserts, paging, token refresh and retries, sync, analysis hookup.

No network: a fake transport answers like the Whoop API v2.
"""
import json
import os
import stat
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pandas as pd
import pytest

from fitapp import cli, db as dbmod, demo, importer, whoop
from fitapp.analysis import correlate, frames

FIXTURES = Path(__file__).parent / "fixtures" / "whoop"
NOW = datetime(2026, 12, 6, 12, 0, tzinfo=timezone.utc)


@pytest.fixture
def conn():
    c = dbmod.connect(":memory:")
    yield c
    c.close()


def stored(conn, resource, records):
    conn.execute("BEGIN")
    stats = whoop.store(conn, resource, records)
    conn.execute("COMMIT")
    return stats


def sleep_page():
    return json.loads((FIXTURES / "sleep_page.json").read_text())


class FakeWhoop:
    """Answers token and collection requests; records every call."""

    def __init__(self, pages=None, fail=None):
        self.pages = pages or {}          # path -> list of pages
        self.fail = list(fail or [])      # statuses to return before succeeding
        self.calls = []

    def __call__(self, method, url, headers, body):
        self.calls.append((method, url, headers, body))
        if url == whoop.TOKEN_URL:
            return 200, {"access_token": f"access-{len(self.calls)}", "refresh_token": "refresh-2",
                         "expires_in": 3600}
        if self.fail:
            return self.fail.pop(0), {"error": "nope"}
        path = url.removeprefix(whoop.API_BASE).split("?")[0]
        pages = self.pages.get(path, [{"records": [], "next_token": None}])
        query = url.split("?", 1)[1] if "?" in url else ""
        token = dict(p.split("=", 1) for p in query.split("&") if p).get("nextToken")
        index = 0 if token is None else int(token)
        return 200, pages[index]


def client(fake, token=None, saved=None):
    token = token or whoop.Token("access-0", "refresh-1", NOW.timestamp() + 10_000_000)
    return whoop.Client("cid", "secret", token=token, transport=fake,
                        on_token=(saved.append if saved is not None else (lambda t: None)), sleep=lambda s: None)


# --- mapping and storing ---------------------------------------------------------------------

def test_sleep_record_mapping(conn):
    stored(conn, "sleep", sleep_page()["records"])
    main = dict(conn.execute("SELECT * FROM whoop_sleeps WHERE nap = 0").fetchone())
    assert main["start_at"] == "2026-12-05 06:25:13.632"
    assert main["cycle_id"] == "93845"
    assert main["in_bed_milli"] == 28_800_000 and main["awake_milli"] == 1_800_000
    assert main["performance_percentage"] == 98
    assert json.loads(main["raw"])["score"]["sleep_needed"]["need_from_recent_nap_milli"] == -12312
    nap = dict(conn.execute("SELECT * FROM whoop_sleeps WHERE nap = 1").fetchone())
    assert nap["score_state"] == "PENDING_SCORE" and nap["in_bed_milli"] is None


def test_recovery_and_cycle_mapping(conn):
    stored(conn, "cycle", [{"id": 93845, "user_id": 1, "created_at": "2026-12-05T06:25:13Z",
                            "updated_at": "2026-12-05T15:00:00Z", "start": "2026-12-05T06:25:13Z", "end": None,
                            "timezone_offset": "-07:00", "score_state": "PENDING_SCORE"}])
    stored(conn, "recovery", [{"cycle_id": 93845, "sleep_id": "ecfc6a15-4661-442f-a9a4-f160dd7afae8", "user_id": 1,
                               "created_at": "2026-12-05T15:00:00Z", "updated_at": "2026-12-05T15:00:00Z",
                               "score_state": "SCORED",
                               "score": {"user_calibrating": False, "recovery_score": 44, "resting_heart_rate": 64,
                                         "hrv_rmssd_milli": 31.8, "spo2_percentage": 95.7,
                                         "skin_temp_celsius": 33.7}}])
    cyc = dict(conn.execute("SELECT * FROM whoop_cycles").fetchone())
    assert cyc["id"] == "93845" and cyc["end_at"] is None and cyc["strain"] is None
    rec = dict(conn.execute("SELECT * FROM whoop_recoveries").fetchone())
    assert rec["id"] == "93845" and rec["recovery_score"] == 44 and rec["user_calibrating"] == 0


def test_rescored_record_replaces_older_copy(conn):
    page = sleep_page()["records"]
    stored(conn, "sleep", page)
    newer = json.loads(json.dumps(page[1]))
    newer.update(updated_at="2026-12-05T23:00:00Z", score_state="SCORED")
    stats = stored(conn, "sleep", [newer, page[0]])
    assert (stats.updated, stats.unchanged) == (1, 1)
    assert conn.execute("SELECT score_state FROM whoop_sleeps WHERE nap = 1").fetchone()[0] == "SCORED"
    older = json.loads(json.dumps(page[1]))   # a stale copy never wins
    assert stored(conn, "sleep", [older]).unchanged == 1


def test_load_files(conn, tmp_path):
    named = tmp_path / "custom.json"
    named.write_text(json.dumps({"resource": "sleep", "records": sleep_page()["records"]}))
    totals = whoop.load_files(conn, [FIXTURES / "sleep_page.json", named])
    assert totals["sleep"].inserted == 2 and totals["sleep"].unchanged == 2


def test_load_files_needs_a_resource(conn, tmp_path):
    bad = tmp_path / "mystery.json"
    bad.write_text('{"records": []}')
    with pytest.raises(whoop.WhoopError, match="resource"):
        whoop.load_files(conn, [bad])


# --- client ------------------------------------------------------------------------------------

def test_authorize_url_has_scopes_and_state():
    url = whoop.Client("cid", "s").authorize_url("xyz")
    assert url.startswith(whoop.AUTH_URL)
    assert "state=xyz" in url and "offline" in url and "read%3Arecovery" in url
    assert "redirect_uri=http%3A%2F%2Flocalhost%3A8765%2Fcallback" in url


def test_collection_follows_next_token():
    pages = {"/v2/activity/sleep": [{"records": [{"n": 1}, {"n": 2}], "next_token": "1"},
                                    {"records": [{"n": 3}], "next_token": None}]}
    fake = FakeWhoop(pages)
    records = list(client(fake).collection("sleep", NOW - timedelta(days=7)))
    assert [r["n"] for r in records] == [1, 2, 3]
    first, second = fake.calls[0][1], fake.calls[1][1]
    assert "limit=25" in first and "start=2026-11-29T12%3A00%3A00.000Z" in first
    assert "nextToken=1" in second
    assert fake.calls[0][2]["Authorization"] == "Bearer access-0"


def test_expired_token_is_refreshed_and_saved():
    saved = []
    fake = FakeWhoop()
    c = client(fake, token=whoop.Token("old", "refresh-1", 0), saved=saved)
    c.get("/v2/cycle")
    method, url, _, body = fake.calls[0]
    assert url == whoop.TOKEN_URL and b"grant_type=refresh_token" in body and b"refresh_token=refresh-1" in body
    assert saved and saved[0].refresh_token == "refresh-2"
    assert fake.calls[1][2]["Authorization"] == f"Bearer {saved[0].access_token}"


def test_401_triggers_one_refresh():
    fake = FakeWhoop(fail=[401])
    c = client(fake)
    assert c.get("/v2/cycle") == {"records": [], "next_token": None}
    assert [call[1] for call in fake.calls][1] == whoop.TOKEN_URL


def test_rate_limit_and_server_errors_are_retried():
    fake = FakeWhoop(fail=[429, 503])
    assert client(fake).get("/v2/cycle")["records"] == []
    assert len(fake.calls) == 3


def test_client_errors_are_not_retried():
    fake = FakeWhoop(fail=[400])
    with pytest.raises(whoop.WhoopError, match="400"):
        client(fake).get("/v2/cycle")
    assert len(fake.calls) == 1


def test_no_refresh_token_asks_for_login():
    c = client(FakeWhoop(), token=whoop.Token("old", None, 0))
    with pytest.raises(whoop.WhoopError, match="login"):
        c.get("/v2/cycle")


def test_token_file_is_private(tmp_path):
    path = tmp_path / "tok.json"
    whoop.save_token(whoop.Token("a", "r", 123.0), path)
    assert stat.S_IMODE(os.stat(path).st_mode) == 0o600
    assert whoop.read_token(path) == whoop.Token("a", "r", 123.0)
    with pytest.raises(whoop.WhoopError, match="login"):
        whoop.read_token(tmp_path / "missing.json")


def test_from_env_requires_credentials(monkeypatch):
    monkeypatch.delenv("FITAPP_WHOOP_CLIENT_ID", raising=False)
    with pytest.raises(whoop.WhoopError, match="FITAPP_WHOOP_CLIENT_ID"):
        whoop.Client.from_env()


# --- sync ------------------------------------------------------------------------------------

def test_sync_is_incremental(conn):
    fake = FakeWhoop({"/v2/activity/sleep": [sleep_page()]})
    first = whoop.sync(conn, client(fake), now=NOW)
    assert first["sleep"].inserted == 2
    assert "start=2025-12-06" in [c[1] for c in fake.calls if "/v2/activity/sleep" in c[1]][0]  # a year back
    fake.calls.clear()
    second = whoop.sync(conn, client(fake), now=NOW + timedelta(days=1))
    assert second["sleep"].unchanged == 2
    sleep_call = [c[1] for c in fake.calls if "/v2/activity/sleep" in c[1]][0]
    assert "start=2026-12-03T12" in sleep_call        # last sync minus the 3-day overlap
    assert conn.execute("SELECT COUNT(*) FROM whoop_sync_state").fetchone()[0] == 4


def test_failed_sync_keeps_old_position(conn):
    fake = FakeWhoop(fail=[400])
    with pytest.raises(whoop.WhoopError):
        whoop.sync(conn, client(fake), now=NOW)
    assert conn.execute("SELECT COUNT(*) FROM whoop_sync_state").fetchone()[0] == 0


# --- analysis hookup ---------------------------------------------------------------------------

@pytest.fixture(scope="module")
def demo_with_whoop():
    c = dbmod.connect(":memory:")
    export = demo.demo_export(days=56)
    importer.import_export(c, json.dumps(export))
    c.execute("BEGIN")
    for resource, records in demo.demo_whoop(export).items():
        whoop.store(c, resource, records)
    c.execute("COMMIT")
    yield c
    c.close()


def test_daily_includes_whoop(demo_with_whoop):
    d = frames.daily(demo_with_whoop)
    assert {"recovery_score", "hrv_rmssd_milli", "resting_heart_rate", "whoop_sleep_hours", "day_strain",
            "manual_sleep_hours"} <= set(d.columns)
    # Whoop's sleep (in bed minus awake) replaces the manual estimate.
    row = d.dropna(subset=["whoop_sleep_hours"]).iloc[10]
    assert row["sleep_hours"] == row["whoop_sleep_hours"] < row["manual_sleep_hours"]
    assert d["recovery_score"].notna().sum() == 52    # first 4 days are calibrating


def test_whoop_dates_use_the_wearers_offset(conn):
    stored(conn, "sleep", sleep_page()["records"])
    d = frames.whoop_daily(conn)
    # Ends 14:25 UTC = 07:25 local (-07:00) on Dec 5.
    assert list(d.index) == [pd.Timestamp("2026-12-05")]
    assert d["whoop_sleep_hours"].iloc[0] == pytest.approx(7.5)


def test_finds_planted_recovery_effect(demo_with_whoop):
    corr = correlate.correlations(frames.daily(demo_with_whoop))
    row = corr.set_index(["predictor", "outcome"]).loc[("factor_weed_last_night", "recovery_score")]
    assert row["effect"] < -10 and row["q_value"] < 0.05


# --- CLI -----------------------------------------------------------------------------------------

def test_cli_whoop_demo_load_report(tmp_path, capsys):
    db_path, export, wdir = tmp_path / "fit.sqlite", tmp_path / "export.json", tmp_path / "whoop"
    assert cli.main(["demo", str(export), "--days", "35"]) == 0
    assert cli.main(["whoop", "demo", str(export), str(wdir)]) == 0
    assert sorted(p.name for p in wdir.iterdir()) == ["cycle.json", "recovery.json", "sleep.json", "workout.json"]
    assert cli.main(["--db", str(db_path), "import", str(export)]) == 0
    assert cli.main(["--db", str(db_path), "whoop", "load", *map(str, sorted(wdir.iterdir()))]) == 0
    assert cli.main(["--db", str(db_path), "report"]) == 0
    assert cli.main(["--db", str(db_path), "status"]) == 0
    out = capsys.readouterr().out
    assert "recovery  +35 new" in out and "whoop_sleeps" in out


def test_cli_whoop_sync_without_login(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("FITAPP_WHOOP_CLIENT_ID", "x")
    monkeypatch.setenv("FITAPP_WHOOP_CLIENT_SECRET", "y")
    monkeypatch.setattr(whoop, "TOKEN_PATH", tmp_path / "none.json")
    monkeypatch.setattr(whoop.read_token, "__defaults__", (tmp_path / "none.json",))
    assert cli.main(["--db", str(tmp_path / "fit.sqlite"), "whoop", "sync"]) == 1
    assert "login" in capsys.readouterr().err
