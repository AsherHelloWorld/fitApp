"""Schema tests: every migration in schema/ applies in order and enforces its constraints.

Run: python -m pytest tests/schema
"""
import json
import sqlite3
import uuid
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "schema"
MIGRATIONS = sorted(p.stem for p in SCHEMA.glob("*.sql"))
NOW = "2026-12-05 10:00:00.000"


def apply(conn, upto=None):
    for name in MIGRATIONS:
        conn.executescript((SCHEMA / f"{name}.sql").read_text())
        if name == upto:
            break


@pytest.fixture
def db():
    conn = sqlite3.connect(":memory:")
    conn.execute("PRAGMA foreign_keys = ON")
    apply(conn)
    yield conn
    conn.close()


def new_id():
    return str(uuid.uuid4())


def insert_session(conn, type_="lift", routine_id=None):
    sid = new_id()
    cols = "id, type, started_at, time_zone, device_id, created_at, updated_at"
    vals = [sid, type_, NOW, "America/Vancouver", "dev", NOW, NOW]
    if "routine_id" in [r[1] for r in conn.execute("PRAGMA table_info(sessions)")]:
        cols += ", routine_id"
        vals.append(routine_id)
    conn.execute(f"INSERT INTO sessions ({cols}) VALUES ({','.join('?' * len(vals))})", vals)
    return sid


def test_migrations_are_numbered_and_contiguous():
    numbers = [int(name.split("_")[0]) for name in MIGRATIONS]
    assert numbers == list(range(1, len(numbers) + 1))


def test_ios_migration_list_matches_schema_folder():
    swift = (ROOT / "ios/FitApp/Database/AppDatabase.swift").read_text()
    start = swift.index("migrationNames = [")
    listed = swift[start:swift.index("]", start)]
    for name in MIGRATIONS:
        assert f'"{name}"' in listed, f"{name} missing from AppDatabase.migrationNames"


def test_all_tables_exist(db):
    tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    assert {"sessions", "climb_sessions", "run_intervals", "knee_ratings",
            "exercises", "lift_sets", "routines", "routine_exercises", "session_exercises"} <= tables


def test_every_table_has_sync_columns(db):
    tables = [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")]
    for table in tables:
        cols = {r[1] for r in db.execute(f"PRAGMA table_info({table})")}
        assert {"id", "device_id", "created_at", "updated_at", "deleted"} <= cols, table


def test_session_type_is_checked(db):
    with pytest.raises(sqlite3.IntegrityError):
        insert_session(db, type_="swim")


def test_climb_rating_must_be_1_to_10(db):
    sid = insert_session(db, "climb")
    db.execute("INSERT INTO climb_sessions (id, session_id, rating, device_id, created_at, updated_at) "
               "VALUES (?, ?, 7, 'dev', ?, ?)", (new_id(), sid, NOW, NOW))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute("INSERT INTO climb_sessions (id, session_id, rating, device_id, created_at, updated_at) "
                   "VALUES (?, ?, 11, 'dev', ?, ?)", (new_id(), insert_session(db, "climb"), NOW, NOW))


def test_one_climb_row_per_session(db):
    sid = insert_session(db, "climb")
    sql = ("INSERT INTO climb_sessions (id, session_id, rating, device_id, created_at, updated_at) "
           "VALUES (?, ?, 5, 'dev', ?, ?)")
    db.execute(sql, (new_id(), sid, NOW, NOW))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), sid, NOW, NOW))


def test_run_interval_needs_at_least_one_loop(db):
    sid = insert_session(db, "run")
    sql = ("INSERT INTO run_intervals (id, session_id, walk_seconds, walk_speed_kmh, run_seconds, "
           "run_speed_kmh, loops, device_id, created_at, updated_at) VALUES (?, ?, 240, 5.5, 60, 9.5, ?, 'dev', ?, ?)")
    db.execute(sql, (new_id(), sid, 6, NOW, NOW))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), sid, 0, NOW, NOW))


def test_foreign_keys_reject_unknown_session(db):
    with pytest.raises(sqlite3.IntegrityError):
        db.execute("INSERT INTO run_intervals (id, session_id, walk_seconds, walk_speed_kmh, run_seconds, "
                   "run_speed_kmh, loops, device_id, created_at, updated_at) "
                   "VALUES (?, 'missing', 1, 1, 1, 1, 1, 'dev', ?, ?)", (new_id(), NOW, NOW))


def test_exercise_seed_has_fixed_ids_and_knee_loads(db):
    rows = db.execute("SELECT id, name, knee_load FROM exercises").fetchall()
    assert len(rows) == 20
    by_name = {name: (id_, load) for id_, name, load in rows}
    assert by_name["Back squat"] == (str(uuid.uuid5(uuid.NAMESPACE_URL, "fitapp/exercise/back squat")), "high")
    assert by_name["Bench press"][1] == "none"


