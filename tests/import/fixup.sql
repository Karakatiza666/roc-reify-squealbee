-- What a person does after `import` (tests/import/main.roc): make the
-- database agree with the items that the module lists as not written, so
-- that `verify!` finds no drift and `adopt` records the first file.
ALTER TABLE people ALTER COLUMN name TYPE text;
ALTER TABLE people DROP CONSTRAINT people_name_check;
ALTER TABLE people ALTER COLUMN joined DROP DEFAULT;
ALTER TABLE people ALTER COLUMN mood DROP DEFAULT;
ALTER TABLE people RENAME CONSTRAINT people_email_key TO people_email_unique;
ALTER INDEX people_name_idx RENAME TO people_name_index;
DROP INDEX people_email_lower_idx;
