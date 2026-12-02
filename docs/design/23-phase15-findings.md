# Phase 15 findings: the gaps against roc-pg

Phase 15 closes the gaps that a comparison with a fork of roc-pg found (gaps 1 to 17), for release 0.0.2 of the package and of roc-postgres-wire. Scope: PostgreSQL and shared code; the other four dialects get only stubs (03 R309; their second pass is §7.1). The plan has three waves:

| Wave | Packages | Gaps | Status |
| --- | --- | --- | --- |
| 1 | A error detail; B flights, scripts, `ping!`, NUL; C session config; D `Sql.Numeric` | 1; 2, 8, 13, 10; 3, 4a, 10, 12, 15; 6 | Built and merged (§1 to §5) |
| 2 | E `ready_single`, raw rows, reply checks; G arrays read back; H schema-qualified tables; I named prepared statements | 5, 14, 16; 11; 4b; 9 | Running |
| 3 | J importer and native types; K API reference and the docs pass | 7; 17 | Running (after wave 2) |

Decisions: 03 R282 to R310 (the plan), R311 to R349 (wave 1). §0 is the plan's probes and facts; §1 to §4 are the wave 1 packages; §5 is the merge and the pre-release suite; §6 is the list of breaks for the 0.0.2 notes; §7 is the new work.

## 0. Probes and facts (the plan)

| Probe | Question | Result |
| --- | --- | --- |
| P1 | Does the pattern `Unique({ constraint })` match a payload `{ constraint, info }`? | No. A record pattern is closed: `type mismatch`, "This record is missing the field: info". With a rest, `Unique({ constraint, .. })`, it compiles and runs |
| P2 | Can a record alias with optional fields (`detail ?: Str`) be a tag payload that a function builds without those fields, and be read with `.?detail`? | Yes. `f.?detail ?? "none"` reads `none` and the value |
| P3 | A field default (`schema : Str ?? ""`) in a tag payload record of a nominal union | No: `default not allowed in structural record`. A new field of an AST payload needs `schema: ""` at every constructor |

Facts read from the code before the phase:

| # | Fact |
| --- | --- |
| F-15.0a | `Dialect.Driver.sleep! ?:` is an optional effect field read with `driver.?sleep!`; the same form serves the new optional fields of `Connection` and `Pinned` (R285) |
| F-15.0b | `PgWire.ServerError` kept `C M D n` only; `PgSession.failure` kept `code` and `message`; `ForeignKey`, `Check`, `NotNull` and the retry classes had no payload |
| F-15.0c | `run_each!` sent one request per step; `run_atomic!` sent `BEGIN`, the steps, `COMMIT`; each unpinned `execute!` sent a Sync probe first. `then`'s doc ("Two statements, one request") and 05 §3.9 ("one round trip") were false (fixed: B, and 05 §3.9) |
| F-15.0d | `Decode.nullable_columns` marks every `List(T)` with `T` not `U8` as `<name>[json]`, so a JSON array text in a list column decodes as `List(T)` with no change to `Decode` (R300) |
| F-15.0e | `Ast.SqlType` already had `Numeric({ precision, scale })`, with a branch in every renderer |
| F-15.0f | `Postgres.catalog` reads `current_schema()` only; `PgCli` fixed `connect_timeout` at 10 s; `PgWire.cstr` did not check for NUL; `trust` always logged in |
| F-15.0g | The fork compiler has `roc docs` ("Generate documentation for a Roc package or platform"); not yet run on the package |
| F-15.0h | No `pgbouncer` binary on the machine; package C pulled an image (§3.2) |

## 1. Server errors keep their detail (gap 1)

Agent A, commits `0418060`, `73269e8`; decisions R282 to R284, R311 to R319. A's commit `26f55ad` (a workaround for F-15a.1) and its revert `005a16e` were not merged: the merge took `73269e8`.

### 1.1 What was built

