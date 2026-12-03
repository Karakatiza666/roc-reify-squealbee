# Dialects and drivers

The package has five dialects: `Postgres`, `Sqlite`, `Duckdb`, `Mysql` and `Mssql`. A dialect of your own needs no change to the package: the package has no list of dialects. This page says what a dialect gives and what a driver must do, and what the package does on each engine ([The gaps on each dialect](#the-gaps-on-each-dialect)).

## Drivers for DuckDB, MySQL and SQL Server

The package ships drivers for PostgreSQL and SQLite only (`PgCli`, `PgServer`, `SqliteCli`, `SqliteServer`). DuckDB, MySQL and SQL Server have no platform driver in this package (03 R128): the package writes their SQL, types and migrations, and the tests run them through relays. To run a statement on one of them, either:

| Way | What you write |
| --- | --- |
| A driver | A `Dialect.Driver` record for your platform ([A driver of your own](postgres.md#a-driver-of-your-own)). Then `Sql.connect!`, `run!`, `transaction!` and `migrate!` work as on PostgreSQL |
| The text | `to_sql()` gives the statements of a `Sql.Prepared`, and `params()` the values to bind; send them with a client of your own |

<!-- snippet: docs/guide/snippets/engines.roc#body -->
```roc
# DuckDB, MySQL and SQL Server have no driver in this package: write a
# `Dialect.Driver` for your platform, or take the SQL and the parameters
# with `to_sql()` and `params()` and send them with a client of your own.
# scripts/bundle_test.sh builds this file against the release bundle too.
import pf.OsStr
import pf.Stdout
import sql.Sql
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

User : { id : I64, name : Str, score : I64 }

NewUser : { name : Str, score : I64 }

## A table for any database type: each use names its own.
users : {} -> Sql.Table(db, User, NewUser)
users = |{}| Sql.table("users")

top_duck : I64 -> Sql.Prepared(Duck, List(Str))
top_duck = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

top_my : I64 -> Sql.Prepared(My, List(Str))
top_my = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

top_ms : I64 -> Sql.Prepared(Ms, List(Str))
top_ms = |min| Sql.from(users({})).filter(|u| u.score >= min).order_by(|u| u.score, Desc).limit(10).select(|u| u.name).ready()

## The text of each statement, one to a line.
text : Try(List(Sql.Step), [Db(Sql.Error)]) -> Str
text = |steps| match steps {
	Ok(xs) => Str.join_with(xs.map(|x| x.sql), "\n")
	Err(Db(e)) => "error: ${Str.inspect(e)}"
}

expect text(top_duck(5).to_sql()) == "SELECT \"t1\".\"name\" AS \"value\" FROM \"users\" AS \"t1\" WHERE ($1::BIGINT <= \"t1\".\"score\") ORDER BY \"t1\".\"score\" DESC LIMIT 10"
expect text(top_my(5).to_sql()) == "SELECT `t1`.`name` AS `value` FROM `users` AS `t1` WHERE (? <= `t1`.`score`) ORDER BY `t1`.`score` DESC LIMIT 10"
expect text(top_ms(5).to_sql()) == "SELECT [t1].[name] AS [value] FROM [users] AS [t1] WHERE (@p1 <= [t1].[score]) ORDER BY [t1].[score] DESC OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY"

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	Stdout.line!(text(top_duck(5).to_sql()))?
	Stdout.line!(text(top_my(5).to_sql()))?
	Stdout.line!(text(top_ms(5).to_sql()))?
	# The values to bind, one list for each statement.
	Stdout.line!(Str.inspect(top_ms(5).params()))
}
```

A driver must give every error that the engine reports as `Server({ code, message })`, with the engine's own code (SQLSTATE, the error number, or DuckDB's error type), and any other field of `Dialect.ServerFailure` that the engine gives (`detail`, `hint`, `position`, `table`, `column`, `constraint`, ..: each is optional): the dialect's `classify` reads it (`Dialect.info_of(failure)` is the `info` that each class carries), `transaction!` retries by it, and a dialect with `error_aborts` needs it (below). An error of the connection itself is `Connection`, `Timeout` or `Protocol`.

## The gaps on each dialect

Release 0.0.2 closed 17 gaps against another PostgreSQL client on PostgreSQL; release 0.0.3 takes each one to the other four dialects (03 R395 to R429). Gaps 4 and 7 have two rows each. A cell says what the package does on that engine, with the section that says more:

- **Yes**: the package does it on that engine (shared code, tested there).
- **Driver**: the feature lives in a driver. The package ships drivers only for PostgreSQL and SQLite (03 R128); on DuckDB, MySQL and SQL Server the field of `Dialect.Connection` is open for an app's driver, and the dialect page says how the engine gives it. Without it the runner falls back.
- **Refused**: the build stops, with the message of the [error catalogue](errors.md).
- **None**: the engine has nothing to give (no login, no round trips).

| # | Gap | PostgreSQL | SQLite | DuckDB | MySQL | SQL Server |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | The server's error fields in `e.info()` | Yes: every field the server sends ([Server errors](postgres.md#server-errors)) | Yes: table, column and check name from the message ([Server errors](sqlite.md#server-errors)) | Yes: columns, table and the value in `detail`; no constraint names ([Server errors](duckdb.md#server-errors)) | Yes: database, table, column, constraint ([Server errors](mysql.md#server-errors)) | Yes: schema, table, column, constraint; `context` from the driver ([Server errors](mssql.md#server-errors)) |
| 2 | Several statements in one round trip (`run_all!`) | Yes: flights ([Sequences and round trips](queries.md#sequences-and-round-trips)) | None: in process ([What a driver may add](sqlite.md#what-a-driver-may-add)) | None: in process ([What a driver gives](duckdb.md#what-a-driver-gives-and-may-add)) | Driver: `CLIENT_MULTI_STATEMENTS` ([What a driver may add](mysql.md#what-a-driver-of-this-engine-may-add)) | Driver: one batch ([What a driver may add](mssql.md#what-a-driver-of-this-engine-may-add)) |
| 3 | A pooler (PgBouncer) | Yes ([Behind PgBouncer](postgres.md#behind-pgbouncer)) | None: `SqliteServer`'s pool is the platform's | None: in process | Driver (a proxy is the app's) | Driver |
| 4a | Session settings, the app's name | Yes ([Session settings](postgres.md#session-settings)) | None: a pragma goes in a plugin's `on_connect` | None: no login | Driver: connection attributes | Driver: the login's `APP_NAME` (`preset`) |
| 4b | Tables of schemas (`Sql.table_in`) | Yes ([Schemas](postgres.md#schemas-and-search_path)) | Refused: no capability `schemas` | Yes, without a foreign key to another schema or a move ([Schemas](duckdb.md#schemas)) | Yes: a schema is a database ([Schemas](mysql.md#schemas)) | Yes ([Schemas](mssql.md#schemas)) |
| 5 | At most one row (`ready_single`) | Yes ([One row](queries.md#one-row-one-value-ready_one-ready_single-ready_value)) | Yes | Yes | Yes | Yes |
| 6 | Exact decimals (`Sql.Numeric`) | Yes, every operation ([Exact decimals](types.md#exact-decimals-of-any-size)) | Refused: no exact decimal type ([Exact decimals](sqlite.md#exact-decimals)) | Yes, with `Def.numeric`, every operation ([Exact decimals](duckdb.md#exact-decimals)) | Yes, with `Def.numeric`; `*` refused ([Exact decimals](mysql.md#exact-decimals)) | Yes, with `Def.numeric`; comparisons and unary `-` only ([Exact decimals](mssql.md#exact-decimals)) |
| 7a | A schema module from an existing database (`MigrateCli import`) | Yes ([Start from an existing database](migrations.md#start-from-an-existing-database)) | See [Start from an existing database](migrations.md#start-from-an-existing-database) | See the same section | See the same section | See the same section |
| 7b | Native enum and domain columns | Yes: enums and domains ([Native types](types.md#native-enum-and-domain-columns)) | Refused | Yes: enums ([Native enum types](duckdb.md#native-enum-types)) | Yes: the column's `ENUM` with `Mysql.enum_type` ([Native enum columns](mysql.md#native-enum-columns)) | Refused: no enums, no `CAST` to an alias type |
| 8 | A text of several statements (`Sql.Unchecked.script`) | Yes ([Scripts](queries.md#scripts)) | Yes on `SqliteCli`; `Unsupported` on `SqliteServer` ([Scripts](sqlite.md#scripts)) | Driver: `duckdb_query` ([Scripts](duckdb.md#scripts)) | Driver: `CLIENT_MULTI_STATEMENTS` ([Scripts](mysql.md#scripts)) | Driver: one batch ([Scripts](mssql.md#scripts)) |
| 9 | Named prepared statements (`conn.prepare!`) | Yes ([Named statements](postgres.md#named-statements)) | Yes: the platforms keep each connection's statements; `prepare!` changes nothing | Driver | Driver: `COM_STMT_PREPARE` | Driver: `sp_prepare` |
| 10 | A byte 0 in a statement text | Refused before it is sent ([Scripts](queries.md#scripts)) | The same | The same | The same | The same |
| 11 | List columns read back | Yes ([Lists on PostgreSQL](types.md#lists-on-postgresql)) | Refused: use `Sql.JsonOf(List(a))` | Yes: `T[]`; the driver gives a cell as JSON text ([Lists](duckdb.md#lists)) | Refused | Refused |
| 12 | A config from a URL | Yes ([From a URL](postgres.md#from-a-url)) | None: a file path | None: a file path | Driver | Driver |
| 13 | A health check (`conn.ping!`) | Yes: one Sync ([`ping!`](postgres.md#ping)) | Yes: `SELECT 1` | Yes: `SELECT 1` | Yes: `SELECT 1`, or the driver's `status!` | Yes: `SELECT 1`, or the driver's `status!` |
| 14 | The reply check of `Sql.Unchecked.query` | Yes: names and types ([Raw SQL](queries.md#raw-sql-sqlunchecked)) | Names only: the platforms give no column types | Yes when the driver gives `Reply.columns` ([What a driver gives](duckdb.md#what-a-driver-gives-and-may-add)) | The same ([What a driver may add](mysql.md#what-a-driver-of-this-engine-may-add)) | The same ([What a driver may add](mssql.md#what-a-driver-of-this-engine-may-add)) |
| 15 | Server trust, connect timeout | Yes ([Login methods](postgres.md#login-methods)) | None: no login | None: no login | Driver | Driver |
| 16 | Rows of any shape (`Sql.Unchecked.rows`) | Yes ([Rows of any shape](queries.md#rows-of-any-shape)) | Yes | Yes | Yes | Yes |
| 17 | The API reference | Yes: `roc docs` of every module ([README](../../README.md#the-guide)) | Yes | Yes | Yes | Yes |

## A dialect of your own

A dialect is four things: a `Dialect.Spec`, a `Caps` alias with the capabilities, a database type, and a nominal type whose `sql_config` returns the config. `external/src/Toy.roc` is a whole dialect written outside the package, with SQLite's spelling and named placeholders; its tests run its SQL on SQLite:

<!-- snippet: external/src/Toy.roc -->
```roc
## A toy dialect written outside the package (05 §7.1, 03 R54): SQLite's
## spelling with named placeholders (`:p1`), a smaller parameter limit, and
## its own transaction statements. Its `Spec` fills every required field,
## every `Adapter` field and every `Migrations` field (03 R110), including
## how a migration changes a table (`alter`) and which catalog `verify!`
## reads (`catalog`, SQLite's reader). SQLite runs its SQL, so the engine
## tests check it.
##
## A dialect needs: a `Spec`, a `Caps` alias, a database type, and a nominal
## type whose `sql_config` returns the config. The package has no list of
## dialects.
import sql.Sql
import sql.Dialect
import sql.Sqlite

Toy :: {}.{

	## The capabilities of the toy dialect. `extra` adds a plugin's.
	Caps(extra) : { toy : {}, returning : {}, on_conflict : {}, savepoints : {}, ..extra }

	## The database type of an application with no plugins.
	Db(extra) : Sql.Db(Toy.Plain, Toy.Caps(extra))

	spec : Dialect.Spec
	spec = {
		name: "toy",
		quote_ident: Dialect.sql_ident,
		placeholder: |k| ":p${(k + 1).to_str()}",
		typed_placeholder: Bool.False,
		literal: Sqlite.literal,
		null_safe_eq: { same: "IS", not_same: "IS NOT" },
		compiler: Sqlite.compiler,
		adapter: {
			begin_atomic: "BEGIN IMMEDIATE",
			begin: Toy.begin,
			list_param: JsonArray,
			default_in_values: Bool.False,
			max_params: 999,
			# SQLite applies two upsert rows with one key in turn (03 R168).
			repeated_upsert_key: EachInTurn,
		},
		migrations: {
			transactional_ddl: Bool.True,
			alter: Rebuild,
			rebuild_outside: Sqlite.spec.migrations.rebuild_outside,
			drop_dependents: Bool.False,
			identity: Inline,
			lock: { poll: Err(None), in_tx: [] },
			catalog: Sqlite.catalog,
		},
		capabilities: ["toy", "returning", "on_conflict", "savepoints"],
		types: [],
		on_connect: ["PRAGMA foreign_keys = ON"],
		classify: Dialect.sqlite_classify,
	}

	## Every transaction is `BEGIN IMMEDIATE`; a read-only one is `BEGIN
	## DEFERRED` with `PRAGMA query_only` for its length.
	begin : Dialect.TxMode -> Try(Dialect.TxStart, Str)
	begin = |m|
		if m.read_only {
			Ok({ begin: "BEGIN DEFERRED", enter: ["PRAGMA query_only = ON"], leave: ["PRAGMA query_only = OFF"] })
		} else {
			Ok({ begin: "BEGIN IMMEDIATE", enter: [], leave: [] })
		}

	## The config of the toy dialect with these plugins. Call it in a
	## top-level constant, so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Toy.spec, plugins)

	## The toy dialect with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Toy.plain_config
	}

	plain_config : Sql.Config
	plain_config = Toy.config([])
}
```

A near relative of a dialect overrides fields of its spec: `{ ..Sqlite.spec, name: "libsql" }`.

### `Spec`

| Field | What it gives |
| --- | --- |
| `name` | The dialect's name, in messages and in a plugin node's list of dialects |
| `quote_ident`, `placeholder`, `typed_placeholder`, `literal`, `null_safe_eq` | Spelling: identifiers, placeholders (`$1`, `?1`, `:p1`, `@p1`), literals, and the null-safe comparison of null lowering |
| `compiler` | The renderer: `Dialect.standard`, another dialect's compiler (`Sqlite.compiler`), or a record that overrides some of its hooks |
| `adapter` | Transactions and binding (next table) |
| `migrations` | The migration plan, the runner and `verify!` (the table after it) |
| `positional_placeholders` | Optional, default false. True: each use of a value gets its own placeholder (MySQL's `?`) |
| `capabilities` | The names of the fields of `Caps`. Every capability of the type must be named here, else `define()` stops the build |
| `types`, `functions` | The dialect's own column types and functions (`Postgres.Timestamptz`) |
| `refused_prims` | Optional, absent: none. The package's functions and operators whose result on this engine differs from Roc's, each `{ prim: Code.prim(Sql.Numeric.times), why: "..." }`: a lambda that calls one stops the build with `` `Sql.Numeric.times` has no exact form on <name>: <why> `` |
| `numeric_any` | Optional, absent: none. The form of a captured `Sql.Numeric`, `{ precision, scale }`, for an engine with no `NUMERIC` of any precision: its placeholder is written as `DECIMAL(precision, scale)`, and a value with more places or integer digits than that is a `Bind` error before anything is sent, never rounded |
| `on_connect` | Statements that each connection runs when it opens |
| `classify` | A `Server` error as one of the kinds of `Sql.Error` (`Unique`, `Deadlock`, ..): `Dialect.postgres_classify`, `Dialect.sqlite_classify`, or your own |

### `Adapter`

| Field | What it gives |
| --- | --- |
| `begin_atomic`, `begin` | The `BEGIN` of an `atomic()` statement, and the statements of `transaction!` for its options. `begin` returns `Err(reason)` for a mode that the engine has no form for; `transaction!` then fails with `Unsupported` before `BEGIN` |
| `list_param` | How a list bound as one parameter is written: `JsonArray` or `ArrayLiteral` |
| `default_in_values` | Whether `VALUES` takes `DEFAULT`. Without it, rows of other shapes go in other statements |
| `max_params` | The most placeholders of one statement. More rows go in more statements, in one transaction |
| `max_rows` | Optional, absent: no limit. The most rows of one statement of captured rows (SQL Server: 1,000) |
| `savepoints` | Optional, default `Standard` (`SAVEPOINT`, `RELEASE SAVEPOINT`, `ROLLBACK TO SAVEPOINT`). `SaveTransaction` (SQL Server) or `NoSavepoints` |
| `returning_in_order` | Optional, default true. False: the engine returns the rows of a multi-row insert in no fixed order, so an insert with `returning` runs one row per statement |
| `upsert_returning_in_order` | Optional, default true. The same for an upsert only (DuckDB) |
| `error_aborts` | Optional, default false. True: any error aborts the transaction, and the engine then answers `COMMIT` with success and keeps nothing (DuckDB). The runner then sends `SELECT 1 AS "alive"` before each `COMMIT`: one more statement for each transaction. When it fails, the runner sends `ROLLBACK` and the result is `Err(Db(RolledBack))`. So the engine must run that statement, and the driver must give its failure as `Server` |
| `repeated_upsert_key` | Optional, default `Refused`. What the engine does with two source rows of one `DO UPDATE` upsert (`on_conflict`) that have one key: `Refused`, it fails (PostgreSQL 21000); `KeepsFirst`, it keeps the first row with no error (DuckDB); `EachInTurn`, it applies the rows in turn with no error (SQLite). With `KeepsFirst` or `EachInTurn` the package checks captured rows for a repeated key before it sends them, and your compiler must guard a literal multi-row upsert (as `Duckdb` and `Sqlite` do) or refuse it. With `Refused` it checks captured rows only when they become more than one statement. The field is about `DO UPDATE` only: `on_conflict_ignore` (`DO NOTHING`) keeps the first row on most engines, and SQL Server refuses a repeated key there (2627) with nothing kept |

### `Migrations`

| Field | What it gives |
| --- | --- |
| `transactional_ddl` | False (MySQL): each section runs with no transaction, one DDL statement each |
| `alter` | How a plan changes a table: `InPlace` (`ALTER TABLE`), `Rebuild` (SQLite's rebuild), `Copy` (in place where the engine can, else a copy of the table: DuckDB) |
| `rebuild_outside` | Statements before and after a rebuild, outside its transaction (SQLite's pragmas) |
| `drop_dependents` | True: the plan drops the indexes on a changed column first and makes them again after (SQL Server) |
| `identity` | `Inline` (in the column) or `Sequence` (a sequence and a default) |
| `lock` | How two runners are kept apart: `poll`, a session lock that the runner tries every 50 ms with `sleep!` (`Dialect.LockPoll.from({ take, granted, give })`), and `in_tx`, statements at the start of each section's transaction |
| `catalog` | What `verify!` reads: `Postgres.catalog`, `Sqlite.catalog`, or your own, built with `Dialect.Catalog.from({ requests, read, column_type, reports })`. A reader takes cells with `Dialect.cell_text`, `Dialect.cell_int` and `Dialect.cell_bool`, and gives each `Dialect.LiveTable`: its columns with each column's `default` (the expression as the catalog stores it, `""` for none), and its `checks` (`{ name, text }`, the expression without `CHECK`) |
| `alter_column` | Optional, default `EachChange`: one `AlterColumn` node for each change of a column. `WholeColumn` (MySQL): one node for each changed column, with `change: Whole(changes)`, for an engine that restates the whole column |
| `history_table` | Optional: the statement that makes the history table `_reify_sql_migration` when it is not there, in your engine's types. Default: PostgreSQL's text. Keep its column names (`name`, `checksum`, `sections`, `done`, `kind`, `applied_at`); the runner quotes them with your `quote_ident` |

Or reuse a whole record: `migrations: Sqlite.spec.migrations`.

### A compiler of your own

A compiler that passes the nodes it does not spell to another compiler (as the toy does with `Sqlite.compiler`) needs no change when the `Ast` grows. One that matches every node of `Ast.Ddl` itself spells the plan's nodes too: `CreateSnapTable`, `CreateSnapIndex`, `AddSnapColumn`, `AlterColumn`, `AddConstraint`, `DropConstraint`, `RenameTable`, `RenameConstraint`, `RenameIndex`, `CreateSequence`, `DropSequence`. Two fields that a closed record pattern must name:

| Node | Field | Why |
| --- | --- | --- |
| `DropIndex({ name, table })` | `table` | MySQL and SQL Server write `DROP INDEX i ON t`; others ignore it |
| `DropConstraint` | `kind : [PrimaryKey, Unique, ForeignKey, Check]` | MySQL drops a foreign key with `DROP FOREIGN KEY` and a primary key with `DROP PRIMARY KEY`; others ignore it |

### Changes before 0.0.1

A dialect written for an earlier build of the package changes in five places:

| # | Change |
| --- | --- |
| 1 | `transactional_ddl`, `alter`, `catalog`, the migration lock and the pragma flag move out of `adapter` into `migrations` (the table above), or `migrations: Sqlite.spec.migrations` |
| 2 | `begin` returns `Try`: `Ok({ begin, enter, leave })`, or `Err(reason)` |
| 3 | `Caps` adds `on_conflict : {}` and `savepoints : {}` when the engine has them; without them `on_conflict` and `tx.savepoint!` do not compile for the dialect |
| 4 | Nothing for the optional fields: each default is the earlier behaviour. An engine that applies two upsert rows with one key in turn, or keeps the first, sets `repeated_upsert_key` |
| 5 | `capabilities` names `on_conflict` and `savepoints` too |