def test_exercise_names_unique_case_insensitive_among_live_rows(db):
    sql = "INSERT INTO exercises (id, name, device_id, created_at, updated_at, deleted) VALUES (?, ?, 'dev', ?, ?, ?)"
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), "BACK SQUAT", NOW, NOW, 0))
    db.execute(sql, (new_id(), "BACK SQUAT", NOW, NOW, 1))  # deleted rows don't count


def test_routine_tables_and_session_routine_link(db):
    rid = new_id()
    db.execute("INSERT INTO routines (id, name, device_id, created_at, updated_at) VALUES (?, 'Legs', 'dev', ?, ?)",
               (rid, NOW, NOW))
    ex = db.execute("SELECT id FROM exercises LIMIT 1").fetchone()[0]
    db.execute("INSERT INTO routine_exercises (id, routine_id, exercise_id, position, target_sets, target_reps, "
               "device_id, created_at, updated_at) VALUES (?, ?, ?, 0, 6, 8, 'dev', ?, ?)", (new_id(), rid, ex, NOW, NOW))
    sid = insert_session(db, "lift", routine_id=rid)
    assert db.execute("SELECT routine_id FROM sessions WHERE id = ?", (sid,)).fetchone()[0] == rid
    with pytest.raises(sqlite3.IntegrityError):
        db.execute("INSERT INTO routine_exercises (id, routine_id, exercise_id, position, target_sets, "
                   "device_id, created_at, updated_at) VALUES (?, ?, ?, 1, 0, 'dev', ?, ?)", (new_id(), rid, ex, NOW, NOW))


def test_003_backfills_plans_for_existing_lift_sessions():
    conn = sqlite3.connect(":memory:")
    apply(conn, upto="002_lifting")
    sid = insert_session(conn, "lift")
    exercises = [r[0] for r in conn.execute("SELECT id FROM exercises ORDER BY name LIMIT 2")]
    for minute, ex in enumerate(reversed(exercises)):
        for set_number in (1, 2, 3):
            conn.execute("INSERT INTO lift_sets (id, session_id, exercise_id, set_number, reps, weight_kg, "
                         "performed_at, device_id, created_at, updated_at) VALUES (?, ?, ?, ?, 8, 50, ?, 'dev', ?, ?)",
                         (new_id(), sid, ex, set_number, f"2026-12-05 10:0{minute}:0{set_number}.000", NOW, NOW))
    conn.executescript((SCHEMA / "003_routines.sql").read_text())
    plans = conn.execute("SELECT exercise_id, position, planned_sets, id FROM session_exercises ORDER BY position").fetchall()
    assert [p[0] for p in plans] == list(reversed(exercises))  # ordered by first set performed
    assert [p[1] for p in plans] == [0, 1]
    assert all(p[2] == 3 for p in plans)
    for p in plans:
        assert str(uuid.UUID(p[3])) == p[3]  # backfilled ids are valid UUIDs


def test_routines_json_is_valid():
    seed = json.loads((ROOT / "ios/FitApp/Resources/routines.json").read_text())
    assert isinstance(seed["version"], int) and seed["version"] >= 1
    ids = [r["id"] for r in seed["routines"]]
    assert len(ids) == len(set(ids))
    for routine in seed["routines"]:
        uuid.UUID(routine["id"])
        assert routine["name"] and routine["exercises"]
        for ex in routine["exercises"]:
            assert ex["name"].strip()
            assert ex["sets"] >= 1
            assert ex.get("reps") is None or ex["reps"] >= 0
            assert ex.get("kneeLoad", "unknown") in {"none", "low", "high", "unknown"}


def test_004_flips_knee_scale_and_renames_column():
    conn = sqlite3.connect(":memory:")
    apply(conn, upto="003_routines")
    sid = insert_session(conn, "run")
    for old in (1, 9, 10):
        conn.execute("INSERT INTO knee_ratings (id, session_id, rated_at, score, device_id, created_at, updated_at) "
                     "VALUES (?, ?, ?, ?, 'dev', ?, ?)", (new_id(), sid, NOW, old, NOW, NOW))
    conn.executescript((SCHEMA / "004_knee_pain_scale.sql").read_text())

    cols = {r[1] for r in conn.execute("PRAGMA table_info(knee_ratings)")}
    assert "pain" in cols and "score" not in cols
    assert sorted(r[0] for r in conn.execute("SELECT pain FROM knee_ratings")) == [1, 2, 10]
    assert all(r[0] != NOW for r in conn.execute("SELECT updated_at FROM knee_ratings"))  # bumped for sync


def test_knee_pain_must_be_1_to_10(db):
    sid = insert_session(db, "run")
    sql = ("INSERT INTO knee_ratings (id, session_id, rated_at, pain, device_id, created_at, updated_at) "
           "VALUES (?, ?, ?, ?, 'dev', ?, ?)")
    db.execute(sql, (new_id(), sid, NOW, 1, NOW, NOW))
    for bad in (0, 11):
        with pytest.raises(sqlite3.IntegrityError):
            db.execute(sql, (new_id(), sid, NOW, bad, NOW, NOW))


# --- 005: sleep, mental check-ins, food, study ---

