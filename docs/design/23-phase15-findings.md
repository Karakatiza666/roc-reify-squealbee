# Phase 15 findings: the gaps against roc-pg

Phase 15 closes the gaps that a comparison with a fork of roc-pg found (gaps 1 to 17), for release 0.0.2 of the package and of roc-postgres-wire. Scope: PostgreSQL and shared code; the other four dialects get only stubs (03 R309; their second pass is §7.1). The plan has three waves:

| Wave | Packages | Gaps | Status |
| --- | --- | --- | --- |
| 1 | A error detail; B flights, scripts, `ping!`, NUL; C session config; D `Sql.Numeric` | 1; 2, 8, 13, 10; 3, 4a, 10, 12, 15; 6 | Built and merged (§1 to §5) |
| 2 | E `ready_single`, raw rows, reply checks; G arrays read back; H schema-qualified tables; I named prepared statements | 5, 14, 16; 11; 4b; 9 | Built and merged (§8 to §13) |
| 3 | J importer and native types; K API reference and the docs pass | 7; 17 | Built and merged (§14, §15; K at `d88be50`) |

Decisions: 03 R282 to R310 (the plan), R311 to R349 (wave 1), R350 to R379 (wave 2: E R350 to R357, G R360 to R362, H R365 to R372, I R375 to R379), R380 to R394 (wave 3: J R380 to R388, K R390 to R394). §0 is the plan's probes and facts; §1 to §4 are the wave 1 packages; §5 is the merge and the pre-release suite; §6 is the list of breaks for the 0.0.2 notes; §7 is the new work; §8 to §11 are the wave 2 packages; §12 is their merge and budget; §13 is the list of wave 2 breaks; §14 and §15 are the wave 3 packages. §16 to §22 are the dialects pass (planned as release 0.0.3, 03 R395 to R479): §16 its packages, merge and budget, §17 wave 1 (L1, L2), §18 to §21 the engine packages (Q, M, N, O), §22 the docs pass and the list of breaks and additions for the 0.0.3 notes. §23 is package F, §24 the coordinator's facts after the error change (note 24). The user folded 0.0.3 into 0.0.2 (03 R498, 2026-12-03): where this file says 0.0.3, the release is 0.0.2, and §6, §13 and §22.3 are all rows of the 0.0.2 notes.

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

Wave 2's rows are in §13; wave 3 adds its own.

## 7. New work

