"""Analysis layer: local-day bucketing, session measures, load, knee trends, correlations, report.

Small hand-built exports pin down exact numbers; the synthetic demo export (which has planted
effects) checks that the analysis finds real signals and stays quiet on noise.
"""
import json
import uuid
from datetime import datetime, timedelta, timezone

import numpy as np
import pandas as pd
import pytest

from fitapp import cli, db as dbmod, demo, importer
from fitapp.analysis import correlate, frames, knee, load, report, stats

DEV = "test-device"
TZ = "America/Vancouver"
SQUAT = "554cc340-adfd-52c2-b431-02bcafc7fda9"   # seeded, knee_load high
BENCH = "4d886579-4e23-576e-8e67-725a3348d79f"   # seeded, knee_load none


def iso(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class Export:
    """Builds a phone-format export row by row."""

    def __init__(self):
        self.data = {t: [] for t in importer.TABLES}
        self.data.update(schema_version=dbmod.shared_migration_names()[-1], device_id=DEV,
                         exported_at="2026-12-06T00:00:00Z")

    def row(self, table, at, **fields):
        r = {"id": str(uuid.uuid4()), "device_id": DEV, "created_at": iso(at), "updated_at": iso(at),
             "deleted": False, **{k: v for k, v in fields.items() if v is not None}}
        self.data[table].append(r)
        return r

    def session(self, type_, start, minutes, knee_pain=None, deleted=False):
        s = self.row("sessions", start, type=type_, started_at=iso(start),
                     ended_at=iso(start + timedelta(minutes=minutes)), time_zone=TZ, source="phone")
        s["deleted"] = deleted
        if knee_pain is not None:
            self.row("knee_ratings", start, session_id=s["id"], rated_at=iso(start + timedelta(minutes=minutes)),
                     pain=knee_pain, context="end_of_session")
        return s

    def into(self, conn):
        importer.import_export(conn, json.dumps(self.data))
        return conn


@pytest.fixture
def conn():
    c = dbmod.connect(":memory:")
    yield c
    c.close()


@pytest.fixture(scope="module")
def demo_conn():
    c = dbmod.connect(":memory:")
    importer.import_export(c, demo.demo_export_json(days=56))
    yield c
    c.close()


def utc(y, m, d, h=12, mi=0):
    return datetime(y, m, d, h, mi, tzinfo=timezone.utc)


# --- frames ---------------------------------------------------------------------------------

def test_late_evening_session_counts_on_the_local_day(conn):
    e = Export()
    e.session("climb", utc(2026, 12, 5, 6, 0), 60)   # 22:00 or 23:00 on Dec 4 in Vancouver (UTC-8 or -7)
    s = frames.sessions(e.into(conn))
    assert s["date"].iloc[0] == pd.Timestamp("2026-12-04")


def test_deleted_rows_are_ignored(conn):
    e = Export()
    e.session("climb", utc(2026, 12, 1), 60)
    e.session("run", utc(2026, 12, 2), 30, deleted=True)
    s = frames.sessions(e.into(conn))
    assert list(s["type"]) == ["climb"]


def test_run_measures_come_from_intervals(conn):
    e = Export()
    s = e.session("run", utc(2026, 12, 1), 99, knee_pain=4)
    e.row("run_intervals", utc(2026, 12, 1), session_id=s["id"], block_order=0, walk_seconds=240,
          walk_speed_kmh=6.0, run_seconds=60, run_speed_kmh=12.0, loops=6)
    row = frames.sessions(e.into(conn)).iloc[0]
    assert row["minutes"] == pytest.approx(30)
    assert row["run_minutes"] == pytest.approx(6)
    assert row["run_km"] == pytest.approx(6 * (0.4 + 0.2))   # 4 min at 6 km/h + 1 min at 12 km/h, x6
    assert row["knee_pain"] == 4


def test_lift_volume_and_e1rm(conn):
    e = Export()
    s = e.session("lift", utc(2026, 12, 1), 45)
    for n, (reps, kg) in enumerate([(5, 100.0), (1, 120.0), (0, 80.0)], start=1):
        e.row("lift_sets", utc(2026, 12, 1), session_id=s["id"], exercise_id=SQUAT, set_number=n,
              reps=reps, weight_kg=kg, performed_at=iso(utc(2026, 12, 1, 12, n)))
    e.into(conn)
    assert frames.sessions(conn)["lift_volume_kg"].iloc[0] == pytest.approx(620)
    sets = frames.lift_sets(conn)
    assert list(sets["e1rm"].round(2)[:2]) == [pytest.approx(116.67), 120.0]
    assert np.isnan(sets["e1rm"].iloc[2])


def test_latest_knee_rating_wins(conn):
    e = Export()
    s = e.session("run", utc(2026, 12, 1), 30)
    e.row("knee_ratings", utc(2026, 12, 1), session_id=s["id"], rated_at=iso(utc(2026, 12, 1, 13)), pain=6)
    e.row("knee_ratings", utc(2026, 12, 1), session_id=s["id"], rated_at=iso(utc(2026, 12, 1, 14)), pain=3)
    assert frames.sessions(e.into(conn))["knee_pain"].iloc[0] == 3


def test_daily_table(conn):
    e = Export()
    # Woke Dec 2, 07:00 local after 7.5 h.
    woke = datetime(2026, 12, 2, 15, 0, tzinfo=timezone.utc)
    e.row("sleep_logs", woke, bed_at=iso(woke - timedelta(hours=7.5)), woke_at=iso(woke), time_zone=TZ,
          quality=8, source="manual")
    c1 = e.row("mental_checkins", woke, checked_at=iso(woke), time_zone=TZ, mood=6, focus=4)
    e.row("mental_checkins", woke, checked_at=iso(woke + timedelta(hours=6)), time_zone=TZ, mood=8)
    e.row("checkin_factors", woke, checkin_id=c1["id"], factor="weed_last_night")
    e.row("study_sessions", woke, started_at=iso(woke), ended_at=iso(woke + timedelta(minutes=90)),
          time_zone=TZ, productivity=7)
    e.row("food_logs", woke, eaten_at=iso(woke), time_zone=TZ, description="oats", calories=400)
    e.row("food_logs", woke, eaten_at=iso(woke + timedelta(hours=5)), time_zone=TZ, description="wrap")
    e.session("climb", utc(2026, 12, 4, 1), 90, knee_pain=2)  # Dec 3 17:00 local
    d = frames.daily(e.into(conn))
    assert list(d.index) == list(pd.date_range("2026-12-02", "2026-12-03"))
    day = d.loc["2026-12-02"]
    assert day["sleep_hours"] == pytest.approx(7.5)
    assert day["mood"] == 7 and day["focus"] == 4
    assert day["factor_weed_last_night"] == 1
    assert day["study_minutes"] == 90 and day["productivity"] == 7
    assert day["meals_logged"] == 2 and day["kcal_logged"] == 400
    assert day["minutes_climb"] == 0
    nxt = d.loc["2026-12-03"]
    assert nxt["minutes_climb"] == 90 and nxt["knee_pain_climb"] == 2
    assert np.isnan(nxt["factor_weed_last_night"])  # no check-in that day: unknown, not "no"


def test_empty_database(conn):
    assert frames.daily(conn).empty
    assert frames.sessions(conn).empty
    r = report.build_report(conn)
    assert r["period"] is None
    assert "No data yet" in report.format_text(r)


# --- stats ------------------------------------------------------------------------------------

def test_spearman_and_permutation_corr():
    x = list(range(20))
    assert stats.spearman(x, [v ** 3 for v in x]) == pytest.approx(1.0)
    rho, p = stats.perm_test_corr(x, [v ** 3 for v in x])
    assert rho == pytest.approx(1.0) and p < 0.001
    rng = np.random.default_rng(0)
    rho, p = stats.perm_test_corr(rng.normal(size=40), rng.normal(size=40))
    assert p > 0.05


def test_permutation_diff():
    diff, p = stats.perm_test_diff(np.array([5, 6, 5, 6, 5.0]), np.array([1, 2, 1, 2, 1.0]))
    assert diff == pytest.approx(4.0) and p < 0.02
    diff, p = stats.perm_test_diff(np.array([1.0]), np.array([1.0, 2.0]))
    assert np.isnan(p)


def test_bh_qvalues():
    q = stats.bh_qvalues([0.01, 0.04, 0.03, np.nan, 0.5])
    assert list(np.round(q[[0, 1, 2, 4]], 4)) == [0.04, 0.0533, 0.0533, 0.5]
    assert np.isnan(q[3])


def test_slope_per_week():
    dates = pd.date_range("2026-11-01", periods=5, freq="7D")
    assert stats.slope_per_week(pd.Series(dates), pd.Series([100, 102, 104, 106, 108])) == pytest.approx(2.0)
    assert np.isnan(stats.slope_per_week(pd.Series(dates[:2]), pd.Series([1, 2])))


# --- load ------------------------------------------------------------------------------------

def test_rolling_load_and_ratio():
    days = pd.date_range("2026-11-01", periods=35, name="date")
    minutes = [60.0 if i % 7 == 0 else 0.0 for i in range(28)] + [60.0] * 7   # 60/week, then 60/day
    d = pd.DataFrame({"minutes_run": minutes}, index=days)
    out = load.rolling_load(d, types=("run",))
    assert np.isnan(out["acwr_run"].iloc[26])            # < 28 days of history
    assert out["acwr_run"].iloc[27] == pytest.approx(1.0)
    assert out["acute_run"].iloc[-1] == 420
    status = load.load_status(out, types=("run",))[0]
    assert status["flag"] == "ramping up fast" and status["acwr"] > 1.5


def test_lift_progress(conn):
    e = Export()
    for week in range(4):
        start = utc(2026, 11, 2) + timedelta(weeks=week)
        s = e.session("lift", start, 40)
        e.row("lift_sets", start, session_id=s["id"], exercise_id=BENCH, set_number=1, reps=1,
              weight_kg=80.0 + 2.5 * week, performed_at=iso(start))
    prog = load.lift_progress(frames.lift_sets(e.into(conn)))
    row = prog.set_index("exercise").loc["Bench press"]
    assert row["sessions"] == 4 and row["latest_e1rm"] == 87.5
    assert row["e1rm_kg_per_week"] == pytest.approx(2.5)


# --- knee ------------------------------------------------------------------------------------

def test_knee_trends_are_per_type(conn):
    e = Export()
    for i in range(6):
        e.session("run", utc(2026, 11, 1) + timedelta(days=5 * i), 30, knee_pain=2 + i)   # worsening
        e.session("climb", utc(2026, 11, 2) + timedelta(days=5 * i), 60, knee_pain=2)     # flat
    t = knee.knee_trends(frames.sessions(e.into(conn))).set_index("type")
    assert set(t.index) == {"run", "climb"}
    assert t.loc["run", "slope_per_week"] == pytest.approx(7 / 5)
    assert t.loc["climb", "slope_per_week"] == pytest.approx(0)
    assert t.loc["run", "recent_mean"] > t.loc["run", "earlier_mean"]


def test_after_heavy_legs_flags_runs_within_48h(conn):
    e = Export()
    for week in range(5):
        lift_at = utc(2026, 11, 2) + timedelta(weeks=week)
        s = e.session("lift", lift_at, 45)
        e.row("lift_sets", lift_at, session_id=s["id"], exercise_id=SQUAT, set_number=1, reps=5,
              weight_kg=100.0, performed_at=iso(lift_at))
        e.session("run", lift_at + timedelta(days=1), 30, knee_pain=6)     # next day: hurts
        e.session("run", lift_at + timedelta(days=4), 30, knee_pain=2)     # later: fine
    res = knee.after_heavy_legs(frames.sessions(e.into(conn)), frames.lift_sets(conn), types=("run",)).iloc[0]
    assert (res["n_after"], res["n_other"]) == (5, 5)
    assert res["difference"] == pytest.approx(4.0)
    assert res["p_value"] < 0.01


# --- correlations on the demo data (planted effects) ---------------------------------------

def test_finds_the_planted_effects(demo_conn):
    corr = correlate.correlations(frames.daily(demo_conn))
    found = corr[corr["q_value"] <= 0.1].set_index(["predictor", "outcome"])
    weed_focus = found.loc[("factor_weed_last_night", "focus")]
    assert weed_focus["effect"] < -1
    assert found.loc[("sleep_hours", "focus"), "effect"] > 0.2


def test_noise_factor_is_not_a_finding(demo_conn):
    """Caffeine is ticked at random in the demo data and affects nothing."""
    corr = correlate.correlations(frames.daily(demo_conn))
    caffeine = corr[corr["predictor"] == "factor_caffeine"]
    assert len(caffeine) > 0
    assert (caffeine["q_value"] > 0.1).all()


def test_demo_run_knee_pain_after_heavy_legs(demo_conn):
    res = knee.after_heavy_legs(frames.sessions(demo_conn), frames.lift_sets(demo_conn)).set_index("type")
    assert res.loc["run", "difference"] > 1.5 and res.loc["run", "p_value"] < 0.05


def test_too_little_data_tests_nothing(conn):
    e = Export()
    for i in range(3):
        at = utc(2026, 12, 1 + i, 16)
        e.row("mental_checkins", at, checked_at=iso(at), time_zone=TZ, mood=5 + i)
        e.row("sleep_logs", at, bed_at=iso(at - timedelta(hours=7 + i)), woke_at=iso(at), time_zone=TZ)
    assert correlate.correlations(frames.daily(e.into(conn))).empty


# --- report and CLI -------------------------------------------------------------------------------

def test_report_is_json_serialisable(demo_conn):
    r = report.build_report(demo_conn)
    json.dumps(r)
    assert r["period"]["days"] == 56
    assert set(r["sessions_by_type"]) == {"lift", "climb", "run"}  # the deleted 'other' session is left out
    assert {row["type"] for row in r["knee_trends"]} == {"lift", "climb", "run"}
    text = report.format_text(r)
    assert "weed last night" in text and "Knee pain by activity" in text


def test_cli_report(tmp_path, capsys):
    db_path, export = tmp_path / "fit.sqlite", tmp_path / "export.json"
    cli.main(["demo", str(export), "--days", "35"])
    cli.main(["--db", str(db_path), "import", str(export)])
    capsys.readouterr()
    assert cli.main(["--db", str(db_path), "report", "--json"]) == 0
    assert json.loads(capsys.readouterr().out)["period"]["days"] == 35
    assert cli.main(["--db", str(db_path), "report"]) == 0
    assert "Training load" in capsys.readouterr().out
