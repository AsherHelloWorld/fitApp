"""Import the phone's Export file (JSON written by `AppDatabase.exportJSON()` on the iPhone).

Merge rules, the same ones live sync will use later:
- Rows are matched by their UUID `id`, which the device created.
- New ids are inserted. Known ids are replaced only if the incoming `updated_at` is newer
  (last writer wins), so importing an old export never rolls back newer data.
- Deletes are soft (`deleted = 1`) and travel like any other edit.
- The whole file is one transaction: if any row is rejected, nothing is imported.
- The raw file is kept in `raw_imports`, and importing the same file twice is a no-op.
"""
from __future__ import annotations

import hashlib
import json
import sqlite3
import uuid
from dataclasses import dataclass, field
from pathlib import Path

from . import db as dbmod

# Export key -> table, in an order that satisfies foreign keys (they are also deferred).
TABLES = [
    "exercises",
    "routines",
    "routine_exercises",
    "sessions",
    "session_exercises",
    "climb_sessions",
    "run_intervals",
    "lift_sets",
    "knee_ratings",
    "sleep_logs",
    "mental_checkins",
    "checkin_factors",
    "food_logs",
    "study_sessions",
]


class ImportFailed(Exception):
    """The file can't be imported; nothing was written."""


@dataclass
class TableStats:
    inserted: int = 0
    updated: int = 0
    unchanged: int = 0


@dataclass
class ImportResult:
    already_imported: bool = False
    schema_version: str | None = None
    device_id: str | None = None
    tables: dict[str, TableStats] = field(default_factory=dict)
    ignored_keys: dict[str, list[str]] = field(default_factory=dict)

    def total(self, kind: str) -> int:
        return sum(getattr(s, kind) for s in self.tables.values())

    def summary(self) -> str:
        if self.already_imported:
            return "Already imported (same file); nothing changed."
        lines = [f"Imported export from device {self.device_id} (schema {self.schema_version}):"]
        for table, s in self.tables.items():
            if s.inserted or s.updated:
                lines.append(f"  {table:<18} +{s.inserted} new, {s.updated} updated, {s.unchanged} unchanged")
        lines.append(f"  total: {self.total('inserted')} new, {self.total('updated')} updated, "
                     f"{self.total('unchanged')} unchanged")
        for table, keys in self.ignored_keys.items():
            lines.append(f"  warning: {table} has fields this laptop doesn't know: {', '.join(keys)}")
        return "\n".join(lines)


def _to_db_value(column: str, value):
    if value is None:
        return None
    if isinstance(value, bool):
        return int(value)
    if column.endswith("_at") and isinstance(value, str):
        try:
            return dbmod.format_ts(dbmod.parse_ts(value))
        except ValueError as exc:
            raise ImportFailed(f"bad timestamp in {column}: {value!r}") from exc
    return value


def check_schema_version(conn: sqlite3.Connection, version: str | None) -> None:
    known = dbmod.shared_migration_names()
    if version and version not in known:
        raise ImportFailed(
            f"The export was made with schema {version!r}, which this laptop doesn't have yet "
            f"(latest here: {known[-1]!r}). Pull the latest repo and try again.")


def import_export(conn: sqlite3.Connection, payload: str | bytes, *, force: bool = False) -> ImportResult:
    """Merge one export (its raw JSON text) into the database."""
    raw = payload.encode() if isinstance(payload, str) else payload
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ImportFailed(f"not a JSON export: {exc}") from exc
    if not isinstance(data, dict) or "sessions" not in data:
        raise ImportFailed("not a fitApp export (no 'sessions' key)")

    result = ImportResult(schema_version=data.get("schema_version"), device_id=data.get("device_id"))
    check_schema_version(conn, result.schema_version)

    sha = hashlib.sha256(raw).hexdigest()
    seen = conn.execute("SELECT 1 FROM raw_imports WHERE source = 'phone_export' AND sha256 = ?", (sha,)).fetchone()
    if seen and not force:
        result.already_imported = True
        return result

    conn.execute("BEGIN IMMEDIATE")
    try:
        conn.execute("PRAGMA defer_foreign_keys = ON")
        for table in TABLES:
            rows = data.get(table) or []
            result.tables[table] = _merge_table(conn, table, rows, result)
        now = dbmod.utc_now()
        stats = {t: vars(s) for t, s in result.tables.items()}
        if seen:
            conn.execute("UPDATE raw_imports SET stats = ?, updated_at = ? WHERE source = 'phone_export' AND sha256 = ?",
                         (json.dumps(stats), now, sha))
        else:
            exported_at = data.get("exported_at")
            conn.execute(
                "INSERT INTO raw_imports (id, source, sha256, schema_version, exported_at, payload, stats, "
                "device_id, created_at, updated_at) VALUES (?, 'phone_export', ?, ?, ?, ?, ?, ?, ?, ?)",
                (str(uuid.uuid4()), sha, result.schema_version,
                 _to_db_value("exported_at", exported_at), raw.decode(), json.dumps(stats),
                 result.device_id or "unknown", now, now))
        conn.execute("COMMIT")
    except sqlite3.IntegrityError as exc:
        conn.execute("ROLLBACK")
        raise ImportFailed(f"the export was rejected and nothing was imported: {exc}") from exc
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    return result


def _merge_table(conn, table: str, rows: list[dict], result: ImportResult) -> TableStats:
    stats = TableStats()
    columns = dbmod.table_columns(conn, table)
    known = set(columns)
    for row in rows:
        if "id" not in row or "updated_at" not in row:
            raise ImportFailed(f"{table}: row without id/updated_at: {row}")
        extra = sorted(set(row) - known)
        if extra:
            result.ignored_keys.setdefault(table, [])
            result.ignored_keys[table] = sorted(set(result.ignored_keys[table]) | set(extra))
        values = {c: _to_db_value(c, row.get(c)) for c in columns if c in row}
        existing = conn.execute(f"SELECT updated_at FROM {table} WHERE id = ?", (values["id"],)).fetchone()
        try:
            if existing is None:
                cols = list(values)
                conn.execute(f"INSERT INTO {table} ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})",
                             [values[c] for c in cols])
                stats.inserted += 1
            elif values["updated_at"] > existing[0]:
                # Columns missing from the row (nil optionals) are cleared, matching the sender's state.
                sets = [c for c in columns if c != "id"]
                conn.execute(f"UPDATE {table} SET {', '.join(f'{c} = ?' for c in sets)} WHERE id = ?",
                             [values.get(c, _default(conn, table, c)) for c in sets] + [values["id"]])
                stats.updated += 1
            else:
                stats.unchanged += 1
        except sqlite3.IntegrityError as exc:
            raise sqlite3.IntegrityError(f"{table} row {values.get('id')}: {exc}") from exc
    return stats


_DEFAULTS: dict[tuple[str, str], object] = {}


def _default(conn, table: str, column: str):
    """Value for a column the incoming row left out: NULL, or the column's default if NOT NULL."""
    key = (table, column)
    if key not in _DEFAULTS:
        info = {r[1]: r for r in conn.execute(f"PRAGMA table_info({table})")}[column]
        notnull, default = info[3], info[4]
        _DEFAULTS[key] = conn.execute(f"SELECT {default}").fetchone()[0] if (notnull and default is not None) else None
    return _DEFAULTS[key]


def import_file(conn: sqlite3.Connection, path: str | Path, *, force: bool = False) -> ImportResult:
    return import_export(conn, Path(path).read_bytes(), force=force)
