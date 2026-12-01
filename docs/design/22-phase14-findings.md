# Phase 14 findings: after the 0.0.1 pre-release

Phase 14 builds follow-up items of 05 §15 Later after the 0.0.1 pre-release. Wave 1 (§1 to §5) built items 1, 2, 3, 4, 6 and 9 in four worktrees (agents A to D), merged into `main` (`f414b93`, `5389aa0`, `57a1b38`, `26e7f35`). §6 is the developer-experience review (agent E) and the user's decision on it. Wave 2 (§7 to §12) built G1 to G9 of that review in five worktrees (agents F to J), merged into `main` (`885bbcc`, `546f7f4`, `025e048`, `247203b`, `27be223`). §13 is the new work. Decisions: 03 R202 to R223 (wave 1), R230 to R279 (wave 2).

## 1. PostgreSQL driver: constraint names, statement timeout, cancel (items 1 and 9)

Agent A, commits `000c03a`, `3703aad`; decisions R202 to R209.

### 1.1 What was built

| Part | Where |
| --- | --- |
| `Login.statement_timeout ?: U64` (ms), a StartupMessage parameter (absent or 0: nothing sent) | `postgres-wire/src/PgWire.roc` |
| `PgWire.Key { process, secret }`, `PgWire.Started { status, key }`, `startup_with_key!` (`startup!` keeps its type), `cancel!(other_stream, key)`, `cancel_request(key)`; `decode('K')` gives `BackendKey(Key)` (was ignored) | `postgres-wire/src/PgWire.roc`; the README's "Cancel and timeout" row and Timeouts section |
| `Config.statement_timeout ?:`; `start!` returns the `PgWire.Key`; 57014 is `Timeout("<message> (SQLSTATE 57014)")`; ` (constraint "<n>")` appended when the message does not quote the `n` name | `adapters/postgres/PgSession.roc` |
| 23505 is `Unique({ constraint: last_quoted(message) })` | `src/Dialect.roc` (`postgres_classify`, `last_quoted`, four expects) |
| `PgCli.Config`: `statement_timeout ?:`, `cancel_after ?: U64` (default 120,000 ms); on `TcpErr(TimedOut)` a cancel on a second connection and one more read of 10 s | `adapters/basic-cli/PgCli.roc` |
| `PgServer`: on `TcpReadErr(TimedOut)` (the platform's fixed 30 s) a cancel on a second stream and one more read of 30 s | `adapters/basic-webserver/PgServer.roc` |
| The guide: "Statement timeouts and cancel requests" (snippet `connect_cli.roc#postgres_timeout`); the `Unique` row names the engines that give a name, a `Timeout` row | `docs/guide/postgres.md`, `docs/guide/errors.md` |
| The shop answers "the email is taken" and "the barcode is taken" (R208); exact bodies checked | `examples/shop/server.roc`, `tests/shop_http.py` |

### 1.2 Facts

F-14a.1. The local PostgreSQL 15 (alpine) has no translated messages, so the path where `PgSession` appends the name to a message that does not quote it (R202 (2)) is covered by expects only (`PgSession.failure` with a German message; `last_quoted` on `»k« (constraint "k")`).

F-14a.2. basic-webserver 0.22.0: after a 30 s read timeout a second read on the same stream still gets the answer. Probe: `pg_sleep(45)` through `PgServer` is `Timeout` (57014) after 30 s, and then `SELECT 7` on the same session works. This is what R206 rests on for `PgServer`. It is not in CI: the case takes over 30 s.

F-14a.3. A variable with no annotation cannot be passed where a record with optional fields is expected: the compiler says "missing these fields: allow, statement_timeout". Annotate it (`config : PgCli.Config`); the guide's snippet does.

F-14a.4. A violation of a unique index (`unique_index`, R192) names the index in `n` and in the message, so `Unique({ constraint })` gives the index name, as for a constraint.

F-14a.5. `scripts/all_tests.sh` takes over 600 s, and `scripts/e2e.sh` alone over 600 s (also F-14b.3, F-14c.4, F-14d.7; §4).

### 1.3 Tests

| Test | Result |
| --- | --- |
| `postgres-wire` `test.sh` | 35 expects pass (the `'K'` decode, the CancelRequest bytes, the startup parameter among them) |
| `engines.sh` | 26 checks, 0 failed |
| `pg_driver.sh` | 29 checks, 0 failed (`statement_timeout` and `cancel_after` each end `pg_sleep(5)` with `Timeout`); the differential suite through the driver 217 of 217 |
| `scripts/ci_local.sh`, postgres-15 steps | All exit 0 (the shop's HTTP checks with the new bodies) |
| Revert checks | 5 |

## 2. `Str.contains` (item 2)

Agent B, commits `7a9a394`, `480b8e5`, `b461999`, `290b71e`; decisions R210, R211.

### 2.1 What was built

| Part | Where |
| --- | --- |
| The form `StrContains`, translated `0 < strpos(s, p)`, both operands `required` | `src/Builtins.roc`, `src/Translate.roc` |
| `strpos` as `instr` (SQLite), `INSTR` (MySQL), `(CASE WHEN DATALENGTH(p) = 0 THEN 1 ELSE CHARINDEX(p, s) END)` (SQL Server); PostgreSQL and DuckDB keep `strpos` | `src/Sqlite.roc`, `src/Mysql.roc`, `src/Mssql.roc` |
| `map_ok` on a nullable value: `CASE WHEN NOT (x IS NULL) THEN f(x) END` (R211) | `src/Translate.roc` |
| The guide: "Functions in lambdas" (every mapped function, the refused ones, unwrapping a nullable value, the text comparison rules); the SQL Server trailing-space row | `docs/guide/queries.md`, `docs/guide/mssql.md` |
| The tasks example filters titles with `contains` (`--title TEXT`) | `examples/tasks/Tasks.roc` |

`ends_with` was already mapped; 21 F-13b.4 is closed.

### 2.2 Facts

F-14b.1. `map_ok(|_| 5)` on an absent value gave 5: the translation applied the function to `NULL` and kept a constant. On SQL Server a predicate under `map_ok` is a `BIT` with `ELSE 0` (R114), which turned `NULL` into 0. Both differ from Roc, where absent stays absent; R211 fixes both.

F-14b.2. SQL Server's `CHARINDEX` gives 0 for an empty needle (Roc's `contains` is true), and with the BIN2 collation it counts trailing spaces: `contains` matches Roc's answer there, where `starts_with` and `ends_with` keep R129's exception. `p = ''` is true for `' '` on SQL Server, so the guard tests `DATALENGTH(p) = 0`.

F-14b.3. `scripts/all_tests.sh` takes over 600 s (F-14a.5).

F-14b.4. The MySQL and SQL Server relays read their password files from the checkout's `.tmp/`; a worktree needs a copy.

F-14b.5. `scripts/pg15_local.sh` named its systemd unit without the port, so two servers on different ports collided; the unit name now has `PG_PORT`.

### 2.3 Tests

| Engine | Differential checks | Failed |
| --- | ---: | ---: |
| PostgreSQL 15 | 236 | 0 |
| DuckDB 2.0.1 | 232 | 0 |
| SQLite 3.46.1 | 228 | 0 |
| SQLite 3.37.2 | 228 | 0 |
| MySQL 8.4 | 222 | 0 |
| SQL Server 2022 | 219 | 0 |

Revert checks: 4.

## 3. R188's case and the types table (items 3 and 4)

Agent C, commits `0b42cf2`, `342014f`; decisions R215 to R218.

| Part | Where |
| --- | --- |
| `mssql_upsert_rendered_shapes` with its control (R216: a top-level annotated list); revert check done | `tests/must-not-compile/`, `tests/must-compile/` |
| A row under "Refused translations"; a row on the SQL Server page | `docs/guide/errors.md`, `docs/guide/mssql.md` |
| One five-dialect table of every type `Schema.scalar` maps, the binary collation note, the refused types, "What differs between dialects" (R217); list columns with a limited claim (R218) | `docs/guide/types.md` |

F-14c.1. A rendered SQL Server upsert whose rows leave out different fields is refused by `merge`'s shape check, the only build-time refusal of that path; the new case is its catalogue entry.

F-14c.2. The refusal of a list of `I8`, `U8`, `I16`, `U16`, `I32` or `U32` suggested a list of `I16` or `I32`, which it also refuses. Fixed by the coordinator in `9fe65bf`: it names `I64` (`src/Schema.roc`).

F-14c.3. List columns (`T[]` on PostgreSQL and DuckDB) are never read back by any suite, and the generic `Decode` handles only `List(U8)` (from bytes). The types page claims only the column type and the refusals (R218); reading a list column back is a follow-up (05 §15 Later).

F-14c.4. `scripts/all_tests.sh` takes over 600 s (F-14a.5).

The ranges in the table were checked on MySQL 8.4.13, SQL Server 2022 CU28 and DuckDB 2.0.1. `src/` is unchanged by this item (the F-14c.2 text is the coordinator's), so it has no budget row.

## 4. `verify!` compares defaults and checks (item 6)

Agent D, commits `70ff8c4`, `abf3fb7`; decisions R220 to R223.

### 4.1 What was built

| Part | Where |
| --- | --- |
| The canonical form of a default or `CHECK` text (R220), `Err(Unread)` for anything else | `src/Canon.roc` (new, internal) |
| `LiveTable` columns `default : Str`, tables `checks : List(LiveCheck { name, text })`; the five catalogs read them (MySQL's expression defaults through `mysql_text`, R223) | `src/Dialect.roc`, the five dialect modules |
| `Drift`: `DefaultChanged`, `CheckChanged`, `CheckMissing`, `ExtraCheck` (with columns), `NotCompared` (R221, R222) | `src/Migrate.roc` |
| `Sql.kept_drift` returns `{ kept, not_compared, other }` (public change; the tools, examples and docs updated); an `ExtraCheck` on a kept column counts as kept (R76) | `src/Sql.roc` |
| e2e `exprs!` on every engine; the guide | `tests/e2e/`, `docs/guide/` |

### 4.2 Facts

F-14d.1. PostgreSQL stores `'Reader'::text`, `'-100'::integer`, `= ANY (ARRAY[..])` for `IN`, `BETWEEN` as `>= AND <=`, and `TRUE` as `true`.

F-14d.2. SQLite's `dflt_value` has no parentheses; checks exist only in the `CREATE TABLE` text, and column checks have no name (3.37.2 as 3.46).

F-14d.3. DuckDB 2.0.1 renames every check after its column, and stores `LIKE` as `~~`.

F-14d.4. MySQL escapes `COLUMN_DEFAULT` and `CHECK_CLAUSE` once more; stores `NOT (a = b)` as `<>` and `-128` as `-(128)`; a literal default is bare, with no `DEFAULT_GENERATED`.

F-14d.5. SQL Server stores `IN` as a reversed `OR` chain, literals in parentheses and with their collation, `4294967295` as `4294967295.`, and `0.5E0` as `5.0000000000000000e-001`.

F-14d.6. No migration sequence of any suite gives false drift on any engine.

F-14d.7. `scripts/e2e.sh` takes over 600 s (F-14a.5).

### 4.3 Tests

| Test | Result |
| --- | --- |
| Expects | 42 in `src/Canon.roc` (the forms of F-14d.1 to F-14d.5 against the rendered text), 5 `Migrate` drift, 3 `kept_drift` |
| e2e `exprs!` | SQLite (platform 139, 3.37.2 139, system 139), PostgreSQL 101, DuckDB 71, MySQL 73, SQL Server 102 checks, 0 failed |
| Revert check | Done |

## 5. Budget and the test drivers

Each agent measured `scripts/build_budget.sh` on its own tree (seconds; limits of 05 §14.3). No run on the merged `main` yet; wave 2 measures it.

| Row | Limit | A | B | D |
| --- | --- | ---: | ---: | ---: |
| `static_speed` | 30 s | 19.5 | 15.6 | 12.3 |
| `dynamic_speed` | 150 s | 91.8 | 71.6 | 69.4 |
| `dynamic_dev` | 20 s | 12.5 | 10.3 | 9.5 |
| `runtime_one` | 30 s | 17.5 | 15.8 | 14.2 |

Every row passes. The trees were measured at different times, with other agents' builds running, so the columns are not compared with each other. Agent C did not change `src/`.

The coordinator's `9fe65bf`: `scripts/all_tests.sh` runs named parts (`PARTS="core apps mnc drivers e2e e2e-server docs"`) and `scripts/e2e.sh` named parts (`E2E_PARTS="cli server"`), so each part fits one 600 s job (F-14a.5); with neither set, both run everything, as CI does.

## 6. The developer-experience review (agent E)

Agent E wrote the 16 app tasks of its brief in squealbee 0.0.1 and in roc-reify-surrealdb 0.0.7, and checked the squealbee side with 16 `roc check` probes. It found 16 holes; most were in neither 05 §15 Later nor 03.

The user's decision (2026-12-01): G1 to G9 are built before the full 0.0.1 release (wave 2: agent F G3 and G8, G G1, H G2, I G4, G5 and G6, J G7 and G9; decisions R230 to R279). G10 to G16 are follow-ups in 05 §15 Later, not built now.

| # | Severity | Hole | Status |
| --- | --- | --- | --- |
| G1 | major | No raw-SQL escape hatch with a typed result; 05 §2.2 and §3.13 promise `Sql.Unchecked`, and the AST has no raw-text node | Built (§8; R240 to R245). `Sql.Unchecked.expr` is Later (R245) |
| G2 | major | Related rows as a nested list (a post with its comments) take two statements and a group-by in Roc | Built (§9; R250 to R254). Dates, `Dec`, bytes and a list in a list are Later (R251) |
| G3 | major | No one-row or scalar result: a count is `List(U64)`, a find by id `List(row)`, and every handler matches `Ok([x])` | Built (§7; R230 to R232). `ready_value` on `Dynamic` and `returning_one` on `update` and `delete` are Later |
| G4 | medium | No database clock: no lambda can say `now()`, and no `default` can be `CURRENT_TIMESTAMP` | Built (§10; R260 to R265). A `Timestamptz` default is struck (R262) |
| G5 | medium | A reusable query fragment cannot take a run-time value | Documented, no fragment type (§10; R269). The fragment type needs a compiler change (Later) |
| G6 | medium | 05 §3.13 names API that `src/` does not have: `ready_one`, `Postgres.ilike`, `checked`, `Clause.all_of`, `Clause.negated` | Built (§10; R266 to R268) |
| G7 | medium | A unique violation does not say which field; the app matches dialect-specific constraint names (R208) | Built (§11; R270 to R273) |
| G8 | medium | `.map_err(\|e\| Db(e))?` on every `tx.run!` and in every `main!` | Built (§7; R233), a deliberate API break |
| G9 | medium | The migration tool is copied into each app (213 to 227 lines), and each new file needs two edits of `Migrations.roc` | Built (§11; R274 to R279) |
| G10 | medium (production) | No logging, tracing or `EXPLAIN` hook (proposal `Dialect.traced(driver, log!)`, S) | Follow-up: 05 §15 Later |
| G11 | medium | No testing guide and no throwaway-database helper (docs S, helper M) | Follow-up: 05 §15 Later |
| G12 | minor | Connection config from the environment is read by hand, duplicated in each app (S) | Follow-up: 05 §15 Later |
| G13 | minor | A 503 is found by matching the error text `CapacityExhausted` (a structured tag, S) | Follow-up: 05 §15 Later |
| G14 | minor | The plugins in `external/` are in no bundle (S) | Follow-up: 05 §15 Later |
| G15 | minor to medium | No typed keys: `p.author == c.id` against the wrong table compiles (`Sql.Key(row)`, M) | Follow-up: 05 §15 Later |
| G16 | minor | No keyset-pagination recipe; `ready_paged` is `OFFSET` and `COUNT(*)` (S) | Follow-up: 05 §15 Later |

## 7. One-row results and tagged transaction errors (G3, G8)

Agent F, commits `46cc6d6`, `6a619e3`, `5bd034e`, `6979088`; merged in `546f7f4`; decisions R230 to R233.

### 7.1 What was built

| Part | Where |
| --- | --- |
| `ready_one()` on `Query`, `Selected`, `Compound`, `Locked` and `Dynamic`: `Prepared(db, Try(row, [NotFound]))`, `LIMIT 1` unless the chain has a `limit` (on `Dynamic` a placeholder) (R230) | `src/Sql.roc` |
| `ready_value()` on `Selected`, accepted only right after `totals` (R232) | `src/Sql.roc` |
| `returning_one(f)` on `Insert`: `Sql.ReturningOne(db, out)`, whose `.ready()` gives `Prepared(db, out)`; refused for writes of other than one row (R231) | `src/Sql.roc` |
| The readers `read_head`, `read_value`, `read_returned_one`, `dyn_ready_one`: top-level, with no captures (R201) | `src/Sql.roc` |
| `Tx.run! : Tx(db), Prepared(db, out) => Try(out, [Db(Sql.Error)])` (R233); `Conn.run!` unchanged; about 130 `.map_err(\|e\| Db(e))` removed | `src/Sql.roc`, tests, examples, guide |
| The examples use `ready_one`, `returning_one` and `ready_value` | `examples/shop/Shop.roc`, `examples/tasks/Tasks.roc` |
| The guide: "One row, one value" in queries, `returning_one` in writes, the tagged error in transactions; 7 catalogue rows and a paragraph on the p9 message | `docs/guide/queries.md`, `writes.md`, `transactions.md`, `errors.md` |
| Must-not-compile cases, each with a control: `ready_value_select`, `ready_value_having`, `returning_one_many`, `returning_one_from`, `returning_one_ignore`, `mysql_returning_one`, `map_capture_one_row`, `tx_run_tagged_twice` | `tests/must-not-compile/`, `tests/must-compile/` |

`|id| Sql.from(posts).filter(|p| p.id == id).ready_one()` compiles, where the same chain with `.ready().map(|rows| ..)` is refused with `cannot bind this captured value` and a caret on the `filter` lambda (the review's probe p9; case `map_capture_one_row`). A clearer compiler message is a fork follow-up (05 §15 Later); `errors.md` explains the message today.

### 7.2 Facts

F-14f.1. The fork compiler `088b758` crashed with `SIGSEGV` in `post-check boxy_lowering` on `roc build` when `read_head` matched `Ok([first, ..])`, for a PostgreSQL chain whose lambda captures. SQLite, a chain with no capture, and `roc check`, `roc run` and `roc test` were fine. `read_head` now uses `Decode.rows` and `first()`; `scripts/examples.sh postgres` guards it.

F-14f.2. After R233 an old comparison such as `== Ok(Err(Server(..)))` still type-checks, since the union is open, but no longer matches when it runs: 4 e2e checks failed this way and were fixed. A body that still tags a second time is a type error (`Db([Db(Sql.Error), ..f])`).

F-14f.3. On SQL Server an upsert with `returning_one` is refused when the insert type has a `?:` field: the existing `MERGE` limit (R188), not a new one.

F-14f.4. `scripts/e2e.sh mysql` was killed at 600 s while it built `tests/e2e/cli.roc` (the build alone took 7 min 8 s); `e2e.sh postgres` took 596 s, `duckdb` 484 to 550 s, and the `e2e` part of `all_tests.sh` 543 s. Engine e2e needs a separate build and run; the coordinator's `ad4e585` (§12).

F-14f.5. The worktree's base lacked the newer scripts of `main`.

### 7.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh`, every part | Pass; must-not-compile 207 cases, 0 failed |
| Golden and differential | Runner golden +19 lines; differential +40 lines: PostgreSQL 225, SQLite 217 (two builds), DuckDB 221, MySQL 211, SQL Server 208, 0 failed |
| Writes | PostgreSQL 51, SQLite 48, DuckDB 48, MySQL 28, SQL Server 42 |
| Transactions e2e | Every engine passes |
| Shop over HTTP | 27 checks |
| Revert checks | 5 |

## 8. Raw SQL: `Sql.Unchecked` (G1)

Agent G, commits `1cfff61`, `e572f6d`; merged in `885bbcc`; decisions R240 to R245.

### 8.1 What was built

| Part | Where |
| --- | --- |
| `Sql.Unchecked.query(raw) : Prepared(Sql.Db(d, c), List(row))` (read by `read_list`), `Sql.Unchecked.execute(raw) : Prepared(Sql.Db(d, c), Sql.Written)` (read by `read_written_of`) | `src/Sql.roc` |
| `Piece : [Text(Str), Value(Dialect.Param)]`; the opaque `Raw` from a string literal (`from_quote`, `from_interpolation`), `Raw.to_pieces`, `Sql.Unchecked.pieces(list)` | `src/Sql.roc` |
| Placeholders per dialect: `$n` (PostgreSQL, DuckDB), `?n` (SQLite), `?` (MySQL), `@pn` (SQL Server); no casts (R240) | `src/Sql.roc` |
| Expects on the five dialects; `tests/e2e/Raw.roc`, run from `tests/e2e/cli.roc` in every mode | `tests/types/unchecked.roc`, `tests/e2e/` |
| Must-not-compile `unchecked_text_value`, `unchecked_str_statement`, each with a control | `tests/must-not-compile/`, `tests/must-compile/` |
| The guide: "Raw SQL: `Sql.Unchecked`"; two type-error rows and a run-time `Decode` row; the README's guide table | `docs/guide/queries.md`, `errors.md`, `README.md` |

### 8.2 Facts

F-14g.1. String interpolation works for a type of the package's own: `from_interpolation : List(Str) -> Try((Iter(v) -> T), [InvalidInterpolation(Str)])`. With `List(v)` in place of `Iter(v)` the compiler refuses it ("I need … `Iter(_item) -> U.Stmt`"). A `Str` in `${..}` is `type mismatch` (`Str` against `Dialect.Param`).

F-14g.2. The literal's type comes from the argument (`Sql.Unchecked.query("..")`); no annotation is needed.

F-14g.3. Eight checks on all five engines: create; an insert with a quote and a `NULL` (affected 2); a nullable column; an update and a read in a `transaction!`; a rollback on failure; two `Decode` errors; a drop.

F-14g.4. The `Decode` error text is the same on all five engines: `expected: "an integer (I64)", found: "the text \"O'Brien\""`; a missing column `expected: "a value", found: "NULL or no column"`.

F-14g.5. PostgreSQL types an untyped `$1` in a `SELECT` list as text; the guide says to cast (R240).

### 8.3 Tests

`all_tests.sh`, 7 parts, pass (must-not-compile 197 cases); the 8 checks of F-14g.3 pass on all five engines; 3 revert checks.

## 9. Related rows as a nested list (G2)

Agent H, commits `e6e3393`, `30d3ad4`, `317ab2e`, `40edf26`, `59a876f`, `4dc6098` (rebased on `ad4e585`); merged in `27be223` after F, J and I (conflicts in `Dialect.roc`, `all_tests.sh`, `e2e.sh`, the queries table and the differential cases and golden: both sides kept); decisions R250 to R254.

### 9.1 What was built

| Part | Where |
| --- | --- |
| `select_with(\|s, (p, a)\| { .., comments: comments.rows(s).keep_if(\|c\| c.post == p.id).sort_by(\|c\| c.id).map(\|c\| {..}) })`: one statement, a correlated JSON-array subquery per row, decoded into `List(record)` (R250) | `src/Translate.roc` |
| The translator: a list value gets an `order`; `SortBy(Asc \| Desc)` for `List.sort_by` and `sort_by_reversed` (R252); `outputs_at` of `ListOf(item)` through `nested_list` and `element_ok` gives `Call({ name: "json_list", args: [Scalar(Select(..))] })` | `src/Translate.roc` |
| The renderer: public `Dialect.json_list(r, q, form)`; the order keys as hidden `__oN` columns of the derived table `<alias>j`; the five forms of R250; a new `Mssql.value` arm keeps the inner `ORDER BY` | `src/Dialect.roc`, `src/Mssql.roc` |
| The decoder: `nullable_columns` marks `<name>[json]` and the element's nullable fields `<name>[].`; `State` gains `rows` and `saved`; `parse_list_start` and `parse_list_next`; a small JSON parser (every escape, `\u` surrogates, integers, floats with exponents, `true`, `false`, `null`, nested objects flattened to dotted keys) | `src/Decode.roc` |
| `Sql.group_children(parents, parent_key, children, child_key)` (R254) | `src/Sql.roc` |
| The guide: "Related rows as a list" (snippets `#nested`, `#two_queries`), table rows; 6 catalogue rows | `docs/guide/queries.md`, `errors.md` |
| The shop: `Shop.orders_of` returns `lines`; `tests/shop_http.py` checks them in order | `examples/shop/`, `tests/shop_http.py` |
| e2e: `tests/e2e/nested.roc` and `Nested.roc` through the DuckDB, MySQL and SQL Server relays; PostgreSQL through the shop | `tests/e2e/` |

### 9.2 Facts

F-14h.1. MySQL 8.4 ignores the `ORDER BY` of a derived table that feeds `JSON_ARRAYAGG`: the rows came back by primary key when `DESC` was asked. The window form (`OVER (ORDER BY .. ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)`) keeps the order.

F-14h.2. DuckDB 2.0.1's `json_group_array` is a macro: `Function "json_group_array" is a Macro Function. "DISTINCT", "FILTER", and "ORDER BY" are only applicable to window and aggregate functions.` `to_json(list(.. ORDER BY ..))` works.

F-14h.3. SQL Server 2022's `FOR JSON PATH` nests dotted aliases, writes floats as `1.500000000000000e+000`, escapes `/` as `\/`, writes `bit` as `true`/`false`, and drops `NULL`s unless `INCLUDE_NULL_VALUES`. SQL Server 2022 has no `JSON_ARRAYAGG`.

F-14h.4. `1e20` is spelled `1e+20` (PostgreSQL), `100000000000000000000.0` (DuckDB), `1.0e+20` (SQLite) and `1e20` (MySQL); booleans are `0`/`1` on SQLite and MySQL. `F64.from_str` parses every spelling.

F-14h.5. The checks written as a generic effectful `run_all!` in `tests/e2e/cli.roc` pushed that app's build past 600 s (`main`'s took 397 s): statements built inside an effectful function put the translator into the program. As top-level constants in an app of their own (`tests/e2e/nested.roc`) the build takes 18 s.

F-14h.6. `main`'s `Sql.roc` failed `roc fmt --check` on `read_head`'s annotation (fixed by the coordinator, §12).

F-14h.7. The `e2e` part of `all_tests.sh` ran 599 s on the rebased tree.

F-14h.8. A nested-list column that is `NULL` reports as any required column does (`expected: "a value", found: "NULL or no column"`); the SQL never gives `NULL` (R250). An element's decode error names the column, not the path inside the list (05 §15 Later).

Not refused yet: `union` or `intersect` of results that hold a nested list on PostgreSQL, where `json` has no equality (`union_all` works); a follow-up. The count of `ready_paged` carries the JSON subquery: correct, but it costs work.

### 9.3 Tests and budget

| Test | Result |
| --- | --- |
| Differential | +30 golden lines (6 cases on 5 dialects): PostgreSQL 6/6, SQLite 3.46 with `json1` 6/6, SQLite 3.37.2 refused as intended, DuckDB 6/6, MySQL 6/6, SQL Server 6/6; `differential.py` compares JSON cells canonically; the fixture gains a `notes` table |
| Revert | 3 mutated PostgreSQL statements, each `FAIL` |
| Decode expects | 374 of 374 |
| Must-not-compile | `nested_list_in_list`, `_bytes`, `_dec`, `_date`, `_group`, `_json1`, each with a control (205 cases, 0 failed) |
| Relays and shop | 2/2 on each relay; the shop on PostgreSQL passes with `lines` |
| `all_tests.sh` | Every part passes (`e2e` 599 s) |

Budget: `static_speed` 15.1 s (section bytes 840,222 to 861,934, +2.6%), `runtime_one` 14.3 s (+3.8%), `dynamic_dev` 10.2 s (bytes unchanged), `dynamic_speed` 84.3 s (2,832,286 to 3,192,294 bytes, **+12.7%**, likely the larger decode `State` and the JSON parser in each instance; worth a look, 05 §15 Later). The static binary has no renderer markers.

## 10. Database clock, reusable pieces, clauses and text search (G4, G5, G6)

Agent I, commits `34c90bd`, `d20d453`, `0654999`, `39a8dc0` (a merge of `main`: `main`'s `Str.contains` kept, its own copy dropped), `9c9285a`, `0618c67`, `88d637b`; merged in `247203b`; decisions R260 to R269.

### 10.1 What was built

| Part | Where |
| --- | --- |
| `Sql.now(s)` with the scope witness (R260); `Sql.update_with` (R261); renders: PostgreSQL `(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')`, SQLite `strftime('%Y-%m-%dT%H:%M:%f000Z', 'now')`, DuckDB `CAST(now() AT TIME ZONE 'UTC' AS TIMESTAMP)`, MySQL `UTC_TIMESTAMP(6)`, SQL Server `SYSUTCDATETIME()` (R263, R264) | `src/Sql.roc`, `src/Builtins.roc`, the dialect modules |
| `Postgres.now_tz(s)` (PostgreSQL, DuckDB), `Postgres.ilike(s, text, pattern)`, `Postgres.like_escaped` (R267) | `src/Postgres.roc` |
| `Def.default_now(\|r\| r.col)` for `Sql.Timestamp` in DDL, snapshot and plans; SQLite rebuild (`Migrate.constant_default`), DuckDB copy (R262, R265) | `src/Sql.roc`, `src/Schema.roc`, `src/Migrate.roc` |
| `verify!` reads every clock spelling as one default (`Migrate.is_clock`, `clock_forms`) | `src/Migrate.roc` |
| `with_ascii_lowercased`, `with_ascii_uppercased`, `caseless_ascii_equals` through `translate` or nested `REPLACE` (R266) | `src/Builtins.roc`, `src/Translate.roc`, `src/Dialect.roc` |
| `Sql.Clause.all_of`, `Sql.Clause.negated`, `Prepared.checked` (R268) | `src/Sql.roc` |
| `SoftDelete` writes the dialect's UTC clock (F-14i.6) | `external/src/` |
| The guide: "The database clock", "Text search", "Reusable pieces", the combinators, `checked`; 3 catalogue rows | `docs/guide/queries.md`, `errors.md`, `migrations.md` |
| Must-not-compile `ilike_sqlite`, `default_now_not_timestamp`, `fragment_capture`, each with a control | `tests/must-not-compile/`, `tests/must-compile/` |

G5 has no fragment type (R269): the guide's "Reusable pieces" shows a row function (`visible_to : Post, I64 -> Bool`) called inside each lambda.

### 10.2 Facts

F-14i.1. DuckDB 2.0.1: `ADD COLUMN .. TIMESTAMP NOT NULL DEFAULT (<clock>)` on a table with a key fails with `TransactionContext Error: Cannot create index with outstanding updates`; the plan copies the table (R265).

F-14i.2. SQLite: `Cannot add a column with non-constant default`; the plan rebuilds the table (R265).

F-14i.3. The translator reads locals computed from captures as part of the lambda: `pattern = "%${Postgres.like_escaped(q)}%"` inside the statement function gives `translation refused` with `` `Str.replace_each` has no SQL form ``. Build the pattern in the caller; the guide says so.

F-14i.4. A fragment that captures is refused: `mine = |q, id| q.filter(|p| by_author(id, p))` gives `reified function captures a value` / `The chain ends in a value of type Sql.Query(Pg, Post), which is neither.` / `It reads, from around itself: id`. The curried form gives `cannot reify this function` … `no body stands behind this name`. A real fragment needs the compiler: a `Query` that carries binds, or the binding of the captures of a fragment called inside a `Code.Bound` chain (05 §15 Later).

F-14i.5. PostgreSQL's `LOCALTIMESTAMP` follows the session's zone (Pacific/Kiritimati gave 14:44 where UTC was 00:44); DuckDB's `CAST` form stays UTC under Asia/Tokyo; SQLite's `CURRENT_TIMESTAMP` (a space, no fraction) does not decode as `Sql.Timestamp`.

F-14i.6. The `SoftDelete` plugin wrote `CURRENT_TIMESTAMP` into a `Sql.Timestamp` column: the session's zone on PostgreSQL, undecodable text on SQLite. It now writes the dialect's UTC clock; 4 golden lines changed; the plugin cases pass (SQLite 17, PostgreSQL 12, 0 failed).

F-14i.7. `Canon` (R220) cannot read the clock texts the engines store; without `is_clock` they were `NotCompared` on PostgreSQL.

F-14i.8. The first e2e `verify!` shapes addition tested nothing: `shape_drift` filtered it out by name. Fixed in `88d637b`, with a revert check.

F-14i.9. A `type mismatch` report of the must-not-compile harness prints empty type lines; the `.expected` files match the header lines.

F-14i.10. A SQL Server test lock was queued over 40 minutes behind an agent that held it while it waited for a medium job slot: a lock taken before the slot is held while waiting (§13).

Not done: a dynamic clock case in the differential suite (`Selected` has no `clause_with`, and rows with dates are not JSON-encodable there).

### 10.3 Tests and budget

| Test | Result |
| --- | --- |
| Differential (before the merge) | PostgreSQL 15.18 240, SQLite 228, DuckDB 233, MySQL 222, SQL Server 219, 0 failed; golden +70 lines |
| Schema `default_now_migrated` | PostgreSQL 34, SQLite 31, DuckDB 30, MySQL 33, SQL Server 32, 0 failed; `schema.jsonl` +5, `migrate_plans.txt` +64 |
| e2e `verify!` shapes with a clock | All five engines |
| Expects | internal 362, differential 432, migrate 411, writes 422, queries snippet 199 |
| `all_tests.sh` | All 7 parts (`e2e` 497 s) |
| Revert checks | `constant_default`, the added clock column, `translate` to `lower`/`upper` (4 MySQL cases), `is_clock` |

## 11. Which key a unique error names, and the migration tool as a library (G7, G9)

Agent J, commits `6da1172`, `70f859c`, `0b49187`, `87e0863` (a merge of `main`), `dde85a4`, `9c633e6`; merged in `025e048` (the coordinator added the uniques app to `e2e.sh`'s build-once split, and its PostgreSQL run under `E2E_PG_PARTS` `cli`); decisions R270 to R279.

### 11.1 What was built

| Part | Where |
| --- | --- |
| `Sql.unique_columns(schema, err) : Try({ table, columns }, [NotUnique, Unnamed, NotInSchema(Str)])`, through `Schema.unique_key` (R270, R272, R273) | `src/Sql.roc`, `src/Schema.roc` |
| MySQL's `key_name` keeps `users.PRIMARY` (R271); `Dialect.ServerError`'s doc | `src/Mysql.roc`, `src/Dialect.roc` |
| The shop's 409 mapping by `(table, columns)` through the schema, with an expect in SQLite's form (replaces R208's names) | `examples/shop/server.roc` |
| `tests/e2e/uniques.roc`, an app of its own: unique keys on five engines | `tests/e2e/`, `scripts/e2e.sh` |
| `MigrateCli.main!(args, { folder, module_file, schema, snapshot, files, connect! })`, exported by the basic-cli package: `plan`, `check`, `files`, `squash`, `up`, `verify` (R274 to R279) | `adapters/basic-cli/MigrateCli.roc` |
| The examples' `migrate.roc` call it (59 and 71 lines with comments, 31 and 39 of code; they were 213 to 227); `Migrations.roc` written by the tool | `examples/shop/`, `examples/tasks/` |
| The guide: "Which key a unique error is about"; "The migration tool"; the MySQL and DuckDB pages; `examples/README.md` | `docs/guide/errors.md`, `migrations.md`, `mysql.md`, `duckdb.md` |
| `scripts/snapshot_check.sh` runs the whole tool on a copy of `examples/tasks` | `scripts/snapshot_check.sh` |

### 11.2 Facts

F-14j.1. Roc cannot import a folder: `import "dir/sub" as d : Str` gives `Could not read the file dir/sub. An IO error occurred`, and a glob gives `The file dir/sub/*.sql was not found`. Hence the written module (R274).

F-14j.2. Under load, `roc build tests/e2e/cli.roc` hit 600 s four times (`` Evaluating `pg_versions`/`pg_shapes`… at compile time (593s) ``), also on `main`'s files; `PARTS=e2e` passed in 488 s when the load was lower. Hence the uniques app, which builds in 30 s.

F-14j.3. A build warning (a shadowed `named`) made `e2e.sh` exit 1.

F-14j.4. The worktree's `.cache/xdg` lacked the packages and there was no network (`DownloadFailed`); the agent linked the main checkout's cache.

F-14j.5. `roc fmt` adds a blank line before `# snippet end:` after a top-level definition; `doc_snippets` keeps it.

The report said each example `migrate.roc` is about 30 lines; the files are 59 and 71 lines, 31 and 39 without comments and blank lines.

### 11.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` parts | core 10 s, apps 34, mnc 30, drivers 10, docs 238 (with the tool's test), e2e 488, e2e-uniques 28 |
| Expects | `tests/migrate` 431 (was 403), `src/internal` 363 (356), `adapters/basic-cli` 229 |
| The uniques app | 5/5 on SQLite, PostgreSQL, MySQL 8.4.13 and SQL Server 2022; DuckDB 5/5 `Unnamed`, as intended |
| `examples.sh` | sqlite 18 checks; postgres all |
| `bundle_test.sh`, local URLs | 278 s |
| Revert checks | SQLite parsing, MySQL `PRIMARY`, `module_text`, the check's listing |

The report says the shop's expect for the 409 mapping was checked by reading only; but the `apps` part of `all_tests.sh`, which passed, runs `roc test examples/shop/server.roc`, and `examples.sh postgres` passed, so the expect and the HTTP bodies were run.

## 12. Merge, budget and the test drivers

F-14k.1 (release suite on the merged tree, 27be223). `ascii_case_out` failed on SQLite 3.37.2 only: `engine error: parser stack overflow`. Its output nested one case mapping in another (`"ÉA${p.name.with_ascii_uppercased()}".with_ascii_lowercased()`), 52 nested `replace` calls; one mapping (26) runs, and 3.46.1 runs both. Decision R280: a documented limit; the case is split into `ascii_case_out` (once, five targets) and `ascii_case_twice` (no SQLite target).

F-14k.2 (GitHub CI on the release commit 2f7e9cf; also the one PostgreSQL failure of the pre-release run). `text_order` fails on the `postgres:15` image (PostgreSQL 15.20, Debian, default locale `en_US.utf8`): expected `[2, 1, 3, 4, 5]` (bytes: `A`, `a`, `a `, ..), got `[5, 1, 3, 2, 4]`. The local server (alpine, `C` locale) gives Roc's order. Decision R281.

F-14k.3. `scripts/bundle_test.sh` part B (published URLs, a new package cache) was killed at the 600 s cap while building `tests/e2e/server_pg.roc`, after `cli.roc` and `cli pg` passed. `BUNDLE_STEPS` now splits step 3 into jobs.


The coordinator merged in the order G, F, J, I, H. Its own changes:

- `546f7f4` (F's merge): `tests/e2e/Raw.roc` (from G) dropped its `.map_err(|e| Db(e))`, which after R233 tagged the error twice.
- `ad4e585`: `scripts/e2e.sh` builds once, then runs each engine in a job of its own (F-14f.4, F-14j.2, F-14h.7: the build of `tests/e2e/cli.roc` near or over 600 s under load). `E2E_BUILD_ONLY=1 scripts/e2e.sh x` builds the cli, search, uniques and nested binaries into `.tmp/e2e/` and exits; `E2E_NO_BUILD=1` reuses them; `E2E_PG_PARTS="cli server http race"` splits the PostgreSQL run as `E2E_PARTS` splits the run without `LIBRARY` (`cli server uniques`).
- `8d29746`, `4dc6098`: `roc fmt` of `read_head`'s annotation in `src/Sql.roc` (F-14h.6).
- `d6beef8`, `59d70af`: `scripts/pg15_local.sh` no longer lets the server inherit a job slot's lock descriptor, and the server lives at most 600 s, inside the job that uses it.

Budget, each agent on its own tree (seconds; limits of 05 §14.3):

| Row | Limit | F | G | H | I | J |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `static_speed` | 30 s | 13.8 | 17.2 | 15.1 | 13.67 | 13.8 |
| `dynamic_speed` | 150 s | 65.7 | 64.5 | 84.3 | 84.4 | 60.2 |
| `dynamic_dev` | 20 s | 10.1 | 9.5 | 10.2 | 11.74 | 9.0 |
| `runtime_one` | 30 s | 13.9 | 12.3 | 14.3 | 18.64 | 13.7 |

Every row passes. As in §5, the trees were measured at different times under different loads. No run on the merged `main` yet (N-14.3).

## 13. New work

| # | Item | Where |
| --- | --- | --- |
| N-14.1 | G1 to G9 | Built (§7 to §12; R230 to R279) |
| N-14.2 | After wave 2, the 0.0.1 tag moves to the new commit as a normal release (not a pre-release); roc-postgres-wire's 0.0.1 likewise, with R203 to R205 in its notes (the decode union gained `BackendKey`). The notes name R233 (`tx.run!`) and R271 (MySQL's `<t>.PRIMARY`) as changes | 05 §15, row 14 |
| N-14.3 | The budget on the merged `main` (§5, §12); `scripts/ci_local.sh` and `scripts/bundle_test.sh` on it | Before the release |
| N-14.4 | G10 to G16 | 05 §15 Later |
| N-14.5 | Reading a list column back (`T[]`; generic `Decode` handles only `List(U8)`), with a suite that reads one (F-14c.3) | 05 §15 Later |
| N-14.6 | `PgServer`'s cancel after 30 s in CI (F-14a.2) | 05 §15 Later |
| N-14.7 | A constraint name for `ForeignKey` and `Check` errors: a payload would change public tags (R204's reason) | 05 §15 Later |
| N-14.8 | The non-English quoting path of R202 on an engine with translated messages (F-14a.1) | None (expects cover it) |
| N-14.9 | `Sql.Unchecked.expr` (R245) and a generic `Sql.Unchecked.value(a)` for column types (R243) | 05 §15 Later |
| N-14.10 | `ready_value` on `Dynamic` (R232); `returning_one` on `update` and `delete` (R231) | 05 §15 Later |
| N-14.11 | The compiler message of p9: a `map` on a prepared chain whose lambda captures is refused with a caret on the `filter` lambda (§7.1) | 05 §15 Later (fork) |
| N-14.12 | A fragment type with run-time values (F-14i.4, R269) | 05 §15 Later (fork) |
| N-14.13 | Nested lists: dates, timestamps, UUID, `Dec` and bytes as elements, a list in a list (R251); over the rows of a group (R250); a refusal of `union` and `intersect` with a nested list on PostgreSQL; the `ready_paged` count without the JSON subquery; element decode errors that name the path (F-14h.8); `dynamic_speed` +12.7% bytes (§9.3) | 05 §15 Later |
| N-14.14 | The module that `MigrateCli` writes imports the package as `sql`, fixed (R274) | 05 §15 Later |
| N-14.15 | The unique checks are not inside `tests/e2e/cli.roc` (F-14j.2); split that app (statements as top-level constants, F-14h.5) so its build stays well under 600 s (F-14f.4, F-14h.7) | 05 §15 Later |
| N-14.16 | A dynamic clock case in the differential suite (§10.2) | 05 §15 Later |
| N-14.17 | A test driver takes an engine lock only after its job slot (F-14i.10) | Scripts, when next touched |
| N-14.18 | A clock default for a `Postgres.Timestamptz` column (R262) | Not planned unless the user asks |