LATER = "2026-12-05 18:00:00.000"


def insert_checkin(conn, notes=None, **ratings):
    cid = new_id()
    cols = ["id", "checked_at", "time_zone", "notes", "device_id", "created_at", "updated_at", *ratings]
    vals = [cid, NOW, "America/Vancouver", notes, "dev", NOW, NOW, *ratings.values()]
    conn.execute(f"INSERT INTO mental_checkins ({', '.join(cols)}) VALUES ({','.join('?' * len(vals))})", vals)
    return cid


def test_daily_log_tables_exist(db):
    tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    assert {"sleep_logs", "mental_checkins", "checkin_factors", "food_logs", "study_sessions"} <= tables


def test_daily_logs_store_time_zone_for_whoop_matching(db):
    for table in ("sleep_logs", "mental_checkins", "food_logs", "study_sessions"):
        cols = {r[1]: r for r in db.execute(f"PRAGMA table_info({table})")}
        assert cols["time_zone"][3] == 1, f"{table}.time_zone must be NOT NULL"


def test_sleep_wake_must_follow_bed_and_quality_in_range(db):
    sql = ("INSERT INTO sleep_logs (id, bed_at, woke_at, time_zone, quality, device_id, created_at, updated_at) "
           "VALUES (?, ?, ?, 'America/Vancouver', ?, 'dev', ?, ?)")
    db.execute(sql, (new_id(), "2026-12-04 23:30:00.000", "2026-12-05 07:30:00.000", None, NOW, NOW))
    assert db.execute("SELECT source FROM sleep_logs").fetchone()[0] == "manual"
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), "2026-12-05 07:30:00.000", "2026-12-04 23:30:00.000", None, NOW, NOW))
    for bad in (0, 11):
        with pytest.raises(sqlite3.IntegrityError):
            db.execute(sql, (new_id(), "2026-12-04 23:30:00.000", "2026-12-05 07:30:00.000", bad, NOW, NOW))


def test_checkin_needs_a_rating_or_a_note(db):
    insert_checkin(db, focus=3)
    insert_checkin(db, notes="foggy after last night")
    with pytest.raises(sqlite3.IntegrityError):
        insert_checkin(db)
    with pytest.raises(sqlite3.IntegrityError):
        insert_checkin(db, notes="   ")


def test_checkin_ratings_are_1_to_10(db):
    for column in ("mood", "focus", "energy", "stress"):
        insert_checkin(db, **{column: 10})
        for bad in (0, 11):
            with pytest.raises(sqlite3.IntegrityError):
                insert_checkin(db, **{column: bad})


def test_checkin_factors_link_and_are_unique_among_live_rows(db):
    cid = insert_checkin(db, mood=6)
    sql = ("INSERT INTO checkin_factors (id, checkin_id, factor, device_id, created_at, updated_at, deleted) "
           "VALUES (?, ?, ?, 'dev', ?, ?, ?)")
    db.execute(sql, (new_id(), cid, "weed_last_night", NOW, NOW, 0))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), cid, "weed_last_night", NOW, NOW, 0))
    db.execute(sql, (new_id(), cid, "weed_last_night", NOW, NOW, 1))  # deleted rows don't count
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), "missing", "caffeine", NOW, NOW, 0))


def test_food_needs_text_and_valid_meal_and_calories(db):
    sql = ("INSERT INTO food_logs (id, eaten_at, time_zone, meal, description, calories, device_id, created_at, "
           "updated_at) VALUES (?, ?, 'America/Vancouver', ?, ?, ?, 'dev', ?, ?)")
    db.execute(sql, (new_id(), NOW, "lunch", "burrito", 900, NOW, NOW))
    db.execute(sql, (new_id(), NOW, None, "apple", None, NOW, NOW))
    for meal, text, kcal in (("brunch", "eggs", None), ("snack", "  ", None), ("snack", "chips", -1)):
        with pytest.raises(sqlite3.IntegrityError):
            db.execute(sql, (new_id(), NOW, meal, text, kcal, NOW, NOW))


def test_study_end_must_follow_start_and_productivity_in_range(db):
    sql = ("INSERT INTO study_sessions (id, started_at, ended_at, time_zone, subject, productivity, device_id, "
           "created_at, updated_at) VALUES (?, ?, ?, 'America/Vancouver', 'Algorithms', ?, 'dev', ?, ?)")
    db.execute(sql, (new_id(), NOW, LATER, 8, NOW, NOW))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), LATER, NOW, 8, NOW, NOW))
    with pytest.raises(sqlite3.IntegrityError):
        db.execute(sql, (new_id(), NOW, LATER, 11, NOW, NOW))


def test_005_applies_on_top_of_existing_data():
    conn = sqlite3.connect(":memory:")
    apply(conn, upto="004_knee_pain_scale")
    sid = insert_session(conn, "climb")
    conn.executescript((SCHEMA / "005_daily_logs.sql").read_text())
    assert conn.execute("SELECT id FROM sessions").fetchone()[0] == sid
