"""Load the typed tables into DataFrames and build one row per session and one row per local day.

Every timestamp is stored in UTC with the IANA time zone it was logged in, so a 23:30 climb in
Vancouver lands on the right local day even though it's the next day in UTC.
"""
from __future__ import annotations

import sqlite3
from zoneinfo import ZoneInfo

import pandas as pd

KNEE_TYPES = ("lift", "climb", "run")


def read(conn: sqlite3.Connection, sql: str, params=()) -> pd.DataFrame:
    cur = conn.execute(sql, params)
    cols = [d[0] for d in cur.description]
    return pd.DataFrame([tuple(r) for r in cur.fetchall()], columns=cols)


def utc(series: pd.Series) -> pd.Series:
    return pd.to_datetime(series, utc=True, format="mixed")


def local_date(ts_utc: pd.Series, tz: pd.Series) -> pd.Series:
    """Local calendar date of each UTC timestamp in its own time zone."""
    out = [t.tz_convert(ZoneInfo(z)).date() if pd.notna(t) else None for t, z in zip(ts_utc, tz)]
    return pd.Series(pd.to_datetime(out), index=ts_utc.index, dtype="datetime64[ns]")


def offset_date(ts_utc: pd.Series, offsets: pd.Series) -> pd.Series:
    """Local date from a UTC timestamp and a fixed offset such as '-08:00' (how Whoop reports time)."""
    out = []
    for t, off in zip(ts_utc, offsets):
        if pd.isna(t):
            out.append(None)
            continue
        minutes = 0
        if isinstance(off, str) and len(off) >= 6 and off[0] in "+-":
            minutes = (int(off[1:3]) * 60 + int(off[4:6])) * (1 if off[0] == "+" else -1)
        out.append((t + pd.Timedelta(minutes=minutes)).date())
    return pd.Series(pd.to_datetime(out), index=ts_utc.index, dtype="datetime64[ns]")


def whoop_daily(conn: sqlite3.Connection) -> pd.DataFrame:
    """Whoop per local day: recovery, HRV, resting HR (keyed by the morning they were measured),
    the main sleep (not naps) ending that day, and the strain of the cycle that started that day."""
    parts = []
    rec = read(conn, """
        SELECT r.recovery_score, r.hrv_rmssd_milli, r.resting_heart_rate, s.end_at, s.timezone_offset
        FROM whoop_recoveries r JOIN whoop_sleeps s ON s.id = r.sleep_id
        WHERE r.deleted = 0 AND s.deleted = 0 AND r.score_state = 'SCORED'
          AND coalesce(r.user_calibrating, 0) = 0""")
    if not rec.empty:
        rec["date"] = offset_date(utc(rec["end_at"]), rec["timezone_offset"])
        parts.append(rec.groupby("date")[["recovery_score", "hrv_rmssd_milli", "resting_heart_rate"]].mean())
    sl = read(conn, """
        SELECT end_at, timezone_offset, in_bed_milli, awake_milli, performance_percentage
        FROM whoop_sleeps WHERE deleted = 0 AND nap = 0 AND score_state = 'SCORED'""")
    if not sl.empty:
        sl["date"] = offset_date(utc(sl["end_at"]), sl["timezone_offset"])
        sl["whoop_sleep_hours"] = (sl["in_bed_milli"] - sl["awake_milli"].fillna(0)) / 3_600_000
        parts.append(sl.groupby("date").agg(whoop_sleep_hours=("whoop_sleep_hours", "sum"),
                                            sleep_performance=("performance_percentage", "mean")))
    cyc = read(conn, "SELECT start_at, timezone_offset, strain FROM whoop_cycles "
                     "WHERE deleted = 0 AND score_state = 'SCORED'")
    if not cyc.empty:
        # A cycle starts when you fall asleep, so its strain belongs to the following waking day.
        cyc["date"] = offset_date(utc(cyc["start_at"]) + pd.Timedelta(hours=12), cyc["timezone_offset"])
        parts.append(cyc.groupby("date").agg(day_strain=("strain", "max")))
    return pd.concat(parts, axis=1, sort=True) if parts else pd.DataFrame()


