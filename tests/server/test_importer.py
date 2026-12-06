"""Laptop database: migrations, phone Export import and merge rules, synthetic demo data.

Run: python -m pytest -q tests/server   (with server/ on the path, see conftest.py)
"""
import json
import sqlite3
from pathlib import Path

import pytest

from fitapp import cli, db as dbmod, demo, importer

FIXTURE = Path(__file__).parent / "fixtures" / "phone_export_minimal.json"


@pytest.fixture
def conn():
    c = dbmod.connect(":memory:")
    yield c
    c.close()


def load_fixture():
    return json.loads(FIXTURE.read_text())


def dump(data):
    return json.dumps(data, indent=2, sort_keys=True)


# --- database and migrations -------------------------------------------------------------

def test_applies_shared_then_laptop_migrations(conn):
    applied = dbmod.applied_migrations(conn)
    shared = dbmod.shared_migration_names()
    assert applied[:len(shared)] == shared
    assert applied[len(shared):] == [p.stem for p in dbmod.local_migrations()]


def test_migrate_is_idempotent(conn):
    assert dbmod.migrate(conn) == []


def test_typed_tables_match_the_phone_schema(conn):
    """Every table the importer writes exists, with the shared sync columns."""
    for table in importer.TABLES:
        cols = set(dbmod.table_columns(conn, table))
        assert {"id", "device_id", "created_at", "updated_at", "deleted"} <= cols, table


def test_every_shared_table_is_imported(conn):
    """A new table in schema/ must be added to importer.TABLES, or its rows would be dropped."""
    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    laptop_only = {"schema_migrations", "raw_imports"} | {t for t in tables if t.startswith("whoop_")}
    assert tables - laptop_only == set(importer.TABLES)


def test_laptop_tables_follow_schema_conventions(conn):
    tables = [r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")]
    for table in (t for t in tables if t == "raw_imports" or t.startswith("whoop_")):
        cols = set(dbmod.table_columns(conn, table))
        assert {"id", "device_id", "created_at", "updated_at", "deleted"} <= cols, table


def test_file_database_is_created(tmp_path):
    path = tmp_path / "nested" / "fitapp.sqlite"
    c = dbmod.connect(path)
    c.close()
    assert path.exists()
    assert dbmod.applied_migrations(dbmod.connect(path))[-1] == dbmod.local_migrations()[-1].stem


def test_timestamps_round_trip():
    assert dbmod.format_ts(dbmod.parse_ts("2026-12-05T03:30:00Z")) == "2026-12-05 03:30:00.000"
    assert dbmod.format_ts(dbmod.parse_ts("2026-12-04T19:30:00-08:00")) == "2026-12-05 03:30:00.000"
    assert dbmod.format_ts(dbmod.parse_ts("2026-12-05 03:30:00.123")) == "2026-12-05 03:30:00.123"


# --- importing the phone export ------------------------------------------------------------

def test_imports_the_phone_format(conn):
    result = importer.import_export(conn, FIXTURE.read_text())
    assert result.device_id == "A1B2C3D4-0000-4000-8000-000000000001"
    assert result.tables["sessions"].inserted == 1
    s = conn.execute("SELECT * FROM sessions").fetchone()
    assert s["type"] == "climb"
    assert s["started_at"] == "2026-12-05 02:00:00.000"   # converted to the schema's UTC format
    assert s["deleted"] == 0                                # JSON false -> 0
    assert s["routine_id"] is None                          # nil optionals are omitted by Swift
    assert conn.execute("SELECT rating FROM climb_sessions").fetchone()[0] == 7
    assert conn.execute("SELECT pain FROM knee_ratings").fetchone()[0] == 2
    checkin = conn.execute("SELECT mood, focus, energy, stress FROM mental_checkins").fetchone()
    assert tuple(checkin) == (7, 6, None, None)
    assert conn.execute("SELECT factor FROM checkin_factors").fetchone()[0] == "caffeine"
    food = conn.execute("SELECT meal, calories FROM food_logs").fetchone()
    assert tuple(food) == ("breakfast", None)


def test_seed_exercises_are_not_duplicated(conn):
    importer.import_export(conn, FIXTURE.read_text())
    assert conn.execute("SELECT COUNT(*) FROM exercises WHERE name = 'Back squat'").fetchone()[0] == 1


def test_same_file_twice_is_a_no_op(conn):
    importer.import_export(conn, FIXTURE.read_text())
    again = importer.import_export(conn, FIXTURE.read_text())
    assert again.already_imported
    assert conn.execute("SELECT COUNT(*) FROM raw_imports").fetchone()[0] == 1


def test_force_reimport_changes_nothing(conn):
    importer.import_export(conn, FIXTURE.read_text())
    again = importer.import_export(conn, FIXTURE.read_text(), force=True)
    assert again.total("inserted") == 0 and again.total("updated") == 0
    assert conn.execute("SELECT COUNT(*) FROM sessions").fetchone()[0] == 1


def test_raw_payload_is_kept_verbatim(conn):
    text = FIXTURE.read_text()
    importer.import_export(conn, text)
    row = conn.execute("SELECT payload, schema_version, exported_at FROM raw_imports").fetchone()
    assert row["payload"] == text
    assert row["schema_version"] == "005_daily_logs"
    assert row["exported_at"] == "2026-12-05 20:00:00.000"


def test_newer_edit_wins(conn):
    importer.import_export(conn, FIXTURE.read_text())
    data = load_fixture()
    data["climb_sessions"][0].update(rating=9, updated_at="2026-12-05T21:00:00Z")
    result = importer.import_export(conn, dump(data))
    assert result.tables["climb_sessions"].updated == 1
    assert conn.execute("SELECT rating FROM climb_sessions").fetchone()[0] == 9


def test_older_export_never_rolls_back_newer_data(conn):
    data = load_fixture()
    data["climb_sessions"][0].update(rating=9, updated_at="2026-12-05T21:00:00Z")
    importer.import_export(conn, dump(data))
    result = importer.import_export(conn, FIXTURE.read_text())  # older copy, rating 7
    assert result.tables["climb_sessions"].unchanged == 1
    assert conn.execute("SELECT rating FROM climb_sessions").fetchone()[0] == 9


def test_soft_delete_propagates(conn):
    importer.import_export(conn, FIXTURE.read_text())
    data = load_fixture()
    data["sessions"][0].update(deleted=True, updated_at="2026-12-06T01:00:00Z")
    importer.import_export(conn, dump(data))
    assert conn.execute("SELECT deleted FROM sessions").fetchone()[0] == 1


def test_cleared_optional_field_is_cleared(conn):
    importer.import_export(conn, FIXTURE.read_text())
    data = load_fixture()
    del data["climb_sessions"][0]["comments"]  # the user erased the comment; Swift omits nil
    data["climb_sessions"][0]["updated_at"] = "2026-12-06T01:00:00Z"
    importer.import_export(conn, dump(data))
    assert conn.execute("SELECT comments FROM climb_sessions").fetchone()[0] is None


def test_bad_row_rolls_back_the_whole_file(conn):
    data = load_fixture()
    data["climb_sessions"][0]["rating"] = 11  # violates CHECK (rating BETWEEN 1 AND 10)
    with pytest.raises(importer.ImportFailed, match="climb_sessions"):
        importer.import_export(conn, dump(data))
    for table in ("sessions", "sleep_logs", "raw_imports"):
        assert conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0] == 0, table


