-- What a person does after `import` on SQLite (tests/import/dialects_lite.roc):
-- make the database agree with the items the module lists as not written.
DROP INDEX "people_name_idx";
CREATE INDEX "people_name_index" ON "people" ("name");
DROP INDEX "people_lower_idx";
