-- fitApp schema, migration 001.
-- Shared by the iPhone app (bundled and run by GRDB's migrator) and, later, the laptop service.
--
-- Conventions (every table):
--   id          TEXT  UUID, generated on the device that creates the row
--   created_at  TEXT  UTC, "YYYY-MM-DD HH:MM:SS.SSS"
--   updated_at  TEXT  UTC, bumped on every edit (sync uses it for last-writer-wins)
--   deleted     INTEGER 0/1 soft delete, rows are never removed (sync + undo)
--   device_id   TEXT  UUID of the device that last wrote the row
-- Times in UTC; sessions also store the IANA time zone they were logged in.

CREATE TABLE sessions (
    id          TEXT PRIMARY KEY NOT NULL,
    type        TEXT NOT NULL CHECK (type IN ('lift', 'climb', 'run', 'other')),
    started_at  TEXT NOT NULL,
    ended_at    TEXT,
    time_zone   TEXT NOT NULL,
    notes       TEXT,
    source      TEXT NOT NULL DEFAULT 'phone',
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX sessions_started_at ON sessions (started_at);

-- One row per climbing session: session-level rating, no individual climbs.
CREATE TABLE climb_sessions (
    id          TEXT PRIMARY KEY NOT NULL,
    session_id  TEXT NOT NULL UNIQUE REFERENCES sessions (id),
    rating      INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 10),  -- 1 weak/tired, 10 strongest
    comments    TEXT,                                             -- free text, tagged by the LLM later
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);

-- Treadmill walk/run loops. A session can hold several blocks if the intervals change.
-- Example: 4 min walk at 5.5 km/h + 1 min run at 9.5 km/h, 6 loops = 30 min.
CREATE TABLE run_intervals (
    id              TEXT PRIMARY KEY NOT NULL,
    session_id      TEXT NOT NULL REFERENCES sessions (id),
    block_order     INTEGER NOT NULL DEFAULT 0,
    walk_seconds    INTEGER NOT NULL CHECK (walk_seconds >= 0),
    walk_speed_kmh  REAL NOT NULL CHECK (walk_speed_kmh >= 0),
    run_seconds     INTEGER NOT NULL CHECK (run_seconds >= 0),
    run_speed_kmh   REAL NOT NULL CHECK (run_speed_kmh >= 0),
    loops           INTEGER NOT NULL CHECK (loops >= 1),
    device_id       TEXT NOT NULL,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL,
    deleted         INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX run_intervals_session ON run_intervals (session_id);

-- Knee pain, 1 (bad) to 10 (pain-free). Analysed per session type, never pooled.
CREATE TABLE knee_ratings (
    id          TEXT PRIMARY KEY NOT NULL,
    session_id  TEXT REFERENCES sessions (id),
    rated_at    TEXT NOT NULL,
    score       INTEGER NOT NULL CHECK (score BETWEEN 1 AND 10),
    context     TEXT NOT NULL DEFAULT 'end_of_session',
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX knee_ratings_session ON knee_ratings (session_id);
