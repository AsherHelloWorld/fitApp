-- Laptop-only migration s001: the raw layer.
-- Every phone export is kept verbatim, so the typed tables can always be rebuilt or re-parsed.
-- Same conventions as schema/001_init.sql (UUID id, UTC timestamps, device_id, soft delete).

CREATE TABLE raw_imports (
    id              TEXT PRIMARY KEY NOT NULL,
    source          TEXT NOT NULL,               -- 'phone_export' now; 'whoop' etc. later
    sha256          TEXT NOT NULL,
    schema_version  TEXT,                        -- the sender's last migration, e.g. '005_daily_logs'
    exported_at     TEXT,
    payload         TEXT NOT NULL,               -- the file exactly as received
    stats           TEXT,                        -- JSON: per-table inserted/updated/unchanged
    device_id       TEXT NOT NULL,               -- the device that produced the payload
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL,
    deleted         INTEGER NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX raw_imports_sha256 ON raw_imports (source, sha256);