| Part | Where |
| --- | --- |
| `ServerError` gains `severity` (V), `hint` (H), `position` (P), `context` (W), `schema` (s), `table` (t), `column` (c), `data_type` (d), all `Str`, `""` when absent; `F L R p q` are dropped (R284) | `postgres-wire/src/PgWire.roc`, its README |
| `failure` maps every field (R316); `named` is removed, so the message no longer gets ` (constraint "<n>")` (supersedes R202 (2)) | `adapters/postgres/PgSession.roc` |
| Optional fields on `ServerFailure`; `ServerInfo`, `info_of`; `info` on every `ServerError` class; `constraint` on `ForeignKey` and `Check`, `column` on `NotNull`; the five classifiers (R314, R315) | `src/Dialect.roc` |
| `Error.to_str`, `Error.info` (R283, R312, R313); `retryable`; `unique_columns` prefers the table the server names (R311) | `src/Sql.roc` |
| Patterns with `..` in the examples and the runner, migrate and e2e tests; e2e compares through a `brief` helper (R317) | `examples/`, `tests/` |
| Must-not-compile case `server_error_bare_tag` with its control (R319) | `tests/must-not-compile/` |
| The guide: run-time errors, a "Server errors" section, the dialect pages | `docs/guide/errors.md`, `postgres.md`, `sqlite.md`, `duckdb.md`, `mysql.md`, `mssql.md`, `dialects.md` |

### 1.2 Facts

F-15a.1 (open). `roc build examples/shop/server.roc`, and reduced variants of it, died with SIGSEGV in `post-check boxy_lowering`: nine builds in six jobs over about one hour, on the shared compile cache, at different fault addresses (0x0 and others). Four changes to `src/Sql.roc` each made the build pass, so A committed a workaround (`26f55ad`) that named the code's structure as the cause. That was not sound: the failing builds ended in 2 to 5 s, and each passing variant compiled `Sql.roc` again in about 60 s. Afterwards the same source built 8 of 8 times, at two paths, with a new and with the shared cache. Cause unknown; candidates: a bad entry in the shared cache, an intermittent compiler bug, or this code. The cache was not kept while it failed. If it comes back, copy the cache directory before a rebuild (N-15.10).

F-15a.2. `Busy({ info })` parses as a block, not as a record. Write `{ info: info }`.

F-15a.3. F-14a.3 again: an unannotated `f = { code, message }` is refused as a `ServerFailure` ("missing these fields"). Annotate it, or write the literal inline.

F-15a.4. The docs part failed twice with `inotify_init1 failed: EMFILE`: about 155 inotify instances were open on the machine, over the limit of 128. It passed later with no change (also F-15b.6).

F-15a.5. The worktrees of A, B, C and D were removed during a pause (a rate limit) and made again from `main`; none held edits, so nothing was lost.

F-15a.6. The e2e part took 551 s of the 600 s cap (N-14.15, §5).

### 1.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh`: core, drivers, mnc, apps, docs | Pass; mnc 233 cases, 0 failed |
| e2e, e2e-uniques, e2e-server | Pass (e2e 551 s) |
| postgres-wire `test.sh` | 36 expects pass |
| `pg_driver.sh` | All driver checks pass (nine new server-error checks); differential 268, 0 failed |
| Differential, SQLite 3.46.1 | 255, 0 failed |
| e2e PostgreSQL (cli, server, http); DuckDB, MySQL, SQL Server | 114 and 106; 86, 95 and 120 ok |
| Shop over HTTP; tasks on SQLite | 29 ok; 18 ok |
| Revert checks | 4: PgWire without `hint`; `failure` without the fields (2 expects, 8 driver checks); `to_str` without `detail` and SQLite's check name; the table preference |

## 2. Flights, scripts, `ping!` and NUL in statements (gaps 2, 8, 13, 10)

Agent B, commits `a604dce`, `10ef6dd`, `86cdcec`; decisions R285 to R291, R320 to R329.

### 2.1 What was built

