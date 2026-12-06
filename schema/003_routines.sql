-- fitApp schema, migration 003: lifting routines and per-session plans.
-- Same conventions as 001 (UUID ids, UTC timestamps, soft deletes, device_id).

-- Saved workouts ("Legs", "Chest/back"...).
CREATE TABLE routines (
    id          TEXT PRIMARY KEY NOT NULL,
    name        TEXT NOT NULL,
    notes       TEXT,
    position    INTEGER NOT NULL DEFAULT 0,
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE routine_exercises (
    id           TEXT PRIMARY KEY NOT NULL,
    routine_id   TEXT NOT NULL REFERENCES routines (id),
    exercise_id  TEXT NOT NULL REFERENCES exercises (id),
    position     INTEGER NOT NULL,
    target_sets  INTEGER NOT NULL CHECK (target_sets >= 1),
    target_reps  INTEGER CHECK (target_reps IS NULL OR target_reps >= 0),
    device_id    TEXT NOT NULL,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    deleted      INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX routine_exercises_routine ON routine_exercises (routine_id);

-- What was planned for one lifting session: exercises, order, sets and target reps.
-- Copied from the routine at start (and editable), so later routine edits never change history.
CREATE TABLE session_exercises (
    id            TEXT PRIMARY KEY NOT NULL,
    session_id    TEXT NOT NULL REFERENCES sessions (id),
    exercise_id   TEXT NOT NULL REFERENCES exercises (id),
    position      INTEGER NOT NULL,
    planned_sets  INTEGER NOT NULL CHECK (planned_sets >= 0),
    target_reps   INTEGER CHECK (target_reps IS NULL OR target_reps >= 0),
    device_id     TEXT NOT NULL,
    created_at    TEXT NOT NULL,
    updated_at    TEXT NOT NULL,
    deleted       INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX session_exercises_session ON session_exercises (session_id);

ALTER TABLE sessions ADD COLUMN routine_id TEXT REFERENCES routines (id);

-- Backfill plans for lifting sessions logged before this migration.
INSERT INTO session_exercises (id, session_id, exercise_id, position, planned_sets, target_reps,
                               device_id, created_at, updated_at)
SELECT lower(hex(randomblob(4)) || '-' || hex(randomblob(2)) || '-4' || substr(hex(randomblob(2)), 2) || '-'
             || substr('89ab', 1 + (abs(random()) % 4), 1) || substr(hex(randomblob(2)), 2) || '-' || hex(randomblob(6))),
       session_id,
       exercise_id,
       ROW_NUMBER() OVER (PARTITION BY session_id ORDER BY first_at) - 1,
       set_count,
       NULL,
       'migration',
       strftime('%Y-%m-%d %H:%M:%f', 'now'),
       strftime('%Y-%m-%d %H:%M:%f', 'now')
FROM (
    SELECT session_id, exercise_id, MIN(performed_at) AS first_at, MAX(set_number) AS set_count
    FROM lift_sets
    WHERE deleted = 0
    GROUP BY session_id, exercise_id
);
