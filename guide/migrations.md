# Migrations

The Roc schema is the source of truth. Each dialect of an app has a folder (`db/` for an app on one dialect; `db/postgres/` and `db/sqlite/` for one on both) with its snapshot (`schema.sql`: the DDL text of the schema that its migration files make) and its migration files. A person reads and commits each file. The migration tool of an app is `MigrateCli` of the basic-cli adapters: the app's `migrate.roc` gives it the schema, the files and a connection ([the migration tool](#the-migration-tool)). Each example app has one: `examples/shop/migrate.roc` (PostgreSQL) and `examples/tasks/migrate.roc` (SQLite) ([examples](../examples/tasks/README.md#migrations)).

| Step | What you do | What runs |
| --- | --- | --- |
| Change the schema | Change the row types and the definitions | |
| Plan | `roc tools/migrate.roc -- plan add_tags` (`--drop`, `--rename posts.title=headline`, `--rename-table posts=articles`) | `Sql.plan(snapshot, schema)`: the next file (`0002_add_tags.sql`), the new snapshot, and `Migrations.roc` written again with the file in it |
| Review | Read the `-- warning:` lines; give each value that a `-- reify: edit` line asks for, and remove the line | `Sql.migration(name, text)` refuses a file that still has an edit line |
| CI | `roc test` of the snapshot check (below) | Fails when the schema has a change that no file has |
| Deploy | Before the app starts: the tool's `up`. At start the app may apply the files too, `conn.migrate!(files)`; `conn.verify!(schema)` there is optional ([at start](#at-start)) | The files that the database does not have, in order, each section in one transaction, with a checksummed history in `_reify_sql_migration`; then `up` compares the database with the schema (`verify!`) |

## The migration tool

`MigrateCli.main!(args, tool)` (in the basic-cli adapters, `cli_sql.MigrateCli`) is the whole tool. An app's `migrate.roc` gives it the folder of the snapshot and the files, the module that lists them (`Migrations.roc`, which the tool writes), the schema, that module's snapshot and files, and `connect!`, which makes the connection from the arguments after `up` or `verify`:

<!-- snippet: examples/tasks/migrate.roc#tool -->
```roc
# The snapshot check: CI fails when the schema has a change that no file has.
expect Sql.check(Migrations.snapshot, Tasks.schema).is_ok()
expect Migrations.all.is_ok()

main! = |args| MigrateCli.main!(
	args,
	{
		folder: "examples/tasks/db",
		module_file: "examples/tasks/Migrations.roc",
		schema: Tasks.schema,
		snapshot: Migrations.snapshot,
		files: Migrations.files,
		connect!: |rest| match rest {
			[path] => {
				db = Sqlite.open!(Path.unix(path), {}).map_err(Str.inspect)?
				Sql.connect!(SqliteCli.driver(db)).map_err(|Db(e)| Sql.error_text(e))
			}
			_ => Err("`up` and `verify` take the database file: up tasks.sqlite")
		},
	},
)
```

| Command | What it does |
| --- | --- |
| `plan NAME` (`--drop`, `--rename t.from=to`, `--rename-table old=new`) | Writes `<folder>/migrations/NAME.sql` and the new `<folder>/schema.sql`, then writes `Migrations.roc` again with the file in it. A `NAME` that does not start with a digit gets the next number: `plan add_tags` after `0001_init` writes `0002_add_tags.sql` |
| `check` | Exits 1 when the schema has a change that no file has, or when `Migrations.roc` does not list the folder's files |
| `files` | Writes `Migrations.roc` again from the folder's files, after you remove or rename one by hand |
| `squash NAME` | One file in the place of all of them: planned from an empty database, its header names the files it replaces, and they are removed. A database that applied all of them records it and does not run it; an empty database runs it. It refuses while the snapshot is not the schema, or while a `KeepData` file kept a table or a column (plan a `--drop` file first). Statements written by hand in the old files (an edit, a `no-transaction` section) are not in it: copy them over before you commit |
| `up ARGS..` | `connect!(ARGS)`, then the files the database does not have, then `verify!`: what a `KeepData` file kept and what `verify!` cannot compare are printed, other drift exits 1 |
| `verify ARGS..` | The same, without applying a file |
| `import NAME ARGS..` (`--schema S`, repeatable; not on SQLite) | Reads the catalog of the session's schema and of each `S`, and writes the Roc module `NAME` (such as `db/Schema.roc`), on every dialect ([below](#start-from-an-existing-database)) |
| `adopt NAME ARGS..` (`--accept-drift`) | Records `<folder>/migrations/NAME.sql` in the history without running it, after `verify!` finds the database equal to the schema |