| Part | Where |
| --- | --- |
| `StepFailure { step, error }`; optional `run_all!` and `script!` on `Pinned`, `run_all!`, `script!` and `status!` on `Connection`; a doc table of the optional fields and their fallbacks | `src/Dialect.roc` |
| `Step.kind : [Read, Write, Script]`, set by `Render.kind_of` and `reads_only` (R287, R320) | `src/Sql.roc`, `src/Render.roc`, `src/Batch.roc` |
| The runner: `run_sequence!` and `tx_sequence!` (two or more reads in one `run_all!`, R326); `run_atomic!` as one `run_all!` when the driver has it, else `BEGIN`, the steps, `COMMIT` (R321); `sp_run!` as one savepoint flight on a `Pinned` with `run_all!` (R322); script steps through `script!`; the NUL refusal in `requests_of` | `src/Sql.roc` |
| `Sql.Unchecked.Script` (`from_quote`, `from_text`, `to_text`, R325) and `Sql.Unchecked.script`; `Conn.ping!` (R290, R328); the doc comments of `then`, `all` and `atomic` without "one request" | `src/Sql.roc` |
| `PgWire.pipeline!`, `flight`, `receive_flight!` (R324); the NUL check through C's `nul_free` (merge) | `postgres-wire/src/PgWire.roc` |
| `connection` gains `run_all!` (busy-guard Sync, then the flight, R288, R323), `script!` (busy guard, then `simple!`) and `status!`; `pinned` with `run_all!` and `script!` | `adapters/postgres/PgSession.roc` |
| Annotated `connection` and `pinned` records (R327) | `SqliteCli`, `SqliteServer`, `tests/e2e/cli.roc`, `nested.roc`, `uniques.roc`, `tests/runner` |
| Scripted driver `piped` (20 checks); `flights!` (20 checks, round trips counted through `PGDRIVER_LOG`, R329); must-not-compile case `unchecked_script_value` | `tests/runner/main.roc`, `adapters/postgres/tests/driver.roc`, `tests/must-not-compile/` |
| The guide: "Sequences and round trips", "Scripts"; the busy guard once per flight, `ping!`, the annotation of a driver's records; "A health check" | `docs/guide/queries.md`, `postgres.md`, `basic-webserver.md`, `errors.md` |

The runner golden `tests/expected/runner.txt` has additions only: no existing scripted driver has `run_all!`, so no old transcript changed.

### 2.2 Facts

F-15b.1 (decided: R327). The optional fields of `Connection` and `Pinned` do not keep every driver compiling, against the plan's R285:

| Driver code | Result |
| --- | --- |
| A `connection = {..}` record with no annotation, put into a `Dialect.Driver` | "This record has no run_all! field. The function it came from built it without one, and a record can't gain fields after it's built." (A driver record without `sleep!` fails the same way.) |
| A function annotated `U64 -> Dialect.Connection` whose body is a record literal with an inner `Ok({ execute!: .. })` in `begin!` | Fails (`tests/e2e/cli.roc`, `nested.roc`, `uniques.roc`); the same shape as a value compiles (`race.roc`, `search/cli.roc`) |
| The records named and annotated (`connection : Dialect.Connection`, `pinned : Dialect.Pinned`) | Compiles |

The coordinator accepted this as a 0.0.2 break for hand-written drivers; the guide says to annotate. Not taken: one optional field on `Driver` (as `sleep!`) that returns a connection whose new fields are required.

F-15b.2. The must-not-compile message for an interpolated script is "This string literal is being used where a non-string type is needed. .. The type was determined to be: Sql.Unchecked.Script". It does not mention interpolation (N-15.17).

F-15b.3. Code after a `while Bool.True` loop is reported as "unreachable code".

F-15b.4. A unique violation and a syntax error in the middle of a flight both leave the session idle; `ping!` gives `Ok` afterwards (PostgreSQL 15.18). This closes the plan's open risk on the implicit transaction of a flight.

