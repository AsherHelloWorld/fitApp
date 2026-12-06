"""The central laptop database.

It applies the same SQL migrations as the phone (`schema/*.sql`, the single source of truth),
then the laptop-only ones in `fitapp/migrations/` (raw imports, Whoop, ...), so every typed table
has exactly the phone's shape and rows can be merged by id.
"""
from __future__ import annotations

import os
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

PACKAGE_DIR = Path(__file__).resolve().parent
SHARED_SCHEMA_DIR = Path(os.environ.get("FITAPP_SCHEMA_DIR", PACKAGE_DIR.parents[1] / "schema"))
LOCAL_MIGRATIONS_DIR = PACKAGE_DIR / "migrations"
DEFAULT_DB_PATH = Path(os.environ.get("FITAPP_DB", Path.home() / ".fitapp" / "fitapp.sqlite"))


def shared_migrations() -> list[Path]:
    paths = sorted(SHARED_SCHEMA_DIR.glob("*.sql"))
    if not paths:
        raise FileNotFoundError(f"no shared migrations in {SHARED_SCHEMA_DIR}")
    return paths


def local_migrations() -> list[Path]:
    return sorted(LOCAL_MIGRATIONS_DIR.glob("*.sql"))


def shared_migration_names() -> list[str]:
    return [p.stem for p in shared_migrations()]


def utc_now() -> str:
    """Current time in the schema's timestamp format."""
    return format_ts(datetime.now(timezone.utc))


def format_ts(dt: datetime) -> str:
    """UTC 'YYYY-MM-DD HH:MM:SS.SSS', the format GRDB writes on the phone."""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]


def parse_ts(value: str) -> datetime:
    """Parse either an export timestamp ('2026-12-05T10:00:00Z') or a stored one (naive = UTC)."""
    dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def connect(path: str | Path = DEFAULT_DB_PATH) -> sqlite3.Connection:
    """Open (creating if needed) and migrate the database."""
    if str(path) != ":memory:":
        Path(path).parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path, isolation_level=None)  # autocommit; we manage transactions explicitly
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    if str(path) != ":memory:":
        conn.execute("PRAGMA journal_mode = WAL")
    migrate(conn)
    return conn


def migrate(conn: sqlite3.Connection) -> list[str]:
    """Apply pending migrations, each in its own transaction. Returns the names applied."""
    conn.execute("CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY NOT NULL, applied_at TEXT NOT NULL)")
    done = {r[0] for r in conn.execute("SELECT name FROM schema_migrations")}
    applied = []
    for path in shared_migrations() + local_migrations():
        if path.stem in done:
            continue
        sql = path.read_text()
        try:
            conn.executescript(
                f"BEGIN;\n{sql}\n;INSERT INTO schema_migrations (name, applied_at) VALUES ('{path.stem}', '{utc_now()}');\nCOMMIT;")
        except sqlite3.Error:
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            raise
        applied.append(path.stem)
    return applied


def applied_migrations(conn: sqlite3.Connection) -> list[str]:
    return [r[0] for r in conn.execute("SELECT name FROM schema_migrations ORDER BY rowid")]


def table_columns(conn: sqlite3.Connection, table: str) -> list[str]:
    return [r[1] for r in conn.execute(f"PRAGMA table_info({table})")]
