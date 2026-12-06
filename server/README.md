# fitApp laptop server

The central database. It merges the phone's logs (and, next, Whoop data) into one SQLite file that the analysis runs on.

## Setup (macOS, Python 3.11+)

```sh
cd server
python3 -m venv .venv && source .venv/bin/activate
pip install -e ".[test]"
fitapp init
```

The database lives at `~/.fitapp/fitapp.sqlite`, outside the repo, so personal data can't be committed. Override it with `--db PATH` or `FITAPP_DB`.

## Importing from the phone

1. In the app, tap Export and AirDrop (or save) the `fitapp-export-*.json` file to the Mac.
2. `fitapp import ~/Downloads/fitapp-export-*.json`
3. `fitapp status` shows row counts and recent imports.

Importing is safe to repeat: rows merge by their UUID, a newer `updated_at` wins, older exports never undo newer edits, soft deletes carry over, and a file is one transaction (one bad row and nothing is written). Every file is also kept verbatim in `raw_imports`.

If the phone has a newer schema than the laptop, the import is refused: `git pull` and run it again.

## Trying it without personal data

```sh
fitapp demo /tmp/demo-export.json      # 8 weeks of synthetic logs, same format as the phone
fitapp --db /tmp/demo.sqlite import /tmp/demo-export.json
```

## How the schema works

The laptop applies the same migrations as the phone (`../schema/*.sql`), so every typed table has the phone's exact shape. Laptop-only tables (`fitapp/migrations/s*.sql`) come after them. Applied migrations are tracked in `schema_migrations`.

## Tests

`python -m pytest -q tests/server` from the repo root (CI runs it on every PR).
