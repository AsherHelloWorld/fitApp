# fitApp laptop server

The central database and analysis. It merges the phone's logs (and, next, Whoop data) into one SQLite file that the analysis runs on.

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

## Analysis

```sh
fitapp report          # plain text
fitapp report --json   # for the dashboard / LLM later
```

- **Training load** per activity in minutes: last 7 days vs the weekly average of the last 28 (acute:chronic ratio), flagged when ramping up fast (> 1.5) or well below usual (< 0.8).
- **Strength**: estimated 1RM (Epley) per exercise, latest, best and trend in kg/week.
- **Knee pain** per activity type (never pooled): mean, last 14 days vs before, trend per week, and whether pain is higher within 48 h of knee-heavy lifting.
- **Associations**: every daily factor (sleep, check-in factors such as `weed_last_night`, yesterday's training) against mood, focus, energy, stress, productivity, climb rating and knee pain. Permutation tests with Benjamini-Hochberg q-values, so testing ~90 pairs doesn't produce false alarms. Correlation, not causation.

Days are local days in the time zone each entry was logged in; sleep counts toward the day you woke up.

## Whoop

Until the band arrives, try it with synthetic API responses that line up with the demo export:

```sh
fitapp whoop demo /tmp/demo-export.json /tmp/whoop
fitapp --db /tmp/demo.sqlite whoop load /tmp/whoop/*.json
fitapp --db /tmp/demo.sqlite report
```

With a real Whoop:

1. Create an app in the [Whoop developer dashboard](https://developer-dashboard.whoop.com) with redirect URI `http://localhost:8765/callback` and the read scopes (profile, body measurement, cycles, recovery, sleep, workout).
2. `export FITAPP_WHOOP_CLIENT_ID=... FITAPP_WHOOP_CLIENT_SECRET=...` (e.g. in `~/.zshrc`, never in the repo).
3. `fitapp whoop login` once (opens the browser), then `fitapp whoop sync` whenever. The first sync pulls a year; later ones pull from the last sync minus 3 days, because Whoop rescores recent records.

Tokens are kept in `~/.fitapp/whoop_token.json` (mode 600). Records go into `whoop_cycles`, `whoop_recoveries`, `whoop_sleeps` and `whoop_workouts`, with the raw JSON kept beside the parsed columns. In the analysis, Whoop sleep replaces the manual sleep log on days that have both, and recovery, HRV and the previous day's strain join the associations.

## How the schema works

The laptop applies the same migrations as the phone (`../schema/*.sql`), so every typed table has the phone's exact shape. Laptop-only tables (`fitapp/migrations/s*.sql`) come after them. Applied migrations are tracked in `schema_migrations`.

## Tests

`python -m pytest -q tests/server` from the repo root (CI runs it on every PR).
