"""Command line: `fitapp init | import | status | report | demo`.

The database lives at $FITAPP_DB, default ~/.fitapp/fitapp.sqlite (outside the repo, so personal
data can't be committed by accident).
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from . import db as dbmod
from . import demo, importer


def counts(conn) -> dict[str, tuple[int, int]]:
    """Live and soft-deleted rows per typed table."""
    out = {}
    for table in importer.TABLES:
        live, gone = conn.execute(
            f"SELECT COALESCE(SUM(deleted = 0), 0), COALESCE(SUM(deleted = 1), 0) FROM {table}").fetchone()
        out[table] = (live, gone)
    return out


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="fitapp", description="fitApp laptop database")
    parser.add_argument("--db", type=Path, default=dbmod.DEFAULT_DB_PATH, help="database file (default: %(default)s)")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("init", help="create or migrate the database")
    p_import = sub.add_parser("import", help="merge one or more phone Export files")
    p_import.add_argument("files", nargs="+", type=Path)
    p_import.add_argument("--force", action="store_true", help="re-merge a file that was already imported")
    sub.add_parser("status", help="row counts and imports")
    p_report = sub.add_parser("report", help="training load, knee trends and associations")
    p_report.add_argument("--json", action="store_true", help="machine-readable output")
    p_demo = sub.add_parser("demo", help="write a synthetic export file (no personal data)")
    p_demo.add_argument("out", type=Path)
    p_demo.add_argument("--days", type=int, default=56)
    p_demo.add_argument("--seed", type=int, default=7)
    args = parser.parse_args(argv)

    if args.command == "demo":
        args.out.write_text(demo.demo_export_json(days=args.days, seed=args.seed))
        print(f"Wrote synthetic export to {args.out}")
        return 0

    conn = dbmod.connect(args.db)
    if args.command == "init":
        print(f"Database ready at {args.db} (migrations: {', '.join(dbmod.applied_migrations(conn))})")
    elif args.command == "import":
        failed = False
        for path in args.files:
            try:
                print(f"{path}:\n{importer.import_file(conn, path, force=args.force).summary()}")
            except (importer.ImportFailed, OSError) as exc:
                print(f"{path}: {exc}", file=sys.stderr)
                failed = True
        return 1 if failed else 0
    elif args.command == "report":
        from .analysis import report  # pandas is only needed here
        r = report.build_report(conn)
        print(json.dumps(r, indent=2) if args.json else report.format_text(r))
    elif args.command == "status":
        print(f"Database: {args.db}")
        applied = dbmod.applied_migrations(conn)
        shared = [m for m in applied if m in set(dbmod.shared_migration_names())]
        print(f"Schema:   {shared[-1]} (laptop: {', '.join(m for m in applied if m not in shared) or 'none'})")
        for table, (live, gone) in counts(conn).items():
            print(f"  {table:<18} {live:>6}" + (f"  ({gone} deleted)" if gone else ""))
        rows = conn.execute("SELECT created_at, device_id, schema_version FROM raw_imports "
                            "WHERE deleted = 0 ORDER BY created_at DESC LIMIT 5").fetchall()
        print(f"Recent imports: {len(rows) or 'none'}")
        for r in rows:
            print(f"  {r['created_at']}  device {r['device_id']}  schema {r['schema_version']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
