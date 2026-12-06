-- fitApp schema, migration 005: daily logs that aren't workouts (sleep, mental state, food, study).
-- Same conventions as 001 (UUID ids, UTC timestamps, soft deletes, device_id).
-- Each row stores the IANA time zone it was logged in, so the laptop can bucket by local day.

-- Manual sleep, until Whoop data replaces it. source lets Whoop rows share the table later.
CREATE TABLE sleep_logs (
    id          TEXT PRIMARY KEY NOT NULL,
    bed_at      TEXT NOT NULL,
    woke_at     TEXT NOT NULL,
    time_zone   TEXT NOT NULL,
    quality     INTEGER CHECK (quality IS NULL OR quality BETWEEN 1 AND 10),  -- 1 terrible, 10 great
    notes       TEXT,
    source      TEXT NOT NULL DEFAULT 'manual',
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0,
    CHECK (woke_at > bed_at)
);
CREATE INDEX sleep_logs_woke_at ON sleep_logs (woke_at);

-- Anytime mental check-in. Every rating is optional; a note alone is fine.
CREATE TABLE mental_checkins (
    id          TEXT PRIMARY KEY NOT NULL,
    checked_at  TEXT NOT NULL,
    time_zone   TEXT NOT NULL,
    mood        INTEGER CHECK (mood IS NULL OR mood BETWEEN 1 AND 10),      -- 1 low, 10 great
    focus       INTEGER CHECK (focus IS NULL OR focus BETWEEN 1 AND 10),    -- 1 brain fog, 10 sharp
    energy      INTEGER CHECK (energy IS NULL OR energy BETWEEN 1 AND 10),  -- 1 drained, 10 energized
    stress      INTEGER CHECK (stress IS NULL OR stress BETWEEN 1 AND 10),  -- 1 calm, 10 very stressed
    notes       TEXT,                                                       -- free text, read by the LLM later
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0,
    CHECK (mood IS NOT NULL OR focus IS NOT NULL OR energy IS NOT NULL OR stress IS NOT NULL
           OR length(trim(coalesce(notes, ''))) > 0)
);
CREATE INDEX mental_checkins_checked_at ON mental_checkins (checked_at);

-- Factors ticked on a check-in ("weed_last_night", "caffeine"...). Free keys, so new tags need no migration.
CREATE TABLE checkin_factors (
    id          TEXT PRIMARY KEY NOT NULL,
    checkin_id  TEXT NOT NULL REFERENCES mental_checkins (id),
    factor      TEXT NOT NULL CHECK (length(factor) > 0),
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX checkin_factors_checkin ON checkin_factors (checkin_id);
CREATE UNIQUE INDEX checkin_factors_unique ON checkin_factors (checkin_id, factor) WHERE deleted = 0;

-- Food jotted down as free text; calories are optional (the LLM can estimate them later).
CREATE TABLE food_logs (
    id           TEXT PRIMARY KEY NOT NULL,
    eaten_at     TEXT NOT NULL,
    time_zone    TEXT NOT NULL,
    meal         TEXT CHECK (meal IS NULL OR meal IN ('breakfast', 'lunch', 'dinner', 'snack')),
    description  TEXT NOT NULL CHECK (length(trim(description)) > 0),
    calories     INTEGER CHECK (calories IS NULL OR calories >= 0),
    device_id    TEXT NOT NULL,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    deleted      INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX food_logs_eaten_at ON food_logs (eaten_at);

-- Study blocks: when, what, and how productive it felt.
CREATE TABLE study_sessions (
    id            TEXT PRIMARY KEY NOT NULL,
    started_at    TEXT NOT NULL,
    ended_at      TEXT NOT NULL,
    time_zone     TEXT NOT NULL,
    subject       TEXT,
    productivity  INTEGER CHECK (productivity IS NULL OR productivity BETWEEN 1 AND 10),  -- 1 got nothing done, 10 locked in
    notes         TEXT,
    device_id     TEXT NOT NULL,
    created_at    TEXT NOT NULL,
    updated_at    TEXT NOT NULL,
    deleted       INTEGER NOT NULL DEFAULT 0,
    CHECK (ended_at > started_at)
);
CREATE INDEX study_sessions_started_at ON study_sessions (started_at);