F-15b.5. Both e2e builds of `tests/e2e/cli.roc` came near the 600 s cap: the SQLite e2e part took 558 s, and `E2E_BUILD_ONLY=1 e2e.sh postgres` was killed at 600 s (exit 124) after the cli build had taken 9 min 5 s (§5, N-15.11).

F-15b.6. The docs part failed once in `snapshot_check.sh` with `inotify_init1 failed: EMFILE` (F-15a.4).

F-15b.7. The plan's example of a flight used `Sql.Unchecked.query`, which is `Write`, so it was not a flight. The snippet reads two builder statements.

### 2.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` by part | core 457 expects, apps, mnc 233 cases 0 failed, drivers, docs (on rerun), e2e (558 s), e2e-server, e2e-uniques: pass |
| `pg_driver.sh` | 49 of 49 driver checks (20 new); differential 268, 0 failed |
| e2e PostgreSQL | cli 114, server, http, race: pass |
| Revert checks | 5: NUL check off; reads never fly (the PostgreSQL "ready_paged is 2 round trips" got 4); `ping!` ignores `status!`; atomic step by step with no `BEGIN` ("atomic flight is 2 round trips" got 6); a Sync per statement in PgWire. Not checked: the script's implicit transaction (the server's behaviour) |

## 3. PostgreSQL session config (gaps 3, 4a, 10, 12, 15)

Agent C, commits `333fd2b`, `5044cf3`; decisions R291 (wire part) to R296, R330 to R339. No change to `src/`, so no budget run.

### 3.1 What was built

| Part | Where |
| --- | --- |
| `Login.settings ?:` (sent in order after the fixed parameters, R330) and `Login.require_password ?:`; `nul_free` in `send_execute!`, `simple!` and every login string (R338); pure `startup_of` and `trusted` (R337); 12 expects; scripted-stream checks in `tests/wire.roc` | `postgres-wire/src/PgWire.roc`, its README and tests |
| `Config.application_name ?:`, `settings ?:`, `require_password ?:`; `start!` sends `TimeZone=UTC`, then `application_name`, then the settings (R293, R331); `Url` and `parse_url` (R332 to R336); 31 expects | `adapters/postgres/PgSession.roc` |
| `PgCli.Config.connect_timeout ?:` (ms, also for the cancel connection, R333) and the new fields; `PgCli.from_url`; `PgServer.from_url` refuses `connect_timeout` (R295) | `adapters/basic-cli/PgCli.roc`, `adapters/basic-webserver/PgServer.roc` |
| `scripts/pg_bouncer.sh` (PgBouncer in transaction mode, `track_extra_parameters = search_path`); `session!` and `bouncer!` checks (`PG_BOUNCER_PORT`) | `scripts/`, `adapters/postgres/tests/driver.roc` |
| The guide: "The config", "Session settings", "From a URL", "Behind PgBouncer", `require_password`; one line on URLs; five error rows; snippets `postgres_settings`, `postgres_url` | `docs/guide/postgres.md`, `setup.md`, `errors.md`, `snippets/connect_cli.roc` |

### 3.2 PgBouncer (1.26.1, transaction mode)

| Row | Status | Result |
| --- | --- | --- |
| `application_name`, `TimeZone`, `search_path` (with `track_extra_parameters`) | Checked | Kept over 3 statements in a row |
| Busy guard | Checked | Works |
| `statement_timeout` | Checked | PgBouncer refuses it: `08P01`, "unsupported startup parameter: statement_timeout" |
| `lock_timeout` (a setting it does not track) | Checked | Refused the same way |
| Differential suite through PgBouncer | Checked | 268 of 268 |
| `SET` in `on_connect`, migrations, a TLS tunnel | Not run | "Documentation" in the guide (N-15.15) |
| Named statements, pipelining | Not run | Not merged when C ran (N-15.15) |

### 3.3 Facts

