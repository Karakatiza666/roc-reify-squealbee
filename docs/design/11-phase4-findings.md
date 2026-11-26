# Phase 4 findings

Date: 2026-11-22. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Platforms: basic-cli 0.28.1 and basic-webserver 0.22.0 (with the `http` package 1.0.0), each of which bundles SQLite 3.49.1. Engines: PostgreSQL 15.18 (the private server of `scripts/pg15_local.sh`), SQLite 3.37.2 built from the pinned amalgamation without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 4 (05 §15: "decoding and drivers") built, where 05 was incomplete, and the smallest faithful choice made in each case. It also records the follow-ups R5, R10, R12 and R13 (03). As with 06, 07, 09 and 10, 05 stays the design; these entries are inputs to its next revision. Entries marked **Open question** are the user's to decide.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| An end-to-end app on SQLite through a real platform | **Pass, on both platforms.** `examples/e2e/Club.roc` holds 22 checks; `cli.roc` runs them on basic-cli and `server.roc` runs them on basic-webserver, each through its driver (`adapters/`). Each app creates the schema with `Sql.create` (the DDL path, with tables listed out of order), writes fixtures with `Sql.from_ast` inserts inside `atomic()`, and runs translated reads. The reads cover a filter with a captured value, `order_by` and `limit`; a left join, both projected (`Try(Str, [Null])`) and as whole rows in nested pairs (`(Person, Try(Team, [Null]))`); a three-table join; `group_by` with COUNT, SUM, MAX and AVG; `totals`; a window (`rank`, `lag`); EXISTS, a scalar subquery and `where_in`; a CTE; `union_all`; `then`; and every mapped column type. A `Person` row has `I64`, `Str`, `?: I64`, a tag union, `F64`, `Bool`, `Sql.Timestamp`, `Sql.Time`, `Sql.Uuid`, `?: List(U8)`, `U8`, `I16` and `U32` at their extremes. The apps check each decoded value against the Roc value it must equal |
| The same on SQLite 3.37.2 without JSON1, and on the system SQLite | **Pass.** Neither platform can load another SQLite (F-4.2). In pipe mode, `cli.roc` sends each driver request to `tests/e2e.py` as a line of JSON. The script answers from a libsqlite3 that it loads through ctypes. The same binary passes all 22 checks on 3.37.2 and 3.46.1 (`scripts/e2e.sh LIBRARY`) |
| Error paths of a real engine | **Pass** on all four SQLite builds. A unique key gives `Server(Unique({ constraint: "people.name" }))`. A foreign key gives `Server(ForeignKey)`. A failed step inside `atomic()` gives a ROLLBACK and its error, and a later count shows that nothing was written. Two steps that succeed are both written. A date column holding `31/12/1999` gives `Decode({ column: "day", .. })` |
| Decoder tests for every mapped type, nullable and refused cases | **Pass.** `src/Decode.roc` has 11 expects. They cover a record; a nullable value; NULL in a required column; a wrong type; the `U8` range; a value result; a left-joined pair, both absent and present; a nested record with `Bool` from `Int`, `F64` from `Int`, and bytes; and a tag union, both a good tag and an unknown one. `src/Sql.roc` adds 9 expects for the column types: Date, Time, Timestamp, Uuid and `JsonOf` decoded together; Feb 29 of a non-leap year, a non-UTC offset, `24:00:00` and an upper-case UUID, each refused with its column named; a date stored as an integer; JSON of the wrong shape; and nullable and `?:` column types. The e2e app covers every integer width at its extremes |
| `Conn`, `run!`, `then`, `all`, `atomic`, extras and the error paths, through a scripted driver | **Pass.** `tests/runner/main.roc` has 12 cases with a golden transcript of every statement sent (`tests/expected/runner.txt`): connect (the session statement, then a read); `then`; `all` with `map`; `atomic` with `with_extra` and a transform's `Extra` slot; a missing extra (nothing is sent, `Bind`); a unique key, classified; a decode error; a failed step inside `atomic` (ROLLBACK); PostgreSQL's COMMIT answered with the tag `ROLLBACK` (`RolledBack`); a connection failure while opening (the connection is released); a reply count that the statement did not expect (`Protocol`); and `close!` |
| `scripts/all_tests.sh` and `scripts/ci_local.sh` pass; e2e jobs added | **Pass.** `all_tests.sh` now also runs the runner against its golden file and the e2e apps on both platforms (`scripts/e2e.sh`). In `ci_local.sh`, the SQLite 3.37.2 and system steps also run the pipe e2e. `.github/workflows/tests.yaml` gains an `e2e` job. Summary: `test`, `engines: postgres-15`, `engines: sqlite-3.37.2` and `engines: sqlite-system` are all `ok`. Differential suite: PostgreSQL 15.18 170 checks, SQLite 3.37.2 171, SQLite 3.46.1 171, 0 failed. DDL cases: 29, 27 and 27 checks, 0 failed. Must-not-compile harness: 74 cases, 0 failed |
| R12, R13 | **Done** (F-4.9, F-4.10). The must-not-compile case `schema_fk_forward` is now `schema_fk_cycle`. The old name is now a must-compile control that checks the order. The golden DDL (`tests/expected/schema.jsonl`, `schema.txt`) and both snapshots changed only by column order (checked: every changed statement is a permutation of the old one) |
| Phases 1 to 3 stay green; the budget holds | **Pass.** `tests/expected/differential.jsonl` is unchanged byte for byte. Budget: within the limits of 05 §14.3 (§3). The static 400-query binary still has 0 of 4 renderer markers |