def sessions(conn: sqlite3.Connection) -> pd.DataFrame:
    """One row per live session with its type-specific measures.

    Columns: id, type, started_at, ended_at, time_zone, date, minutes, climb_rating, run_km,
    run_minutes, walk_minutes, lift_volume_kg, lift_sets, knee_pain, routine.
    """
    s = read(conn, """
        SELECT s.id, s.type, s.started_at, s.ended_at, s.time_zone, r.name AS routine
        FROM sessions s LEFT JOIN routines r ON r.id = s.routine_id
        WHERE s.deleted = 0 ORDER BY s.started_at""")
    if s.empty:
        return s.assign(date=pd.Series(dtype="datetime64[ns]"), minutes=pd.Series(dtype=float))
    s["started_at"] = utc(s["started_at"])
    s["ended_at"] = utc(s["ended_at"])
    s["date"] = local_date(s["started_at"], s["time_zone"])

    climbs = read(conn, "SELECT session_id AS id, rating AS climb_rating FROM climb_sessions WHERE deleted = 0")
    runs = read(conn, """
        SELECT session_id AS id,
               SUM(loops * (walk_seconds * walk_speed_kmh + run_seconds * run_speed_kmh)) / 3600.0 AS run_km,
               SUM(loops * run_seconds) / 60.0 AS run_minutes,
               SUM(loops * walk_seconds) / 60.0 AS walk_minutes
        FROM run_intervals WHERE deleted = 0 GROUP BY session_id""")
    lifts = read(conn, """
        SELECT session_id AS id, SUM(reps * weight_kg) AS lift_volume_kg, COUNT(*) AS lift_sets,
               MAX(performed_at) AS last_set_at
        FROM lift_sets WHERE deleted = 0 GROUP BY session_id""")
    knee = read(conn, """
        SELECT session_id AS id, pain AS knee_pain, MAX(rated_at) AS rated_at FROM knee_ratings
        WHERE deleted = 0 AND session_id IS NOT NULL
        GROUP BY session_id""")  # SQLite takes `pain` from the row with the latest rating
    knee = knee.drop(columns=["rated_at"])
    for extra in (climbs, runs, lifts, knee):
        s = s.merge(extra, on="id", how="left")

    end = s["ended_at"].fillna(utc(s["last_set_at"]))
    minutes = (end - s["started_at"]).dt.total_seconds() / 60
    # Runs: the logged intervals are the truth; elsewhere use wall-clock time.
    interval_minutes = s["run_minutes"].fillna(0) + s["walk_minutes"].fillna(0)
    s["minutes"] = minutes.where(s["type"] != "run", interval_minutes.where(interval_minutes > 0, minutes))
    return s.drop(columns=["last_set_at"])


def lift_sets(conn: sqlite3.Connection) -> pd.DataFrame:
    """Every live set with exercise name, knee load, local date and estimated 1RM (Epley)."""
    df = read(conn, """
        SELECT ls.session_id, ls.set_number, ls.reps, ls.weight_kg, ls.rpe, ls.performed_at,
               e.name AS exercise, e.knee_load, s.time_zone
        FROM lift_sets ls
        JOIN exercises e ON e.id = ls.exercise_id
        JOIN sessions s ON s.id = ls.session_id AND s.deleted = 0
        WHERE ls.deleted = 0 ORDER BY ls.performed_at""")
    if df.empty:
        return df.assign(date=pd.Series(dtype="datetime64[ns]"), e1rm=pd.Series(dtype=float))
    df["performed_at"] = utc(df["performed_at"])
    df["date"] = local_date(df["performed_at"], df["time_zone"])
    df["e1rm"] = epley(df["weight_kg"], df["reps"])
    return df


def epley(weight_kg, reps):
    """Estimated one-rep max. A 1-rep set is its own max; 0 reps estimate nothing."""
    import numpy as np
    w = pd.Series(weight_kg, dtype=float)
    r = pd.Series(reps, dtype=float)
    est = w * (1 + r / 30)
    return est.where(r > 1, w.where(r == 1, np.nan))


