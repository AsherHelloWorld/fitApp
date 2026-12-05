# fitApp

A personal training tracker that combines a wearable (Whoop), manual logs from an iPhone app, and a local LLM on a laptop to plan runs, lifting and climbing around recovery.

- `ios/` — SwiftUI iPhone app, works fully offline (SQLite via GRDB)
- `schema/` — SQL migrations shared by every component (single source of truth)
- `server/` — laptop service (planned: FastAPI, Whoop ingestion, sync, local LLM, ML)
- `docs/` — architecture notes

Personal data is never committed. See `.gitignore`.
