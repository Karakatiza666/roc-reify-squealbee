-- The database that tests/import/dialects_duck.roc imports on DuckDB (03 R412 to
-- R414): the package's forms of an identity (a sequence), each scalar type
-- of the type map, a U8 (a SMALLINT with its check), a list, an enum type,
-- `Dec` and a `Sql.Numeric` of `numeric(30, 2)`, literal defaults, a unique
-- key, a foreign key and a composite key, and a table of the schema `app`;
-- then the forms of 0.0.6: a `varchar(12)` (a VARCHAR with a check of its
-- length), a UHUGEINT (`Duckdb.u128`), an INTEGER identity and a UUID key
-- with a new UUID as default; then what the package does not write: an
-- index of another name and an index of an expression.
CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad');
CREATE SEQUENCE "people_id_seq";
CREATE TABLE "people" ("id" BIGINT NOT NULL DEFAULT (nextval('people_id_seq')), "active" BOOLEAN NOT NULL DEFAULT (TRUE), "email" VARCHAR NOT NULL, "name" VARCHAR NOT NULL, "mood" mood NOT NULL, "balance" DECIMAL(30, 2) NOT NULL, "big" DECIMAL(38, 18), "tags" VARCHAR[] NOT NULL, "f32" REAL NOT NULL, "f64" DOUBLE, "at" TIMESTAMPTZ, "key" UUID, "photo" BLOB, "nick" VARCHAR CHECK (length("nick") <= 12), "wallet" UHUGEINT, "day" DATE, "clock" TIME, "stamp" TIMESTAMP, "small" SMALLINT, "n" INTEGER NOT NULL DEFAULT (-1), "level" SMALLINT CHECK ("level" BETWEEN 0 AND 255), "title" VARCHAR NOT NULL DEFAULT ('untitled'), PRIMARY KEY ("id"), CONSTRAINT "people_email_unique" UNIQUE ("email"));
CREATE TABLE "notes" ("person" BIGINT NOT NULL, "seq" INTEGER NOT NULL, "body" VARCHAR NOT NULL, PRIMARY KEY ("person", "seq"), CONSTRAINT "notes_person_fkey" FOREIGN KEY ("person") REFERENCES "people" ("id") ON DELETE NO ACTION ON UPDATE NO ACTION);
CREATE INDEX "people_name_idx" ON "people" ("name");
CREATE INDEX "people_lower_idx" ON "people" (lower("email"));
CREATE SEQUENCE "badges_id_seq";
CREATE TABLE "badges" ("id" INTEGER NOT NULL DEFAULT (nextval('badges_id_seq')), "label" VARCHAR NOT NULL, PRIMARY KEY ("id"));
CREATE TABLE "devices" ("id" UUID NOT NULL DEFAULT (gen_random_uuid()), "secret" UUID NOT NULL DEFAULT (gen_random_uuid()), "label" VARCHAR, PRIMARY KEY ("id"));
CREATE SCHEMA IF NOT EXISTS "app";
CREATE TABLE "app"."tasks" ("owner" BIGINT NOT NULL, "seq" INTEGER NOT NULL, "title" VARCHAR NOT NULL DEFAULT ('untitled'), PRIMARY KEY ("owner", "seq"));
