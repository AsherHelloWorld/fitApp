# fitApp — working rules

- **Tests with every change.** Any component added or changed gets relevant tests in the same PR:
  - SQL migrations (`schema/*.sql`): `tests/schema/test_migrations.py` (pytest). New migrations must also be added to `AppDatabase.migrationNames`; a test checks this.
  - iOS logic (database layer, lifting, routines, math, export): XCTest in `ios/FitAppTests/`, using `AppDatabase.inMemory()`. Tests use only the app's own API (no `import GRDB`).
  - SwiftUI views are not unit-tested; keep logic out of views where possible so it can be tested.
- **CI** (`.github/workflows/ci.yml`) runs the schema tests on Ubuntu and builds + tests the iOS app on a macOS simulator. Run `python -m pytest -q tests/schema` locally before pushing.
- **Merging:** Claude may merge its own PRs once CI is green (Asher's standing approval, Dec 2026). Never merge with failing or skipped tests.
- **Data:** personal data never goes in the repo (`*.sqlite`, exports are git-ignored). Use synthetic data in tests.
- **Schema conventions:** UUID text ids made on device, UTC timestamps, `device_id`, soft deletes (`deleted = 1`), every table — see `schema/001_init.sql`.
- After adding or removing files under `ios/`, re-run `xcodegen`.