F-15c.1. An `expect` that calls an effectful function is a compile error ("effectful expect .. Keep expect conditions pure"). Hence R337.

F-15c.2. `app` is a keyword: `app = ..` as a local name does not parse.

F-15c.3. `Str.from_utf8(x) ? |_| ".."` as the last expression of a function that returns `Try(Str, Str)` is a type mismatch. Use `.map_err(..)` there.

F-15c.4. F-14a.3 again: an unannotated record literal with optional fields is not a `PgWire.Login` ("missing these fields: allow, require_password").

F-15c.5. A startup parameter that the server does not know fails the login with 42704. A startup parameter overrides `ALTER DATABASE .. SET TimeZone` (`UTC` over `Europe/Berlin`).

F-15c.6. Two e2e runs hit the 600 s cap: `scripts/e2e.sh postgres` in one job (the `cli` build alone took about 9 minutes under load), and `E2E_BUILD_ONLY=1 scripts/e2e.sh x` (it builds uniques, cli, search and nested in one job). A job that the timeout kills also skips the stop steps inside it; the server ended itself through `PG_TIMEOUT` (N-15.11, N-15.12).

F-15c.7 (fixed, `2bfe22c`). `scripts/e2e.sh`'s `HTTP_PORT` default, 55443, was package C's `PG_PORT`: "failed to bind 127.0.0.1:55443: Address in use". The default is now 57443, outside the PostgreSQL test ports.

F-15c.8. The mutant `if Bool.False {` in place of the trust check did not build, probably from an unused-variable warning; a mutant that keeps the variables in use built and was caught (also F-15d.3).

### 3.4 Tests

| Test | Result |
| --- | --- |
| postgres-wire `test.sh` | 47 expects pass; `wire.roc` and the README examples compile |
| `roc test` adapters | postgres 100, basic-cli 298, basic-webserver 102 |
| `pg_driver.sh` (`PG_AUTH=1`, PgBouncer on) | 53 of 53 driver checks; differential 268 of 268, also through PgBouncer |
| `all_tests.sh`, 8 parts | Pass (e2e 494 s) |
| `e2e.sh postgres` (cli and server, http, race) | Pass, with `E2E_NO_BUILD=1` and `HTTP_PORT=57443` |
| Revert checks | 11 expect mutants caught; 2 engine mutants (settings not sent: 10 driver checks fail; trust accepted with `require_password`: 1). Not run: `connect_timeout` against a real server (expects only) |

## 4. `Sql.Numeric` (gap 6)

Agent D, commit `61a83fb`; decisions R298, R299, R340 to R349.

### 4.1 What was built

| Part | Where |
| --- | --- |
| `Decimal`: sign, digits and scale, no `Dec`; `from_str`, `to_str`, `from_i64`, `from_dec`, `to_dec`, `plus`, `minus`, `times`, `negate`, `round_to`, `compare`, `is_eq`; scales as PostgreSQL; 46 expects (R342, R343) | `src/Decimal.roc` (internal, in `src/internal.roc`) |
| `Sql.Numeric` next to `Uuid`; its `column_types` entry; prims `is_eq`, `lt`, `le`, `gt`, `ge`, `plus`, `minus`, `times`, `negate`; `Sql.numeric_functions` (`round_to`, R345); `SqlDef.numeric` (R340, R341) | `src/Sql.roc` |
| `Draft.numerics`, `Schema.with_numerics` | `src/Schema.roc` |
| `Format.parse_decimal_text` (R344) | `src/Decode.roc` |
| Precision 0 is `NUMERIC` in `Dialect.standard`; the other four dialects refuse it with `NoForm` and `Dialect.numeric_refused` (R348) | `src/Dialect.roc`, `Sqlite.roc`, `Duckdb.roc`, `Mysql.roc`, `Mssql.roc` |
| 14 PostgreSQL-only differential cases (fixture and rule `numeric`, exact text, R347); schema cases `ledger_numeric_pg` and `ledger_numeric_overflow` (R349); app `tests/e2e/numeric.roc` (`E2E_PG_PARTS` part `numeric`); 4 must-not-compile cases with controls | `tests/` |
| The guide: a row, a "differs" row, "Exact decimals of any size"; 5 error rows | `docs/guide/types.md`, `errors.md`, `snippets/numeric.roc` |