## 2. Findings

### F-4.1 What the platforms really offer on this compiler

Probes are in `.tmp/p4/` (`cli_probe.roc`, `ws_probe.roc`). Both platforms build and run on the fork's nightly.

| | basic-cli 0.28.1 | basic-webserver 0.22.0 |
| --- | --- | --- |
| SQLite | 3.49.1, linked in | 3.49.1, linked in |
| A `Db` is | one connection | a pool (1 to 64 connections) |
| Statements that return rows | `db.query_all!(Query.new(sql, values), Sqlite.Decoder.row)` gives the column names and `List([Null, Real, Integer, String, Bytes])`. `execute!` refuses a statement that returns rows | `Sqlite.query_many!` with a `parser_for(Sqlite.RowEncoding)` type. A custom nominal type (`WholeRow`) reads `state.columns` and `state.values` whole |
| Parameters | a list of values, positional | only through `encoder_for(Sqlite.ParamsEncoding)`. A custom type appends bindings named `?1`, `?2`, .., and SQLite binds `?N` by that name |
| Affected rows | none; `SELECT changes()` on the same connection | none; `SELECT changes()` inside a platform transaction, so that it runs on the same connection |
| Pinning a connection | not needed | only `Sqlite.begin!(db, Deferred \| Immediate \| Exclusive)` (a `Transaction` with `execute!`, `query_many!`, `commit!`, `rollback!`) |
| Error detail | `Failed({ code, extended_code, message })` | `SqliteErr(ErrCode, Str)`: the primary code only |
| `foreign_keys` | off unless set | the host sets it ON on every connection |
| Limits | 32 cached statements | per query: 10,000 rows, 16 MB, 5 s (`default_query_limits`) |

Neither platform has PostgreSQL, so there is no PostgreSQL driver in this phase (05 §11 plans `roc-postgres-wire` for Phase 9). The PostgreSQL side of the runner (`SET TimeZone`, SQLSTATE classification, `RolledBack`) is tested through the scripted driver only.

### F-4.2 SQLite 3.37.2 through a platform is not possible, so the e2e app has a pipe mode

Both platforms link their own SQLite, and neither can load another library. To keep 3.37.2 without JSON1 in the end-to-end test (03 U1, P1), `examples/e2e/cli.roc -- pipe` swaps in a driver that writes each `Dialect.Request` to stdout as one JSON line and reads a `Reply` or `Server` failure from stdin. `tests/e2e.py` answers those requests from a libsqlite3 loaded through ctypes. Like the platform's driver, it reports each failure with its extended result code. Everything above the driver is the same compiled code as in the platform run: binding, `atomic`, classification and decoding. Only the transport changes. The script has request and row limits (10,000 each) and a 60 s wait.

