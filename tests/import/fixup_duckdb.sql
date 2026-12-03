-- What a person does after `import` on DuckDB (tests/import/dialects_duck.roc):
-- make the database agree with the items the module lists as not written.
DROP INDEX "people_name_idx";
CREATE INDEX "people_name_index" ON "people" ("name");
DROP INDEX "people_lower_idx";