| # | Item | Where |
| --- | --- | --- |
| N-15.1 | Wave 2: packages E, G, H, I (R297, R300 to R304) | Built and merged (§8 to §13) |
| N-15.2 | Wave 3: packages J, K (R305 to R307) | Built and merged (§14, §15; K at `d88be50`) |
| N-15.3 | The second pass for SQLite, DuckDB, MySQL and SQL Server (§7.1) | Done: §16 to §23, in 0.0.2 (03 R498) |
| N-15.4 | Parse once for a text repeated inside one flight (named statements in `run_all!`) | 05 §15 Later (R303 gives named statements outside flights) |
| N-15.5 | A step index in `Sql.Error` for a failed flight | 05 §15 Later (a new tag is a break for one number; `to_str` shows the statement's own error) |
| N-15.6 | A video walkthrough and version badges, as roc-pg has | 05 §15 Later (not a library change) |
| N-15.7 | `/` on `Sql.Numeric` | 05 §15 Later (R299: PostgreSQL's scale rule for division) |
| N-15.8 | A label mapping for native enums whose labels are not tag names | 05 §15 Later (R305: an opaque `Str` type covers them) |
| N-15.9 | The shop example logs `to_str()` and sends a generic 500 message (R318, the coordinator's change) | Done: merged at `681fdd9` |
| N-15.10 | F-15a.1, the SIGSEGV in `post-check boxy_lowering`: open. If it comes back, copy the compile cache before a rebuild, then reduce it | Watch in CI and in the wave 2 and 3 builds |
| N-15.11 | `scripts/e2e.sh`: a build switch for one app per job, since `E2E_BUILD_ONLY` builds several apps in one job and does not fit in 600 s (F-15c.6, F-15d.4, F-15b.5); the split of `tests/e2e/cli.roc` (N-14.15) | Scripts, when next touched |
| N-15.12 | A job that the timeout kills skips the stop steps inside it (F-15c.6); a stop step that runs on exit | Scripts, when next touched |
| N-15.13 | SQLite's refusal text for `NUMERIC(p, s)` still speaks of `Dec` (R348) | The second pass |
| N-15.14 | A `Dec` (and a `Sql.Numeric`) with places inside a nested list on PostgreSQL: `json_agg` gives a JSON number, read as `Real` (F-15d.2, R344). Run it, then read the number's text exactly | 05 §15 Later |
| N-15.15 | PgBouncer rows not run: `SET` in `on_connect`, migrations, a TLS tunnel; pipelining and named statements through PgBouncer (§3.2) | Partly done in wave 2: I checked named statements, flights and the preset `SET TimeZone` through PgBouncer (§11). Still not run: migrations and a TLS tunnel |
| N-15.16 | Revert checks not run: the remaining error fields and classes, and the MySQL, SQL Server and DuckDB classifiers (A); `connect_timeout` against a real server (C) | When those parts are next touched |
| N-15.17 | The compiler message for an interpolated `Script` does not mention interpolation (F-15b.2) | 05 §15 Later (fork) |
| N-15.18 | Package docs that `roc docs` cannot build, if K finds any | None: `roc docs` builds all five packages (F-15k.1) |
| N-15.19 | `scripts/ci_local.sh` and `scripts/bundle_test.sh` on the merged tree after each wave; the 0.0.2 tags of the package and roc-postgres-wire with the notes of §6 | Suite done: the full suite on the merged tree on reify `ca3c36c` (every `all_tests.sh` part, the five engines, the e2e apps, `bundle_test.sh` in three parts, the budget) passed 59 of 59 steps at `7636179`, and at `e198a37` after one rerun of `pg-e2e-cli` (F-15c.2; §24). Left: the user's push and the 0.0.2 tags of the package and roc-postgres-wire, with one set of notes (§6, §13, §22.3, note 24 §6; 03 R498) |
| N-15.20 | The machine's inotify limit of 128 instances fails the docs part when many jobs run (F-15a.4, F-15b.6) | None (a machine setting; a rerun passes) |
| N-15.21 | No test tells the one-write 26000 retry (R375) from a two-part retry: the pool check has only one free server connection (§11.2). A pool check with two or more server connections, where a two-part retry can land on a connection without the name | Done: a pool of three, handed out in turn (§25, F-15p.1) |
| N-15.22 | `scripts/e2e.sh` builds the cli and search apps for every part unless `E2E_NO_BUILD=1` (F-15g.8): build cli only for the cli part | Scripts, when next touched (with N-15.11) |
| N-15.23 | `scripts/gen_budget.py` builds AST nodes by hand, so a new AST field breaks only the budget run (F-15h.3): a check in `all_tests.sh` that builds the generated programs, or a generator that uses the package's constructors | Scripts, when next touched |
| N-15.24 | A job that loses its output: exit 120 after 4 KiB of stdout on the SQL Server differential (F-15e.1), and a PostgreSQL job that printed nothing (F-15i.4). A rerun passed each time | Watch; if it occurs again, keep the job's scope and logs before a rerun |
| N-15.25 | Array gaps left by G: `bytea[]` is not mapped (R360); a NULL element names the column `value` (F-15g.5, 22 F-14h.8); a captured float list in an update (F-15g.3) | With N-15.14 |
| N-15.26 | `Sql.Time` and `Sql.Timestamp` `to_str` write the package's form, not PostgreSQL's (F-15g.7) | Done: `types.md` "The text of dates and times" (K, R394) |
| N-15.27 | A shared e2e file (`tests/e2e/Raw.roc`) encoded an error form that R302 changed, and the package's own runs did not run it on PostgreSQL (F-15e.3). A package that changes an error runs every e2e mode that uses the shared files | Coordinator's checklist for wave 3 |
| N-15.28 | A minimal reproduction of the compiler crash F-15j.7 (SIGSEGV in `boxy_lowering`; the repro today is J's commits before `812c783` with `tests/e2e/rows.roc`) | 05 §15 Later (fork) |
| N-15.29 | A folder of the API reference for each released version, next to the one of `main` (R391) | 05 §15 Later |
| N-15.30 | The API reference links the fork's `Code` module to the upstream site, and gives no link for a type of another package (F-15k.3, F-15k.4) | 05 §15 Later (fork: `roc docs`) |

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

## 8. `ready_single`, raw rows and the reply check (gaps 5, 14, 16)

Agent E, commits `8c21739`, `86f2109`, `e577563`, `3532259`, and the fix `2342986` after the owed runs; decisions R297, R301, R302, R350 to R357. E's working notes were lost when its context was summarised; E rebuilt its report from the commits, the logs and the transcript, and read R350 to R357 back from the code.

### 8.1 What was built

| Part | Where |
| --- | --- |
| `ready_single` on `Query`, `Selected`, `Compound`, `Locked` and `Dynamic`: `Sql.Prepared(db, Try(row, [NotFound, MoreThanOne]))`; `LIMIT 2` unless the chain has a limit (`two_only`, `two_of_compound`; a placeholder in `dyn_ready_single`); `read_single` is a top-level decoder with no captures (R201) | `src/Sql.roc` |
| `Sql.Unchecked.Rows { columns, rows }`, `rows`, `cell` (`Try(Dialect.Cell, [NoColumn(Str)])`), `cell_text` (NULL is `""`, bytes are `\x` and lowercase hex), `read` | `src/Sql.roc` |
| `Reply.columns ?: List(ColumnInfo)`, `ColumnInfo { name, type_name }` | `src/Dialect.roc` |
| The reply check: `Sql.Unchecked.query` reads through `read_unchecked`, which calls `Decode.shape` before it decodes a row (R352, R353) | `src/Sql.roc`, `src/Decode.roc` |
| `reply` fills `columns`; `type_name` maps an OID to a name for `run!` and `run_all!` (R356). The SQLite drivers leave `columns` out and still compile | `adapters/postgres/PgSession.roc` |
| The guide: "One row, one value" (`ready_one`, `ready_single`, `ready_value`), "Rows of any shape", the reply-check row, two `Decode` rows, a paragraph on `Reply.columns`; snippets `titled`, `raw_rows` | `docs/guide/queries.md`, `errors.md`, `postgres.md`, `snippets/queries.roc` |
| Four runner checks; six differential cases on five targets (30 golden lines, additions only); driver checks `shapes!`; the app `tests/e2e/rows.roc` (SQLite in the `uniques` part, PostgreSQL in a new part `rows`), so that `tests/e2e/cli.roc` does not change (N-14.15) | `tests/`, `scripts/e2e.sh` |

No change to PgWire. No must-not-compile case: `ready_single` exists only on the read states, so there is no misuse that a type error stops.

### 8.2 Facts

F-15e.1. The SQL Server differential ended twice with exit code 120 (the full run, and the first try at half 1, after about 4 s). Each log stopped at exactly 4096 bytes, in the middle of the case lines, with no summary, no traceback and no `[job]` line. Python exits with 120 when it cannot flush stdout at exit, so the process lost its stdout after the first 4 KiB buffer. The same half, run again with `python3 -I -u` and no other change, passed (91 checks). The MySQL run, done the same way, did not show it. Cause unknown: the job wrapper, the capped scope or the relay. It did not occur again in the owed runs (N-15.24).

F-15e.2. The build of `tests/e2e/cli.roc` took 435 s of the 600 s cap under load (N-14.15, N-15.11).

F-15e.3 (fixed, `2342986`). `tests/e2e/Raw.roc` is shared by every cli mode, and one of its checks encoded the error from before R302. On PostgreSQL the reply check now refuses a field with no column before it reads a row, so the error is the reply check's `Decode` error. The check accepts that error on PostgreSQL and still requires the old one on the other drivers. E's first runs did not run that check on PostgreSQL; the owed runs found it.

### 8.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` by part | core, apps, mnc (243 cases, 0 failed), drivers, e2e (cli build 435 s, search 234 s), e2e-server, docs: pass; e2e-uniques: pass in the owed runs |
| Differential | SQLite 3.46.1 261; SQLite 3.37.2 261; DuckDB 2.0.1 267; MySQL 8.4.13 256; SQL Server 253 (two halves, F-15e.1); PostgreSQL 15.18 through the driver 288, through psql 288 (owed runs); all 0 failed |
| PostgreSQL | `tests/e2e/rows.roc` 9 of 9; `pg_driver.sh` with `shapes!`: pass; the other e2e parts: pass in the owed runs |
| Revert checks | 7: `LIMIT 1` (runner golden); `read_single` ignores a second row (2 runner checks); no `Decode.shape` (2 expects); a `shape` that checks nothing (7 expects); PgSession without `columns` (1 expect); `cell_text` without hex (1 expect); on PostgreSQL the first and third together (3 driver checks) |

## 9. Arrays read back (gap 11)

Agent G, commits `54ebeb6`, `884c4f5`, `840620c`, `2bb637c`; decisions R300, R360 to R362. `54ebeb6` still has a trailer line: G made it before the rule against trailers.

### 9.1 What was built

| Part | Where |
| --- | --- |
| `cell` turns one-dimensional arrays into the text of a JSON array (`NULL` elements as `null`): numbers (OIDs 1005, 1007, 1016, 1021, 1022), booleans (1000), JSON strings (1009, 1015, 1014, 1231, 1182, 1183, 1115, 1185, 2951, 3807); a parser of PostgreSQL's array text (quotes, `\` escapes, unquoted `NULL` against quoted `"NULL"`); anything with no JSON form keeps the server's text (R360); 19 expects | `adapters/postgres/PgSession.roc` |
| `sql_type_in` gives `ListOf(item)` the type `ArrayOf(item type)`; `changes` turns a captured list into one array parameter (R361) | `src/Translate.roc` |
| `array_item` and `json_item` take Bool, Frac and Dec; `float_item` refuses NaN and Infinity; 6 expects | `src/Bind.roc` |
| `nullable_at` marks `Try(List(a), [Null])` as `<name>[json]` (R362); 4 expects | `src/Decode.roc` |
| The contract doc of `Cell` | `src/Dialect.roc` |
| The app `tests/e2e/arrays.roc` (`E2E_PG_PARTS` part `arrays`, and the all_tests apps check); "Lists on PostgreSQL" | `tests/e2e/`, `scripts/e2e.sh`, `docs/guide/types.md` |

### 9.2 Facts

F-15g.1. Before G, the builder could not write a list column: an insert stopped the build with "the field `days` cannot be written: the type List(Sql.Date) has no column form" (`Translate.sql_type` had no `ListOf` branch; also for `List(I64)`). 22 F-14c.3 only noted that lists were never read back.

F-15g.2. An update that set a list column from a captured list was refused: "the patch's value of `names` is not one SQL value".

F-15g.3. A captured list of items other than integers and `Str` is still refused in an update: the same rule as the float-list refusal of `contains`, kept (R361).

F-15g.4. A nullable list column decoded with "expected bytes": `nullable_at` did not mark it `[json]` (R362).

F-15g.5. A NULL element of a `List(I64)` gives a `Decode` error on the column `value`, not on the list's column: 22 F-14h.8 (Later). The plan's "naming the column" holds for two-dimensional arrays and NaN, not for a NULL element.

F-15g.6 (checks F-15d.2). A `Sql.Numeric` or a `Dec` in a nested list cannot be built: "the column type Sql.Numeric in a nested list has no form yet" (`Translate.roc` `element_ok`). So the run-time `Real` problem of F-15d.2 cannot occur through the builder. `NUMERIC[]` arrays travel as JSON strings and read back exactly. D's guide sentence was wrong and is fixed (N-15.14).

F-15g.7. `Sql.Time` and `Sql.Timestamp` `to_str` write the package's form (`10:30:00.250000`, `2024-02-29T10:00:00.000000Z`), not PostgreSQL's.

F-15g.8. `scripts/e2e.sh` builds `tests/e2e/cli.roc` and `tests/search/cli.roc` again for any library argument unless `E2E_NO_BUILD=1`, also for parts that do not use them; under load that fills a 600 s job. The fix: build cli only for the cli part (N-15.22).

### 9.3 Tests

| Test | Result |
| --- | --- |
| PgSession expects; `src/internal.roc` | 134; 470 pass |
| `tests/e2e/arrays.roc` on PostgreSQL 15 | 13 of 13 |
| `pg_driver.sh`; differential through the driver | All driver checks pass; 282, 0 failed |
| `all_tests.sh` by part | core, apps, mnc (243 cases), drivers, docs, e2e (cli 443 s, search 251 s, one job each): pass; e2e-uniques and e2e-server: pass in the owed runs |
| e2e PostgreSQL (owed runs, `E2E_NO_BUILD=1`) | cli, numeric, arrays (13 of 13), server, http, race: pass |
| Revert checks | 5: PgSession without the map (10 expects; 8 of 13 e2e checks); `Bind` without Bool and Frac items (3 expects); `Translate` without the `ListOf` arm and without the patch change (the build is refused, F-15g.1, F-15g.2); `Decode` without the nullable mark (the e2e fails) |

## 10. Schema-qualified tables (gap 4b)

Agent H, commits `950794b` (AST and render; it does not compile alone), `2899784` (schema and migrate), `488b40d` (guide, catalogue, must-not-compile cases, driver checks), `1e69dfe`, and the fix `1ae3881` after the owed runs; decisions R304, R365 to R372.

### 10.1 What was built

| Layer | Part | Where |
| --- | --- | --- |
| AST and render | `Sql.table_in(schema, name)` behind the capability `schemas` (PostgreSQL only) and `Table.schema`; a `schema` field on every AST node that names a table; new nodes `CreateSchema` and `SetSchema`; all five dialects write table names through `Renderer.qualified` (R368); reified subqueries keep the schema; the refusals of R370 | `src/Ast.roc`, `src/Sql.roc`, `src/Render.roc`, the five dialect modules |
| Schema and migrate | A table is its schema and its name; the snapshot writes and reads `"app"."users"` (also in `REFERENCES` and index lines); `CREATE SCHEMA IF NOT EXISTS` before the first table of a schema, no drop (R371); `--rename-table` and `--rename` with schemas (R367) | `src/Schema.roc`, `src/Migrate.roc`, `adapters/basic-cli/MigrateCli.roc` |
| Catalog and verify | `LiveTable` gains `schema` and `current`, `LiveKey` gains `ref_schema` (R366); the PostgreSQL catalog reads every schema but the system ones; `verify!`'s filter; `unique_columns` prefers the server's schema (R372); stubs in the other four readers | `src/Dialect.roc`, `src/Postgres.roc`, `src/Sql.roc` |
| Guide and tests | "Schemas and `search_path`", `migrations.md`; catalogue rows; must-not-compile cases `table_in_sqlite`, `table_in_empty_schema`, `table_in_cte` with controls; 9 driver checks; `database_types.txt`: the two capability lines name `schemas` | `docs/guide/`, `tests/` |

Departure from the plan: `LiveTable` has the real schema name plus `current : Bool`, not the plan's `""` for `current_schema()` (R366). With `search_path = app`, a definition `table_in("app", ..)` would otherwise show as missing and as extra.

### 10.2 Facts

F-15h.1. The disk of the home directory filled up (about 200 MB free) and one build failed with `mkdir: No space left on device`. The space came back by itself after a few minutes.

F-15h.2. `{ email }` as a call argument parses as a block (F-15a.2), and `app` is a keyword (F-15c.2).

F-15h.3 (fixed, `1ae3881`). `scripts/gen_budget.py` builds AST nodes by hand, so a new AST field breaks only the budget run: `all_tests.sh` never builds those programs. The `Table` node of the `runtime_one` program needed `schema: ""` (N-15.23).

### 10.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` by part | core, apps, drivers, mnc (249 cases, 0 failed), docs: pass; e2e and e2e-server: pass in the owed runs |
| Golden files | Unchanged, but for the two capability lines |
| PostgreSQL | 82 of 82 driver checks (9 for schemas); differential through the driver 282; through psql: differential 282, schema 38, writes 51; all 0 failed |
| The other four engines (owed runs) | Differential, schema and writes: 0 failed; the e2e on every engine: pass |
| e2e PostgreSQL (owed runs) | 5 parts: pass |
| Revert checks | 4: render without the schema (12 expects, 19 migrate tests, 14 failures in the snippet's run); drift without the schema filter (2); a plan without `CREATE SCHEMA` (3); `unique_columns` without the server's schema (1) |

## 11. Named prepared statements (gap 9)

Agent I, commits `c915c3e` (a WIP subject), `32258f5`, `9dba8a1`, `cd56b3c` (WIP), and after the owed runs `980350d` (it completes the WIP) and `4b2a24c`; decisions R303, R375 to R379.

### 11.1 What was built

| Part | Where |
| --- | --- |
| `Connection` gains `prepare! ?:` (name, text), `execute_named! ?:` and `preset ?: List(Str)` (R376); `Pinned` gains `execute_named! ?:` | `src/Dialect.roc` |
| `Conn.prepare!(p)`; `prepared : List(Named)` on `ConnState`, `TxState` and `Tx`; `prepare_payload!`, `prepared_texts`, `conn_prepare!`, `statement_name`, `named_execute`; names on the step-by-step paths only (R378); `connect!` skips the `on_connect` texts in `preset` | `src/Sql.roc` |
| `PgWire.prepare!` (Close, Parse, Sync), `execute_prepared!` (Bind, Describe, Execute, Sync), `prepare_execute!` (all in one write, R375); builders `parse_named`, `bound`, `prepared_message`, `prepared_run`; `receive!` accepts CloseComplete; 5 expects | `postgres-wire/src/PgWire.roc`, its README |
| `prepare!` and `execute_named!` behind the busy guard; `preset: ["SET TimeZone = 'UTC'"]`; `run_named!` calls `prepare_execute!` once on 26000 | `adapters/postgres/PgSession.roc` |
| A scripted driver `named_driver` and 5 runner checks (golden: 19 lines added); `named!` driver checks, direct and through PgBouncer; `PG_BOUNCER_PREPARED` (default 200); must-not-compile case `prepare_on_tx` with its control | `tests/`, `adapters/postgres/tests/driver.roc`, `scripts/pg_bouncer.sh` |
| "Named statements" (snippet `connect_cli.roc#postgres_prepare`, a table of rules); three checked rows in "Behind PgBouncer" (the preset `SET TimeZone`, named statements, flights); an `errors.md` row | `docs/guide/postgres.md`, `errors.md` |

### 11.2 Facts

F-15i.1. PgBouncer 1.26.1 (transaction mode, `max_prepared_statements` 200) closes the client when it gets a Parse for a name that client already prepared: "prepared statement 'r..' was already prepared", "closing because: prepared statement name is already in use". The driver sees `Connection("UnexpectedEndOfInput")`, then `TcpErr(BrokenPipe)`. PostgreSQL answers 42P05 and continues. Hence Close before Parse (R375).

F-15i.2. With `max_prepared_statements = 0` and one client, the checks pass by chance: PgBouncer keeps giving the client the same server connection. The pool check forces a server connection without the name: without the retry it gets `26000 prepared statement "r.." does not exist`; with the retry it passes.

F-15i.3. `Tx.run!` already gives `Db(..)` errors, so `.map_err(|e| Db(e))` in a transaction body is a type error ("Db([Db(Sql.Error), ..f])").

F-15i.4. One `pgrun` job ran 21 s and printed nothing. The same command passed when run again. Cause unknown (also F-15e.1; N-15.24).

F-15i.5. `roc fmt` puts a blank line before a top-level `# snippet end:` marker, so the guide's block must end with that blank line (`4b2a24c`; also F-15d.5).

Closed (N-15.21, §25): no test told the one-write retry from a two-part retry. In the pool check only one server connection was free, so both forms passed. The pool check now has two free server connections without the name, and a two-part retry fails it (F-15p.1).

### 11.3 Tests

| Test | Result |
| --- | --- |
| `src` check, `src/internal.roc` | 462 expects pass |
| postgres-wire `test.sh`; `roc test` of `adapters/postgres` | Pass; 118 |
| `pg_driver.sh` (`PG_AUTH=1`, PgBouncer at 200 and at 0) | 102 of 102 driver checks each; differential 282 of 282 |
| `all_tests.sh` (owed runs, at `4b2a24c`) | core, apps, mnc (with `prepare_on_tx`), drivers, docs (with the new snippet), e2e, e2e-uniques, e2e-server: pass |
| e2e PostgreSQL (owed runs) | cli, numeric, server, http, race: pass |
| Revert checks | 4: `preset` ignored (the runner shows the `SET`; "connect! sends no statement" got 2, direct and through PgBouncer); the named path off ("1,000 runs went through the named statement" got 0); no 26000 retry ("after DEALLOCATE ALL" and the PgBouncer-0 pool check get 26000); Parse without Close (5 failures through PgBouncer, F-15i.1) |

## 12. Merge and budget (wave 2)

Each package did its owed runs on its own branch before the merge; all passed. The coordinator merged in this order:

| Commit | What |
| --- | --- |
| `b75903d` | G, at `2bb637c` |
| `0a64cf5` | I, at `4b2a24c` |
| `b5621c9` | E, with `2342986` (F-15e.3) |
| `e38b440` | H, at `1ae3881` (F-15h.3), last as planned |

Budget (seconds; limits of 05 §14.3), each package on its branch, under load:

| Row | Limit | E | G | H | I |
| --- | --- | ---: | ---: | ---: | ---: |
| `static_speed` | 30 | 16.06 | 14.67 | 15.2 | 13.46 |
| `dynamic_speed` | 150 | 78.08 | 69.03 | 62.2 | 67.18 |
| `dynamic_dev` | 20 | 8.5 | 9.68 | 9.1 | 8.89 |
| `runtime_one` | 30 | 12.16 | 14.03 | 14.6 | 13.74 |

Every row passes. H's `dynamic_speed`, the row at risk, is the lowest of the four. This file did not record a suite or a budget on the merged tree after wave 2; the full suite on the final merged tree is in §24 and N-15.19.

## 13. Breaks and additions for the 0.0.2 notes (wave 2)

| Change | Old form | New form | Decision |
| --- | --- | --- | --- |
| AST table nodes have `schema` | A hand-built node without it | `schema: ""` (P3; also F-15h.3) | R304 |
| `LiveTable` has `schema` and `current`; `LiveKey` has `ref_schema` | A catalog reader's record without them | `schema: ""`, `current: Bool.True` and `ref_schema: ""` for a dialect without schemas | R366 |
| Drift, warnings and `dropped` name a table of a schema as text | `users` | `app.users` (a table of `Sql.table` keeps its bare name) | R365 |
| `Sql.Unchecked.query` checks the reply | A missing column of an empty reply gave `Ok([])` | A `Decode` error before any row is read; also for a duplicate column name | R302, R352 |
| PgSession does not send `SET TimeZone = 'UTC'` at connect | A `SET` after the login | The startup parameter only (R293); other drivers keep the `SET` unless they list it in `preset` | R376 |
| PostgreSQL arrays read back | The server's text; no list column written | The text of a JSON array; list columns written by insert and update | R300, R360 to R362 |
| `Dialect` optional fields | | `Reply.columns`, `Connection.prepare!`, `execute_named!`, `preset`, `Pinned.execute_named!` (annotate the records, R327) | R302, R303, R376 |
| New API | | `ready_single`; `Sql.Unchecked.rows`, `cell`, `cell_text`, `read`; `Sql.table_in`; `Conn.prepare!` | R297, R301, R303, R304 |
| postgres-wire additions | | `prepare!`, `execute_prepared!`, `prepare_execute!`, `parse_named`, `bound`, `prepared_message`, `prepared_run`; `receive!` accepts CloseComplete | R375 |

## 14. Native enum and domain columns, the importer and `adopt` (gap 7)

Agent J, commits `551a8ac`, `ea52526`, `181bd6f`, `d43ba27` (WIP subjects), `cfad2de`, `cf6ef1e`, `a737809`, `12ae9d2`, `d513785` and `812c783`, merged at `39adb5e`; decisions R305, R306, R380 to R388.

### 14.1 What was built

| Part | Where |
| --- | --- |
| `Postgres.native_type(proxy, name, Code.prim(T.is_eq))` gives a `NativeType` (the column type and its equal function, R380); the plugin `Postgres.native_types(types, setup)`: DDL writes the type's name with no `CHECK`, a captured value binds as `$n::name`, `==` lowers to `=` | `src/Postgres.roc` |
| The conflict check refuses `native_types` on every dialect but PostgreSQL (R381); `Conn.adopt!` writes a history row and runs no statement | `src/Sql.roc` |
| The importer: a pure module from the catalog rows to the text of a schema module (R382, R384 to R386) | `adapters/basic-cli/PgImport.roc` |
| `MigrateCli import NAME ARGS..` (`--schema S`, repeatable) and `adopt NAME ARGS..` (`--accept-drift`, R383) | `adapters/basic-cli/MigrateCli.roc` |
| The fixture database, its fix-up script, the golden module, the import test app (e2e part `import`); the expects of native types (R388); must-not-compile `native_type_sqlite` with its control | `tests/import/`, `tests/must-compile/native_types.roc`, `tests/must-not-compile/` |
| "Native enum and domain columns" (snippet `native.roc`), "Start from an existing database", the `import` and `adopt` rows of the tool, an `errors.md` row | `docs/guide/types.md`, `migrations.md`, `errors.md` |

### 14.2 Facts

| # | Fact |
| --- | --- |
| F-15j.1 | The entries of a method block `.{ }` are separated by new lines. A comma between them is a parse error |
| F-15j.2 | A derived `is_eq : _` cannot be given to `Code.prim` ("not a definition"). The body of the `is_eq` of a `:=` type is inlined into a `Switch`, which has no SQL form. The function of an opaque `::` type arrives as a `Prim` (hence R380) |
| F-15j.3 | The derived `encoder_for` and `parser_for` of an opaque type do not bind: "this value has no SQL parameter form" (hence R384) |
| F-15j.4 | A `match` or an `if` on a value known at compile time, inside a helper, gives an "unconditional condition" warning. The fix is a helper that takes the value as a parameter |
| F-15j.5 | `imports` is a reserved word. `app` is a Roc keyword, but a valid SQL schema name, so the importer checks SQL names with `name_ok` |
| F-15j.6 | The waits for a slot were long, because the suite of the main checkout ran at the same time. One `fmt` check ran in a medium slot |
| F-15j.7 | A compiler bug. Top-level, test-only opaque types (with derived codecs) in `src/Postgres.roc` made `roc build tests/e2e/rows.roc` stop with SIGSEGV in the post-check pass `boxy_lowering`, every time, after 4 s, on `nightly-reify` 088b758. A bisect on the base: the base with HEAD's `Sql.roc` builds; with HEAD's `Postgres.roc` it crashes; HEAD's `Postgres.roc` without its test section builds. The other apps that import `Postgres` (cli, import, numeric) built. Worked around by R388; a minimal reproduction for the compiler is not made yet (N-15.28) |

### 14.3 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` | core, apps, mnc (after `812c783`), drivers, docs (364 s), e2e, e2e-server: pass; e2e-uniques failed at first (F-15j.7), then passed after `812c783` |
| PostgreSQL differential, DDL, writes | 288, 38 and 51 checks, 0 failed |
| e2e PostgreSQL | cli, import, numeric, arrays, server, http, race: pass; rows failed at first (F-15j.7), then passed after `812c783`; import again after `812c783`: 17 checks pass |
| SQLite (system 3.46.1) differential, DDL | 261 and 33 checks, 0 failed; the golden files did not change |
| `tests/must-compile/native_types.roc` | 338 expects pass |
| Budget (one run, after the last commit, load 12 to 15) | `static_speed` 14.85 s, `dynamic_speed` 70.9 s, `dynamic_dev` 12.71 s, `runtime_one` 15.51 s: within 05 §14.3 |
| Revert checks | 5: the native column as `Text` (9 import checks fail: 42804 on insert, 42883 on the filters, drift); `adopt!` of a recorded file ("a second adopt refuses"); `adopt` with drift ("adopt refuses while the database differs"); another module header ("the module is the golden file"); the conflict check off (must-not-compile `native_type_sqlite` compiles; its control passes) |

Not run again after `812c783`: the docs and drivers parts (that commit only moves the test section of `src/Postgres.roc`).

## 15. The API reference and the docs pass (gap 17)

Agent K; decisions R307, R390 to R394. No `src/` change, so no budget run.

### 15.1 What was built

| Part | Where |
| --- | --- |
| `roc docs` for the five packages, under the bundle names (R390), and an index page that lists them; fails on a failed `roc docs`, a missing `index.html`, or a page with the checkout's path | `scripts/api_docs.sh` |
| A GitHub Pages workflow: on a push to `main` that changes a package (and on request) it builds the reference with the pinned compiler and deploys it (R391). Not run: the Pages setting and the first deploy are the user's | `.github/workflows/docs.yml` |
| A link check of the relative links and anchors of the docs (R393), in the `docs` part of `scripts/all_tests.sh` | `scripts/doc_links.py` |
| The guide index: every page and section, and a table of the sections of the work after 0.0.1 | `docs/guide/README.md` |
| README: links to the guide index and the API reference; `scripts/api_docs.sh` in the development table | `README.md` |
| Links between the sections of waves 1 to 3 (no other change to their text): `postgres.md` (schemas, PgBouncer, named statements, flights, scripts, arrays), `queries.md`, `errors.md`, `types.md`, `migrations.md`, `basic-webserver.md`; the section "The text of dates and times" (N-15.26, R394) | `docs/guide/` |

### 15.2 Facts

| # | Fact |
| --- | --- |
| F-15k.1 | `roc docs` (`nightly-reify` 088b758) builds all five packages with no error and no warning: `src`, `adapters/postgres`, `adapters/basic-cli`, `adapters/basic-webserver`, `postgres-wire/src`. Each probe was its own job: 0.01 s to 0.17 s with a warm cache, `memory.peak` 9 MiB to 35 MiB. The whole script runs in 17 s. The pages have the doc comments (`ready_single`'s `LIMIT 2`, for example). So no package goes to Later (N-15.18) |
| F-15k.2 | `roc docs` names a package after the folder of its `main.roc`: `src` for the package and for roc-postgres-wire, `postgres` for pg-session. It has no option for the name. A symbolic link with the right name works for a package with no dependencies, but not for one with relative dependencies: the compiler resolves `../../src/main.roc` from the path of the link, not of its target (`invalid package dependency`, "Could not load the package at .tmp/src/main.roc: FileNotFound"). Hence the copies of R390 |
| F-15k.3 | A builtin type links to `https://roc-lang.org/docs/main/<Module>`, the upstream site. The fork's own module `Code` (`Code`, `Code.Binds`, `Code.PrimId`, `Code.Value`, `Code.Proxy`, `Code.Ty`, `Code.TypeId`: 122 links) is not an upstream builtin, and the upstream pages of `Str`, `List` and the others describe upstream's builtins, not the fork's (N-15.30) |
| F-15k.4 | A type of another package has no link: in pg-session's pages, `Transport`, `Connection`, `DriverError` and `Request` are plain text; only the builtins are links (N-15.30) |
| F-15k.5 | The repository had no link check. The new one found no broken link or anchor in the 19 docs, before and after the pass. GitHub's anchor rule keeps `_` and drops `.` and `!`: `#raw-sql-sqlunchecked`, `#ping`, `#case-mappings-nest-only-once-before-346` |
| F-15k.6 | The guide said nothing that contradicts N-15.26: no page gave the text of a `Sql.Time` or a `Sql.Timestamp`. `Sql.Date`'s `to_str` (`2024-02-29`) is PostgreSQL's form; only the time and the timestamp differ |

### 15.3 Tests

| Test | Result |
| --- | --- |
| `scripts/api_docs.sh` (one heavy job) | Pass: 5 packages, 5.6 MB, the index page; no page holds the checkout's path |
| `scripts/doc_links.py` on `README.md`, `docs/guide/*.md`, `postgres-wire/README.md`, `examples/README.md` | 19 docs, no broken link |
| Revert check of the link check | The heading `` `ping!` `` renamed in a copy of the guide: 3 broken anchors reported (`basic-webserver.md`, twice in the guide index) |
| `scripts/doc_snippets.py` | Pass (the new index page has no Roc block) |
| `scripts/all_tests.sh` `PARTS=docs` (with the link check, at `3248ddf`) | Pass, 418 s in one heavy job |

## 16. The dialects pass (0.0.3): packages, merge and budget

Planned as 0.0.3; part of release 0.0.2 (03 R498).

The second pass takes the 17 gaps to SQLite, DuckDB, MySQL and SQL Server (03 R395 to R429, the plan's matrix of 19 rows). Wave 1: L1 (shared mechanisms) and L2 (test hooks). Wave 2: one package per engine. Wave 3: J2 (the importer on four dialects), S (the split of the dialects tests) and K2 (the docs pass). The guide's matrix of what was built is `docs/guide/dialects.md`, "The gaps on each dialect" (03 R477).

| Package | Commits | Merged | Decisions |
| --- | --- | --- | --- |
| L1 shared mechanisms | `902989d`, `2905cbf`, `759485b` | `b48a905` | R430 to R434 |
| L2 test hooks | `9850354`, `b89c72a`, `0285ab8` | `71177cf` | R435 to R439 |
| Q SQLite | `ac40437`, `d072e8e`, `4cdf15a` | `eb3108d` | R440 to R444 |
| O SQL Server | `426abd6`, `25e7afa`, `3860c2e`, `31bad26`, `adaf6ab`, `b215e54`, `850c3e2` | `d11747a` | R461 to R468 |
| M DuckDB | `e0d67c4`, `e55f339`, `5902df9`, `1dab9ea`, `d6e7200`, `bb55562`, `9a5a216`, `e1eeb4a`, the merge `1268303` | `aa11b9c` | R445 to R452 |
| N MySQL | `c1cb0a7` to `716fc80`, the merges `08a391c` and `3e6bd52` | `85d2469` | R453 to R460 |

Budget (seconds; limits of 05 §14.3), each package on its branch, under load:

| Row | Limit | L1 | Q | O | M | N |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `static_speed` | 30 | 23.98 | 13.21 | 16.73 | 15.4 | 35.6 (over, at load 14 to 28) |
| `dynamic_speed` | 150 | 78.68 | 75.77 | 71.59 | 67.5 | |
| `dynamic_dev` | 20 | 10.4 | 9.85 | 10.3 | 9.4 | 37.7 (over; 9 before the merge, F-15n.7) |
| `runtime_one` | 30 | 15.63 | 14.17 | 18.51 | 13.6 | |

N's rows passed before its merge and failed on the merged code under a load of 14 to 28; `main` at `aa11b9c`, without N, gave 30.4 s for `dynamic_dev` under the same load. The limits were not changed. A run at low load on the merged `main` is owed (F-15n.7).

Engine suites after each package (checks, 0 failed):

| Engine | Differential | Schema | Writes | e2e |
| --- | ---: | ---: | ---: | --- |
| SQLite (3.37.2 and 3.46.1) | 261 | 33 | 48 | `dialects lite` 10 of 10 |
| DuckDB 2.0.1 | 279 (was 267) | 35 (was 30) | 50 (was 48) | cli, uniques, nested, dialects, rows |
| MySQL 8.4 | 268 | 39 | 28 | cli, race, uniques, nested, rows, dialects |
| SQL Server 2022 | 263 | 37 | 43 | `dialects ms` 10 of 10, rows |
| PostgreSQL 15 (L1 only) | 288 | 38 | 51 | |

The golden files changed by additions only.

## 17. Wave 1: shared mechanisms and test hooks (L1, L2)

### 17.1 What was built

| Part | Where |
| --- | --- |
| `Spec.refused_prims ?:` (a lambda that calls a listed prim stops the build) and `Spec.numeric_any ?:` (the form of a captured `Sql.Numeric`), with the bind fit check (R430 to R432) | `src/Dialect.roc`, `src/Translate.roc`, `src/Render.roc`, `src/Bind.roc` |
| The `native_types` allow-list (`postgres`, `duckdb`, `mysql`) and SQL Server's own text (R433) | `src/Sql.roc` |
| The reply check's type names of the other engines (R434) | `src/Decode.roc` |
| The dialects app `tests/e2e/dialects.roc` and one module per engine (`SecondLite`, `SecondDuck`, `SecondMy`, `SecondMs`), with `scripts : [Runs, Unsupported, RelayRefuses]` (R436); `rows.roc` under the relays; the relays' `script` line, `no_script()` and `server(..)`; one case list per engine in the differential, schema and writes suites; the e2e part `dialects` and `E2E_RELAY_PARTS` | `tests/`, `scripts/e2e.sh`, `scripts/all_tests.sh` |

### 17.2 Facts

| # | Fact |
| --- | --- |
| F-15l1.1 | A captured `List(Sql.Numeric)` in `contains` is refused on every dialect |
| F-15l1.2 | A row of `errors.md` that names a case must quote text that is in that case's `.expected` file, so the SQL Server `native_types` row had an empty case cell until package O added its case |
| F-15l1.3 | SQLite's `native_types` conflict text says the plugin "is for PostgreSQL"; DuckDB and MySQL take it too. The text is code (`src/Sql.roc`) and the golden `native_type_sqlite.expected`: not changed yet; the guide says it (K2) |
| F-15l2.1 | The SQL Server relay's `FOR JSON PATH` refused an unnamed column (13605), so `ping!`'s fallback `SELECT 1` failed there. Fixed by O (R466) |
| F-15l2.2 | `rows.roc` in mode `ms`: "two columns of one name" failed with 13601, which stopped the whole SQL Server e2e. Fixed by O (R466) |
| F-15l2.3 | A 13605 inside a transaction ended the transaction (`COMMIT` then gave 3902). Fixed with F-15l2.1 |
| R435 probe | `Json.parse` fills a present `?:` field of a record; an absent one is `Err(MissingField)` when read |

### 17.3 Tests

| Test | Result |
| --- | --- |
| Every engine after L1 | Unchanged: SQLite 261/33/48 (both libraries), DuckDB 267/30/48, MySQL 256/33/28, SQL Server differential 253, PostgreSQL 288/38/51 |
| L2's common checks | Pass on the four engines, but SQL Server's `SELECT 1` (expected to fail until O, F-15l2.1) |

## 18. SQLite (Q)

### 18.1 What was built

| Part | Where |
| --- | --- |
| `sqlite_classify` fills `table`, `column` and `constraint` of `info` from SQLite's message (R440); the runner's unique errors carry them | `src/Dialect.roc` |
| `Sqlite.numeric_refused`, a text of its own for `Sql.Numeric` (R441, N-15.13 closed) | `src/Sqlite.roc` |
| `SqliteCli.script!` on `Connection` and `Pinned` (R442); `SqliteServer` unchanged | `adapters/basic-cli/SqliteCli.roc` |
| "Server errors", "Scripts", "Exact decimals", "What a driver may add"; `errors.md` rows (R443) | `docs/guide/sqlite.md`, `errors.md` |

### 18.2 Facts

| # | Fact |
| --- | --- |
| F-15q.1 | The text of `NoForm` was fixed in its wording |
| F-15q.2 | `Def.numeric(c, 39, 18)` on SQLite gives `Dec`'s text: it is `Dec`'s AST value |
| F-15q.3 | A comparison of a whole SQLite `Server(..)` error needs its table and column now, since `info` has them |
| F-15q.4 | The `all_tests.sh` part `e2e` (the cli build and run) does not fit in 600 s under load |
| F-15q.5 | The `native_types` text of SQLite was left to K2 (see F-15l1.3) |

### 18.3 Tests

SQLite 261/33/48 on both libraries, golden files unchanged; `dialects lite` 10 of 10. Budget in §16.

## 19. DuckDB (M)

### 19.1 What was built

| Part | Where |
| --- | --- |
| The classifier fills `column`, `table` and `detail` (R445); `unique_columns` by key columns (R446) | `src/Duckdb.roc`, `src/Sql.roc` |
| `schemas`: `"s"."t"`, `CREATE SCHEMA`, a sequence in its table's schema (`Migrations.sequence_in_schema ?:`), `SetSchema` and a foreign key to another schema refused, the catalog of every schema (R447) | `src/Duckdb.roc`, `src/Dialect.roc`, `src/Migrate.roc` |
| `DECIMAL(p, s)` up to 38 (R448), `numeric_any` `{ 38, 18 }` (R449) | `src/Duckdb.roc` |
| List slots through a JSON cast (R450); enums through `Postgres.native_types` (R451) | `src/Duckdb.roc`, `src/Postgres.roc` |
| The relay: `script` (R452), reply `columns`, `LIST` cells as JSON, `DECIMAL`, `ENUM` and more types by chunks | `tests/relay_duckdb.py` |
| The guide page's sections; must-not-compile `duckdb_fk_other_schema` with its control | `docs/guide/duckdb.md`, `tests/` |

### 19.2 Facts

| # | Fact |
| --- | --- |
| F-15m.1 | Arithmetic with a captured `Sql.Numeric` has 18 more places of scale (`price * k` is `1.650000000000000000000`, Roc `1.65000`): an equal value, another text |
| F-15m.2 | An alias type loses its alias in DuckDB's catalog (`CREATE TYPE pos AS INTEGER` reads back as `INTEGER`), hence enums only |
| F-15m.3 | DuckDB 2.0's catalog queries need its lambda syntax (`lambda x: ..`) |
| F-15m.4 | A NULL `ENUM` came as `""` through the relay's value path (fixed: enums by chunks, `e1eeb4a`) |
| F-15m.5 | A cast to `VARCHAR[]` of a list text mangles elements with `,` or quotes (hence the JSON cast) |
| F-15m.6 | The build of `tests/e2e/dialects.roc` took 562 s and 4.67 GB under load |
| F-15m.7 | A sequence's name with its schema is opt-in (`sequence_in_schema`), so the other dialects keep theirs |

### 19.3 Tests

DuckDB 279/35/50 (was 267/30/48), golden files by additions; e2e `cli duck`, `uniques`, `nested`, `dialects`, `rows` pass. Budget in §16.

## 20. MySQL (N)

### 20.1 What was built

| Part | Where |
| --- | --- |
| The classifier fills `info` from the message (R453) | `src/Mysql.roc` |
| `schemas` as databases: `CREATE DATABASE`, `RENAME TABLE`, the catalog of every database (R454); a foreign key from `Sql.table_in` to `Sql.table` refused (R459) | `src/Mysql.roc` |
| `DECIMAL(p, s)` up to 65 and 30, `numeric_any` `{ 65, 30 }`, `*` refused (R455); `round_to` with captured places refused (R460) | `src/Mysql.roc` |
| `Mysql.enum_type` (R456) | `src/Mysql.roc` |
| The relay: scripts through MySQL Shell's splitter (R457), reply `columns`, its own side script (R458) | `tests/relay_mysql.py`, `tests/relay/mysqlsh_side.py` |
| The guide page's sections; must-not-compile `numeric_times_mysql`, `schema_array_mysql`, `mysql_enum_empty`, `mysql_fk_to_session`, `numeric_precision_mysql`, each with its control | `docs/guide/mysql.md`, `tests/` |

### 20.2 Facts

| # | Fact |
| --- | --- |
| F-15n.1 | The relay's container mount ran the side script of another checkout, not the worktree's (R458) |
| F-15n.2 | Error 1062 names the table but not its database, so `unique_columns` cannot tell two tables of one name in two databases apart when their keys have one name |
| F-15n.3 | An unqualified foreign key target is looked up in the referencing table's own database (1824), hence R459 |
| F-15n.4 | `Sql.create` wrote PostgreSQL's `CREATE SCHEMA` on every dialect; the same as F-15o.2, fixed by `schema_create` (R464) |
| F-15n.5 | A captured `Sql.Numeric` has scale 30 on MySQL (`numeric_any`), so arithmetic with it has 30 places |
| F-15n.6 | The build of `tests/e2e/dialects.roc` was killed at 601 s under load, then took 505 s and 4.6 GB: the app must be split per engine (package S) |
| F-15n.7 | The budget failed on the merged code under a load of 14 to 28 (`dynamic_dev` 37.7 s and a kill at 80 s; `static_speed` 35.6 s); the same rows passed before the merge (`dynamic_dev` 9 s), and `main` without N gave 30.4 s under the same load: the load, not the code. Rerun at low load |
| F-15n.8 | MySQL Shell names the type of `COUNT(*)` `INT`; the "schema refused" message shows the bare table name; `verify!` reads every database of a shared server, so `SecondMy` filters drift to its own databases |

### 20.3 Tests

MySQL differential 268, schema 39, writes 28, 0 failed; golden files by additions (differential +12, schema +6); e2e cli, race, uniques, nested, rows, dialects pass; `all_tests.sh` parts pass. Budget in §16.

## 21. SQL Server (O)

### 21.1 What was built

| Part | Where |
| --- | --- |
| The classifier fills `info` from 2627, 2601, 547 and 515 (R461) | `src/Mssql.roc` |
| `schemas`: `[s].[t]`, `CREATE SCHEMA` through `EXEC`, `ALTER SCHEMA .. TRANSFER`, qualified `sp_rename`, the catalog of every schema (R463, R468); `Sql.create` writes each schema in the dialect's form (`Schema.Table.schema_create`, R464) | `src/Mssql.roc`, `src/Schema.roc`, `src/Sql.roc` |
| `DECIMAL(p, s)` up to 38, `numeric_any` `{ 38, 18 }`, `+`, `-`, `*`, `round_to` refused, unary `-` kept (R462, R467) | `src/Mssql.roc` |
| The relay: each read described first, unnamed or repeated columns through `#reify_r` (R466), reply `columns`, scripts through `EXEC (@s)`, the error's `context` | `tests/relay_mssql.py` |
| The guide page's sections; must-not-compile `numeric_plus_mssql`, `numeric_precision_mssql`, `schema_array_mssql`, `native_type_mssql`, each with its control | `docs/guide/mssql.md`, `tests/` |

### 21.2 Facts

| # | Fact |
| --- | --- |
| F-15o.1 | The build of `tests/e2e/dialects.roc` took 599 s, 505 s and 463 s under load, 4 GB: it passes 600 s once M and N add checks, so it must be split per engine (package S) |
| F-15o.2 | `Sql.create` wrote PostgreSQL's `CREATE SCHEMA` on every dialect (fixed by R464; MySQL needs `CREATE DATABASE`) |
| F-15o.3 | Two tables of one name in two schemas, each with an identity column, collide on `<t>_id_seq` in the session's schema (R465) |
| F-15o.4 | A captured `Sql.Numeric` with more than 20 integer digits cannot bind on SQL Server (`DECIMAL(38, 18)`): the bind error of R407 |
| F-15o.5 | A script whose `EXEC` leaves a transaction open is error 266, and the transaction stays open |
| F-15o.6 | The doc comments of `Sql.table_in` and `Sql.Numeric` and the `errors.md` row of `Sql.Numeric` were out of date (fixed by K2, §22) |

### 21.3 Tests

SQL Server differential 263, schema 37, writes 43, 0 failed; golden files by additions (differential +10, schema +5, writes +1); `dialects ms` 10 of 10; `rows` in mode `ms` passes. Not run again: the `all_tests.sh` parts `e2e` and `e2e-server`. Budget in §16.

## 22. The docs pass (K2) and the 0.0.3 notes

K2 (R477 to R479) changed text only: the guide, the design docs and doc comments in `src/` (no code).

### 22.1 What was built

| Part | Where |
| --- | --- |
| "The gaps on each dialect": the 19 rows on five dialects, each cell linked (R477) | `docs/guide/dialects.md` |
| The type table's rows for native types, `Sql.Numeric` and lists on each dialect; "Exact decimals on the other dialects"; a table of native types on five dialects; the rows of what differs (R478) | `docs/guide/types.md` |
| The scripts of five engines in one table | `docs/guide/queries.md` |
| "Tables of schemas" for four dialects, and the plan rows of DuckDB, MySQL and SQL Server (R479) | `docs/guide/migrations.md` |
| Outdated texts fixed: `errors.md` (`table_in`, `Sql.Numeric`, the reply check); `sqlite.md` (native types, schemas, lists); the guide index and the README rows; links from each dialect page to the matrix and the scripts table | `docs/guide/`, `README.md` |
| Doc comments: `Sql.Numeric`, `Def.numeric`, `table_in`, `unique_columns`, `Unchecked.query`, `Rows`, `script`, `Numeric.encoder_for`, `Dialect.ServerError`, `Postgres.native_types`, `Decode.parse_decimal_text` | `src/` |
| Decisions R395 to R468 and R477 to R479 | `docs/design/03-decisions.md` |

### 22.2 Facts

| # | Fact |
| --- | --- |
| F-15k2.1 | The full reports of the wave packages were not available to K2, only their summaries; the coordinator filled R437 to R439, R453 and F-15n.4, n.5, n.8 from the full reports |
| F-15k2.2 | The anchor `#tables-of-schemas-postgresql` is gone (R479); a link of another package's branch to it fails the link check |

### 22.3 Breaks and additions for the 0.0.3 notes

These rows go into the 0.0.2 notes, after the rows of §6 and §13 (03 R498).

| Change | Old form | New form | Decision |
| --- | --- | --- | --- |
| `Def.numeric` above precision 38 on DuckDB and SQL Server | Clamped to `DECIMAL(38, s)` | Refused at build time; `(39, 18)` stays `DECIMAL(38, 18)` | R406 |
| `Sql.Numeric` on DuckDB, MySQL, SQL Server | Refused without `Def.numeric`; a captured value refused | A captured value binds in the widest `DECIMAL`, checked, never rounded; arithmetic where exact | R407, R408 |
| `sp_rename` paths on SQL Server | Always unqualified | Qualified for a table of `Sql.table_in` (new) | R405 |
| The `native_types` conflict on SQL Server | "is for PostgreSQL" | Its own text | R415 |
| DuckDB list cells | A cell no app could read | The text of a JSON array (R300) | R420 |
| `info` of a server error on SQLite, DuckDB, MySQL, SQL Server | Names `""` | Filled from the message; a full comparison of a `Server(..)` value must include them (F-15q.3) | R397 |
| `CREATE SCHEMA` of `Sql.create` | PostgreSQL's text on every dialect | The dialect's form | R464 |
| New API | | `schemas` on `Duckdb.Caps`, `Mysql.Caps`, `Mssql.Caps`; `Mysql.enum_type`; `Postgres.native_types` on DuckDB and MySQL; `Spec.refused_prims ?:`, `Spec.numeric_any ?:`, `Migrations.sequence_in_schema ?:`; `SqliteCli.script!`; `MigrateCli import` on four more dialects (J2) | R402, R417, R418, R430 to R433, R447 |
| The `native_types` conflict on SQLite and other dialects | "is for PostgreSQL" | "is for PostgreSQL, DuckDB and MySQL" (F) | R484 |
| `verify!` and plans on MySQL: a nullable column with a named check (`U8`, `I8`, `U16`, `U32`, `Bool`) | Drift "smallint, and the schema says smallint constraint .." | No drift; the type ends before `CONSTRAINT` (F) | R483 |
| **Breaking**: database errors come tagged `Db(..)` (E24, note 24 §6): `Sql.connect!`, `conn.run!`, `ping!`, `prepare!`, `migrate!`, `adopt!`, `verify!`, `Sql.plan`, `Sql.check`, `Plan.renaming`, `Plan.renaming_table`, `Sql.migration`, `to_sql`, `checked`, `params`, `params_with` | `Try(a, Sql.Error)`; `main!` tagged each call (`? \|e\| Db(e)`, `.map_err(\|e\| Db(e))`); matches `Err(Server(..))`, `Err(e) => e.to_str()` | `Try(a, [Db(Sql.Error)])`, as `tx.run!`: `conn.run!(q)?` merges in `main!`; `Err(Db(Server(..)))`, `Err(Db(e)) => Sql.error_text(e)`, `Err(Db(Server(s))) => s.info()`, `result.map_err(\|Db(e)\| e)` for a function of a bare `Sql.Error`. An old `r == Err(RolledBack)` compiles and is never true. A generated `Migrations.roc`: `all : Try(List(Sql.Migration), [Db(Sql.Error)])` (run `plan` or `files` once). `Sql.Error` is a plain tag union (E24b): `e.to_str()` becomes `Sql.error_text(e)`, `e.info()` becomes `s.info()` on `Server(s)`; a leftover `\|e\| Db(e)` is a type error only where read as a `Sql.Error` | R487 to R497 |

## 23. The last follow-up of the dialects pass (F)

F (R483 to R486) fixed F-15j2.1 and F-15l1.3 and split the import app (F-15j2.2).

### 23.1 What was built

| Part | Where |
| --- | --- |
| A top-level ` CONSTRAINT ` ends a snapshot column's type (R483); an expect of three column texts, and a MySQL `verify!` expect of a nullable `U8` against `COLUMN_TYPE` `smallint` | `src/Migrate.roc` (`column_of`), `src/Mysql.roc` |
| SQLite's `native_types` conflict names PostgreSQL, DuckDB and MySQL (R484) | `src/Sql.roc`, `tests/must-not-compile/native_type_sqlite.expected`, `docs/guide/errors.md`, `sqlite.md`, `types.md` |
| The import app, one per engine, with `ImportCommon.roc` (R485); MySQL's `level` nullable again (R486) | `tests/import/`, `scripts/e2e.sh` (part import), `scripts/all_tests.sh` (part drivers) |

### 23.2 Facts

| # | Fact |
| --- | --- |
| F-15f.1 | The cause of F-15j2.1 was the shared snapshot reader: `Migrate.column_of` ended the type at ` GENERATED `, ` NOT NULL`, ` DEFAULT (` or ` CHECK (`, so a nullable column whose check has a name (MySQL, SQL Server) got the type `SMALLINT CONSTRAINT "t_c_check"`. SQL Server's `catalog_type` cut it with `bare_type`; MySQL's did not. PostgreSQL, SQLite and DuckDB write no name on a column constraint (`Dialect.column_def`), and their live types come from the catalog (`pragma_table_xinfo` on SQLite), so they did not meet it. Revert check: without the fix, `roc test src/internal.roc` fails the two new expects (586 passed, 2 failed), and `dialects_my` fails "after the fix-up, verify! finds no drift": ``the column `people.level` is smallint, and the schema says smallint constraint "people_level_check"`` |
| F-15f.2 | Under an I/O pressure of 80 to 90 % (`/proc/pressure/io`, full avg60 78), the SQLite import run took 330 s, every commit waiting on the ext4 journal (state D, `jbd2_log_wait_commit`); `scripts/e2e.sh` kills it at its 60 s cap. J2's binary of the one app did the same. At a pressure of 2 % it passed within the cap. The MySQL suites timed out the same way (`relay_common.Timeout`, the relay's 20 s per request; a `DROP DATABASE` 36 s in "checking permissions"); each passed when the pressure fell. Caps and timeouts not changed |
| F-15f.3 | The import builds after the split, under a load of 17 to 40: SQLite 289 s / 2.9 GB, DuckDB 135 s / 1.7 GB, MySQL 175 s / 1.8 GB, SQL Server 278 s / 2.2 GB (the one app: 449 to 467 s, 4.3 GB). SQLite's is the largest: it holds the whole `MigrateCli` tool and `SqliteCli` |
| F-15f.4 | `tests/import/dialects.roc` had no `check` line in `all_tests.sh`; the four new apps have one each in part drivers (1 to 7 s each) |

## 24. Coordinator, after E24b

| # | Fact |
| --- | --- |
| F-15n.7 (closed) | Budget at the merged heads: all four rows within limits at 4e3fd2d, 7636179 (97 s) and e198a37 (85 s), and in E24b's own run at a load of 7.6 to 11.6. The over-limit run was load. Limits unchanged |
| F-15c.1 | The pin moved to reify `ca3c36c` (7636179): `088b758` crashed (SIGSEGV in boxy_lowering) building examples/shop/server.roc and the PostgreSQL driver test on main after E24. The full suite passed on `ca3c36c` at 7636179 and at e198a37 |
| F-15c.2 | `scripts/pg15_local.sh start` returned once the socket existed; after an unclean stop the server was still in recovery and pg-e2e-cli failed with 57P03 ("the database system is starting up"). `start` now waits for `SELECT 1` (6a99e09); the rerun passed |
| F-15c.3 | `snapshot_check.sh`'s 60 s run cap is load-sensitive (an empty `up1.log` at 17805a9; the rerun passed). Cap not changed |
| F-15c.4 | `PARTS=docs` took 342 to 554 s of its 600 s cap, so `scripts/all_tests.sh` splits it into `docs-snippets` (snippets, links, snippet apps: 101 s), `docs-snapshot` (`SNAPSHOT_STEPS=checks`: the apps' `Sql.check` and the teeth, about 55 s cold, 1 s warm) and `docs-migrate-tool` (`SNAPSHOT_STEPS=tool`: MigrateCli, three builds, 261 s), at a load of 4 to 16; `docs` still names all three. The tool runs' 60 s cap (F-15c.3) is unchanged and the split does not shorten those runs, only the job around them |
| F-15c.5 | After the 0.0.2 release, CI on bb07f99 failed twice. (a) The PostgreSQL image's init server answers on the socket and then restarts, so the smoke and engine cases found no socket. The CI waits now use `pg_isready` over TCP (443a99d). (b) `ca3c36c` crashed with a SIGSEGV in boxy_lowering at address 0x0 building examples/shop/server.roc in job e2e. It was intermittent and never reproduced locally; three Debug builds of the reify peer passed |
| F-15c.6 | F-24.16: on `ca3c36c`, tests/differential/Case.roc without the F-24.13 workaround (`steps : Try(List(Sql.Step), [Db(Sql.Error)])`) crashes `roc check` with a SIGSEGV. Reify `8d2a5d2` checks it ("No errors found"). The revert of the workaround waits on branch f2416-no-workaround (381dc20) for the pin |
| F-15c.7 | The full suite on `8d2a5d2` at 443a99d: every part passes except pg-examples and pg-wire, which crash in boxy_lowering (SIGSEGV, the fault address ends in `230`) building examples/shop/server.roc and adapters/postgres/tests/driver.roc. This depends on the cache state: with that suite's cache dir (`.cache/roc-8d2a5d2`) the driver crashes 7 runs of 7, while with a fresh cache both parts pass (117 s, 64 s), cold and warm. The same cache passed the driver build 3 of 3 just before it began crashing, and a `cp -a` copy of it at another path rebuilds everything and passes. Reported to the reify peer with the repro; the cache dir is kept as it is. Cause (found by the reify peer): `tests/e2e/cli.roc` evaluates Duckdb and Postgres in one compile-time program, and a shared restore worker made a stored value in Postgres's cache entry name a Duckdb root; a later build without Duckdb (the driver) restores it and crashes. Repro: build tests/e2e/cli.roc and then the driver, on a fresh cache. The cache path is part of the key, so the copy was cold. The fix is due in the next reify nightly. Until then only a fresh cache dir for the crashing build is known to avoid it. The pin stays on `ca3c36c` until a fix lands. The MySQL and SQL Server parts failed first only because a host reboot had stopped their containers; after `docker start` they all passed |
| F-15c.8 | `bundle-part-cli` failed once with DownloadFailed: a race with the local HTTP server of `bundle_test.sh`. The rerun passed |
| F-15c.9 | The pin moved to reify `dcc7c46`, which fixes F-15c.7 (a cache entry now names the constant and its type; CACHE_VERSION 283). The full suite passed on `dcc7c46` at 37fa9e4 with a fresh cache, the cli build before the driver included (51 parts; the MySQL and SQL Server parts after `docker start`, the containers again stopped by a host reboot). F-24.16 is resolved by the pin: the F-24.13 workaround is reverted (branch f2416-no-workaround) |

## 25. The pool check of the 26000 retry (N-15.21)

The PgBouncer pool check of R375 (`named!` in `adapters/postgres/tests/driver.roc`) now has two free server connections without the name when the run comes. `scripts/pg_bouncer.sh` sets `default_pool_size = 3` (was 2) and `server_round_robin = 1`. h1 and h2 hold two server connections in transactions, the text is prepared on the third, h3 holds that one, then h1 and h2 commit. A new check reads `pg_backend_pid()` in each held transaction and asserts three different server connections. No change in `src/` or in the adapter.

| # | Fact |
| --- | --- |
| F-15p.1 | PgBouncer 1.26.1 hands out its idle server connections LIFO by default: a connection that a client releases is the next one given out. A retry in two writes (prepare, then execute) therefore lands both writes on one server connection, however many are free, so no pool size alone tells it from the one-write retry. With `server_round_robin = 1` a released connection goes last. With `max_prepared_statements = 0`, the run goes to h1's connection (26000); a one-write retry runs on h2's and passes; a two-part retry prepares on h2's and executes on h1's again: `26000 prepared statement "r1947d824e696c2dbfc665a3a" does not exist`. Revert check (the retry made two writes, `PgWire.prepare!` then `PgWire.execute_prepared!`): the check failed 3 runs of 3; with `server_round_robin = 0` the same mutant passed. The forcing is deterministic: the pool has three server connections and no other client |

| Test | Result |
| --- | --- |
| `pg_driver.sh` (`PG_AUTH=1`, PgBouncer at 0 and at 200) | 124 driver checks each, 0 failed; differential 288 of 288 each (60 to 64 s per job) |

## 26. App size (package E-size)

From a size analysis of the apps on `ca3c36c` (an internal report; its measure is R175's, `.text + .rodata + .data.rel.ro`). Five changes, one commit each, on reify `dcc7c46`. The programs: `shop` (examples/shop/server.roc), `tasks` (examples/tasks/cli.roc), `sq_pg8` and `sq_lite8` (basic-cli apps that run the 8 static budget shapes through `PgCli` and `SqliteCli`), and `sq_pg7` (the first 7 shapes: no captured insert).

| Step | Change | shop | tasks | sq_pg8 | sq_lite8 |
| --- | --- | ---: | ---: | ---: | ---: |
| before | `ca40c72` | 7,381,517 | 5,885,278 | 3,015,038 | 2,670,918 |
| 1 | Loop sorts in place of `List.sort_with` (`Sort.by_text`, `Sort.by_int`; `Canon.sorted`, the SQLite catalog's key order, `Translate`'s output order, `MigrateCli`, `DuckImport`) | -209,392 | -798,784 | 0 | +304 |
| 2 | One send path for all result types: `run_core!` and `tx_core!` over `Payload({})` (`core_of`); `expanded` and `requests_of` monomorphic | -47,712 | -120,352 | +1,728 | -10,896 |
| 3 | `Batch.expand` only through `Batch.expander`, which a captured insert's payload holds (the R166 pattern) | -8,728 | -8,976 | -9,232 | -8,360 |
| 4 | `Sql.error_text` in place of `Str.inspect` of a `Sql.Error` (examples, guide, `MigrateCli`) | -3,952 | -71,872 | 0 | 0 |
| 5 | The shop's server runs `migrate!` alone at start; `verify!` is the tool's `up` (R499) | -657,984 | | | |
| after | | 6,453,749 | 4,885,294 | 3,007,534 | 2,651,966 |
| total | | -927,768 (-12.6 %) | -999,984 (-17.0 %) | -7,504 | -18,952 |

Step 3 on an app without a captured insert: `sq_pg7` 3,012,574 to 2,960,830 (-51,744); the text of `Batch.expand`'s errors is gone from its binary. `sq_pg8`'s eighth shape is a captured insert, so it keeps `expand`.

The budget's bytes (R175, this tree against the reference `ca40c72`, built by the same script):

| Row | reference sum | sum | delta | time (s), reference / this tree |
| --- | ---: | ---: | ---: | --- |
| static_speed | 944,734 | 936,910 | -7,824 | 18.95 / 19.17 |
| dynamic_speed | 3,233,486 | 2,516,358 | -717,128 | 118.06 / 42.56 |
| dynamic_dev | 9,688 | 9,688 | 0 | 17.82 / 17.80 |
| runtime_one | 1,071,190 | 1,009,854 | -61,336 | 23.18 / 22.60 |

| # | Fact |
| --- | --- |
| F-15q.1 | The builtin sort is the largest single cost that the analysis named: 209 KB in the shop (`Canon.sorted` of `verify!`), 799 KB in tasks (the translator's output order and the SQLite catalog) and 717 KB in `dynamic_speed`, which also builds 2.8 times faster without it (118 s to 43 s on a quiet machine). The loop sort `Sort` orders by keys (`List(Str)` or `List(I64)`), not by a comparator, so no function is passed down (08 §7 item 2). It is stable; a mutant that takes the right item on a tie fails 5 of its 10 expects, among them the one that compares it with `List.sort_with` on ties, so the builtin is stable too and the order is unchanged |
| F-15q.2 | The monomorphic send path saves where an app has many result types and a transaction path (tasks -120 KB, shop -48 KB); in `sq_pg8` it is +1.7 KB (LLVM inlined the core back into each caller), under R175's +16 KB for a row that is not `static_speed`. `static_speed` is -7.8 KB over steps 1 to 4 |
| F-15q.3 | The analysis counted 50 KB for `Batch.expand` in every app; that is so only in an app without a captured insert (`sq_pg7` -52 KB). The shop, tasks and `sq_pg8` have one, so they keep it; their 9 KB is the call that no longer inlines `expand` into the send path |
| F-15q.4 | In tasks, the derived `Str.inspect` of `Sql.Error` was 72 KB; the shop already printed with `error_text`, and its `CapacityExhausted` test (`Str.inspect(e).contains(..)`) brought the inspect back in: it is now a match on `Connection(why)`, as in the guide's `unavailable!` |
| F-15q.5 | After step 1, `verify!` is 658 KB of the shop (9.3 %; 867 KB before step 1). R499 moves it to the tool's `up`, which the examples' deploy already ran before the server |
| F-15q.6 | `Str.inspect` stays where the text is not a `Sql.Error` or a golden depends on it: `MigrateCli`'s `ran [..], recorded [..], newer [..]` (matched by `scripts/snapshot_check.sh`) and its platform errors (`Path`, `Stdout`); the shop's `migrations: ran [..]` (matched by `scripts/examples.sh`) and its JSON error; `PgCli` and `PgServer` (TCP errors); `SqliteServer` and `PgSession` (platform and URL errors); the tests (`tests/`, `adapters/postgres/tests/`: their goldens). The guide's `Str.inspect(top_ms(5).params())` (dialects.md) prints parameters, not an error, and stays |
| F-15q.7 | The `docs` part of `scripts/all_tests.sh` (its three parts in one job) reached 600 s at a load of about 55 (24 cores) in the snapshot check's teeth step, and was killed: not a failure of a check. Its parts ran one per job |
| F-15q.9 | `tests/e2e/cli.roc` did not build in 600 s on this tree or on the reference tree (load 10 to 60, a cold cache); it built in one job of three heavy slots with `--long` (641 s, peak 4.1 GB). Its sum is 25,583,662 (26,785,998 in the analysis, on `ca3c36c`). `e2e-build-dialects_my` failed once with `rcrt1.o` missing from basic-cli's package in the home cache, while another session unpacked it again (the suite's build steps set no `XDG_CACHE_HOME`); it built on a rerun with the worktree's cache |
| F-15q.8 | All four budget rows are within their limits (17.8 s of 20, 22.6 s of 30 on a load of about 11). The first runs of `dynamic_dev` and `runtime_one` were over (24.2 s, 49.2 s) at a load of about 60 from other sessions, and so were the reference tree's (23.2 s, 46.8 s) |

| Test | Result |
| --- | --- |
| `scripts/all_tests.sh`, one part per job | core, apps, mnc, drivers, docs-snippets, docs-snapshot, docs-migrate-tool, e2e, e2e-server, e2e-uniques, e2e-dialects: all passed (docs-migrate-tool on a rerun, F-15q.7) |
| `src/internal.roc` expects | 598 passed; the stable-tie mutant of `Sort` fails 5 |
| `adapters/basic-cli` expects | 803 passed |
| Differential | PostgreSQL 288, through the driver 288, SQLite 3.37.2 261, 3.46.1 261, DuckDB 279, MySQL 268, SQL Server 263: 0 failed |
| Schema, writes | 0 failed on all five engines |
| e2e apps | PostgreSQL cli, server, http, race, numeric, arrays, rows, import; SQLite 3.37.2 and system; DuckDB, MySQL, SQL Server: all passed |
| Examples | shop on PostgreSQL (`tests/shop_http.py`, 30 ok), tasks on SQLite: passed |
| `pg-wire` | wire and driver checks passed |

## 27. The cli app split (package E-split)

`tests/e2e/cli.roc` (SqliteCli and PgCli; five modes: SQLite native and `pipe`, `pg`, `duck`, `my`, `ms`) took about 530 s warm and over 600 s cold, so the capped job killed it (F-15q.9; `bundle_test.sh` step `cli` timed out at 600 s twice at a load of 7). It is now five apps, one per engine, as the import apps were split (F-15f.3). On reify `dcc7c46`.

### 27.1 What was built

| Part | Where |
| --- | --- |
| One app per engine: `cli_lite.roc` (SqliteCli, native and `pipe`: Club, Raw, Bank, Migrations on SQLite, the R488 merge check), `cli_pg.roc` (PgCli: BankPg, the deadlock, Raw, Migrations on PostgreSQL), `cli_duck.roc`, `cli_my.roc`, `cli_ms.roc` (pipe: the engine's Tx module, Raw, its Migrations run). `tests/e2e/cli.roc` removed | `tests/e2e/` |
| The pipe driver of the old app (`{ conn, pinned, request }` lines, no script lines) and the report line, shared; the app passes its line exchange, as `DialectsCommon.pipe_driver` does | `tests/e2e/CliPipe.roc` |
| Each engine's run uses its app: `.tmp/e2e/cli_lite` (no LIBRARY, a SQLite LIBRARY through `tests/e2e.py`), `cli_pg` (`postgres`, part cli), `cli_duck`, `cli_my`, `cli_ms` (relay part cli). A run builds only the app it runs; `E2E_BUILD_ONLY=1` with a LIBRARY builds the apps of that LIBRARY | `scripts/e2e.sh` |
| `roc check` of the five apps (part drivers) | `scripts/all_tests.sh` |
| Step `cli` builds and runs `cli_lite` (and checks `server_pg.roc`); a new step `cli-pg` builds and runs `cli_pg` on PGHOST. Both together did not fit one cold job (F-15r.3) | `scripts/bundle_test.sh` |
| Comments that named `cli.roc` and its modes | `tests/e2e.py`, `tests/e2e/*.roc`, `tests/import/main.roc`, `.github/workflows/tests.yaml` |

The CI workflow runs `scripts/e2e.sh` and `scripts/bundle_test.sh` with no parts, so it builds the five apps and runs both bundle steps with no change but a comment.

### 27.2 Facts

| # | Fact |
| --- | --- |
| F-15r.1 | The cause is LLVM, not compile-time evaluation. `roc build --timings` of `cli_ms` with an empty cache: type checking 1.1 s, shared lowering and compile-time evaluation 17.8 s, specializing 3.4 s, LLVM optimize and emit 309 s of 333 s (one thread; InstCombine 45 s, X86 instruction selection 32 s). The old app gave LLVM one module with the code of all five engines' runs: five `Raw.run_all!` instances, `Migrations.run_all!` for SQLite and PostgreSQL, `run_duck!`, `run_my!`, `run_ms!`, five `exprs!` instances, Club, Bank, BankPg, DuckTx, MyTx, MsTx, and both SqliteCli and PgCli (with postgres-wire). Each mode ran one engine's share. One app per engine gives LLVM one engine's share |
| F-15r.2 | Cold builds (empty `ROC_CACHE_DIR`), each alone in one `job.sh heavy --peak` job, at a load of 7 to 18: see 27.3. The largest is `cli_ms` (333 s): SQL Server's migrations run all ten generic versions and two of its own, and MsTx |
| F-15r.3 | `BUNDLE_STEPS=cli` with `cli_lite` and `cli_pg` in one part, cold, at a load rising to 62: `cli_lite` built, ran and passed, `server_pg.roc` checked, and the job was killed at 600 s while building `cli_pg` (exit 124). The bundle steps rebuild with `--replace-dep`, so their cache is cold whenever the bundles change. `cli_pg` is now its own part `cli-pg` |
| F-15r.4 | The outputs are byte for byte those of the old app, compared with a binary of `tests/e2e/cli.roc` built from the same sources (the E-size tree at c08cf1a; afb62b7 differs from it only in a doc comment of `src/Sql.roc`). Native SQLite: stdout 149 lines, stderr empty, identical. `tests/e2e.py` with SQLite 3.37.2 and with the system SQLite: 149 lines each, identical. PostgreSQL (`cli pg` against `cli_pg`): stderr 111 lines, stdout empty, identical. Through the relays with their contend sessions: DuckDB 82 lines, MySQL 85, SQL Server 114, identical. The bundle step's `cli.txt` (`cli_lite` built against the bundles) equals the old native stdout |

### 27.3 Build times

| App | Engines and modules | Cold build (s) | memory.peak | Load (1 min) |
| --- | --- | ---: | ---: | ---: |
| old `cli.roc` | all five | over 600 (F-15q.9: 641 with `--long`) | 4.1 GB | |
| `cli_lite` | SqliteCli; Club, Bank, Raw, Migrations (SQLite) | 273 | 2.3 GB | 7 to 16 |
| `cli_pg` | PgCli, postgres-wire; BankPg, Raw, Migrations (PostgreSQL) | 195 | 1.8 GB | 10 to 18 |
| `cli_duck` | pipe; DuckTx, Raw, Migrations (DuckDB) | 179 | 1.7 GB | 16 |
| `cli_my` | pipe; MyTx, Raw, Migrations (MySQL) | 190 | 1.7 GB | 11 |
| `cli_ms` | pipe; MsTx, Raw, Migrations (SQL Server) | 333 | 2.3 GB | 9 to 11 |

`cli_ms` is over the 300 s aim and under the 600 s cap by 1.8 times; it is CPU-bound in one LLVM thread, so a load above the core count (24) slows it. If it nears the cap, its migrations can be an app of their own (the relay's connection 3).

### 27.4 Tests

| Test | Result |
| --- | --- |
| `all_tests.sh` part core | passed, 54 s |
| `all_tests.sh` part drivers (the five `roc check` lines) | passed, 32 s |
| `all_tests.sh` part e2e (`E2E_NO_BUILD=1`, `cli_lite` and search) | passed, 380 s (search built cold) |
| PostgreSQL e2e (`E2E_NO_BUILD=1 E2E_PG_PARTS=cli scripts/e2e.sh postgres`, `pg15_local.sh` inside the job) | passed: 114 ok lines (cli_pg and uniques) |
| `scripts/e2e.sh duckdb`, `mysql`, `mssql` with `E2E_RELAY_PARTS=cli` | passed |
| `tests/e2e.py` with SQLite 3.37.2 and the system SQLite | passed |
| `BUNDLE_STEPS=cli scripts/bundle_test.sh` (cold, `pg15_local.sh auth` in the job) | passed, 273 s at a load of 8 to 16 (`cli.txt` equals the old native stdout) |
| `BUNDLE_STEPS=cli-pg scripts/bundle_test.sh` (cold, the same) | passed, 223 s at a load of 16 |
