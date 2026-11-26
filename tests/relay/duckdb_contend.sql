match: UPDATE "counters"
BEGIN
UPDATE counters SET n = n + 100 WHERE name = 'c'
-- wait
COMMIT