Golden files: additions only (14 differential lines, 2 schema lines).

### 4.2 Facts

F-15d.1. A query helper that takes a lambda as a parameter (`f` used inside `select`) does not compile: "cannot reify a function parameter". Each differential case needs its own named query.

F-15d.2 (read from the code, not run). PostgreSQL's `json_agg` writes a `Dec` with places as a JSON number; `Decode.json_value` reads it as `Real`, and `parse_dec` has no `Real` branch. So a `Dec` with places inside a nested list is probably a `Decode` error today. `Sql.Numeric` behaves the same way (R344) (N-15.14).

F-15d.3. In a revert check, `if Bool.False` raises an "unconditional condition" warning, so the control fails too (F-15c.8).

F-15d.4. The all_tests part `e2e` reached 600 s (exit 124): it built `cli` and ran out of time on `search`. Split into a job that builds `search` (191 s) and a run with `E2E_NO_BUILD=1 E2E_PARTS=cli`, which passed (§5).

F-15d.5. `roc fmt` reformats snippet files, so the guide's blocks must be copied again after a format, or `doc_snippets.py` fails.

### 4.3 Tests

| Test | Result |
| --- | --- |
| `Decimal` expects; `src/internal.roc` | 46; 438 pass |
| Must-not-compile, numeric | 8 of 8 (4 cases, 4 controls) |
| Differential | PostgreSQL 15.18 282 (numeric 14); SQLite 3.37.2 255; SQLite 3.46.1 255; DuckDB 2.0.1 261; MySQL 8.4.13 250; SQL Server 2022 247; all 0 failed |
| Schema | PostgreSQL 36, SQLite 31 on both libraries, DuckDB 30 |
| `tests/e2e/numeric.roc` | 12 of 12: `verify!` against a hand-made table; the plan from nothing and from `NUMERIC` to `NUMERIC(30, 2)`; the round trip of 0, -0.00, 1.50, a 60-digit value and 30 places; rounding; the database's arithmetic equal to plain Roc; 29 integer digits refused with 22003; `NaN` as a `Decode` error |
| `all_tests.sh` parts | All pass; e2e after the split (F-15d.4) |
| Revert checks | 3: `times` keeps the larger scale; `Decode` without the Int branch; `with_numerics` without the scale check |

## 5. Merge, suite and budget

The coordinator merged in the plan's order:

| Commit | What |
| --- | --- |
| `d338449` | A, at `73269e8` (not `26f55ad` and its revert) |
| `01ded8c` | C |
| `62724bf` | B; `pipeline!`'s inline NUL check is replaced by C's `PgWire.nul_free` |
| `a9b5107` | D |
| `2bfe22c` | `scripts/e2e.sh`: the HTTP port default is 57443 (F-15c.7) |
| `7d134d3` | `tests/runner/main.roc`: B's two flight-failure checks match A's `ForeignKey` payload with its `info` (R282) |

The e2e apps were built one per job (F-15c.6, F-15d.4, F-15b.5): `E2E_BUILD_ONLY` builds several apps in one job and does not fit in 600 s (N-15.11).

Pre-release suite on the merged tree (2026-12-02):

| Suite | Engine | Cases | Failed |
| --- | --- | ---: | ---: |
| Differential | PostgreSQL | 282 | 0 |
| Differential | SQLite 3.37.2 | 255 | 0 |
| Differential | SQLite 3.46.1 | 255 | 0 |
| Differential | DuckDB | 261 | 0 |
| Differential | MySQL | 250 | 0 |
| Differential | SQL Server | 247 | 0 |
| Schema | PostgreSQL | 38 | 0 |
| Schema | SQLite | 33 | 0 |

