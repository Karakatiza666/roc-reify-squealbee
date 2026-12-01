# SQLite

The dialect `Sqlite` writes SQL for SQLite 3.37 and newer. Its database type is `Sqlite.Db({})`. The drivers are `SqliteCli` (basic-cli) and `SqliteServer` (basic-webserver). Each session starts with `PRAGMA foreign_keys = ON`. Placeholders are `?1`, `?2`, ..; one value used twice is one placeholder.

## What is different

| Item | On SQLite | What to do |
| --- | --- | --- |
| Optional features | `json1` (a list bound as one parameter, such as `IN` of a captured list; `Sql.JsonOf` columns) and `right_join` (`RIGHT` and `FULL JOIN`, from 3.39) are capabilities. Without them the build stops | Add them to the config and the type when your SQLite has them: `Sqlite.config([Sqlite.json1, Sqlite.right_join])` and `Sqlite.Caps({ json1 : {}, right_join : {} })` |
| `Dec` | No exact decimal type: a `Dec` column, literal or capture stops the build | Store an `I64` in fixed units (cents), or an `F64` |
| Dates and times | Text of one fixed width, so text order is time order ([Types](types.md#dates-and-times-on-sqlite)) | Write dates through the package, or in its form |
| `Postgres.Timestamptz` | No column type: the build stops | Store a `Sql.Timestamp` in UTC |
| `DEFAULT` in `VALUES` | None. A `?:` field that a row leaves out is left out of its statement, so rows of other shapes go in other statements, all in one transaction | Nothing |
| Upsert with a repeated key | SQLite itself applies two source rows with one key in turn, with no error (PostgreSQL fails with 21000). The package closes this. A literal multi-row `on_conflict` (`DO UPDATE`), or one of `insert_from`, gets a guard: the rows go in a CTE `reify_src`, and the statement fails when two rows have one key: `Server(Other({ code: "1", message: "integer overflow" }))`, with nothing kept. Captured rows (`insert_many` of a list value) are checked before any statement: `Err(Unsupported("reify: ON CONFLICT DO UPDATE would change one row twice"))`. A row with a `NULL` key is not counted (03 R168) | Send each key once. The error text differs from PostgreSQL's (`cannot affect row a second time`, 21000), but on both engines the statement fails and keeps nothing |
| Upsert of literal rows of two shapes | A literal multi-row `on_conflict` whose rows leave out different `?:` fields would be two statements, so a key repeated across them would be applied in turn. It stops the build: `an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite` (03 R176). `on_conflict_ignore` (`DO NOTHING`) is not refused: two statements keep the first row, as one does | Give the rows as a list that the program captures (`insert_many(t, rows)`, checked when it runs), or give every row the same fields |
| `on_conflict_ignore` with a repeated key | The first row is kept, with no error, as on PostgreSQL | Nothing |
| Isolation levels | None: SQLite is serialisable, so `isolation` is ignored. `transaction!` starts with `BEGIN IMMEDIATE` (the write lock), or the `sqlite_mode` you give. A read-only transaction is `BEGIN DEFERRED` with `PRAGMA query_only` on | Nothing |
| Busy | `SQLITE_BUSY` (5) is `Server(Busy(_))` and `SQLITE_BUSY_SNAPSHOT` (517) is `Server(BusySnapshot(_))`: `transaction!` retries both | Set a `busy_timeout` when you open the database |
| The outer `Conn` in a transaction body | Not refused yet on `SqliteCli` and `SqliteServer` ([Transactions](transactions.md#do-not-use-the-outer-conn-in-the-body)) | Use `tx.run!` in the body |
| Errors | 2067 and 1555 are `Unique` (the constraint is the text after `UNIQUE constraint failed: `, such as `users.email`), 787 `ForeignKey` (and 1811 for a `RESTRICT` action; SQLite names no constraint, so its `constraint` is `""`), 275 `Check` (its `constraint` is the name after `CHECK constraint failed: `), 1299 `NotNull` (its `column` is the column after the table, `email` of `users.email`). The `info` has `code` and `message` only | Nothing |

## Migrations

SQLite changes few things with `ALTER TABLE`. A change it cannot make in place (a type, `NOT NULL`, a default, a constraint) is a rebuild of the table (05 §9.5): a new table, the rows copied, the old table dropped, the new one renamed, the indexes made again. Around the rebuild's transaction the runner turns foreign keys off (`PRAGMA foreign_keys = OFF`, `PRAGMA legacy_alter_table = ON`) and on again after. An index rename is a drop and a create.

| Item | On SQLite |
| --- | --- |
| Transactions | Each section runs in a transaction that starts with `BEGIN IMMEDIATE`. That is also the lock between two runners: no lock statement |
| A `-- reify: no-transaction` section | Runs with no transaction; two runners can both run it, so each statement must be safe to run twice ([Migrations](migrations.md#indexes-without-a-long-lock-postgresql)) |
| basic-webserver | The pool keeps foreign keys on, so a rebuild is refused there. Run the basic-cli tool's `up` before the server starts ([Migrations](migrations.md#sqlite-on-basic-webserver)) |
| `verify!` of defaults and checks | Defaults from `pragma_table_xinfo` (`dflt_value`); checks from each table's `CREATE TABLE` text in `sqlite_schema`. A column's check has no name there: `verify!` gives it `<table>_<column>_check` ([Migrations](migrations.md#what-verify-compares)) |

## Case mappings nest only once before 3.46

`with_ascii_lowercased` and `with_ascii_uppercased` are 26 nested `replace` calls each on SQLite (SQLite has no `translate`, and its `lower` and `upper` change with an ICU build). One mapping inside another is 52 levels, which SQLite 3.37.2 refuses with `parser stack overflow`; 3.46 grows its parser stack and runs it. See [Text search](queries.md#text-search).
