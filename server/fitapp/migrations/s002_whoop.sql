-- Laptop-only migration s002: Whoop data (API v2), one table per Whoop resource.
-- Ids are Whoop's own (cycle ids are integers, stored as text; sleeps and workouts are UUIDs).
-- created_at/updated_at are Whoop's, so re-fetching only overwrites a row when Whoop changed it
-- (scores arrive or get recalculated after the fact). `raw` keeps the record exactly as received.
-- Times are UTC; timezone_offset is the wearer's local offset, e.g. '-08:00'.

CREATE TABLE whoop_cycles (
    id               TEXT PRIMARY KEY NOT NULL,
    start_at         TEXT NOT NULL,
    end_at           TEXT,                          -- NULL while the cycle is ongoing
    timezone_offset  TEXT,
    score_state      TEXT NOT NULL,                 -- SCORED, PENDING_SCORE, UNSCORABLE
    strain           REAL,
    kilojoule        REAL,
    average_heart_rate INTEGER,
    max_heart_rate   INTEGER,
    raw              TEXT NOT NULL,
    device_id        TEXT NOT NULL DEFAULT 'whoop',
    created_at       TEXT NOT NULL,
    updated_at       TEXT NOT NULL,
    deleted          INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX whoop_cycles_start ON whoop_cycles (start_at);

CREATE TABLE whoop_recoveries (
    id                  TEXT PRIMARY KEY NOT NULL,  -- = cycle_id (one recovery per cycle)
    cycle_id            TEXT NOT NULL,
    sleep_id            TEXT,
    score_state         TEXT NOT NULL,
    user_calibrating    INTEGER,
    recovery_score      INTEGER CHECK (recovery_score IS NULL OR recovery_score BETWEEN 0 AND 100),
    resting_heart_rate  INTEGER,
    hrv_rmssd_milli     REAL,
    spo2_percentage     REAL,
    skin_temp_celsius   REAL,
    raw                 TEXT NOT NULL,
    device_id           TEXT NOT NULL DEFAULT 'whoop',
    created_at          TEXT NOT NULL,
    updated_at          TEXT NOT NULL,
    deleted             INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX whoop_recoveries_sleep ON whoop_recoveries (sleep_id);

CREATE TABLE whoop_sleeps (
    id                    TEXT PRIMARY KEY NOT NULL,
    cycle_id              TEXT,
    start_at              TEXT NOT NULL,
    end_at                TEXT NOT NULL,
    timezone_offset       TEXT,
    nap                   INTEGER NOT NULL DEFAULT 0,
    score_state           TEXT NOT NULL,
    in_bed_milli          INTEGER,
    awake_milli           INTEGER,
    light_milli           INTEGER,
    slow_wave_milli       INTEGER,
    rem_milli             INTEGER,
    disturbance_count     INTEGER,
    respiratory_rate      REAL,
    performance_percentage  INTEGER,
    consistency_percentage  INTEGER,
    efficiency_percentage   REAL,
    raw                   TEXT NOT NULL,
    device_id             TEXT NOT NULL DEFAULT 'whoop',
    created_at            TEXT NOT NULL,
    updated_at            TEXT NOT NULL,
    deleted               INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX whoop_sleeps_end ON whoop_sleeps (end_at);

CREATE TABLE whoop_workouts (
    id                  TEXT PRIMARY KEY NOT NULL,
    start_at            TEXT NOT NULL,
    end_at              TEXT NOT NULL,
    timezone_offset     TEXT,
    sport_name          TEXT,
    sport_id            INTEGER,
    score_state         TEXT NOT NULL,
    strain              REAL,
    average_heart_rate  INTEGER,
    max_heart_rate      INTEGER,
    kilojoule           REAL,
    distance_meter      REAL,
    raw                 TEXT NOT NULL,                -- zone durations etc. stay in here
    device_id           TEXT NOT NULL DEFAULT 'whoop',
    created_at          TEXT NOT NULL,
    updated_at          TEXT NOT NULL,
    deleted             INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX whoop_workouts_start ON whoop_workouts (start_at);

-- Where each resource's last sync got to, for incremental fetches.
CREATE TABLE whoop_sync_state (
    id           TEXT PRIMARY KEY NOT NULL,           -- resource name: cycle, recovery, sleep, workout
    synced_until TEXT NOT NULL,                       -- UTC; the next sync starts a few days before this
    device_id    TEXT NOT NULL DEFAULT 'whoop',
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    deleted      INTEGER NOT NULL DEFAULT 0
);