Budget (seconds; limits of 05 §14.3). A measured on a busy machine (load 6 to 11); C changed no `src/`:

| Row | Limit | A | B | D | Merged `main` |
| --- | --- | ---: | ---: | ---: | ---: |
| `static_speed` | 30 | 22.84 | 12.8 | 14.9 | 15.55 |
| `dynamic_speed` | 150 | 97.54 | 63.5 | 62.1 | 69.46 |
| `dynamic_dev` | 20 | 17.88 | 11.2 | 9.9 | 9.38 |
| `runtime_one` | 30 | 23.23 | 16.8 | 14.7 | 17.94 |

Every row passes on the merged tree. The merged tree has A's change and is near B's and D's numbers, so A's high numbers most probably came from the load.

## 6. Breaks for the 0.0.2 notes (wave 1)

| Break | Old form | New form | Decision |
| --- | --- | --- | --- |
| Every `ServerError` class has a payload | `Server(ForeignKey)`, `Unique({ constraint })` | `ForeignKey({ constraint, .. })`, `Unique({ constraint, .. })`; `Other` carries `ServerInfo` (`Other({ code: "21000", .. })` still compiles) | R282 |
| `PgWire.ServerError` has 8 more fields | A closed record pattern or a literal of it | The new fields (`""` when absent) | R284 |
| `PgSession.failure` no longer appends ` (constraint "<n>")` | Reading the name from the message | `info.constraint` (the `n` field) | R316 |
| A hand-written driver's `Connection` and `Pinned` records need an annotation | An unannotated record | `connection : Dialect.Connection`, `pinned : Dialect.Pinned` | R327 |
| `Sql.Step` has `kind` | A `Step` literal without it | `kind: Read`, `Write` or `Script` | R287 |
| A byte 0 in a text is refused | Sent cut short | `Unsupported` (runner), `Protocol` (PgWire) | R291 |
| PgSession sends `TimeZone=UTC` at startup | Only the `SET` after login | Both (the `SET` stays for other drivers) | R293 |
| postgres-wire additions | | `Login.settings`, `Login.require_password`, `pipeline!`, `flight`, `receive_flight!`, `nul_free`, `startup_of`, `trusted` | R285, R292, R294, R337 |

Waves 2 and 3 add their own rows (wave 2: arrays read as JSON text, R300; named statements, R303).

## 7. New work