Roc reads no folder at build time (a file import names one file), so the list of files is code: `Migrations.roc` imports the snapshot and each file, and gives `snapshot`, `files` and `all` (the files parsed), which the app applies at start. The tool writes it; do not edit it. It imports the package as `sql`, and `folder` is inside the module's folder. To start an app, make an empty `db/schema.sql` and a `Migrations.roc` as the tool writes it with no file (`files = []`), then run `plan init`.

## Start from an existing database

A database made by hand, or by another tool, can come under the package's migrations, on every dialect. The tool writes the Roc schema from the catalog, and the first plan is recorded as applied, not run:

| Step | Command | What happens |
| --- | --- | --- |
| Import | `roc tools/migrate.roc -- import db/Schema.roc --schema app ARGS..` | Reads the catalog of the session's schema (PostgreSQL and DuckDB `current_schema()`, MySQL `DATABASE()`, SQL Server `SCHEMA_NAME()`; SQLite: the database, and `--schema` is refused) and of `app`, and writes `db/Schema.roc`: per table a row type, `Sql.table` or `Sql.table_in`, and a `define()` chain (`identity`, `primary_key`, `unique`, `unique_index`, `references` with its action, `index` of columns, `numeric` ([types](types.md#exact-decimals-of-any-size)), `varchar` of a text with a length ([keys](keys.md#long-text-keys)), `default` of a literal, `default_uuid` of a new UUID, `identity_never_reused` for SQLite's `AUTOINCREMENT`); for a table with a column that the database fills other than an identity `id` (a default the module writes, an identity with another name), an insert type (`?:` for such a column and for a nullable one), its target `x_new = x.into()` and `.insert_type(x_new)` in the chain ([writes](writes.md#keys-and-columns-that-the-database-makes)); per enum a tag union (labels that are tag names) or an opaque `Str`; per domain over a type of the package a wrapper type; a column of the type that a `u128` plugin writes is a `U128`, and the config gets the plugin ([types](types.md#128-bit-unsigned-integers), the table below); `Postgres.native_types` with the `CREATE TYPE` and `CREATE DOMAIN` statements, or MySQL's `Mysql.enum_type` ([types](types.md#native-enum-and-domain-columns)); and `schema` |
| Read the list | The top of the module, and the tool's output | Each line is something it did not write as it is in the database (the table below) |
| Make them agree | Edit the module, or the database | Rename the keys and indexes to the package's names, add a `check`, or change the column; until then `verify!` reports them |
| Plan | `plan init` | The first file, `0001_init.sql`, from an empty snapshot: the `native_types` setup statements in its first section, then the tables. The import writes each `CREATE TYPE` and `CREATE DOMAIN` so that it is safe to run twice ([below](#plugin-setup-statements)): a `DO` block that ignores `duplicate_object` on PostgreSQL, `CREATE TYPE IF NOT EXISTS` on DuckDB. Edit the file before `adopt`: the history keeps its checksum, and a later change is `Changed` |
| Adopt | `adopt 0001_init ARGS..` | `verify!` first: with drift it prints it and records nothing (`--accept-drift` records anyway); then `conn.adopt!` writes the history row of `0001_init` and runs none of its statements |
| Deploy | As before | `migrate!` skips `0001_init` on that database, and runs it on an empty one |

Keys are typed ([typed keys](keys.md)): a table whose primary key is one column of an `I64`, `I32`, `I16`, `Str` or `Sql.Uuid` gets a nominal row whose key names it (`People := { id : Sql.Key(Schema.People), .. }.{ parser_for : _ }` for a `BIGINT` identity; `Sql.GeneratedOf(Schema.Badges, I32)` for an `INTEGER` or `SMALLINT` identity; `Sql.GeneratedOf(Schema.Devices, Sql.Uuid)` with `identity` for a UUID key whose default is a new UUID, except on MySQL, which cannot give it back; `Sql.KeyOf(Schema.Countries, Str)` for any other key, which the app gives), and each foreign key column has the type of the column it references, also through a chain of keys. A primary key that is also a one-column foreign key takes the referenced key's type. A table with a composite key, or with no primary key, keeps an alias row, with its foreign key columns typed. `import db/Schema.roc --plain-keys ..` writes alias rows and plain key columns, as 0.0.4 did.

Use the module as the app's schema module from then on; `import` refuses to write over a file. The importer runs its catalog queries through the app's driver as raw rows, so an app driver of DuckDB, MySQL or SQL Server needs nothing more; an app that cannot print on stdout (a pipe driver) calls `MigrateCli.import_requests` and `MigrateCli.import_module` itself.

The type a column gets is the type the package writes for it, read back from the catalog, so that `verify!` finds the database equal to the module (texts as each catalog writes them):

| Roc | PostgreSQL | SQLite (`STRICT`) | DuckDB | MySQL | SQL Server |
| --- | --- | --- | --- | --- | --- |
| `I64` | `bigint` | `INTEGER` | `BIGINT` | `bigint` | `bigint` |
| `I32` | `integer` | `INTEGER` with its check (below) | `INTEGER` | `int` | `int` |
| `I16` | `smallint` | `INTEGER` with its check | `SMALLINT` | `smallint` | `smallint` |
| `I8`, `U8`, `U16`, `U32` | (the check is listed) | `INTEGER` with its check | `SMALLINT`, `SMALLINT`, `INTEGER`, `BIGINT` with its check | `smallint`, `smallint`, `int`, `bigint` with its check | as MySQL |
| `Bool` | `boolean` | `INTEGER` with the check `IN (0, 1)` | `BOOLEAN` | `tinyint` with the check `IN (0, 1)` | `bit` |
| `F64` | `double precision` | `REAL` | `DOUBLE` | `double` | `float` |
| `F32` | `real` | (`REAL` is `F64`) | `FLOAT` | `float` | `real` |
| `Str` | `text` | `TEXT` | `VARCHAR` | `longtext`; `varchar(255)` in a key or an index | `nvarchar(max)`; `nvarchar(450)` in a key or an index |
| `List(U8)` | `bytea` | `BLOB` | `BLOB` | `longblob`; `varbinary(255)` in a key or an index | `varbinary(max)`; `varbinary(900)` in a key or an index |
| `Sql.Date`, `Sql.Time`, `Sql.Timestamp` | `date`, `time without time zone`, `timestamp without time zone` | (`TEXT`: `Str`) | `DATE`, `TIME`, `TIMESTAMP` | `date`, `time(6)`, `datetime(6)` | `date`, `time(6)`, `datetime2(6)` |
| `Postgres.Timestamptz` | `timestamp with time zone` | | `TIMESTAMP WITH TIME ZONE` | | |
| `Str` with `varchar(|r| r.c, n)` | `character varying(n)` | `TEXT` with the check `length(c) <= n` | `VARCHAR` with the check `length(c) <= n` | `varchar(n)` | `nvarchar(n)` |
| `U128` (`Postgres.u128`, `Postgres.uint128`, `Duckdb.u128`, `Mysql.u128`, `Sqlite.u128`) | the domain `u128` (written with the exact check; its `CREATE DOMAIN` is the plugin's, not listed); `uint16` for `Postgres.uint128` | `BLOB` with the check `length(c) = 16` | `UHUGEINT` | `decimal(39,0)` with the check `BETWEEN 0 AND 2^128 - 1` | (`binary(16)` is not told from other bytes: written `Str`, listed) |
| `Sql.Uuid` | `uuid` | (`TEXT`: `Str`) | `UUID` | `char(36)` | `char(36)` |
| `Dec` | `numeric(39,18)` | | `DECIMAL(38,18)` | `decimal(39,18)` | `decimal(38,18)` |
| `Sql.Numeric` with `numeric(p, s)` | `numeric(p,s)` (`numeric`: no `numeric` call) | | `DECIMAL(p,s)` | `decimal(p,s)` | `decimal(p,s)` |
| `List(T)` | `T[]` | | `T[]` | | |
| An enum | an enum type | | an enum type (`ENUM(..)`) | each `enum(..)` type, named after its first column | |
| `identity` | `GENERATED .. AS IDENTITY` | `INTEGER PRIMARY KEY` alone (with `AUTOINCREMENT`: `identity_never_reused`) | a default `nextval('<t>_<c>_seq')` | `AUTO_INCREMENT` | a default `NEXT VALUE FOR [<t>_<c>_seq]` |
| `default_uuid` | `gen_random_uuid()` | the package's expression of `randomblob` (a `TEXT` column with it is a `Sql.Uuid`) | `gen_random_uuid()` | `uuid()` | `lower(CONVERT([char](36),newid()))` |

A check counts as the package's own, and is not listed, when it is the one the package writes for that Roc type: named `<table>_<column>_check`, `IN (0, 1)` or `BETWEEN` the type's range. Any other type is written `Str` and listed. What each dialect lists:

| Dialect | Listed |
| --- | --- |
| Every dialect | A `CHECK` that is not the package's, a default that is not a literal, an index of an expression (or with an order, a prefix, `INCLUDE` or a `WHERE`), an index whose name differs from the package's name, a foreign key to a table not read (`--schema`), a foreign key whose name is not 1 to 63 letters, digits and `_` (written with the package's name), a type with no Roc form (written `Str`) |
| PostgreSQL | A primary or unique key whose name differs from the package's name; `character varying` with no length and `character(n)` (written `Str`, a `TEXT` column); `json`; a domain over a type with no Roc form |
| SQLite | A table that is not `STRICT` (each column's type is read from its declared type); a type that is not `STRICT`'s (`INT`; `VARCHAR(n)` is written `varchar`, with its check). SQLite keeps no name of a key, so a key's name is never listed |
| DuckDB | An identity whose sequence has another name. DuckDB keeps no name of a key, so the module's keys get the package's names |
| MySQL | A unique key whose name differs; `char(n)` (written `Str`, a `LONGTEXT` column); a `DECIMAL(39, 0)` without the check of `Mysql.u128` (written `Sql.Numeric`); a `tinyint` without the package's check (written `Bool`); `json` |
| SQL Server | A unique key whose name differs; `varchar(n)` (written `varchar`, whose column is `NVARCHAR(n)`); `char(n)`, `nchar(n)`; `binary(16)` (written `Str`: the column of `Mssql.u128` has no check, so it is not told from other bytes: change the type to `U128` by hand if it is one); an `IDENTITY` column (written `identity`, which the package writes as a sequence default); a column of an alias type (read as its base type); `uniqueidentifier` (written `Str`) |

## The CI snapshot check

The snapshot check is an `expect`. Put it in a file that CI runs with `roc test`, as part of the app's setup. Import the schema list from the module that the app imports too (see [plugins](plugins.md#keep-the-schema-list-in-one-module)), so the checks of the definitions run in CI for the same database type.

<!-- snippet: guide/snippets/snapshot_check.roc#files -->
```roc
import "db/postgres/schema.sql" as snapshot : Str
import "db/postgres/migrations/0001_init.sql" as m_0001_init : Str

migrations : Try(List(Sql.Migration), [Db(Sql.Error)])
migrations = [("0001_init", m_0001_init)].map_try(|(name, text)| Sql.migration(name, text))
```

<!-- snippet: guide/snippets/snapshot_check.roc#ci -->
```roc
## CI: the snapshot is the schema, so every schema change has a file.
## `pending_drops` lists what a `KeepData` file kept (in the database, no
## longer in the schema): the check accepts it.
expect Sql.check(snapshot, AppDb.schema).is_ok()
expect migrations.is_ok()
```

`Sql.check(snapshot, schema)` passes when the snapshot is the schema. A column or table that a `KeepData` file kept (it is in the database and in the snapshot, but no longer in the schema) is not drift: `check` gives it in `pending_drops`, and the next `--drop` plan removes it. Any other difference fails the check and names the statements.

### At start

An app can also apply the files at start, and compare the database with the schema there. The comparison is optional: the tool's `up` makes it at deploy, and `verify!` brings the catalog readers into the app's binary (about 0.65 MB in the shop example, whose server leaves it out). To compare at start, print what `KeepData` kept and what `verify!` could not compare, and stop on other drift:

<!-- snippet: guide/snippets/snapshot_check.roc#start -->
```roc
## At start: apply the files the database does not have, then compare the
## database with the schema. Kept drift is printed; other drift stops the app.
start! : Sql.Conn(AppDb.Pg), (Str => {}) => Try({}, [Db(Sql.Error), Drift(List(Sql.Drift))])
start! = |conn, log!| {
	list = migrations?
	_ = conn.migrate!(list)?
	agreed = Sql.check(snapshot, AppDb.schema)?
	drift = conn.verify!(AppDb.schema)?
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

A foreign key is written `references` when its options are the defaults, and `references_with` otherwise ([keys](keys.md#the-options-of-a-foreign-key-references_with)): `on_update` when it is not `NO ACTION`, `deferrable` when the key is deferrable (PostgreSQL), and `name` when its name is not the package's `<table>_<columns>_fkey`.

Each engine stores a default or a check rewritten: PostgreSQL adds casts and writes `IN (..)` as `= ANY (ARRAY[..])`, SQL Server writes `IN` as `OR` and puts each literal in parentheses, MySQL writes `NOT (a = b)` as `a <> b` and puts a charset before each string. So `verify!` reads both texts, the schema's and the catalog's, into one canonical form and compares those: casts dropped, `BETWEEN` as two comparisons, the items of `AND`, `OR` and `IN` in one order. It reads literals, column names, comparisons, `AND`, `OR`, `NOT`, `IN`, `BETWEEN`, `IS NULL`, arithmetic, casts, the current time, and the functions `coalesce`, `lower`, `upper`, `length`, `abs`, `trim`, `json_valid` and `ISJSON`. A text outside that is not compared: `verify!` gives `NotCompared` for it, never drift. The clock of `default_now` is read as one default in each dialect's spelling and in the catalog's (`timezone('UTC'::text, CURRENT_TIMESTAMP)` on PostgreSQL, `(sysutcdatetime())` on SQL Server, `utc_timestamp(6)` on MySQL), so it is neither drift nor `NotCompared`. So is the new UUID of `default_uuid` (`uuid()` on MySQL, `(lower(CONVERT([char](36),newid())))` on SQL Server). On SQLite `verify!` reads `AUTOINCREMENT` from the table's `CREATE TABLE` text: a column type `INTEGER AUTOINCREMENT` in a drift is that.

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

<!-- snippet: guide/snippets/deploy.sh -->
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

<!-- snippet: guide/snippets/db/postgres/migrations/0001_init.sql -->
```sql
-- reify-sql migration 0001_init dialect postgres from e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
CREATE EXTENSION IF NOT EXISTS vector;
-- reify: commit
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

The first section of this file is the plugin's setup statement: see the next section.

## Plugin setup statements

A plugin's setup statements (`CREATE EXTENSION IF NOT EXISTS vector`, FTS5's `CREATE VIRTUAL TABLE IF NOT EXISTS`, the types of `native_types`) are in the snapshot, before the tables, one line each:

```
-- setup: CREATE EXTENSION IF NOT EXISTS vector;
CREATE TABLE "users" (..);
```

A plan writes each setup statement that the snapshot does not have in the first section of the file, as it is, before any table (the file above). A setup statement that the snapshot has and the schema does not is a `-- reify: edit` line: the plan drops no plugin object, because a column may still use it, so drop it by hand when nothing uses it. `Sql.create` runs the setup statements before the tables, and `Sql.setup({})` gives them alone.

Each setup statement must be safe to run twice: `IF NOT EXISTS`, or on PostgreSQL a `DO` block that ignores `duplicate_object` for a statement with no `IF NOT EXISTS` form (`CREATE TYPE`, `CREATE DOMAIN`). A snapshot of 0.0.5 has no setup lines, so the first plan after the upgrade writes every setup statement again, and the database runs them on objects it already has. `Sql.setup` and then `Sql.create` also run each one twice.

## What a plan writes

| Dialect | Statements |
| --- | --- |
| PostgreSQL | `CREATE TABLE`, `ADD COLUMN`, the `ALTER COLUMN` forms (type, `SET`/`DROP NOT NULL`, `SET`/`DROP DEFAULT`), `DROP CONSTRAINT` and `ADD ..` for keys and checks, `RENAME COLUMN`, `RENAME CONSTRAINT` for a foreign key whose name alone changed, `ALTER TABLE .. RENAME TO`, `ALTER TABLE .. SET SCHEMA`, `CREATE SCHEMA IF NOT EXISTS` |
| SQLite | `CREATE TABLE .. STRICT`, `ADD COLUMN`, `DROP COLUMN` and `RENAME COLUMN` where SQLite allows them; any other change rebuilds the table (a new table, the rows copied, the old one dropped, the new one renamed, with foreign keys off around the transaction and `PRAGMA foreign_key_check` before `COMMIT`). A NOT NULL column with the clock or a new UUID as its default (`default_now`, `default_uuid`) is a rebuild: SQLite's `ADD COLUMN` takes a constant default only. So is `AUTOINCREMENT` added or removed (`identity_never_reused`) |
| DuckDB | `ALTER TABLE` where DuckDB can change the table in place, else a copy of the table ([DuckDB](duckdb.md#migrations)) |
| MySQL | `ALTER TABLE .. MODIFY COLUMN` with the whole column, `RENAME TABLE`, a foreign key with its own index (a new name drops the key and adds it); each DDL statement is a section of its own, with no transaction ([MySQL](mysql.md#migrations)) |
| SQL Server | `ALTER TABLE .. ALTER COLUMN` with the column's default and indexes dropped first and made again, `EXEC sp_rename` for renames, a foreign key's name too ([SQL Server](mssql.md#migrations)) |

A changed action or deferral of a foreign key drops the key and adds it again (SQLite rebuilds the table, DuckDB copies it).

A person must decide: a NOT NULL column with no default on a table with rows (`-- reify: edit`), a type change that can lose values, and a dropped column or table (`KeepData`, the default, keeps it until a `--drop` plan). A dropped and an added column of the same type is a `MaybeRenamed` warning: plan it with `--rename`.

### Tables of schemas

A table of `Sql.table_in("app", "users")` is `"app"."users"` in the snapshot and in every statement of a plan, on each dialect with the capability `schemas`: PostgreSQL ([schemas](postgres.md#schemas-and-search_path)), DuckDB ([schemas](duckdb.md#schemas)), MySQL, where a schema is a database ([schemas](mysql.md#schemas)), and SQL Server ([schemas](mssql.md#schemas)). SQLite has none. Its identity is the schema and the name: `app.users` and `audit.users` are two tables. The rows below are PostgreSQL's; the next table gives the other dialects'.

| Change | The plan writes |
| --- | --- |
| The first table of a schema | `CREATE SCHEMA IF NOT EXISTS "app"` at the start of the file. A plan never drops a schema |
| A table moved to another schema | A drop and a create (a `MaybeRenamedTable` warning); with `--rename-table app.users=audit.users`, `ALTER TABLE "app"."users" SET SCHEMA "audit"` (its indexes move with it), which keeps the rows |
| Moved and renamed | `--rename-table app.users=audit.people`: `SET SCHEMA`, then `ALTER TABLE "audit"."users" RENAME TO "people"` |
| A column of a table of a schema renamed | `--rename app.users.email=mail`: the column is after the last `.` |

A table of a schema cannot move to the session's schema in a plan on PostgreSQL: `--rename-table app.users=users` is refused, since the session's schema has no name in the plan. The other way, `--rename-table users=app.users`, is `SET SCHEMA "app"`.

| Change | DuckDB | MySQL | SQL Server |
| --- | --- | --- | --- |
| The first table of a schema | `CREATE SCHEMA IF NOT EXISTS "app"` | `` CREATE DATABASE IF NOT EXISTS `app` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin ``; a plan never drops a database | `IF SCHEMA_ID(N'app') IS NULL EXEC(N'CREATE SCHEMA [app]')` (`CREATE SCHEMA` must be first in its batch) |
| A table moved to another schema, with `--rename-table` | The plan fails: DuckDB has no `ALTER TABLE .. SET SCHEMA`. Without the rename, a drop and a create, with the warning about the rows | `` RENAME TABLE `app`.`users` TO `audit`.`users` ``, also when the name changes; the rows stay | `ALTER SCHEMA [audit] TRANSFER [app].[users]`, then `sp_rename` when the name changes. A move to the session's schema works (through `SCHEMA_NAME()`) |
| A foreign key to a table of another schema | Refused when the schema is evaluated | Allowed; a key from a table of `Sql.table_in` to one of `Sql.table` is refused | Allowed |
| An identity column | A sequence in the table's schema | `AUTO_INCREMENT` | A sequence in the session's schema: two tables of one name in two schemas cannot both have an identity |
| The history table and the lock | The session's schema | `DATABASE()` | The session's schema |

`Sql.create(schema)` is for tests and throwaway databases.
