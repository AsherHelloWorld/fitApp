-- fitApp schema, migration 002: lifting.
-- Same conventions as 001 (UUID ids, UTC timestamps, soft deletes, device_id).

CREATE TABLE exercises (
    id          TEXT PRIMARY KEY NOT NULL,
    name        TEXT NOT NULL,
    -- How much the exercise loads the knee; used by the planner and for knee analysis.
    knee_load   TEXT NOT NULL DEFAULT 'unknown' CHECK (knee_load IN ('none', 'low', 'high', 'unknown')),
    device_id   TEXT NOT NULL,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL,
    deleted     INTEGER NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX exercises_name ON exercises (name COLLATE NOCASE) WHERE deleted = 0;

CREATE TABLE lift_sets (
    id            TEXT PRIMARY KEY NOT NULL,
    session_id    TEXT NOT NULL REFERENCES sessions (id),
    exercise_id   TEXT NOT NULL REFERENCES exercises (id),
    set_number    INTEGER NOT NULL CHECK (set_number >= 1),
    reps          INTEGER NOT NULL CHECK (reps >= 0),
    weight_kg     REAL NOT NULL CHECK (weight_kg >= 0),
    rpe           REAL CHECK (rpe IS NULL OR rpe BETWEEN 1 AND 10),
    performed_at  TEXT NOT NULL,
    device_id     TEXT NOT NULL,
    created_at    TEXT NOT NULL,
    updated_at    TEXT NOT NULL,
    deleted       INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX lift_sets_session ON lift_sets (session_id);
CREATE INDEX lift_sets_exercise ON lift_sets (exercise_id);

-- Starter catalog. Fixed ids (UUIDv5 of the name) so every device seeds identical rows.
INSERT INTO exercises (id, name, knee_load, device_id, created_at, updated_at)
SELECT column1, column2, column3, 'seed',
       strftime('%Y-%m-%d %H:%M:%f', 'now'), strftime('%Y-%m-%d %H:%M:%f', 'now')
FROM (VALUES
    ('554cc340-adfd-52c2-b431-02bcafc7fda9', 'Back squat', 'high'),
    ('e6ea4f22-b58a-5823-942b-34066d52ddba', 'Front squat', 'high'),
    ('8d947b57-2b56-5d10-9c36-c99cdcf47fa3', 'Leg press', 'high'),
    ('a4cd57e9-fd64-52a4-a402-d4d010408c2e', 'Lunge', 'high'),
    ('ab082227-c518-561f-9cec-edcba92741d0', 'Bulgarian split squat', 'high'),
    ('b1121ce5-43c1-5abc-914f-d1acaf6ace15', 'Leg extension', 'high'),
    ('6c771314-348b-5913-a606-f1b6e06be416', 'Deadlift', 'low'),
    ('3b56d87c-6aef-537f-ad17-77e5dadb8cc7', 'Romanian deadlift', 'low'),
    ('9ea536d5-fd34-54ff-9c53-a04ed2ab1987', 'Hamstring curl', 'low'),
    ('590b6e7b-147c-5014-a46b-c47ba5064e88', 'Hip thrust', 'low'),
    ('f03cf309-04e4-562f-91b8-b2503bed838f', 'Calf raise', 'low'),
    ('4d886579-4e23-576e-8e67-725a3348d79f', 'Bench press', 'none'),
    ('52ed7512-4dd8-5a79-97c7-9a96eef3a078', 'Incline dumbbell press', 'none'),
    ('4483e027-3cbb-5316-9704-58fbb5ffd03b', 'Overhead press', 'none'),
    ('f726e349-7c94-52f8-b811-ea3696d20f12', 'Pull-up', 'none'),
    ('add3408f-4d6f-529e-a536-9fb533921c47', 'Lat pulldown', 'none'),
    ('be93e5be-229f-5f10-81b2-95ffbca16921', 'Barbell row', 'none'),
    ('a88f3780-1b6c-581a-917d-40f18c1c3823', 'Seated cable row', 'none'),
    ('3cb57ecb-6c42-504b-8204-eac813f88d99', 'Dumbbell curl', 'none'),
    ('a5ed8ff5-da27-589e-9dde-89ebca838fde', 'Triceps pushdown', 'none')
);