### F-4.3 The row format and the decoder (05 §4.6, `read`)

`Decode` (internal) implements the fork's derived `parser_for` protocol over a `Dialect.Row` with the format `Decode.Format`. So a row decodes into the query's Roc type with no generated code beyond the protocol's derivation:

- **Output columns are named by path.** The translator already names them this way (`Translate.outputs`): `name`, `0.name` and `1.title` for a pair, `author.id` for a nested record, `value` for a non-record result. A nullable record or pair has a `<prefix>__present` column, which tells an absent left-joined side (`Err(Null)`) from a present row whose columns are all NULL. Columns are found by name, so their order does not matter.
- **Conversions are lossless only.** An integer is read at the requested width, and a value out of range is an error that names the width. `Bool` is read only from 0 or 1. `F64` and `F32` accept an integer. `Str` accepts only text. `List(U8)` accepts bytes. A tag union without payloads is read from its tag name.
- **NULL.** It is `Err(Null)` for `Try(a, [Null])`, and an absent field for `?:`. Anywhere else it is `Decode({ column, expected: "a value", found: "NULL or no column" })`.
- **Errors name the column by its path**, as 05 §10.1's `Decode({ column, expected, found })` asks. `found` describes the value: `the text "1"`, `the integer 256`.
- **Build-cost rules held.** The decoder and the runner use `match` on AST and `Code` values, with no `==` or `contains`, and the recursive walks take no function arguments.

`Sql.Prepared`'s `ready` methods now require `row.Decode.Readable`, and they build `read` from `Decode.nullable_columns(ty)`: the columns whose type is nullable, so that a NULL there is not an error.

