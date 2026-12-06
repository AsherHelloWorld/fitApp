"""Synthetic demo data in the exact format of the phone's Export file.

Used by tests and for trying the backend and analysis without personal data. Deterministic for a
given seed. A few effects are planted on purpose so the analysis layer has something to find:
- short sleep lowers next-day focus and climb rating,
- `weed_last_night` lowers next-morning mood and focus,
- a run within two days after a Legs session raises knee pain on the run.
"""
from __future__ import annotations

import json
import random
import uuid
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

from . import db as dbmod

TZ_NAME = "America/Vancouver"
TZ = ZoneInfo(TZ_NAME)
DEVICE = "00000000-0000-4000-8000-00000000demo"
NAMESPACE = uuid.UUID("6f1d3c1e-6d5b-4c1a-9a35-0d1f2a7c9e11")

ROUTINES = {
    "Legs": ["Back squat", "Leg press", "Leg extension", "Hamstring curl", "Calf raise"],
    "Chest/back": ["Bench press", "Incline dumbbell press", "Lat pulldown", "Seated cable row"],
    "Arms": ["Dumbbell curl", "Triceps pushdown", "Overhead press"],
}
START_KG = {"Back squat": 60, "Leg press": 120, "Leg extension": 35, "Hamstring curl": 30, "Calf raise": 50,
            "Bench press": 55, "Incline dumbbell press": 20, "Lat pulldown": 50, "Seated cable row": 50,
            "Dumbbell curl": 12, "Triceps pushdown": 25, "Overhead press": 35}
SUBJECTS = ["Math", "Algorithms", "Physics", "Databases"]
FOODS = {"breakfast": ["oats and banana", "eggs on toast", "yogurt and granola"],
         "lunch": ["chicken rice bowl", "turkey sandwich", "burrito"],
         "dinner": ["salmon, potatoes, greens", "pasta with meat sauce", "stir fry with tofu"],
         "snack": ["apple", "protein bar", "trail mix"]}


def _iso(dt: datetime) -> str:
    """Swift JSONEncoder .iso8601: whole seconds, UTC, 'Z'."""
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _local(day: date, hour: float) -> datetime:
    return datetime.combine(day, time(0), tzinfo=TZ) + timedelta(hours=hour)


class _Builder:
    def __init__(self, seed: int):
        self.rng = random.Random(seed)
        self.counter = 0
        self.tables: dict[str, list[dict]] = {t: [] for t in (
            "sessions", "climb_sessions", "run_intervals", "knee_ratings", "exercises", "lift_sets", "routines",
            "routine_exercises", "session_exercises", "sleep_logs", "mental_checkins", "checkin_factors",
            "food_logs", "study_sessions")}

    def new_id(self) -> str:
        self.counter += 1
        return str(uuid.UUID(int=self.rng.getrandbits(128), version=4))

    def add(self, table: str, at: datetime, **fields) -> dict:
        row = {"id": self.new_id(), "device_id": DEVICE, "created_at": _iso(at), "updated_at": _iso(at),
               "deleted": False}
        row.update({k: v for k, v in fields.items() if v is not None})  # Swift omits nil optionals
        self.tables[table].append(row)
        return row


