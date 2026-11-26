match: SET [n] = 
SET DEADLOCK_PRIORITY HIGH
BEGIN TRANSACTION
UPDATE [counters] SET [n] = [n] + 100 WHERE [name] = N'b'
-- wait
UPDATE [counters] SET [n] = [n] + 100 WHERE [name] = N'a'
COMMIT
