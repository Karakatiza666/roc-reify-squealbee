# SQLite

The dialect `Sqlite` writes SQL for SQLite 3.37 and newer. Its database type is `Sqlite.Db({})`. The drivers are `SqliteCli` (basic-cli) and `SqliteServer` (basic-webserver). Each session starts with `PRAGMA foreign_keys = ON`. Placeholders are `?1`, `?2`, ..; one value used twice is one placeholder.

What this engine does for each feature that release 0.0.2 added, next to the other engines: [The gaps on each dialect](dialects.md#the-gaps-on-each-dialect). Scripts of the five engines side by side: [Scripts](queries.md#scripts).

## What is different

| Item | On SQLite | What to do |
| --- | --- | --- |
| Optional features | `json1` (a list bound as one parameter, such as `IN` of a captured list; `Sql.JsonOf` columns) and `right_join` (`RIGHT` and `FULL JOIN`, from 3.39) are capabilities. Without them the build stops | Add them to the config and the type when your SQLite has them: `Sqlite.config([Sqlite.json1, Sqlite.right_join])` and `Sqlite.Caps({ json1 : {}, right_join : {} })` |
| `Dec`, `Sql.Numeric` | No exact decimal type: a `Dec` or `Sql.Numeric` column, literal or capture stops the build ([below](#exact-decimals)) | Store an `I64` in fixed units (cents), or an `F64` |
| Dates and times | Text of one fixed width, so text order is time order ([Types](types.md#dates-and-times-on-sqlite)) | Write dates through the package, or in its form |
| `Postgres.Timestamptz` | No column type: the build stops | Store a `Sql.Timestamp` in UTC |
| Native enum and domain types | None: `Postgres.native_types` in the config stops the build (`` plugin conflict: the plugin native_types (`Postgres.native_types`) is for PostgreSQL, DuckDB and MySQL; sqlite has no native enum or domain types ``). PostgreSQL, DuckDB and MySQL take the plugin ([types](types.md#native-enum-and-domain-columns)) | Use a tag union without payloads: a `TEXT` column with a `CHECK` of its names |
| Schemas | No capability `schemas`: `Sql.table_in` does not compile. An attached database (`ATTACH`) is per connection and holds no foreign key to another file | Keep the tables in one database file, with `Sql.table` |
| Lists | No array type: a `List(a)` column stops the build (`an array type`) | Use `Sql.JsonOf(List(a))` |
| Generated keys | `identity` is the row id, `INTEGER PRIMARY KEY`, with the range `CHECK` of an `I32` or `I16` key (an insert past the range fails). SQLite may give the key of a deleted last row to the next insert | `identity_never_reused` for `AUTOINCREMENT`, which never gives a key twice ([Keys](keys.md#a-generated-key-identity)) |
| New UUIDs | No UUID type or function: a `Sql.Uuid` is `TEXT`, and `default_uuid` (and a UUID key with `identity`) is a default expression of `randomblob` that makes a version 4 UUID as lowercase text, from SQLite 3.37 | Nothing |
| `DEFAULT` in `VALUES` | None. A `?:` field that a row leaves out is left out of its statement, so rows of other shapes go in other statements, all in one transaction | Nothing |
| Upsert with a repeated key | SQLite itself applies two source rows with one key in turn, with no error (PostgreSQL fails with 21000). The package closes this. A literal multi-row `on_conflict` (`DO UPDATE`), or one of `insert_from`, gets a guard: the rows go in a CTE `reify_src`, and the statement fails when two rows have one key: `Server(Other({ code: "1", message: "integer overflow" }))`, with nothing kept. Captured rows (`insert_many` of a list value) are checked before any statement: `Err(Db(Unsupported("reify: ON CONFLICT DO UPDATE would change one row twice")))`. A row with a `NULL` key is not counted | Send each key once. The error text differs from PostgreSQL's (`cannot affect row a second time`, 21000), but on both engines the statement fails and keeps nothing |
| Upsert of literal rows of two shapes | A literal multi-row `on_conflict` whose rows leave out different `?:` fields would be two statements, so a key repeated across them would be applied in turn. It stops the build: `an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite`. `on_conflict_ignore` (`DO NOTHING`) is not refused: two statements keep the first row, as one does | Give the rows as a list that the program captures (`insert_many(t, rows)`, checked when it runs), or give every row the same fields |
| `on_conflict_ignore` with a repeated key | The first row is kept, with no error, as on PostgreSQL | Nothing |
| Isolation levels | None: SQLite is serialisable, so `isolation` is ignored. `transaction!` starts with `BEGIN IMMEDIATE` (the write lock), or the `sqlite_mode` you give. A read-only transaction is `BEGIN DEFERRED` with `PRAGMA query_only` on | Nothing |
| Busy | `SQLITE_BUSY` (5) is `Server(Busy(_))` and `SQLITE_BUSY_SNAPSHOT` (517) is `Server(BusySnapshot(_))`: `transaction!` retries both | Set a `busy_timeout` when you open the database |
| The outer `Conn` in a transaction body | Not refused yet on `SqliteCli` and `SqliteServer` ([Transactions](transactions.md#do-not-use-the-outer-conn-in-the-body)) | Use `tx.run!` in the body |
| Errors | 2067 and 1555 are `Unique`, 787 `ForeignKey` (and 1811 for a `RESTRICT` action), 275 `Check`, 1299 `NotNull`, 5 `Busy`, 517 `BusySnapshot`. The class and `info` take the names in SQLite's message ([below](#server-errors)) | Nothing |

## Server errors

A driver gives SQLite's extended result code as `code` (`2067`, not the primary `19`) and its message; `SqliteCli` does, and `SqliteServer` recovers it from the message, since basic-webserver gives only the primary code. `Dialect.sqlite_classify` reads the code for the class and the message for the names, and fills the `info` fields that the driver left empty ([What the server said](errors.md#what-the-server-said)):

| Code | SQLite's message | Class | `info` fields filled |
| --- | --- | --- | --- |
| 2067, 1555 | `UNIQUE constraint failed: a.email` (`a.p, a.q` for a key of two columns) | `Unique({ constraint: "a.email", .. })` | `table` `a`, `column` `email` (`p, q`) |
| 1299 | `NOT NULL constraint failed: a.n` | `NotNull({ column: "n", .. })` | `table` `a`, `column` `n` |
| 275 | `CHECK constraint failed: a_age_check` | `Check({ constraint: "a_age_check", .. })` | `constraint` `a_age_check` |
| 787, 1811 | `FOREIGN KEY constraint failed` | `ForeignKey({ constraint: "", .. })` | none: SQLite names neither the key nor the table |

A unique expression index (`UNIQUE constraint failed: index 'k'`) fills no field. A check without a name gives its expression as the name. SQLite has no `detail`: a value never appears. A syntax error has no position: neither platform gives `sqlite3_error_offset`.

## Scripts

`SqliteCli` has `script!`, on the connection and in a transaction: `Sql.Unchecked.script(text)` runs through the platform's `execute_script!`. SQLite runs each statement of the text in turn and stops at the first that fails, with that statement's error. The statements before it stay, unless the text has its own `BEGIN` or the script runs in `transaction!`, which rolls all of it back. A `;` inside a string literal is safe: SQLite splits the text itself. `SqliteServer` has no `script!` (basic-webserver's SQLite has no call for several statements): there a script is `Unsupported` and nothing is sent; run each statement with `Sql.Unchecked.execute`.

## Exact decimals

SQLite has no exact decimal type: a `NUMERIC` column stores a value as an integer or a REAL, and text order is wrong for numbers. So the build stops for a `Sql.Numeric` column (with or without `Def.numeric`) and for a captured `Sql.Numeric`, with `` `Sql.Numeric` (SQLite has no exact decimal type; store an I64 in fixed units, or use another dialect) has no form on sqlite ``, and for a `Dec` with `Dec (SQLite has no exact decimal type yet; ..)`. `Def.numeric(c, 39, 18)` is `Dec`'s own form, so it gives `Dec`'s text. Store an `I64` in fixed units (cents), or an `F64` where rounding is fine.

## What a driver may add

The optional fields of `Dialect.Connection` ([A dialect of your own](dialects.md#adapter)), on SQLite:

| Field | On SQLite |
| --- | --- |
| `script!` | `SqliteCli` has it ([above](#scripts)); a driver over a platform with a call for several statements (`sqlite3_exec`) can give it |
| `run_all!` | Not needed: SQLite runs in the process, so there are no round trips to save. Without it the runner sends `BEGIN`, each statement, `COMMIT` |
| `status!` | Neither platform gives `sqlite3_get_autocommit`, so `ping!` sends `SELECT 1` |
| `prepare!`, `execute_named!` | Not needed: both platforms keep the prepared statements of each connection (basic-cli at most 32; basic-webserver `max_cached_statements_per_connection`), so `conn.prepare!` changes nothing |
| `preset` | Nothing to give: SQLite has no login. A pragma goes in a plugin's `on_connect` |
| A connection URL, login settings, a pooler, server trust | None: the database is a file that the app opens (`Sqlite.open!`). `SqliteServer`'s pool is the platform's |
| `Reply.columns` | Neither platform gives the columns of an empty result or a column's declared type, so the reply check reads only the rows (a repeated name) |

## Migrations

SQLite changes few things with `ALTER TABLE`. A change it cannot make in place (a type, `NOT NULL`, a default, a constraint) is a rebuild of the table: a new table, the rows copied, the old table dropped, the new one renamed, the indexes made again. Around the rebuild's transaction the runner turns foreign keys off (`PRAGMA foreign_keys = OFF`, `PRAGMA legacy_alter_table = ON`) and on again after. An index rename is a drop and a create.

| Item | On SQLite |
| --- | --- |
| Transactions | Each section runs in a transaction that starts with `BEGIN IMMEDIATE`. That is also the lock between two runners: no lock statement |
| A `-- reify: no-transaction` section | Runs with no transaction; two runners can both run it, so each statement must be safe to run twice ([Migrations](migrations.md#indexes-without-a-long-lock-postgresql)) |
| basic-webserver | The pool keeps foreign keys on, so a rebuild is refused there. Run the basic-cli tool's `up` before the server starts ([Migrations](migrations.md#sqlite-on-basic-webserver)) |
| `verify!` of defaults and checks | Defaults from `pragma_table_xinfo` (`dflt_value`); checks from each table's `CREATE TABLE` text in `sqlite_schema`. A column's check has no name there: `verify!` gives it `<table>_<column>_check` ([Migrations](migrations.md#what-verify-compares)) |

## Case mappings nest only once before 3.46

`with_ascii_lowercased` and `with_ascii_uppercased` are 26 nested `replace` calls each on SQLite (SQLite has no `translate`, and its `lower` and `upper` change with an ICU build). One mapping inside another is 52 levels, which SQLite 3.37.2 refuses with `parser stack overflow`; 3.46 grows its parser stack and runs it. See [Text search](queries.md#text-search).
