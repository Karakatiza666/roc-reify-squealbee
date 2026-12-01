# Phase 14 findings: after the 0.0.1 pre-release

Phase 14 builds follow-up items of 05 §15 Later after the 0.0.1 pre-release. Wave 1 (§1 to §5) built items 1, 2, 3, 4, 6 and 9 in four worktrees (agents A to D), merged into `main` (`f414b93`, `5389aa0`, `57a1b38`, `26e7f35`). §6 is the developer-experience review (agent E) and the user's decision on it; wave 2 (G1 to G9) is in progress and gets its own sections after its merge. Decisions: 03 R202 to R223.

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
| G1 | major | No raw-SQL escape hatch with a typed result; 05 §2.2 and §3.13 promise `Sql.Unchecked`, and the AST has no raw-text node | Wave 2 |
| G2 | major | Related rows as a nested list (a post with its comments) take two statements and a group-by in Roc | Wave 2 |
| G3 | major | No one-row or scalar result: a count is `List(U64)`, a find by id `List(row)`, and every handler matches `Ok([x])` | Wave 2 |
| G4 | medium | No database clock: no lambda can say `now()`, and no `default` can be `CURRENT_TIMESTAMP` | Wave 2 |
| G5 | medium | A reusable query fragment cannot take a run-time value | Wave 2 |
| G6 | medium | 05 §3.13 names API that `src/` does not have: `ready_one`, `Postgres.ilike`, `checked`, `Clause.all_of`, `Clause.negated` | Wave 2 |
| G7 | medium | A unique violation does not say which field; the app matches dialect-specific constraint names (R208) | Wave 2 |
| G8 | medium | `.map_err(\|e\| Db(e))?` on every `tx.run!` and in every `main!` | Wave 2 |
| G9 | medium | The migration tool is copied into each app (213 to 227 lines), and each new file needs two edits of `Migrations.roc` | Wave 2 |
| G10 | medium (production) | No logging, tracing or `EXPLAIN` hook (proposal `Dialect.traced(driver, log!)`, S) | Later |
| G11 | medium | No testing guide and no throwaway-database helper (docs S, helper M) | Later |
| G12 | minor | Connection config from the environment is read by hand, duplicated in each app (S) | Later |
| G13 | minor | A 503 is found by matching the error text `CapacityExhausted` (a structured tag, S) | Later |
| G14 | minor | The plugins in `external/` are in no bundle (S) | Later |
| G15 | minor to medium | No typed keys: `p.author == c.id` against the wrong table compiles (`Sql.Key(row)`, M) | Later |
| G16 | minor | No keyset-pagination recipe; `ready_paged` is `OFFSET` and `COUNT(*)` (S) | Later |

## 7. New work

| # | Item | Where |
| --- | --- | --- |
| N-14.1 | G1 to G9 | Wave 2 (agents F to J, R230 to R279), before the full 0.0.1 release |
| N-14.2 | After wave 2, the 0.0.1 tag moves to the new commit as a normal release (not a pre-release); roc-postgres-wire's 0.0.1 likewise, with R203 to R205 in its notes (the decode union gained `BackendKey`) | 05 §15, row 14 |
| N-14.3 | The budget on the merged `main` (§5) | Before the release |
| N-14.4 | G10 to G16 | 05 §15 Later |
| N-14.5 | Reading a list column back (`T[]`; generic `Decode` handles only `List(U8)`), with a suite that reads one (F-14c.3) | 05 §15 Later |
| N-14.6 | `PgServer`'s cancel after 30 s in CI (F-14a.2) | 05 §15 Later |
| N-14.7 | A constraint name for `ForeignKey` and `Check` errors: a payload would change public tags (R204's reason) | 05 §15 Later |
| N-14.8 | The non-English quoting path of R202 on an engine with translated messages (F-14a.1) | None (expects cover it) |