| # | Item | Where |
| --- | --- | --- |
| N-15.1 | Wave 2: packages E, G, H, I (R297, R300 to R304) | Running |
| N-15.2 | Wave 3: packages J, K (R305 to R307) | Running, after wave 2 |
| N-15.3 | The second pass for SQLite, DuckDB, MySQL and SQL Server (§7.1) | 05 §15 Later |
| N-15.4 | Parse once for a text repeated inside one flight (named statements in `run_all!`) | 05 §15 Later (R303 gives named statements outside flights) |
| N-15.5 | A step index in `Sql.Error` for a failed flight | 05 §15 Later (a new tag is a break for one number; `to_str` shows the statement's own error) |
| N-15.6 | A video walkthrough and version badges, as roc-pg has | 05 §15 Later (not a library change) |
| N-15.7 | `/` on `Sql.Numeric` | 05 §15 Later (R299: PostgreSQL's scale rule for division) |
| N-15.8 | A label mapping for native enums whose labels are not tag names | 05 §15 Later (R305: an opaque `Str` type covers them) |
| N-15.9 | The shop example logs `to_str()` and sends a generic 500 message (R318, the coordinator's change) | Before the 0.0.2 tag; not built yet |
| N-15.10 | F-15a.1, the SIGSEGV in `post-check boxy_lowering`: open. If it comes back, copy the compile cache before a rebuild, then reduce it | Watch in CI and in the wave 2 and 3 builds |
| N-15.11 | `scripts/e2e.sh`: a build switch for one app per job, since `E2E_BUILD_ONLY` builds several apps in one job and does not fit in 600 s (F-15c.6, F-15d.4, F-15b.5); the split of `tests/e2e/cli.roc` (N-14.15) | Scripts, when next touched |
| N-15.12 | A job that the timeout kills skips the stop steps inside it (F-15c.6); a stop step that runs on exit | Scripts, when next touched |
| N-15.13 | SQLite's refusal text for `NUMERIC(p, s)` still speaks of `Dec` (R348) | The second pass |
| N-15.14 | A `Dec` (and a `Sql.Numeric`) with places inside a nested list on PostgreSQL: `json_agg` gives a JSON number, read as `Real` (F-15d.2, R344). Run it, then read the number's text exactly | 05 §15 Later |
| N-15.15 | PgBouncer rows not run: `SET` in `on_connect`, migrations, a TLS tunnel; pipelining and named statements through PgBouncer (§3.2) | Wave 2 (I extends the PgBouncer section) |
| N-15.16 | Revert checks not run: the remaining error fields and classes, and the MySQL, SQL Server and DuckDB classifiers (A); `connect_timeout` against a real server (C) | When those parts are next touched |
| N-15.17 | The compiler message for an interpolated `Script` does not mention interpolation (F-15b.2) | 05 §15 Later (fork) |
| N-15.18 | Package docs that `roc docs` cannot build, if K finds any | 05 §15 Later (compiler blocker, with its message) |
| N-15.19 | `scripts/ci_local.sh` and `scripts/bundle_test.sh` on the merged tree after each wave; the 0.0.2 tags of the package and roc-postgres-wire with the notes of §6 | Before the release |
| N-15.20 | The machine's inotify limit of 128 instances fails the docs part when many jobs run (F-15a.4, F-15b.6) | None (a machine setting; a rerun passes) |

### 7.1 What each other dialect needs in the second pass

| Shared item | SQLite | DuckDB | MySQL 8.4 | SQL Server 2022 |
| --- | --- | --- | --- | --- |
| Error info (R282) | Done in A: check name, not-null column; a foreign key has no name | Parse `Constraint Error` messages for the key and column | The constraint from 1452 and 3819 messages; `detail` from the key text | 547 messages name the constraint, table and column; 515 the column |
| `run_all!` (R285) | Not needed (in process) | A user's driver may pipeline | A user's driver may use multi-statements | A batch of statements |
| `script!` (R289) | Exec of a multi-statement text, if the platform has it | Driver | `CLIENT_MULTI_STATEMENTS` | One batch (`GO` is not T-SQL) |
| `status!`, `ping!` (R290) | The `SELECT 1` fallback is enough | Same | Same | Same |
| `Sql.Numeric` (R298) | TEXT storage and a decision on comparison (text order is wrong): likely refused | `DECIMAL(p, s)` up to 38, refuse above; decode | `DECIMAL(p, s)` up to 65, scale 30; decode | `DECIMAL(p, s)` up to 38, refuse above (no clamp); decode |
| Arrays read back (R300) | No arrays | The driver gives `LIST` as JSON array text | No arrays | No arrays |
| Schemas (R304) | `attach`ed databases: probably not | `schema.table`; catalog by schema | A database is a schema (`db.t`) | `dbo` default; `[s].[t]`; catalog by schema |
| Named statements (R303) | The platform's prepared statements, if exposed | Driver | Driver | Driver |
| `Reply.columns` (R302) | Column decltype, if the platform gives it | Driver | Driver | Driver |
| Native types (R305) | None | `CREATE TYPE .. AS ENUM` | Inline `ENUM(..)` column type | None (CHECK) |
| Importer (R306) | `sqlite_schema` and pragmas (the `verify!` reader) | `information_schema` | `information_schema` | `sys` catalog |
| URL (R296) | A file path; none | A path | `mysql://` for a user's driver | `sqlserver://` for a user's driver |
