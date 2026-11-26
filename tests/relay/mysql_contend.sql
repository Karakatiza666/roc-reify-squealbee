match: UPDATE `counters`
CREATE TABLE `contend_ballast` (`k` INT PRIMARY KEY, `v` INT NOT NULL)
INSERT INTO `contend_ballast` WITH RECURSIVE `s` (`k`) AS (SELECT 1 UNION ALL SELECT `k` + 1 FROM `s` WHERE `k` < 50) SELECT `k`, 0 FROM `s`
START TRANSACTION
UPDATE `contend_ballast` SET `v` = `v` + 1
UPDATE `counters` SET `n` = `n` + 100 WHERE `name` = 'b'
-- wait
UPDATE `counters` SET `n` = `n` + 100 WHERE `name` = 'a'
COMMIT
