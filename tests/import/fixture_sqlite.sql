-- The database that tests/import/dialects_lite.roc imports on SQLite (03 R412 to
-- R414): the package's STRICT forms of an identity, a Bool, an I32 and a U8
-- (an INTEGER with its check), F64, Str, List(U8), literal defaults, a unique
-- key, a foreign key with CASCADE and a composite key; then the forms of
-- 0.0.6: a `varchar(12)` (a TEXT with a check of its length), a `U128` (a
-- 16-byte BLOB), a key with AUTOINCREMENT over the range of an I32 and a
-- UUID key with the package's new-UUID default; then what the package does
-- not write: an index of another name and an index of an expression.
-- (SQLite keeps no name of a key, so `notes_code_key` is not listed.)
CREATE TABLE "people" ("id" INTEGER PRIMARY KEY, "active" INTEGER NOT NULL DEFAULT (1) CHECK ("active" IN (0, 1)), "email" TEXT NOT NULL, "name" TEXT NOT NULL, "score" INTEGER NOT NULL CHECK ("score" BETWEEN -2147483648 AND 2147483647), "level" INTEGER CHECK ("level" BETWEEN 0 AND 255), "height" REAL, "photo" BLOB, "nick" TEXT CHECK (length("nick") <= 12), "wallet" BLOB CHECK (length("wallet") = 16), "title" TEXT NOT NULL DEFAULT ('untitled'), "n" INTEGER NOT NULL DEFAULT (-1), CONSTRAINT "people_email_unique" UNIQUE ("email")) STRICT;
CREATE TABLE "notes" ("person" INTEGER NOT NULL, "seq" INTEGER NOT NULL, "body" TEXT NOT NULL, "code" TEXT NOT NULL, PRIMARY KEY ("person", "seq"), CONSTRAINT "notes_code_key" UNIQUE ("code"), CONSTRAINT "notes_person_fkey" FOREIGN KEY ("person") REFERENCES "people" ("id") ON DELETE CASCADE ON UPDATE NO ACTION) STRICT;
CREATE INDEX "people_name_idx" ON "people" ("name");
CREATE INDEX "people_lower_idx" ON "people" (lower("email"));
CREATE TABLE "tickets" ("id" INTEGER PRIMARY KEY AUTOINCREMENT CHECK ("id" BETWEEN -2147483648 AND 2147483647), "note" TEXT) STRICT;
CREATE TABLE "devices" ("id" TEXT NOT NULL PRIMARY KEY DEFAULT (lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6)))), "secret" TEXT NOT NULL DEFAULT (lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6)))), "label" TEXT) STRICT;
