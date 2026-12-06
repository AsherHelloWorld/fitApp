-- fitApp schema, migration 004: flip the knee scale.
-- Before: score 1 = bad, 10 = pain-free. After: pain 1 = pain-free, 10 = extremely painful.
-- Existing ratings are converted (11 - old score) so history keeps its meaning.

ALTER TABLE knee_ratings RENAME COLUMN score TO pain;

UPDATE knee_ratings
SET pain = 11 - pain,
    updated_at = strftime('%Y-%m-%d %H:%M:%f', 'now');
