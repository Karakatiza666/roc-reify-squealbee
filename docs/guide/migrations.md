# Migrations

The Roc schema is the source of truth. Each dialect of an app has a folder (`db/` for an app on one dialect; `db/postgres/` and `db/sqlite/` for one on both) with its snapshot (`schema.sql`: the DDL text of the schema that its migration files make) and its migration files. A person reads and commits each file. Each example app has the tool: `examples/shop/migrate.roc` (PostgreSQL) and `examples/tasks/migrate.roc` (SQLite). Copy one with its `db/` folder and `Migrations.roc`, and put your schema module in the place of `Shop.roc` or `Tasks.roc` ([examples](../../examples/README.md#migrations)).

| Step | What you do | What runs |
| --- | --- | --- |
| Change the schema | Change the row types and the definitions | |
| Plan | `roc tools/migrate.roc -- plan 0002_name` (`--drop`, `--rename posts.title=headline`, `--rename-table posts=articles`) | `Sql.plan(snapshot, schema)`: one file for each dialect, and the new snapshots |
| Review | Read the `-- warning:` lines; give each value that a `-- reify: edit` line asks for, and remove the line; add the `import` lines that the tool prints | `Sql.migration(name, text)` refuses a file that still has an edit line |
| CI | `roc test` of the snapshot check (below) | Fails when the schema has a change that no file has |
| Deploy | At start: `conn.migrate!(files)`, then `conn.verify!(schema)` | The files that the database does not have, in order, each section in one transaction, with a checksummed history in `_reify_sql_migration` |

## The CI snapshot check

The snapshot check is an `expect`. Put it in a file that CI runs with `roc test`, as part of the app's setup. Import the schema list from the module that the app imports too (see [plugins](plugins.md#keep-the-schema-list-in-one-module)), so the checks of the definitions run in CI for the same database type.

<!-- snippet: docs/guide/snippets/snapshot_check.roc#files -->
```roc
import "db/postgres/schema.sql" as snapshot : Str
import "db/postgres/migrations/0001_init.sql" as m_0001_init : Str

migrations : Try(List(Sql.Migration), Sql.Error)
migrations = [("0001_init", m_0001_init)].map_try(|(name, text)| Sql.migration(name, text))
```

<!-- snippet: docs/guide/snippets/snapshot_check.roc#ci -->
```roc
## CI: the snapshot is the schema, so every schema change has a file.
## `pending_drops` lists what a `KeepData` file kept (in the database, no
## longer in the schema): the check accepts it.
expect Sql.check(snapshot, AppDb.schema).is_ok()
expect migrations.is_ok()
```

`Sql.check(snapshot, schema)` passes when the snapshot is the schema. A column or table that a `KeepData` file kept (it is in the database and in the snapshot, but no longer in the schema) is not drift: `check` gives it in `pending_drops`, and the next `--drop` plan removes it. Any other difference fails the check and names the statements.

At start, the app applies the files and compares the database with the schema. Print what `KeepData` kept and what `verify!` could not compare; stop on other drift:

<!-- snippet: docs/guide/snippets/snapshot_check.roc#start -->
```roc
## At start: apply the files the database does not have, then compare the
## database with the schema. Kept drift is printed; other drift stops the app.
start! : Sql.Conn(AppDb.Pg), (Str => {}) => Try({}, [Db(Sql.Error), Drift(List(Sql.Drift))])
start! = |conn, log!| {
	list = migrations.map_err(|e| Db(e))?
	_ = conn.migrate!(list).map_err(|e| Db(e))?
	agreed = Sql.check(snapshot, AppDb.schema).map_err(|e| Db(e))?
	drift = conn.verify!(AppDb.schema).map_err(|e| Db(e))?
	split = Sql.kept_drift(drift, agreed.pending_drops)
	if !split.kept.is_empty() {
		log!("kept, not in the schema: ${Str.inspect(split.kept)}")
	}
	if !split.not_compared.is_empty() {
		log!("not compared: ${Str.inspect(split.not_compared)}")
	}
	if (split.other.is_empty()) Ok({}) else Err(Drift(split.other))
}

```

## What `verify!` compares

`conn.verify!(schema)` reads the live catalog and gives a `List(Sql.Drift)`; `[]` means the database is the schema. It compares tables, columns (type and `NOT NULL`), primary, unique and foreign keys, indexes, SQLite's `STRICT`, each column's default and each `CHECK`.

Each engine stores a default or a check rewritten: PostgreSQL adds casts and writes `IN (..)` as `= ANY (ARRAY[..])`, SQL Server writes `IN` as `OR` and puts each literal in parentheses, MySQL writes `NOT (a = b)` as `a <> b` and puts a charset before each string. So `verify!` reads both texts, the schema's and the catalog's, into one canonical form and compares those: casts dropped, `BETWEEN` as two comparisons, the items of `AND`, `OR` and `IN` in one order. It reads literals, column names, comparisons, `AND`, `OR`, `NOT`, `IN`, `BETWEEN`, `IS NULL`, arithmetic, casts, the current time, and the functions `coalesce`, `lower`, `upper`, `length`, `abs`, `trim`, `json_valid` and `ISJSON`. A text outside that is not compared: `verify!` gives `NotCompared` for it, never drift. The clock of `default_now` is read as one default in each dialect's spelling and in the catalog's (`timezone('UTC'::text, CURRENT_TIMESTAMP)` on PostgreSQL, `(sysutcdatetime())` on SQL Server, `utc_timestamp(6)` on MySQL), so it is neither drift nor `NotCompared`.

| Drift | Meaning |
| --- | --- |
| `DefaultChanged({ table, column, expected, found })` | The column's default differs (`""`: no default). `DEFAULT NULL` is no default. The default of an identity column is not compared |
| `CheckChanged({ table, name, expected, found })` | A check of the schema has a different text in the database under the same name |
| `CheckMissing({ table, name, check })` | A check of the schema is not in the database |
| `ExtraCheck({ table, name, check, columns })` | A check in the database is not in the schema. `columns` are the columns it reads |
| `NotCompared({ table, what, text })` | `verify!` cannot read `text`, so it did not compare that default or check. Not drift. When the database has a check `verify!` cannot read, a check of the schema that it does not find is `NotCompared` too, not `CheckMissing` |

Checks are matched by their text, not by their name: DuckDB names a check after its column, and a renamed table keeps the old names on MySQL and SQL Server. A column's check has the name `<table>_<column>_check`. `Sql.kept_drift(drift, pending_drops)` splits the list three ways: `kept` (what a `KeepData` file kept, and a check that reads a kept column), `not_compared`, and `other`, the drift to stop on.

## SQLite on basic-webserver

A SQLite migration that rebuilds a table needs foreign keys off on the connection of its transaction. basic-webserver's pool sets `PRAGMA foreign_keys = ON` on every pooled connection, so the runner refuses such a section there. Apply the SQLite files with the basic-cli tool's `up` command (one connection) before the server starts. The server can still call `conn.verify!(schema)`: it only reads.

<!-- snippet: docs/guide/snippets/deploy.sh -->
```bash
#!/usr/bin/env bash
# The deploy step of a basic-webserver app on SQLite. The basic-cli tool
# applies the migrations on one connection (a rebuild needs foreign keys off,
# which a pool cannot promise); then the server starts and only reads the
# schema (`verify!`).
set -euo pipefail
roc build tools/migrate.roc --output=bin/migrate
roc build server.roc --output=bin/server
bin/migrate up app.sqlite
exec bin/server
```

## Indexes without a long lock (PostgreSQL)

The plan writes `CREATE INDEX` in the last section of a file, in a transaction. On a large table that locks writes while the index builds. To build it without that lock, move the index by hand into a section marked `-- reify: no-transaction`, as `DROP INDEX CONCURRENTLY IF EXISTS` then `CREATE INDEX CONCURRENTLY`:

<!-- snippet: docs/guide/snippets/db/postgres/migrations/0001_init.sql -->
```sql
-- reify-sql migration 0001_init dialect postgres from e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
CREATE EXTENSION IF NOT EXISTS vector;
CREATE TABLE "users" ("id" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, "deleted_at" TIMESTAMP, "name" TEXT NOT NULL, PRIMARY KEY ("id"));
CREATE TABLE "posts" ("id" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, "author" BIGINT NOT NULL, "deleted_at" TIMESTAMP, "title" TEXT NOT NULL, PRIMARY KEY ("id"), CONSTRAINT "posts_author_fkey" FOREIGN KEY ("author") REFERENCES "users" ("id") ON DELETE CASCADE ON UPDATE NO ACTION);
-- reify: commit
-- reify: no-transaction
DROP INDEX CONCURRENTLY IF EXISTS "posts_author_index";
CREATE INDEX CONCURRENTLY "posts_author_index" ON "posts" ("author");
```

Rules for a `no-transaction` section:

- Each statement must be safe to run twice. A failed `CREATE INDEX CONCURRENTLY` leaves an invalid index; the `DROP .. IF EXISTS` before it removes that index when the section runs again.
- On PostgreSQL, the runner holds an advisory lock around the section, so two runners do not run it at once.
- On SQLite, two runners can both run the section. Write it so that this is safe.

The first lines of this file also hold the plugins' setup statements: see the next section.

## Plugin setup statements

A plugin's setup statements (`CREATE EXTENSION`, FTS5's `CREATE VIRTUAL TABLE`) are not in the snapshot or the plan. `Sql.setup({})` renders them. Write the same statements by hand at the top of the first migration file, or of the file that adds the plugin (the file above has `CREATE EXTENSION IF NOT EXISTS vector`).

## What a plan writes

| Dialect | Statements |
| --- | --- |
| PostgreSQL | `CREATE TABLE`, `ADD COLUMN`, the `ALTER COLUMN` forms (type, `SET`/`DROP NOT NULL`, `SET`/`DROP DEFAULT`), `DROP CONSTRAINT` and `ADD ..` for keys and checks, `RENAME COLUMN`, `ALTER TABLE .. RENAME TO` |
| SQLite | `CREATE TABLE .. STRICT`, `ADD COLUMN`, `DROP COLUMN` and `RENAME COLUMN` where SQLite allows them; any other change rebuilds the table (a new table, the rows copied, the old one dropped, the new one renamed, with foreign keys off around the transaction and `PRAGMA foreign_key_check` before `COMMIT`). A NOT NULL column with the clock as its default (`default_now`) is a rebuild: SQLite's `ADD COLUMN` takes a constant default only |

A person must decide: a NOT NULL column with no default on a table with rows (`-- reify: edit`), a type change that can lose values, and a dropped column or table (`KeepData`, the default, keeps it until a `--drop` plan). A dropped and an added column of the same type is a `MaybeRenamed` warning: plan it with `--rename`.

`Sql.create(schema)` is for tests and throwaway databases.
