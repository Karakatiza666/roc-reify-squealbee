-- The database that tests/import/dialects_lite.roc imports on SQLite (03 R412 to
-- R414): the package's STRICT forms of an identity, a Bool, an I32 and a U8
-- (an INTEGER with its check), F64, Str, List(U8), literal defaults, a unique
-- key, a foreign key with CASCADE and a composite key; then what the package
-- does not write: an index of another name and an index of an expression.
-- (SQLite keeps no name of a key, so `notes_code_key` is not listed.)
CREATE TABLE "people" ("id" INTEGER PRIMARY KEY, "active" INTEGER NOT NULL DEFAULT (1) CHECK ("active" IN (0, 1)), "email" TEXT NOT NULL, "name" TEXT NOT NULL, "score" INTEGER NOT NULL CHECK ("score" BETWEEN -2147483648 AND 2147483647), "level" INTEGER CHECK ("level" BETWEEN 0 AND 255), "height" REAL, "photo" BLOB, "title" TEXT NOT NULL DEFAULT ('untitled'), "n" INTEGER NOT NULL DEFAULT (-1), CONSTRAINT "people_email_unique" UNIQUE ("email")) STRICT;
CREATE TABLE "notes" ("person" INTEGER NOT NULL, "seq" INTEGER NOT NULL, "body" TEXT NOT NULL, "code" TEXT NOT NULL, PRIMARY KEY ("person", "seq"), CONSTRAINT "notes_code_key" UNIQUE ("code"), CONSTRAINT "notes_person_fkey" FOREIGN KEY ("person") REFERENCES "people" ("id") ON DELETE CASCADE ON UPDATE NO ACTION) STRICT;
CREATE INDEX "people_name_idx" ON "people" ("name");
CREATE INDEX "people_lower_idx" ON "people" (lower("email"));