def demo_export(days: int = 56, seed: int = 7, end: date = date(2026, 12, 5)) -> dict:
    """Build an export dict covering `days` days ending on `end`."""
    b = _Builder(seed)
    rng = b.rng

    # Seed exercises exactly as the phone has them (from migration 002).
    conn = dbmod.connect(":memory:")
    exercise_ids = {}
    for r in conn.execute("SELECT * FROM exercises ORDER BY name"):
        row = dict(r)
        exercise_ids[row["name"]] = row["id"]
        seeded = datetime(2026, 12, 5, 9, 0, tzinfo=timezone.utc)
        b.tables["exercises"].append({"id": row["id"], "name": row["name"], "knee_load": row["knee_load"],
                                      "device_id": "seed", "created_at": _iso(seeded), "updated_at": _iso(seeded),
                                      "deleted": False})
    conn.close()

    first = end - timedelta(days=days - 1)
    setup_at = _local(first, 8)
    routine_ids = {}
    for pos, (name, exercises) in enumerate(ROUTINES.items()):
        routine = b.add("routines", setup_at, name=name, position=pos, notes="demo routine" if pos == 0 else None)
        routine["id"] = str(uuid.uuid5(NAMESPACE, name))
        routine_ids[name] = routine["id"]
        for i, ex in enumerate(exercises):
            b.add("routine_exercises", setup_at, routine_id=routine["id"], exercise_id=exercise_ids[ex],
                  position=i, target_sets=3, target_reps=8)

    weights = dict(START_KG)
    last_legs: date | None = None
    weed_nights: set[date] = set()
    sleep_hours: dict[date, float] = {}  # keyed by the day you woke up
    routine_cycle = list(ROUTINES)

    for offset in range(days):
        day = first + timedelta(days=offset)
        weekday = day.weekday()

        # Sleep that ended this morning.
        hours = max(4.0, min(9.5, rng.gauss(7.2, 0.9) - (0.8 if (day - timedelta(days=1)) in weed_nights else 0)))
        sleep_hours[day] = hours
        woke = _local(day, rng.uniform(6.5, 8.5))
        bed = woke - timedelta(hours=hours)
        b.add("sleep_logs", woke + timedelta(minutes=10), bed_at=_iso(bed), woke_at=_iso(woke), time_zone=TZ_NAME,
              quality=max(1, min(10, round(hours - 1 + rng.gauss(0, 1)))), source="manual",
              notes="woke up a lot" if hours < 5.5 else None)

        sleep_debt = 7.5 - hours
        weed = (day - timedelta(days=1)) in weed_nights

        # Morning check-in.
        at = woke + timedelta(minutes=40)
        mood = round(7 - 1.5 * weed - 0.4 * max(0, sleep_debt) + rng.gauss(0, 1))
        focus = round(7 - 1.8 * weed - 0.9 * max(0, sleep_debt) + rng.gauss(0, 1))
        checkin = b.add("mental_checkins", at, checked_at=_iso(at), time_zone=TZ_NAME,
                        mood=_clip(mood), focus=_clip(focus), energy=_clip(round(6 - 0.6 * sleep_debt + rng.gauss(0, 1))),
                        stress=_clip(round(4 + rng.gauss(0, 1.5))),
                        notes="slow start" if focus < 5 else None)
        if weed:
            b.add("checkin_factors", at, checkin_id=checkin["id"], factor="weed_last_night")
        if rng.random() < 0.6:
            b.add("checkin_factors", at, checkin_id=checkin["id"], factor="caffeine")

        # Food.
        for meal, hour in (("breakfast", 8.5), ("lunch", 12.5), ("dinner", 18.5)):
            at = _local(day, hour + rng.uniform(-0.5, 0.5))
            kcal = rng.choice([None, round(rng.gauss(650, 120))])
            b.add("food_logs", at, eaten_at=_iso(at), time_zone=TZ_NAME, meal=meal,
                  description=rng.choice(FOODS[meal]), calories=kcal)
        if rng.random() < 0.5:
            at = _local(day, 15.5)
            b.add("food_logs", at, eaten_at=_iso(at), time_zone=TZ_NAME, meal="snack",
                  description=rng.choice(FOODS["snack"]), calories=rng.choice([None, 200]))

        # Study on weekdays.
        if weekday < 5:
            start = _local(day, rng.uniform(9.5, 14))
            stop = start + timedelta(minutes=rng.choice([60, 90, 120]))
            b.add("study_sessions", stop, started_at=_iso(start), ended_at=_iso(stop), time_zone=TZ_NAME,
                  subject=rng.choice(SUBJECTS),
                  productivity=_clip(round(6.5 - 0.7 * max(0, sleep_debt) - 1.2 * weed + rng.gauss(0, 1))),
                  notes=rng.choice([None, None, "problem set", "lecture review"]))

        # Training: lift Mon/Wed/Fri, climb Tue/Sat, run Thu/Sun.
        if weekday in (0, 2, 4):
            name = routine_cycle[(offset // 2) % len(routine_cycle)]
            _lift(b, day, name, routine_ids[name], exercise_ids, weights)
            if name == "Legs":
                last_legs = day
        elif weekday in (1, 5):
            start = _local(day, 17.5)
            stop = start + timedelta(minutes=rng.choice([75, 90, 105]))
            s = b.add("sessions", stop, type="climb", started_at=_iso(start), ended_at=_iso(stop),
                      time_zone=TZ_NAME, source="phone")
            rating = _clip(round(6.5 - 0.8 * max(0, sleep_debt) + rng.gauss(0, 1)))
            b.add("climb_sessions", stop, session_id=s["id"], rating=rating,
                  comments=rng.choice([None, "fingers felt strong", "pumped early", "good on slab", "tired"]))
            _knee(b, s, stop, 2 + rng.gauss(0, 0.8))
        elif weekday in (3, 6):
            loops = rng.choice([5, 6, 7, 8])
            walk, run = 240, rng.choice([60, 90, 120])
            start = _local(day, 7.5 if weekday == 6 else 18)
            stop = start + timedelta(seconds=loops * (walk + run))
            s = b.add("sessions", stop, type="run", started_at=_iso(start), ended_at=_iso(stop),
                      time_zone=TZ_NAME, source="phone")
            b.add("run_intervals", stop, session_id=s["id"], block_order=0, walk_seconds=walk, walk_speed_kmh=5.5,
                  run_seconds=run, run_speed_kmh=round(rng.uniform(8.5, 10.5), 1), loops=loops)
            after_legs = last_legs is not None and (day - last_legs).days <= 2
            _knee(b, s, stop, 3 + 2.5 * after_legs + 0.3 * (loops - 6) + rng.gauss(0, 0.8))

        # Some evenings with weed (affects the next day).
        if rng.random() < 0.25:
            weed_nights.add(day)

    # One soft-deleted session, as the phone keeps them.
    at = _local(end, 12)
    gone = b.add("sessions", at, type="other", started_at=_iso(at), time_zone=TZ_NAME, source="phone",
                 notes="logged by mistake")
    gone["deleted"] = True

    out = {"exported_at": _iso(_local(end, 22)), "schema_version": dbmod.shared_migration_names()[-1],
           "device_id": DEVICE}
    out.update(b.tables)
    return out


def _clip(v: int, lo: int = 1, hi: int = 10) -> int:
    return max(lo, min(hi, int(v)))


def _knee(b: _Builder, session: dict, at: datetime, pain: float) -> None:
    b.add("knee_ratings", at, session_id=session["id"], rated_at=_iso(at), pain=_clip(round(pain)),
          context="end_of_session")


def _lift(b: _Builder, day: date, name: str, routine_id: str, exercise_ids: dict, weights: dict) -> None:
    rng = b.rng
    start = _local(day, 17)
    t = start
    s = b.add("sessions", start, type="lift", started_at=_iso(start), time_zone=TZ_NAME, source="phone",
              routine_id=routine_id)
    for pos, ex in enumerate(ROUTINES[name]):
        b.add("session_exercises", start, session_id=s["id"], exercise_id=exercise_ids[ex], position=pos,
              planned_sets=3, target_reps=8)
        for n in range(1, 4):
            t += timedelta(minutes=3)
            b.add("lift_sets", t, session_id=s["id"], exercise_id=exercise_ids[ex], set_number=n,
                  reps=max(4, 8 - (n == 3) * rng.choice([0, 1, 2])), weight_kg=float(weights[ex]),
                  rpe=rng.choice([None, 7.0, 8.0, 8.5]), performed_at=_iso(t))
        if rng.random() < 0.35:
            weights[ex] += 2.5
    s["ended_at"] = _iso(t + timedelta(minutes=2))
    s["updated_at"] = s["ended_at"]
    _knee(b, s, t, 2 + (name == "Legs") * 1.5 + rng.gauss(0, 0.8))


def demo_export_json(**kwargs) -> str:
    """The export as the phone writes it: pretty-printed with sorted keys."""
    return json.dumps(demo_export(**kwargs), indent=2, sort_keys=True)


SPORTS = {"climb": ("rock climbing", 43), "run": ("running", 0), "lift": ("weightlifting", 45)}


def demo_whoop(export: dict, seed: int = 7) -> dict[str, list[dict]]:
    """Synthetic Whoop API v2 records that line up with a demo export.

    One cycle, sleep and recovery per manual sleep log (same bed and wake times), one workout per
    session. Planted: recovery and HRV drop after short sleep and after weed the night before.
    """
    rng = random.Random(seed * 31 + 1)
    weed_days = set()
    checkin_day = {c["id"]: c["checked_at"][:10] for c in export["mental_checkins"]}
    for f in export["checkin_factors"]:
        if f["factor"] == "weed_last_night":
            weed_days.add(checkin_day[f["checkin_id"]])
    def offset_at(ts: str) -> str:
        z = datetime.fromisoformat(ts.replace("Z", "+00:00")).astimezone(TZ).strftime("%z")
        return f"{z[:3]}:{z[3:]}"

    out: dict[str, list[dict]] = {"cycle": [], "recovery": [], "sleep": [], "workout": []}
    sleeps = sorted(export["sleep_logs"], key=lambda s: s["bed_at"])
    for i, s in enumerate(sleeps):
        cycle_id = 900000 + i
        bed, woke = s["bed_at"], s["woke_at"]
        hours = (datetime.fromisoformat(woke.replace("Z", "+00:00"))
                 - datetime.fromisoformat(bed.replace("Z", "+00:00"))).total_seconds() / 3600
        weed = woke[:10] in weed_days
        next_bed = sleeps[i + 1]["bed_at"] if i + 1 < len(sleeps) else None
        scored_at = s["updated_at"]
        sleep_id = str(uuid.UUID(int=rng.getrandbits(128), version=4))
        out["cycle"].append({
            "id": cycle_id, "user_id": 10001, "created_at": scored_at, "updated_at": scored_at,
            "start": bed, "end": next_bed, "timezone_offset": offset_at(bed),
            "score_state": "SCORED" if next_bed else "PENDING_SCORE",
            "score": {"strain": round(rng.uniform(6, 16), 1), "kilojoule": round(rng.uniform(7000, 11000), 1),
                      "average_heart_rate": rng.randint(62, 75), "max_heart_rate": rng.randint(150, 185)}
            if next_bed else None})
        in_bed = int(hours * 3600 * 1000)
        awake = int(in_bed * rng.uniform(0.04, 0.12))
        asleep = in_bed - awake
        out["sleep"].append({
            "id": sleep_id, "cycle_id": cycle_id, "v1_id": None, "user_id": 10001,
            "created_at": scored_at, "updated_at": scored_at, "start": bed, "end": woke,
            "timezone_offset": offset_at(woke), "nap": False, "score_state": "SCORED",
            "score": {"stage_summary": {"total_in_bed_time_milli": in_bed, "total_awake_time_milli": awake,
                                        "total_no_data_time_milli": 0,
                                        "total_light_sleep_time_milli": int(asleep * 0.5),
                                        "total_slow_wave_sleep_time_milli": int(asleep * 0.25),
                                        "total_rem_sleep_time_milli": asleep - int(asleep * 0.5) - int(asleep * 0.25),
                                        "sleep_cycle_count": max(1, int(hours / 1.5)),
                                        "disturbance_count": rng.randint(3, 15)},
                      "sleep_needed": {"baseline_milli": 27000000, "need_from_sleep_debt_milli": 0,
                                       "need_from_recent_strain_milli": 0, "need_from_recent_nap_milli": 0},
                      "respiratory_rate": round(rng.uniform(14, 16.5), 1),
                      "sleep_performance_percentage": min(100, round(hours / 8 * 100)),
                      "sleep_consistency_percentage": rng.randint(60, 90),
                      "sleep_efficiency_percentage": round(asleep / in_bed * 100, 1)}})
        recovery = round(max(1, min(99, 60 + 6 * (hours - 7.2) - 18 * weed + rng.gauss(0, 9))))
        out["recovery"].append({
            "cycle_id": cycle_id, "sleep_id": sleep_id, "user_id": 10001,
            "created_at": scored_at, "updated_at": scored_at, "score_state": "SCORED",
            "score": {"user_calibrating": i < 4, "recovery_score": recovery,
                      "resting_heart_rate": round(58 - recovery / 20 + rng.gauss(0, 1.5)),
                      "hrv_rmssd_milli": round(35 + recovery * 0.5 + rng.gauss(0, 5), 2),
                      "spo2_percentage": round(rng.uniform(95, 98.5), 1),
                      "skin_temp_celsius": round(rng.uniform(33.2, 34.4), 2)}})
    for s in export["sessions"]:
        if s["deleted"] or s["type"] not in SPORTS or "ended_at" not in s:
            continue
        name, sport_id = SPORTS[s["type"]]
        out["workout"].append({
            "id": str(uuid.UUID(int=rng.getrandbits(128), version=4)), "v1_id": None, "user_id": 10001,
            "created_at": s["ended_at"], "updated_at": s["ended_at"], "start": s["started_at"],
            "end": s["ended_at"], "timezone_offset": offset_at(s["started_at"]), "sport_name": name, "sport_id": sport_id,
            "score_state": "SCORED",
            "score": {"strain": round(rng.uniform(7, 15), 1), "average_heart_rate": rng.randint(105, 150),
                      "max_heart_rate": rng.randint(150, 190), "kilojoule": round(rng.uniform(900, 2500), 1),
                      "percent_recorded": 100, "distance_meter": None, "altitude_gain_meter": None,
                      "altitude_change_meter": None,
                      "zone_durations": {f"zone_{z}_milli": rng.randint(0, 900000)
                                         for z in ("zero", "one", "two", "three", "four", "five")}}})
    return out
