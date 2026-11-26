# Phase 3 findings

Date: 2026-11-22. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (the private server of `scripts/pg15_local.sh`), SQLite 3.37.2 built from the pinned amalgamation without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 3 (05 §15: "`define()..done()`, the five checks, `CREATE TABLE`, type mapping, snapshot text") built, where 05 was incomplete, and the smallest faithful choice made in each case. It also records the Phase 2 follow-up R7 (03). As with 06, 07 and 09, 05 stays the design; these entries are inputs to its next revision. Entries marked **Open question** are the user's to decide.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| Generated DDL creates working tables on PostgreSQL 15, SQLite 3.37.2 without JSON1 and the newer SQLite | **Pass.** `tests/schema/main.roc` defines seven tables (identity, composite primary key, two foreign keys with `CASCADE` and `SET NULL`, a unique key, an index, defaults, named checks, every mapped scalar, the date, UUID and JSON types, `Dec` and arrays on PostgreSQL). `tests/schema.py` creates each target's schema from its snapshot text and runs the cases (`scripts/ci_local.sh`, all four steps `ok`) |
| Round trip: the tables accept the rows the Roc types describe | **Pass.** Rows with each type's extreme values (`I8` -128, `U8` 255, `I16` -32768, `U16` 65535, `I32` 2^31 - 1, `U32` 2^32 - 1, `I64` 2^63 - 1, `F32`, `F64`, Unicode text, bytes, absent values) are written, read back through translated queries (`Sql.from(t).ready()`, `select`) and compared with the Roc values encoded by `Encoding.Json`; identity values and defaults (a `Bool`, a tag) come back as the Roc rows say |
| Constraints behave | **Pass.** Refused on every engine, each by the expected constraint in the engine's words: NOT NULL (a required column, and a required `I64` given NULL), unique, primary key, foreign key, a named check, a tag outside the union, each narrow integer one past its range (`U8` 256 and -1, `I8` 128, `I16` 32768, `U16` 65536, `I32` -2^31 - 1, `U32` 2^32), `Bool` 2 (SQLite), text in an integer and a float column (`STRICT`), an invalid date and a `Dec` check (PostgreSQL), invalid JSON. `CASCADE` deletes the child rows; `SET NULL` clears the key |
| Golden DDL text per dialect | **Pass.** `tests/expected/schema.jsonl` (54 lines: 28 PostgreSQL, 24 SQLite, 2 SQLite with `json1`) holds each target's schema statements and the cases' statements; `scripts/all_tests.sh` diffs it against a fresh run. Three `expect`s in `src/Postgres.roc` and `src/Sqlite.roc` pin the column `CHECK` rendering |
| Snapshot text golden per dialect | **Pass.** `examples/schema.roc` writes one snapshot per dialect, committed in its own folder (03 Q8): `examples/db/postgres/schema.sql`, `examples/db/sqlite/schema.sql`. Its `expect`s compare `Sql.schema_text` with them (03 Q4: an expect run by CI); its printed output is golden (`tests/expected/schema.txt`); the engine jobs create each snapshot's tables (`--snapshot`) |
| Must-not-compile, for each of the five checks and the type refusals | **Pass.** 17 new negative cases, each with a control: check 1 (a field of `new` not in `row`; another type; a foreign key between different types), check 2 (`new` requires the identity), check 3 (a NOT NULL column left out with no default), check 4 (a `?:` field whose column is NOT NULL), check 5 / type mapping (`U64`, a record, a union with payloads, `Dec` on SQLite, an array on SQLite, `Sql.JsonOf` on SQLite without `json1`, `Postgres.Timestamptz` on SQLite), a check with no SQL form, a check that reads a run-time value, and the list checks (a foreign key to a table listed later; to columns that are not a key). The harness runs 74 cases, 0 failed. Messages in §3 |
| `scripts/all_tests.sh` and `scripts/ci_local.sh` | **Pass.** Differential suite unchanged but for R7's new case: PostgreSQL 15.18 170 checks, SQLite 3.37.2 171, SQLite 3.46.1 171, 0 failed. DDL cases: PostgreSQL 29 checks (19 refusals, 9 row comparisons, 1 snapshot), SQLite 3.37.2 27 (17, 7, 1, and 2 that confirm `json1` is needed), SQLite 3.46.1 27 (18, 8, 1), 0 failed |
| The cases have teeth | Dropping every column `CHECK` from the renderer (a mutant of `Dialect.column_def`) failed all 9 cases that test one (tag union and the integer ranges) on SQLite 3.46.1. The refusal cases fail when the engine accepts the write, so a missing constraint cannot pass |
| Phase 1 and 2 tests stay green; the budget holds | **Pass.** The 107 translated cases render byte for byte as before (R7 changed only the lambda's parameters). Budget §4 |

## 2. Findings

### F-3.1 Where the checks run: `done()` per table, `schema_text` per list (05 §4.2)

05 §4.2 says the checks run "where the list of definitions is evaluated", but a list literal (`[users_def, posts_def]`) runs no package code. So:

- **`done()`** runs everything about one table: the five checks, the keys, the clause problems, and rendering for the dialect. It crashes with `schema refused: the table `<name>`: <why>`. A definition is a top-level constant (or a function a constant calls), so the crash is a compile-time error whose caret is on the definition (§3).
- **`Sql.schema_text(list)`** runs what needs the whole list: two definitions of one table; a foreign key to a table the list does not define, or defines later; referenced columns that are not the other table's primary key or a unique key (PostgreSQL rejects those at `CREATE`, SQLite at the first write); two indexes with one name. Evaluated in a top-level constant or an `expect`, a problem stops there.

As with every compile-time refusal before F1, the title is "compile time crash" (03 R4). `done()` takes no `Try` path: nothing about a definition is known only at run time.

### F-3.2 The definition API (05 §3.1)

`table.define()` (a method of `Sql.Table`, for any `Sql.Db(d, c)` with `d.Sql.Dialect`) returns a `Sql.Def(db, row, new)`; its clauses each take lambdas over the row:

| Clause | SQL | Note |
| --- | --- | --- |
| `.identity(\|u\| u.id)` | `GENERATED BY DEFAULT AS IDENTITY` + `PRIMARY KEY`; SQLite `INTEGER PRIMARY KEY` | The lambda is `row -> I64`: SQLite's rowid is 64 bits |
| `.primary_key(\|m\| (m.team, m.person))` | `PRIMARY KEY (..)` | **Added** (05 lists "keys" among what a definition holds but shows only `identity`); a table without an identity needs one for a foreign key to reference it |
| `.unique(\|u\| u.email)` | `CONSTRAINT "<table>_<cols>_unique" UNIQUE (..)` | Columns only |
| `.index(\|p\| (p.author, p.score))` | `CREATE INDEX "<table>_<cols>_index" ON ..` | Columns or any expression the translator maps; a tuple keeps its order, a record is in field-name order |
| `.default(\|u\| u.active, Bool.True)` | `DEFAULT (TRUE)` | The value is at a `Code` place (reifying.md "Values at a Code Place"), so a plain value arrives as a literal (05 §3.1, 02 §4.1 Q1); `Ok(x)` for a nullable column, a tag for a union |
| `.check("users_named", \|u\| u.name != "")` | `CONSTRAINT "users_named" CHECK (..)` | Translated as a filter; null lowering starts a `CHECK` at Neg (Phase 1), so `==` keeps Roc's meaning on absent values |
| `.references(\|p\| p.author, users, \|u\| u.id, Cascade)` | `CONSTRAINT "<table>_<cols>_fkey" FOREIGN KEY .. REFERENCES .. ON DELETE ..` | `NoAction`, `Restrict`, `Cascade`, `SetNull`, `SetDefault`; `ON UPDATE NO ACTION` |
| `.done()` | | `Sql.Defined(db)` |

Columns are written in field-name order (the order `Code.Ty` gives a record), constraints as primary key, unique keys, foreign keys, checks. Generated names are `<table>_<columns>_unique`, `_fkey`, `_index`; a check keeps the name it is given. A name longer than 63 bytes is refused on PostgreSQL by its identifier rule (05 §5.5).

**`Def` is declared outside `Sql`** (`SqlDef`, with `Sql.Def(db, row, new) : SqlDef(db, row, new)`), as roc-reify-surrealdb declares `SurrealDef`: a type inside `Sql` cannot have a method named like an item of `Sql` (09 F-2.6), and 05 needs both `Def.check` and Phase 8's `Sql.check`.

**The referenced columns' types are compared by the package, not the type checker.** `references` takes `Code(row -> k)` and `Code(other -> k2)` with two type variables, because a nullable key read with `.?` (`|p| p.?editor`) is a `Try` while the referenced column is not; `done()` compares the column types without nullability (`schema_fk_type`).

**Not built** (05 shows them, but each needs machinery of a later phase): `default_sql(|u| u.created_at, |db| Postgres.now(db))` needs plugin functions in lambdas (09 F-2.6, 05 §7.3 `functions`, Phase 9); generated (stored) columns have no clause in 05's API; `.column(|u| u.kind, "type")` renames need the renames in the `Config` (05 §4.2, unverified there). The AST has the nodes for all three.

### F-3.3 The five checks, made concrete (05 §4.2)

05's table gives the rules; the code adds what each means for nullability:

1. Each field of `new` is a column of `row` with the same type, compared without nullability (`?:` and `Try(a, [Null])` both mean nullable); a field that is a `Try` in `new` must be nullable in `row` (it can carry `NULL`).
2. A required field of `new` is not the identity (`?:` is allowed: PostgreSQL's identity is `BY DEFAULT`).
3. A column that `new` leaves out is nullable, the identity, or has a default.
4. A `?:` field of `new` is nullable in `row`, the identity, or has a default.
5. Each column type has a form on this dialect: the Roc type maps (F-3.4), and the dialect's renderer accepts the SQL type and the statement.

Also per table: at most one identity and one primary key, and not both; a primary key column is not nullable; no default on the identity, one default per column; `SetNull` only on nullable columns; two checks or two indexes with one name.

A field with a Roc default (`f : T ?? v`) is treated as required. Mapping its default to a SQL `DEFAULT` would be possible (`Code.Ty` carries it as `Default(value)`), but 05 does not ask for it.

### F-3.4 Type mapping (05 §8)

| Roc | PostgreSQL | SQLite (`STRICT`) |
| --- | --- | --- |
| `Bool` | `BOOLEAN` | `INTEGER CHECK (x IN (0, 1))` |
| `I8`, `U8` | `SMALLINT CHECK (x BETWEEN ..)` | `INTEGER CHECK (x BETWEEN ..)` |
| `I16` | `SMALLINT` | `INTEGER CHECK (x BETWEEN -32768 AND 32767)` |
| `U16` | `INTEGER CHECK (..)` | `INTEGER CHECK (..)` |
| `I32` | `INTEGER` | `INTEGER CHECK (..)` |
| `U32` | `BIGINT CHECK (..)` | `INTEGER CHECK (..)` |
| `I64` | `BIGINT` | `INTEGER` |
| `F32`, `F64` | `REAL`, `DOUBLE PRECISION` | `REAL` |
| `Dec` | `NUMERIC(39, 18)` | Refused (03 R5, F-3.6) |
| `Str`, `List(U8)` | `TEXT`, `BYTEA` | `TEXT`, `BLOB` |
| `List(a)` | `a[]` (elements with no range: `I16`, `I32`, `I64`, floats, `Bool`, `Str`, `Dec`, the column types) | Refused: use `Sql.JsonOf(List(a))` |
| A union without payloads | `TEXT CHECK (x IN ('A', 'B'))` | Same |
| A nominal `:=` type | As its backing | Same |
| `Sql.Date`, `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid` | `DATE`, `TIME`, `TIMESTAMP`, `UUID` | `TEXT` |
| `Sql.JsonOf(a)` | `JSONB` | `TEXT` + `CHECK (json_valid(x))`, needs `json1` |
| `Postgres.Timestamptz` | `TIMESTAMPTZ` | Refused |
| A plugin's opaque type | Its `Dialect.Plugin.types` entry | Same |
| `U64`, `I128`, `U128`, records, tuples, unions with payloads, a nested `Try`, functions | Refused, naming the alternative | Same |

**How the range checks are placed.** The Roc type's range is dialect-neutral data, `Ast.ColumnDef.checks : List(Ast.ColumnCheck)` with `ColumnCheck : [Range({ min, max }), OneOf(List(Str))]` (**new AST**). The standard renderer leaves out a range the SQL type has exactly (`I16` in `SMALLINT`, `Bool` in `BOOLEAN`), which is 05 §8.2's "where narrower" for PostgreSQL; SQLite's `ddl` hook stores `BOOLEAN`, `SMALLINT` and `INTEGER` as a 64-bit `INTEGER`, so it adds the type's own range when the Roc type gave none. Nothing in the core names a dialect.

**`Bool` on SQLite** is written `CHECK (x IN (0, 1))`, 05's spelling; the renderer prints a 0-to-1 range that way.

**The date, UUID and JSON types are opaque and have no constructors yet.** A row type needs them to name a column, but their representation, constructors and decoders are Phase 4 work, which 05 does not specify. They are declared as opaque types in `Sql` (`Date :: { days : I64 }` and so on, hidden), recognised in a row type by `Code.type_id` (the identity 05 §8.3 uses for plugin types). The translator does not know them yet: a captured value of one is refused, and a column read is passed through. The engine test therefore writes them as text literals and reads back only that the rows exist. See open question 2.

**`Sql.Json(a)` is called `Sql.JsonOf(a)`.** A type named `Json` anywhere in `Sql` is reported as shadowing the builtin `Json`, a warning, and builds stop on warnings (09 F-2.6); declaring it outside `Sql` with an alias inside gives the same warning. See open question 1.

**Column types of dialects and plugins** (05 §7.3): `Dialect.ColumnType : { type : Code.TypeId, name : Str, sql_type : Ast.SqlType }`, listed in the new fields `Dialect.Spec.types` (a dialect's own, such as `Postgres.Timestamptz`) and `Dialect.Plugin.types` (05 §7.3's `types`, without `to_param`, which is Phase 4's). Two plugins mapping one type is a conflict (05 §7.6), checked by `Sql.conflicts`.

### F-3.5 Snapshot text (05 §9.1, 03 Q8)

`Sql.schema_text(list)` is the snapshot: each `CREATE TABLE` in list order, then each `CREATE INDEX` in list order (05 §9.3 keeps index builds in a later section, so they come last here too), one statement per line, each ending in `;`, no header. Each dialect's text is its own: one list per database type (`List(Sql.Defined(Pg))`, `List(Sql.Defined(Lite))`), built from the same generic definitions. `Defined.statements()` gives one table's statements, and the AST is kept in the definition for Phase 8's plan. A foreign key may reference only its own table or one listed earlier, so the text runs top to bottom on PostgreSQL, which checks the referenced table at `CREATE`. Reordering by dependency was the alternative; refusing keeps the snapshot in the order the developer wrote.

`Sql.check(snapshot, schema)` is not built: 05 §15 puts it in Phase 8 with the migration files, and `scripts/snapshot_check.sh` stays a placeholder that reports itself skipped. Until then the example compares the text directly (`expect Sql.schema_text(pg_schema) == pg_snapshot`), which is the same check for a database with no migration history.

### F-3.6 `Dec` on SQLite stays refused; the storage choices are not added

05 §8.2 offers `Sqlite.DecText`, `DecScaled(n)` and `DecReal`. Each changes more than the column type: `DecText` compares as text (so `<` and `ORDER BY` would be wrong unless every comparison is rewritten), `DecScaled(n)` changes every literal, parameter and arithmetic node by a factor, and all three need the decoder. A DDL-only version would create columns that no query can read faithfully. **Decision (recorded here):** Phase 3 does not add them; a `Dec` column on SQLite is refused at `done()` with the message of 03 R5 (`schema_dec_sqlite`). They belong with the decoder (Phase 4), where the translator can learn a column's storage. This keeps 09's open point 3 (the message names choices that do not exist yet) as it is.

### F-3.7 A definition cannot read a run-time value, and the compiler says so first

A check or default runs in the database with no parameters. The translator refuses a capture in a definition's lambda (`Translate.Env.stored`, located at the input like roc-reify-surrealdb's `stored_graph`), but in practice the compiler refuses first: a definition's chain ends in `Sql.Defined`, not a `Code.Bound`, so a lambda that captures a run-time value is "reified function captures a value" (`schema_capture`). The translator's message is a second guard and has no case that reaches it.

### F-3.8 The engine test (`tests/schema/`, `tests/schema.py`)

Writes are Phase 5, so the cases write rows with hand-built `Ast.Insert` and `Ast.Delete` statements rendered per dialect by `Sql.from_ast` (booleans and bytes are spelled by the dialect); reads are translated queries, compared with Roc values as the differential suite compares them (it imports `differential.py`'s engine classes and comparison). A refusal case runs all statements but the last (they must succeed), then all of them (the last must fail with the expected kind of error). SQLite runs with `PRAGMA foreign_keys = ON`, which the runner's connections will issue (05 §11). Found while writing the cases: a `STRICT` `TEXT` column accepts an integer (SQLite converts it losslessly), so `STRICT` is tested with text into `INTEGER` and `REAL`.

### F-3.9 R7: `select_w`'s lambda gets the scope (03 R7)

`select_w : Query(db, row), Code((Sql.Win(row), Sql.Scope(db), row -> out)) -> Selected(db, out)`. A breaking change: every `select_w(|w, p| ..)` in the tests and the budget generator became `select_w(|w, _s, p| ..)`. New case `window_subquery` (a `row_number` next to a `COUNT(*)` subquery, on both engines against plain Roc). The other 107 translated cases render byte for byte as before. R8 needed no change.

### F-3.10 Not done, and why

- **Outer-join presence by primary key** (09 F-2.7). The builders see only a table's handle, which holds its name; the definition with the key is a separate value that a query never reads (05 §3.1: "queries never do"). Using the key needs either the key in the handle or the schema in the `Config` (the same plumbing as renames and `TransformContext.tables`). The first required column stays the test.
- **`TransformContext.tables`** (05 §7.3): the same plumbing.
- `default_sql`, generated columns, column renames (F-3.2); the `Dec` storage choices (F-3.6); constructors of the column types (F-3.4).

## 3. The refusal messages (05 §10)

Each `schema refused` report is a "compile time crash" with the caret on the definition (or on the constant that evaluates `schema_text`).

| Case | Reason as reported |
| --- | --- |
| `schema_new_not_in_row` | schema refused: the table `items`: the insert type has the field `nick`, which is not a column of the row type |
| `schema_new_type` | ..: the field `price` has the type I64 in the row type and I32 in the insert type |
| `schema_fk_type` | ..: the foreign key column `author` has the type I32, and the column `id` of `users` it references has the type I64 |
| `schema_identity_in_new` | ..: the field `id` is the identity column, which the database generates; leave it out of the insert type, or make it `?:` there |
| `schema_missing_column` | ..: the column `active` is NOT NULL with no default, and the insert type has no field `active`: every insert would fail; add the field to the insert type, give the column a `default`, or make it nullable |
| `schema_optional_not_null` | ..: the field `note` is `?:` in the insert type, but its column is NOT NULL with no default: an insert that leaves it out would fail; give it a `default` or make it nullable in the row type |
| `schema_type_u64` | ..: the column `count`: a U64 has no column type: it does not fit a signed 64-bit integer; use I64 |
| `schema_type_record` | ..: the column `size`: a record has no column type; use Sql.JsonOf(a), or a column for each field |
| `schema_type_payload_union` | ..: the column `shape`: a tag union with payloads has no column type; use Sql.JsonOf(a) |
| `schema_dec_sqlite` | ..: the column `price`: Dec (SQLite has no exact decimal type; ..) has no form on sqlite |
| `schema_array_sqlite` | ..: the column `tags`: an array type (use Sql.JsonOf(List(a))) has no form on sqlite |
| `schema_json_no_json1` | ..: a Sql.JsonOf column (its CHECK calls json_valid) needs the capability `json1`, which this sqlite database type does not declare |
| `schema_timestamptz_sqlite` | ..: the column `at`: the type Postgres.Timestamptz has no column type: neither the dialect nor a plugin of this database maps it |
| `schema_fk_forward` | schema refused: the table `posts` references `users`, which the list defines later; list `users` before `posts` |
| `schema_fk_not_unique` | schema refused: the table `posts` references `name` of `users`, which is not its primary key or a unique key; add `unique` to `users`'s definition |
| `schema_check_unmapped` | translation refused, at `i.n // 2`: `Num.I64.div_trunc_by` has no SQL form |
| `schema_capture` | reified function captures a value (the compiler's report; F-3.7) |

## 4. Build budget

`scripts/build_budget.sh` at the end of Phase 3 (cold, one build at a time, each capped at 16 GB; the machine was busy, load 17 to 18):

| Build | Limit | Phase 3 | Phase 2 (09 §7) |
| --- | --- | --- | --- |
| 400 static queries, `--opt=speed` | 30 s, 4 GB | **8.3 s**, 1.44 GB, binary 557 KB, no renderer marker | 7.45 s, 1.42 GB, 557 KB |
| 400 dynamic queries, `--opt=speed` (the prototype) | 150 s, 4 GB | 80.0 s, 1.64 GB | 83.1 s |
| 400 dynamic queries, `--opt=dev` (the prototype) | 15 s, 8 GB | 7.0 s, 0.96 GB | 6.3 s |
| One statement rendered at run time (`runtime_one`) | 30 s, 4 GB | 8.2 s, 0.38 GB, binary 811 KB | 8.55 s, 0.42 GB |

The static binary is the same size as in Phase 2: the definitions, `Schema` and the column types are not linked into a program that does not use them. The run-time-reachable code that changed is the renderer's column `CHECK` (`Dialect.column_check`, `natural_range`) and SQLite's `strict_column`: matches and integer comparisons, no `==` on AST values, no function arguments in recursive walks (08 §7). `Schema` and the `Def` clauses run where a definition is evaluated, at compile time.

## 5. What remains

- F-3.10: presence by primary key, `TransformContext.tables`, `default_sql`, generated columns, renames.
- The `Dec` storage choices and the constructors and decoders of the column types (Phase 4).
- `Sql.check` and the migration files (Phase 8).

## 6. Open questions for the user

1. **`Sql.JsonOf(a)` instead of 05's `Sql.Json(a)`** (F-3.4). The compiler warns that a type named `Json` in `Sql` shadows the builtin, and warnings stop builds. Alternatives: keep `JsonOf`; `Sql.Jsonb(a)` (but SQLite stores text); put it in its own module (`SqlJson.Json(a)`, if a module-level type escapes the warning; untried).
2. **The column types have no constructors** (F-3.4). `Sql.Date`, `Time`, `Timestamp`, `Uuid`, `JsonOf` and `Postgres.Timestamptz` are opaque types that only name columns until Phase 4 chooses their representation and decoders. Is it acceptable to ship them this way in Phase 3, or should they wait for Phase 4 (then a row with a date column cannot be defined until then)?
3. **`primary_key` is a clause 05 does not show** (F-3.2). It is needed for a table without an identity (a join table), and later for presence tests by key.
4. **A foreign key must reference a table listed earlier** (F-3.5), rather than the package ordering the tables by their references.
5. **Column order is field-name order** (F-3.2), as `Code.Ty` gives a record; the identity is not moved first.
