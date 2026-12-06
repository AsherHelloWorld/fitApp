# fitApp

A personal training tracker that combines a wearable (Whoop), manual logs from an iPhone app, and a local LLM on a laptop to plan runs, lifting and climbing around recovery.

- `ios/` — SwiftUI iPhone app, works fully offline (SQLite via GRDB)
- `schema/` — SQL migrations shared by every component (single source of truth)
- `server/` — laptop service: central SQLite database and phone Export import (next: Whoop ingestion, analysis, sync, local LLM)
- `docs/` — architecture notes

Personal data is never committed. See `.gitignore`.

## Tests

- `python -m pytest -q tests/schema` — every SQL migration applies and enforces its constraints.
- `python -m pytest -q tests/server` — laptop database, Export import and merge rules.
- iOS unit tests (`ios/FitAppTests`) — run with ⌘U in Xcode.
- CI runs both on every PR (`.github/workflows/ci.yml`).