def test_unknown_session_reference_is_rejected(conn):
    data = load_fixture()
    data["knee_ratings"][0]["session_id"] = "00000000-0000-4000-8000-000000000999"
    with pytest.raises(importer.ImportFailed):
        importer.import_export(conn, dump(data))
    assert conn.execute("SELECT COUNT(*) FROM knee_ratings").fetchone()[0] == 0


def test_export_from_newer_phone_schema_is_refused(conn):
    data = load_fixture()
    data["schema_version"] = "999_from_the_future"
    with pytest.raises(importer.ImportFailed, match="Pull the latest repo"):
        importer.import_export(conn, dump(data))


def test_export_from_older_phone_schema_is_accepted(conn):
    data = load_fixture()
    data["schema_version"] = "004_knee_pain_scale"
    for key in ("sleep_logs", "mental_checkins", "checkin_factors", "food_logs", "study_sessions"):
        del data[key]  # an older app had no daily logs
    result = importer.import_export(conn, dump(data))
    assert result.tables["sessions"].inserted == 1


def test_unknown_fields_are_reported_not_fatal(conn):
    data = load_fixture()
    data["sessions"][0]["mystery"] = 1
    result = importer.import_export(conn, dump(data))
    assert result.ignored_keys == {"sessions": ["mystery"]}
    assert "mystery" in result.summary()


@pytest.mark.parametrize("payload", ["not json", "[]", '{"foo": 1}'])
def test_non_exports_are_refused(conn, payload):
    with pytest.raises(importer.ImportFailed):
        importer.import_export(conn, payload)


# --- synthetic demo data ------------------------------------------------------------------

def test_demo_export_imports_cleanly(conn):
    result = importer.import_export(conn, demo.demo_export_json(days=28))
    assert result.total("inserted") > 300
    assert conn.execute("SELECT COUNT(*) FROM sleep_logs").fetchone()[0] == 28
    assert conn.execute("SELECT COUNT(*) FROM sessions WHERE deleted = 1").fetchone()[0] == 1
    assert {r[0] for r in conn.execute("SELECT DISTINCT type FROM sessions")} == {"lift", "climb", "run", "other"}


def test_demo_export_is_deterministic():
    assert demo.demo_export_json(days=14, seed=3) == demo.demo_export_json(days=14, seed=3)
    assert demo.demo_export_json(days=14, seed=3) != demo.demo_export_json(days=14, seed=4)


def test_demo_export_covers_every_column(conn):
    """Keeps the generator in step with schema/: each column of each table is filled at least once."""
    data = demo.demo_export(days=56)
    for table in importer.TABLES:
        seen = set().union(*(row.keys() for row in data[table]))
        missing = set(dbmod.table_columns(conn, table)) - seen
        assert not missing, f"demo data never fills {table}.{missing}"


def test_fixture_matches_demo_format():
    """The hand-written fixture (a copy of the phone's format) and the generator agree on top-level keys."""
    assert set(load_fixture()) == set(demo.demo_export(days=7))


# --- command line -----------------------------------------------------------------------------

def test_cli_demo_import_status(tmp_path, capsys):
    db_path, export = tmp_path / "fit.sqlite", tmp_path / "export.json"
    assert cli.main(["demo", str(export), "--days", "14"]) == 0
    assert cli.main(["--db", str(db_path), "import", str(export)]) == 0
    assert cli.main(["--db", str(db_path), "import", str(export)]) == 0
    assert cli.main(["--db", str(db_path), "status"]) == 0
    out = capsys.readouterr().out
    assert "Already imported" in out
    assert "sleep_logs" in out and "14" in out


def test_cli_reports_a_failed_import(tmp_path, capsys):
    bad = tmp_path / "bad.json"
    bad.write_text("{}")
    assert cli.main(["--db", str(tmp_path / "fit.sqlite"), "import", str(bad)]) == 1
    assert "not a fitApp export" in capsys.readouterr().err