def daily(conn: sqlite3.Connection) -> pd.DataFrame:
    """One row per local day from the first to the last day with any data.

    Sleep counts toward the day you woke up (Whoop's measured sleep replaces the manual log when
    present; the manual value stays in `manual_sleep_hours`). Check-in ratings are the day's mean. `factor_*`
    columns are 1 when a check-in that day ticked that factor, else 0. Training columns hold that
    day's minutes, run km, lift volume, climb rating and knee pain per activity type.
    """
    parts = []

    sleep = read(conn, "SELECT bed_at, woke_at, time_zone, quality FROM sleep_logs WHERE deleted = 0")
    if not sleep.empty:
        bed, woke = utc(sleep["bed_at"]), utc(sleep["woke_at"])
        sleep["date"] = local_date(woke, sleep["time_zone"])
        sleep["sleep_hours"] = (woke - bed).dt.total_seconds() / 3600
        parts.append(sleep.groupby("date").agg(sleep_hours=("sleep_hours", "sum"),
                                               sleep_quality=("quality", "mean")))

    checkins = read(conn, "SELECT id, checked_at, time_zone, mood, focus, energy, stress "
                          "FROM mental_checkins WHERE deleted = 0")
    if not checkins.empty:
        checkins["date"] = local_date(utc(checkins["checked_at"]), checkins["time_zone"])
        parts.append(checkins.groupby("date")[["mood", "focus", "energy", "stress"]].mean())
        factors = read(conn, "SELECT checkin_id AS id, factor FROM checkin_factors WHERE deleted = 0")
        if not factors.empty:
            f = factors.merge(checkins[["id", "date"]], on="id")
            wide = pd.crosstab(f["date"], f["factor"]).clip(upper=1).add_prefix("factor_")
            parts.append(wide)

    study = read(conn, "SELECT started_at, ended_at, time_zone, productivity FROM study_sessions WHERE deleted = 0")
    if not study.empty:
        start, end = utc(study["started_at"]), utc(study["ended_at"])
        study["date"] = local_date(start, study["time_zone"])
        study["study_minutes"] = (end - start).dt.total_seconds() / 60
        parts.append(study.groupby("date").agg(study_minutes=("study_minutes", "sum"),
                                               productivity=("productivity", "mean")))

    food = read(conn, "SELECT eaten_at, time_zone, calories FROM food_logs WHERE deleted = 0")
    if not food.empty:
        food["date"] = local_date(utc(food["eaten_at"]), food["time_zone"])
        parts.append(food.groupby("date").agg(meals_logged=("calories", "size"),
                                              kcal_logged=("calories", "sum")))

    s = sessions(conn)
    if not s.empty:
        parts.append(s.pivot_table(index="date", columns="type", values="minutes", aggfunc="sum")
                     .add_prefix("minutes_"))
        parts.append(s.groupby("date").agg(run_km=("run_km", "sum"), lift_volume_kg=("lift_volume_kg", "sum"),
                                           climb_rating=("climb_rating", "mean")))
        knee = s.dropna(subset=["knee_pain"])
        if not knee.empty:
            parts.append(knee.pivot_table(index="date", columns="type", values="knee_pain", aggfunc="mean")
                         .add_prefix("knee_pain_"))

    whoop = whoop_daily(conn)
    if not whoop.empty:
        parts.append(whoop)

    if not parts:
        return pd.DataFrame(index=pd.DatetimeIndex([], name="date"))
    df = pd.concat(parts, axis=1, sort=True)
    df.index = pd.DatetimeIndex(df.index, name="date")
    df = df.reindex(pd.date_range(df.index.min(), df.index.max(), freq="D", name="date"))
    zero_fill = [c for c in df.columns if c.startswith(("factor_", "minutes_"))] + \
                [c for c in ("study_minutes", "run_km", "lift_volume_kg", "meals_logged") if c in df.columns]
    df[zero_fill] = df[zero_fill].fillna(0)
    # Days with no check-in at all: factors are unknown, not "absent".
    if "mood" in df.columns:
        no_checkin = df[["mood", "focus", "energy", "stress"]].isna().all(axis=1)
        factor_cols = [c for c in df.columns if c.startswith("factor_")]
        df.loc[no_checkin, factor_cols] = float("nan")
    for t in ("lift", "climb", "run", "other"):
        df[f"minutes_{t}"] = df.get(f"minutes_{t}", 0.0)
    # Whoop's measured sleep beats a manual estimate when both exist.
    if "whoop_sleep_hours" in df.columns:
        df["manual_sleep_hours"] = df.get("sleep_hours", float("nan"))
        df["sleep_hours"] = df["whoop_sleep_hours"].fillna(df["manual_sleep_hours"])
    return df