**Open question.** `Decode` is internal (it is not in `src/main.roc`'s list). An application can still call `ready()` and `Sql.read_rows`. However, it cannot write a generic helper with `where [row.Decode.Readable]`, because it cannot name the module. Should `Decode` be exposed, or should `Sql` re-export the alias? This phase chose neither: exposing it is a public API choice.

### F-4.4 Column types with values (03 R10)

Each column type is a nominal type with constructors, `to_str`, `is_eq` and `to_inspect`, plus a hand-written `parser_for` that reads the type's text form:

| Type | Constructors and readers | Stored as (SQLite and PostgreSQL text form) |
| --- | --- | --- |
| `Sql.Date` | `from_ymd`, `from_str`, `from_days`, `days`, `to_ymd`, `to_str` | `YYYY-MM-DD` |
| `Sql.Time` | `from_hms(h, m, s, micro)`, `from_micros`, `from_str`, `micros`, `to_str` | `HH:MM:SS[.ffffff]` |
| `Sql.Timestamp` | `from_date_time`, `from_micros`, `from_str`, `micros`, `to_str` | `YYYY-MM-DDTHH:MM:SS.ffffffZ` (fixed width, UTC). Reading also accepts a space for `T` and no `Z`. Any other offset is refused |
| `Sql.Uuid` | `from_str` (canonical lower case only), `to_str` | the 36-character text |
| `Sql.JsonOf(a)` | `of`, `value` | JSON text, read with `Json.parse` into `a` |

Calendar arithmetic is in the internal `Clock` module (days from civil dates and back, proleptic Gregorian). `JsonOf` has no `is_eq`, because `a` need not have one.

**Not done.** A captured value of these types in a lambda (`|p| p.joined > since`) is still refused. Binding it would need `Code.Binds` for opaque captures, which nothing uses yet. Writing these values goes through `Sql.from_ast` with their `to_str` for now; Phase 5's writes will need this. `Postgres.Timestamptz` has no decoder.

**Since done** (12 F-5.9): captured values of these types bind through the fork's existing `Code.Binds` in the package's format `Bind.Format`, as their text with the column's SQL type. `Sql.Date`, `Sql.Time` and `Sql.Timestamp` also have `<`, `<=`, `>` and `>=`, and the four non-JSON types a hand-written `is_eq`, each with a SQL form, so `|p| p.joined > since` translates. `Sql.JsonOf(a)` binds its JSON text. `Postgres.Timestamptz` is still not bindable.

### F-4.5 The runner: `Conn`, `run!`, `then`, `all`, `atomic`, extras (05 §3.9, §6, §11)

- **`Sql.connect!(driver) -> Try(Sql.Conn(db), Sql.Error)`.** It reads the database type's config at run time (spec, adapter, plugins). Reading the config does not link the renderer: probe `.tmp/p4/cfgprobe.roc`, with 0 markers at `--opt=speed`. It acquires a connection and runs `Spec.on_connect`: `SET TimeZone = 'UTC'` on PostgreSQL, `PRAGMA foreign_keys = ON` on SQLite. It then runs each plugin's `on_connect`, and releases the connection if one of them fails. 05 §11 lists this order; the name `connect!` is new (05 shows the type `Conn` but not how one is made).
- **`conn.run!(p)`** settles the payload. For each step it binds the plan from the inputs, `pre` and extras (`Bind.plan`), sends one `Request`, and calls `read` on the replies.
  - It classifies a `Server` failure with `Spec.classify` (new field: `Dialect.sqlite_classify` reads the extended code, `Dialect.postgres_classify` reads the SQLSTATE).
  - Driver errors map onto `Sql.Error`'s `Connection`, `Timeout` and `Protocol`.
- **`a.then(b)`** concatenates the steps. It moves both payloads' inputs into `pre`, renumbering the plans, because `Code.Bound.of` gives the new value no inputs. The read splits the replies at the first payload's step count. **`Sql.all(list)`** folds `then`. **`p.map(f)`** is new: 05 shows `then` and `all` but nothing to change a result, and the e2e and runner tests need it.
- **`p.atomic()`** sets `Payload.atomic`, a new field. `run!` begins a transaction with `Adapter.begin_atomic` (`BEGIN IMMEDIATE` on SQLite, `BEGIN` on PostgreSQL), runs the steps on the pinned connection and sends `COMMIT`. When a step fails, it sends `ROLLBACK` and returns the step's error. When the COMMIT reply's tag is `ROLLBACK`, the result is `RolledBack` (02 Feature 8). A sequence that holds an atomic statement runs whole in one transaction.
- **`conn.with_extra(name, value)`** adds a value to the connection's extras (05 §7.5, 03 U6). A missing one gives `Bind({ slot, message: "the value `tenant` that a transform asked for was not supplied; add it to the connection with `with_extra`" })` before anything is sent.
- **`conn.close!()`** releases the connection.
- **Binding** (`Bind.param`): Ok/Err and nominal wrappers are unwrapped. An integer outside I64 is a `Bind` error, and so is NaN. `Dec` is bound as text (PostgreSQL only; R5 refuses it on SQLite). A list is bound as bytes, as a JSON array (SQLite, `Adapter.list_param: JsonArray`) or as an array literal (PostgreSQL, `ArrayLiteral`).
- **`Sql.read_rows`** and **`Sql.read_written`** are the `read` functions for `Sql.from_ast`. The first decodes the rows of one reply. The second sums `affected` over every reply (05 §3.7: a multi-shape insert has one step per shape).
- **`Sql.create(list)`** runs the schema's statements (in `schema_text`'s order) as one atomic statement. It stands in for Phase 8's `conn.migrate!` so that the e2e app can make its tables through the DDL path. `Schema.statements` is its source (and `schema_text` now joins it).
- **Not done.** `max_params` splitting (Phase 5's batch inserts). `Busy([InTransaction, Pool])` and `NotFound` are never produced. `PRAGMA busy_timeout` is not sent: both platforms set a busy timeout, and 05 §11's SQLite list is therefore `PRAGMA foreign_keys = ON` only. A plugin type's `to_param`.

### F-4.6 The transport records changed (05 §11) — **Open question**

05 §11's `Connection` is `{ execute!, release! }`, and the runner was meant to send `BEGIN` as a statement on that connection. That cannot work on basic-webserver. Each `query_many!` or `execute!` leases any pooled connection, so a `BEGIN` statement and the statements after it may run on different connections. The only way to pin a connection there is `Sqlite.begin!`. So:

```roc
Pinned : { execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError) }
Connection : {
	execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
	begin! : Str => Try(Dialect.Pinned, Dialect.DriverError),
	release! : {} => {},
}
```

`begin!` takes the `BEGIN` text, so the driver can pick the platform's mode from it. The runner sends `COMMIT` and `ROLLBACK` through the pinned `execute!`, and the webserver driver maps them to `commit!` and `rollback!`. On basic-cli, `begin!` simply runs the text on the same connection. This is the least committal change that works on both platforms. The question is whether 05 §11 should adopt it, or define transactions through the driver in another way, such as a `transaction!` callback. That interacts with Phase 7's `Tx` (03 U8).

Two related choices:

- **`Adapter.begin_atomic : Str`** replaces 05 §7.1's `begin : Options -> Str`. Isolation options belong to Phase 7.
- **`Adapter.list_param : [JsonArray, ArrayLiteral]`** tells `Bind` how to send a list.

`Step.columns` is new: the output column names of a step (`Render.result_columns`), which fill `Request.columns` (05 §11: basic-cli decodes by name). Neither platform driver ended up needing them, because both read whole rows with their names.

### F-4.7 The basic-webserver driver's limits

- **Outside a transaction**, a statement that returns no rows runs inside a platform transaction of its own, so that `SELECT changes()` reads the right connection. A read runs on any pooled connection.
- **A session statement** of `connect!` (a plugin's `on_connect`) reaches only the pooled connection that ran it. The platform's own `PRAGMA foreign_keys = ON` covers SQLite's spec. A plugin that needs per-connection state cannot rely on `on_connect` with this platform. **Open question:** should a driver be able to declare that it runs `on_connect` itself, or should such plugins be refused on pools?
- **Extended codes are recovered from the message** for constraints (`UNIQUE constraint failed` → 2067, `FOREIGN KEY` → 787, `CHECK` → 275, `NOT NULL` → 1299), because the platform reports only the primary code. A primary-key violation (1555) reads as `UNIQUE constraint failed` too, so it is classified `Unique` either way.
- **Timeouts.** `PoolSaturated` and `QueryTimedOut` map to `Timeout`. 05 §10.1 has `Busy(Pool)` for the first, but `Sql.Error` gets it only through the driver's `Timeout`. Distinguishing them needs a `DriverError` tag that 05 §11 does not have.

### F-4.8 Dec storage choices on SQLite stay refused (03 R5)

R5 asked for the storage choices (`DecText`, `DecScaled`) if they fit cleanly. They do not fit cleanly yet. Each needs the translator to know a column's storage when it translates an expression on it, and that information is in the definition (Phase 3), which queries never read (05 §3.1). Beyond that:

- `DecText` orders and compares as text, so `<` and `ORDER BY` would be wrong for negative numbers or numbers of different lengths, unless every comparison is rewritten.
- `DecScaled` needs every arithmetic node rescaled (a product of two scaled values has twice the scale), and aggregates (`avg_of`) cannot be expressed exactly.

The refusals and their must-not-compile cases (`refuse_dec_*`, `schema_dec_sqlite`) are unchanged.

### F-4.9 `schema_text` orders tables by their references (03 R12)

`Schema.text` first checks every reference against the whole list: a missing table, columns that are not a key, and index names. It then orders the tables with a stable topological sort (`by_references`). At each step it takes the first table, in list order, whose references are all already placed. A self-reference is ignored. When no table can be placed, the remaining tables form a cycle, which is refused with the path:

```
the tables `users`, `posts` reference each other in a cycle (`users` → `posts` → `users`): no order creates each after the tables it references; make one of the foreign keys a plain column
```

`tests/must-not-compile/schema_fk_cycle.roc` has `users.pinned` referencing posts while `posts.author` references users. Its control `tests/must-compile/schema_fk_forward.roc` lists `posts` before `users` and checks the order `tags, users, posts`. The e2e schema also lists `posts` first.

### F-4.10 Key columns first in `CREATE TABLE` (03 R13)

`Schema.table` writes the primary-key columns first, in the key's order (the identity, or `(post, label)` for a composite key), then the other columns in field order. The golden DDL, `tests/expected/schema.txt` and both `examples/db/*/schema.sql` snapshots were regenerated. Only column order changed. Snapshots made before this change will differ from new ones by order alone. Phase 8's drift check will need to compare columns as a set, or treat this as a known one-time change.

### F-4.11 Roc details met

- `{ x }` is a block, not a record. Write `{ x: x }`.
- A shadowing warning (a binder named like a method, such as `days`) fails the build.
- A method of a type inside `Sql` cannot share a name with an item of `Sql`, as in 09 F-2.6. Render's `columns` became `result_columns`.
- `Json.to_str` requires an encoder whose `encode_f64` cannot fail. A `Request` holds `F64` parameters, so the pipe driver uses `Json.to_str_try`.
- basic-webserver's `Path` is a string literal at a `Path` annotation, and its `File` has no `delete!` (use `Path.delete!`).
- Records with `?:` fields compare with `==` as expected, including absent fields (probe `.tmp/p4/opt_eq.roc`).

## 3. Budget

`scripts/build_budget.sh`: "within the limits of 05 §14.3".

| Build | Before (Phase 3) | Phase 4 | Limit |
| --- | --- | --- | --- |
| `static_speed` (400 queries, `--opt=speed`) | 8.3 s, 1.49 GB, binary 557,072 B | 11.6 s, 1.01 GB, binary 987,872 B, 0 of 4 renderer markers | 30 s, 4 GB |
| `dynamic_speed` | 83.1 s | 82.6 s, 1.65 GB | 150 s, 4 GB |
| `dynamic_dev` | 6.3 s | 5.8 s, 1.00 GB | 15 s, 8 GB |
| `runtime_one` | 7.3 s, binary 816,240 B | 7.4 s, 0.52 GB, binary 918,064 B | 30 s, 4 GB |

The static binary grew by about 430 KB, and its build took 3 s longer. Each `ready` now carries a decoder derived for its row type. That is the code a run-time read needs, and it does not include the renderer. `static_speed`'s `rc=2` is its 67 unused-variable warnings, as before.

## 4. What remains for later phases

- **The PostgreSQL driver** (Phase 9, `roc-postgres-wire`).
- **Writes:** binding captured Date, Time, Timestamp and Uuid values (`Code.Binds`, done after Phase 5: 12 F-5.9), `max_params` splitting, and a plugin type's `to_param`.
- **Decoding:** `Postgres.Timestamptz`.
- **Errors not yet produced:** `Busy`, `NotFound`.
- **Phase 7:** isolation options in `begin`, and `Tx`.

## 5. Open questions (summary)

1. Adopt `Connection.begin! : Str => Try(Pinned, DriverError)` in 05 §11 (F-4.6)?
2. Expose `Decode`, or re-export `Readable` from `Sql` (F-4.3)?
3. How should plugins' `on_connect` work on pooled platforms (F-4.7)?
4. Should `DriverError` have a tag for pool saturation, to produce `Busy(Pool)` (F-4.7)?
5. These names are new and should be confirmed: `Sql.connect!`, `Conn.close!`, `Prepared.map`, `Sql.create`, `Sql.read_rows`, `Sql.read_written`, `Step.columns`, `Payload.atomic`, `Adapter.begin_atomic`, `Adapter.list_param`, `Spec.on_connect`, `Spec.classify`, `Plugin.on_connect`, and the packages `SqliteCli` and `SqliteServer` (F-4.5, F-4.6).
