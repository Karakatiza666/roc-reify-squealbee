# Phase 10 findings: the PostgreSQL driver

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 without JSON1 (`scripts/sqlite_3372.sh`), the system SQLite 3.46.1, and the SQLite 3.49.1 of basic-cli 0.28.1.

This file records what Phase 10 (05 §15) built, where 05 was incomplete or could not be built as written, and the choice made in each case. As with 06 to 16, 05 stays the design, and these entries are inputs to its next revision. Open questions were decided provisionally (03, working mode of 2026-11-25); each is in §5 (Q-10.x) with its choice and reason.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| `roc-postgres-wire`: protocol v3 in pure Roc over an injected byte stream | Built: `postgres-wire/` (table §2.1). A separate package directory in this repository, as `external/` in Phase 9. No repository was made and nothing was pushed |
| The differential suite runs through it | Pass: 201 checks, 0 failed (`tests/differential.py ... pgwire`, the Roc app `postgres-wire/tests/differential.roc`). The same 201 checks as through `psql` |
| `examples/e2e/Migrations.roc` runs through it | Pass: `examples/e2e/cli.roc pg` (the driver, not a pipe). `tests/tx_pg.py` is removed |
| Two runners in two processes apply each section once | Pass on PostgreSQL and on SQLite (`scripts/race.sh`, `examples/e2e/race.roc`), after the fix of F-10.5 |
| The pgvector cases pass on the engine | Not run: no PostgreSQL with pgvector on this machine, and no network pull was made (F-10.10) |

### 1.1 Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped, 08:56 to 09:07 local, load 4.6 to 6.2) | Pass to the snapshot check, which failed only because its teeth copy had no `postgres-wire/` link (the basic-cli adapter imports it now); fixed in `scripts/snapshot_check.sh` and passed alone. `postgres-wire/scripts/test.sh`: format, check, 27 package expects, the adapter's 8 expects, both test apps check. Golden files: `runner.txt` changed (the `sleep!` case, the lock lines of the PostgreSQL migration cases); the others unchanged. `tests/migrate/main.roc` 182 expects. `examples/migrate.roc` 154 expects (4 new, R76). e2e on basic-cli and basic-webserver, the SQLite race |
| `postgres-wire/tests/driver.roc` on PostgreSQL 15.18 | 20 checks, 0 failed (values both ways, SQLSTATE, the busy guard, the `ROLLBACK` tag, 20,000 rows, a 1 MiB value, the simple protocol, SCRAM-SHA-256, `md5` and cleartext with a right and a wrong password) |
| The differential suite through the driver | 201 checks, 0 failed |
| `examples/e2e/cli.roc pg` (the driver) | 92 checks, 0 failed: BankPg 19, the deadlock 2, Migrations 71 (v1 to v10 with R76) |
| `examples/e2e/cli.roc` on basic-cli's SQLite 3.49.1 | All end-to-end checks passed, R76 checks included |
| `scripts/race.sh postgres`, `scripts/race.sh sqlite` | Pass (3 checks and 2 checks) |
| `scripts/ci_local.sh` (capped, 09:17 to 09:39 local, load 4.8 to 6.2) | Pass (exit 0): `all_tests.sh` (all of it, the snapshot check included), engines postgres-15, sqlite-3.37.2 and sqlite-system all ok. The PostgreSQL step ran the e2e checks and the race through the driver, the driver's checks (20, with the three authentication methods) and the differential suite through the driver (201), next to the `psql` runs. The server of the script was stopped at the end |

Mutants (each run with a time limit, then reverted):

| Mutant | Caught by |
| --- | --- |
| `transaction!` does not call `sleep!` | `tests/expected/runner.txt` (3 lines) |
| The driver decodes `Text` cells wrongly (drops a final `a`) | differential through the driver: 31 failed |
| The busy guard off (an unpinned statement runs in the transaction) | e2e `pg`: "a Conn captured by the body is refused" |
| `postgres_classify` without `40P01` | e2e `pg`: both deadlock checks |
| The SCRAM proof is the client signature; the `md5` hash takes user then password | `driver.roc`: the right password is refused (2 checks) |
| No runner lock on PostgreSQL (session and transaction) | `race.sh postgres`: the second runner fails (`Unique` on the history row) |
| The runner lock blocks (`pg_advisory_lock`, then `pg_advisory_xact_lock` in the transaction) | `race.sh postgres`: `Server(Deadlock)` (the original code, F-10.5) |
| `Sql.kept_drift` keeps every drift | e2e: "kept_drift does not accept drift that no KeepData file kept" |

## 2. What was built

### 2.1 The package `postgres-wire/` (no platform)

| Module | Lines | What it does |
| --- | ---: | --- |
| `PgWire.roc` | 388 | Frontend messages (Startup, Password, SASLInitialResponse, Parse, Bind, Describe, Execute, Sync, Query, Terminate); backend messages (Authentication, RowDescription, DataRow, CommandComplete, ErrorResponse, ReadyForQuery; the rest ignored); `startup!` (trust, cleartext, `md5`, SCRAM-SHA-256), `execute!` (extended protocol, unnamed statement and portal, text format), `send_execute!` and `receive!` (the two halves), `simple!`, `status!` (a Sync alone), `terminate!`. 14 expects |
| `Scram.roc` | 193 | SCRAM-SHA-256 client (RFC 5802, 7677): client-first, client-final with the proof, server signature check; HMAC-SHA-256 and PBKDF2 on the builtin `Crypto.SHA256`; base64. Expects: the RFC 7677 exchange, RFC 4231 HMAC case 2, base64 |
| `Md5.roc` | 174 | MD5 (RFC 1321) for the `md5` method only. Expects: RFC 1321 vectors, two blocks, PostgreSQL's `md5` answer |
| `main.roc` | 10 | `package [Md5, PgWire, Scram] {}` |

The stream is `PgWire.Transport : { read! : U64 => Try(List(U8), Str), write! : List(U8) => Try({}, Str) }`: `read!` returns exactly the bytes asked for. The package has no source of randomness: the SCRAM nonce is a field of `PgWire.Login`.

### 2.2 The basic-cli adapter `adapters/basic-cli/PgCli.roc`

| Item | What the driver does |
| --- | --- |
| `PgCli.driver(config) : Dialect.Driver` | One TCP session per `acquire!` (`Tcp.connect!`, 10 s connect, 120 s I/O); `release!` sends Terminate |
| `PgCli.open!(config)` | A started session as a `PgWire.Transport`, for a caller that speaks the protocol (the deadlock check) |
| Parameters | `Bool` as `t`/`f`, `Bytes` as `\x` hex, the rest as their text; every type OID 0, so the server infers each type as `psql`'s `PREPARE` does |
| Results | `int2`, `int4`, `int8`, `oid` as `Int`; `float4`, `float8` as `Real`; `bool`; `bytea` as `Bytes`; every other type as `Text` (the mapping of the removed `tests/tx_pg.py`) |
| `affected` | The last word of an `INSERT`, `UPDATE`, `DELETE` or `MERGE` tag |
| Busy guard (03 Q5, R33) | An unpinned `execute!` first sends a Sync and reads ReadyForQuery; a status other than idle is `InTransaction` (F-10.3) |
| `sleep!` (03 R44) | `Sleep.millis!` |
| Nonce | 24 hex digits from three `Random.seed_u64!` |

### 2.3 Changes in the package

| Change | Where |
| --- | --- |
| `Dialect.Driver` has an optional field `sleep! ?: U64 => {}` (03 R44); no driver has to change | `src/Dialect.roc` |
| `transaction!` waits between attempts when the driver has `sleep!`: 10 ms, doubled per attempt, at most 1 s | `src/Sql.roc` (`backoff_ms`, `Conn`'s `sleep!`) |
| `-- reify: no-transaction` sections (05 §9.4): `Migrate.Part.outside`, the parser, the runner (`mig_outside!`, job `Record`) | `src/Migrate.roc`, `src/Sql.roc` |
| The runner takes PostgreSQL's session advisory lock before each of its transactions, by polling `pg_try_advisory_lock` with the driver's `sleep!` (F-10.5) | `src/Sql.roc` (`mig_lock!`), `src/Migrate.roc` (`session_lock`) |
| `BankPg.deadlock!`: a deadlock with a second session, then a retry | `examples/e2e/BankPg.roc` |

## 3. Findings

### F-10.1 Transport: both platforms have TCP

The roc-syntax index documents basic-cli 0.25.0 and basic-webserver 0.17.0; the project uses basic-cli 0.28.1 and basic-webserver 0.22.0. Their cached sources (`.cache/xdg/roc/packages/<hash>/Tcp.roc`) were read directly.

| Platform | TCP | Other calls the driver uses |
| --- | --- | --- |
| basic-cli 0.28.1 | `Tcp.connect!(host, port, { connect_timeout, io_timeout })`, `Connection.read_exactly!`, `write_bytes!`; the connection closes when its last reference goes | `Random.seed_u64!`, `Sleep.millis!` |
| basic-webserver 0.22.0 | `Tcp.connect!(host, port)`; at most 64 retained streams (`CapacityExhausted`); a stream used by two handlers at once is `StreamBusy` | Not used yet |

02 V14 ("do these platforms build on the fork") is answered for basic-cli: the driver, the e2e app, the race app and the test apps build and run on the fork. A basic-webserver PostgreSQL adapter is not built (§6): it needs a pool of sessions, and the platform's 64-stream limit and `StreamBusy` decide its shape.

### F-10.2 The protocol code

The protocol follows the removed `tests/tx_pg.py` (which already spoke the extended protocol in Python): one write of Parse, Bind, Describe, Execute and Sync per statement, then reads until ReadyForQuery. An ErrorResponse is kept and returned after ReadyForQuery, so the session stays usable. The first build ran the smoke statements, the differential suite and the e2e checks with no protocol change.

| Item | Choice |
| --- | --- |
| Startup parameters | `client_encoding=UTF8`, `DateStyle=ISO` (fixed, so the text of dates is the package's) |
| Statement | The unnamed statement and portal; no statement cache (each statement is parsed per call) |
| Formats | Text for every parameter and column |
| A message longer than 1 GiB | `Protocol` error before the read |
| A result value that is not UTF-8 | `Protocol` error (`client_encoding` is UTF8, so only `bytea` in escape form could do it, and the server sends hex) |
| NoticeResponse, ParameterStatus, BackendKeyData, NotificationResponse | Read and dropped |
| SCRAM | No channel binding (`n,,`); the user name in `n=` is empty (the server takes the startup message's); no SASLprep (an ASCII password is correct; Q-10.6) |
| Cancel, COPY, TLS | Not built (§7) |

### F-10.3 The busy guard costs one round trip per unpinned statement

A `Dialect.Connection` is a record of functions with no mutable state, so the driver cannot remember the status of the last ReadyForQuery between calls (what `tests/tx_pg.py` did in Python). The unpinned `execute!` sends a Sync alone first: the server answers ReadyForQuery with the session's status, and a status other than `I` is `InTransaction`. A pinned statement sends no probe. The cost is one round trip (about 50 µs on localhost) per statement outside a transaction. A platform cell (a mutable value held by the host), or a driver API that returns the next connection with each reply, would remove it (Q-10.1).

### F-10.4 The backoff hook

03 R44 asks for "a driver `sleep!`, used between attempts when present". The field is optional in the type (`sleep! ?: U64 => {}`), so the SQLite drivers, the scripted drivers of the tests and a third party's driver compile unchanged; `Sql.connect!` stores the driver's function or a no-op in the `Conn`. `transaction!` calls it before each new attempt with `backoff_ms(n)`: 10, 20, 40 .. ms, at most 1,000 ms. No jitter: the core has no randomness (Q-10.2).

| Test | Result |
| --- | --- |
| `tests/runner/main.roc`: a driver with `sleep!`, SQLite busy at every `BEGIN`, `retries: 3` | The transcript has `(sleep 10 ms)`, `(sleep 20 ms)`, `(sleep 40 ms)` between the four `BEGIN IMMEDIATE`s (golden `tests/expected/runner.txt`) |
| Mutant: the call removed | The golden diff fails (3 lines) |

### F-10.5 Two runners deadlocked on `CREATE INDEX CONCURRENTLY` (fixed)

The first race run on PostgreSQL failed: runner B ended with `Server(Deadlock)` (after its retries) while runner A ran every file.

| Step | Runner A | Runner B |
| --- | --- | --- |
| 1 | Holds the session lock, runs `CREATE INDEX CONCURRENTLY` (a no-transaction section) | `BEGIN`, `SELECT pg_advisory_xact_lock(k)`: waits for A |
| 2 | The index build waits for every transaction with an older snapshot: B's | |
| 3 | | The deadlock detector stops B (40P01); B retries and meets the same |

A first fix took the session lock with `pg_advisory_lock(k)` before `BEGIN`. It did not help: a statement outside a transaction block still runs in its own transaction and holds a snapshot while it waits, so the index build waits for it too. The fix that works: the runner tries the lock with `pg_try_advisory_lock(k)` before each of its transactions, never inside one, and waits with the driver's `sleep!` (50 ms) between tries, at most 12,000 tries (`Timeout` after that). A session that sleeps between statements holds no snapshot. Inside the transaction, `pg_advisory_xact_lock(k)` stays and returns at once (the session holds the lock already).

Three runs after the fix passed (each section once, history complete, the index valid). Without the runner lock (a mutant: no session lock, no xact lock), the second runner fails at once with `Unique` on the history row.

Cost: a runner with no `sleep!` in its driver polls without a wait (up to 12,000 tries); both drivers of this repository have `sleep!`. A blocking lock is correct for a file with no `CONCURRENTLY` section; Q-10.3 keeps the polling for all files, as one rule.

### F-10.6 The differential suite through the driver

`tests/differential.py` has a third engine, `pgwire BINARY`. It sends each case to the Roc app `postgres-wire/tests/differential.roc` as one JSON line (the fixture split at `;` line ends, the steps with their values as `Dialect.Param`, the check query), and the app runs them through `PgCli` in one transaction (`begin!`, the pinned connection, `ROLLBACK`). The app answers the rows of the kept statement as `Dialect.Cell`s; the harness prints each cell as `psql` would (`pg_float`: shortest digits, exponent below 1e-4 and from 1e15; `bytea` as `\x` hex; `t`/`f`) and compares as before.

| Item | Result |
| --- | --- |
| Checks | 201, 0 failed: the same cases as through `psql` (every rule: polarity, builtins, nulls, list parameters, joins, aggregates, windows, subqueries, CTEs, set operations, column types, dynamic, paged, extras, plugins' nodes) |
| A list parameter | Sent as `Typed` with PostgreSQL's array text (`{1,"a"}`); type OID 0, so `= ANY($1)` gives it its type |
| Mutant: every `Text` cell loses a final `a` | 31 checks fail |
| Mutant: every `Int` parameter plus 1 | The app crashes on `I64` overflow at the boundary case (the harness fails) |

### F-10.7 The deadlock check

`BankPg.deadlock!` (run by `cli.roc pg`) makes a real 40P01 between the driver's connection and a second session that `PgCli.open!` opened and that the app drives with `PgWire.send_execute!` and `PgWire.receive!`. One process is enough: the second session's update is sent and not waited for.

| Step | `conn` (the runner, attempt 1) | Second session |
| --- | --- | --- |
| 1 | `UPDATE .. 'lea'` (holds `lea`) | |
| 2 | | `SET deadlock_timeout = '10s'`, `BEGIN`, `UPDATE .. 'dan'` (holds `dan`); sends `UPDATE .. 'lea'` (waits for `conn`) |
| 3 | `UPDATE .. 'dan'`: waits; after 100 ms (`ALTER DATABASE sqlb_tx SET deadlock_timeout = '100ms'`) the server stops it: `40P01` | |
| 4 | `ROLLBACK`, a wait (`sleep!`), attempt 2 | Its update runs; the app reads the reply and commits |
| 5 | Both updates again; `COMMIT` | |

The check wants `Ok(2)` (the second attempt committed) and both balances at 2. The two timeouts choose the victim: the server stops the session whose own timeout runs out first. `SET deadlock_timeout` needs a superuser (the CI and local servers log in as `postgres`; Q-10.5). Mutant: `postgres_classify` without `40P01`: the check gets `Server(Other(40P01))` and fails.

### F-10.8 The race

`scripts/race.sh postgres|sqlite` builds `examples/e2e/race.roc` and starts it twice at the same time on one database (PostgreSQL `sqlb_race`; a SQLite file with a 30 s busy timeout). Two files, five sections; each section of a transaction writes a row to `race_log` and then waits (PostgreSQL `pg_sleep(0.3)`; SQLite a recursive count of 300,000 rows), and the last section of the first file is `-- reify: no-transaction` (`DROP INDEX CONCURRENTLY IF EXISTS` and `CREATE INDEX CONCURRENTLY`; SQLite `VACUUM`). Then a third run checks: each label once in `race_log`, both history rows complete, and on PostgreSQL the index valid (`pg_index.indisvalid`).

| Engine | Result |
| --- | --- |
| PostgreSQL 15.18 | Pass, three runs. One runner ran every section; the other waited and skipped each |
| SQLite 3.49.1 (basic-cli) | Pass |

The runners did not interleave sections: the runner that holds the lock takes it again for its next section at once, while the other polls every 50 ms. This is correct (each section once, in order) but the test does not show that a runner can continue after the other stopped part way. The scripted runner shows that skip (Phase 8, `applied_once`).

### F-10.9 `-- reify: no-transaction` sections

A section with a `-- reify: no-transaction` line (05 §9.4) has `Migrate.Part.outside = True`. A rebuild section cannot be one (a parse error). The runner (`mig_outside!`, `src/Sql.roc`):

1. takes the session lock (PostgreSQL; F-10.5);
2. reads the file's history row; `Skip` when another runner did the section;
3. runs each statement alone, with no transaction;
4. records the section in a transaction of its own (job `Record`, which takes the lock and reads the row again);
5. releases the lock on every path.

A statement that fails leaves the history row at the section before, so the next run runs the whole section again: its statements must be safe to run twice (`DROP INDEX CONCURRENTLY IF EXISTS` before `CREATE INDEX CONCURRENTLY`; a failed concurrent build leaves an invalid index). The plan does not write such sections yet: a person marks one in the file (Q-10.4). On SQLite there is no session lock: two runners can both run a `VACUUM` section; the history row is still written once.

| Test | Where |
| --- | --- |
| Parse: the marker, its statements, `outside`; a rebuild with the marker refused | 2 expects, `tests/migrate/main.roc` |
| `CREATE INDEX CONCURRENTLY` through the driver, under a race | `scripts/race.sh postgres` (F-10.8) |
| `VACUUM` through basic-cli, under a race | `scripts/race.sh sqlite` |

### F-10.10 pgvector: not run

This machine has `postgres:15-alpine` only (`docker images`); its `share/postgresql/extension` has no `vector`. Pulling `pgvector/pgvector:pg15` or building the extension needs the network, which this phase did not use. The `external` golden lines for pgvector are unchanged; the CI job is unchanged (adding a job that was never run here would be unverified). Left (§7).

### F-10.11 F-9.1: no smaller repro yet

Not attempted in this phase: the driver, the runner changes and the tests took the time. Left (§7).

## 4. Budget

`scripts/build_budget.sh`, 2026-11-25 07:14 to 07:17 UTC, one build at a time, after the driver commit and the R76 commit. Within the limits of 05 §14.3.

| Build | Time (s) | Limit (s) | Peak memory (GB) | Load (1 min) | Binary (bytes) | Phase 9 end (s) |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| static_speed | 17.4 | 30 | 1.12 | 5.03 | 1,410,696 (same) | 15.4 |
| dynamic_speed | 116.2 | 150 | 1.98 | 5.44 | 3,882,808 (same) | 112.0 |
| dynamic_dev | 14.6 | 15 | 1.84 | 5.19 | 4,663,600 | 13.1 |
| runtime_one | 11.8 | 30 | 0.57 | 5.07 | 1,033,560 (same) | 11.3 |

Load before the run 5.03 (5-minute 5.56), after it 4.99. The three optimised binaries have the same size as at the end of Phase 9: the new run-time code (the `Conn`'s `sleep!`, the runner's lock and no-transaction path, `Sql.kept_drift`) is not reachable from the budget programs, which run statements and no transaction or migration. `dynamic_dev` is 0.4 s under its limit, as in Phase 9 at a similar load; the rules of 08 §7 and 13 F-6.11 apply to statement code, and this phase added none. The driver itself (`postgres-wire/`, `PgCli`) is in an app only when the app uses it.

## 5. Open questions (decided provisionally)

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| Q-10.1 | The busy guard costs a Sync round trip per unpinned statement (F-10.3) | Accept; the pinned path has no probe | A `Dialect.Connection` holds no state. The cost is small next to the statement's own round trip; a platform cell would remove it |
| Q-10.2 | The backoff schedule | 10 ms, doubled per attempt, at most 1 s; no jitter | The core has no randomness. PostgreSQL's conflicts end when one transaction commits; SQLite's busy timeout waits already |
| Q-10.3 | The runner's PostgreSQL lock: polling for every file, or only around a no-transaction section | Polling (`pg_try_advisory_lock`, 50 ms, 12,000 tries) before every runner transaction | One rule. A blocking lock in any transaction of the second runner deadlocks with the first runner's `CREATE INDEX CONCURRENTLY` (F-10.5) |
| Q-10.4 | Does the plan write `-- reify: no-transaction` sections? | No: the plan writes `CREATE INDEX` in its last section as before; a person changes it to `CONCURRENTLY` in its own marked section | 05 §9.4 plans `DROP INDEX CONCURRENTLY IF EXISTS` and `CREATE INDEX CONCURRENTLY` from the plan; that changes every golden plan, and small tables do not need it. Later work (§6) |
| Q-10.5 | The deadlock check sets `deadlock_timeout` per database and per session (superuser) | Accept for the test | The check must choose the victim; the CI and local servers log in as `postgres` |
| Q-10.6 | SCRAM without SASLprep | Accept, and document: a password is used as its UTF-8 bytes | Correct for ASCII; SASLprep needs Unicode normalisation tables |
| Q-10.7 | `Driver.sleep!` optional (`?:`) or required | Optional | No driver has to change; the core uses a no-op when it is missing |
| Q-10.8 | `Sql.kept_drift(drift, pending_drops)` (03 R76) is a new public name | Keep it | The tool and the e2e check need the same split; a copy in each would test a copy. It is small and pure |
| Q-10.9 | Parameter types and unknown result types | Every parameter has type OID 0 (the server infers it, as `psql`'s `PREPARE`); `Typed.type_name` is not sent; every result type the driver does not map is `Text` | The same as the removed `tx_pg.py`, which the decoders were tested against; 201 differential checks pass |
| Q-10.10 | Where the platform part of the driver lives | `adapters/basic-cli/PgCli.roc`, next to `SqliteCli`; `postgres-wire/` imports no platform and not the package | The wire package stays usable from any platform with a byte stream, and from code that does not use the builder |
| Q-10.11 | A statement cache (named prepared statements) | Not now: the unnamed statement, parsed per call | Correct and simple; a cache needs per-session state, which a `Dialect.Connection` cannot hold (F-10.3) |

## 6. New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| TLS for the PostgreSQL driver | Hosted servers require it; basic-cli's `Tcp` has no TLS. Needs a platform request (user's go-ahead) or a Unix socket on the same host (`UnixSocket` exists in basic-cli 0.28.1) | Platform request; Phase 11 docs state the limit |
| A basic-webserver PostgreSQL adapter: a pool of sessions over its `Tcp` (64 streams; `StreamBusy`) | Servers are the main users | Phase 11 or later |
| `Postgres.Timestamptz` binding and reading (03 R24) | Scheduled for Phase 10; not done | Phase 11 |
| The plan writes `CREATE INDEX CONCURRENTLY` sections (05 §9.4), optional per index | Large tables (Q-10.4) | Later |
| A cancel request and a statement timeout in the driver | A long statement blocks the app until the 120 s I/O timeout | Later |
| A statement cache, and a session state cell | Q-10.1, Q-10.11; needs a platform cell or a driver API that returns state | Later; platform request |
| A race test where the runners interleave sections | F-10.8 | Later |
| pgvector on an engine (03 R69) | F-10.10 | When an image is available; the `external` CI job can use `pgvector/pgvector:pg15` |
| F-9.1 smaller repro | F-10.11 | Phase 11 |
| 05 §11, §9.4, §15: `roc-postgres-wire` is a directory of this repository; `Driver.sleep!`; the session lock; `-- reify: no-transaction` built; `tests/tx_pg.py` removed; `Sql.kept_drift` | The design text no longer matches what compiles | The next revision of 05 |

## 7. What is left

| Item of the Phase 10 row | State |
| --- | --- |
| `roc-postgres-wire`, the basic-cli driver, the busy guard, `tx_pg.py` replaced | Done |
| Backoff (`sleep!`, 03 R44) | Done |
| Deadlock 40P01 on the engine | Done |
| `conn.migrate!` of the PostgreSQL files through the driver | Done |
| `-- reify: no-transaction` sections | Done in the parser and runner; the plan does not write them (Q-10.4) |
| Two-process race on PostgreSQL and SQLite | Done |
| 03 R76: `up` and the documented step accept kept drift | Done (`Sql.kept_drift`, `examples/migrate.roc`, `README.md`, `examples/e2e/Migrations.roc`) |
| pgvector cases on an engine | Not done: no image with the extension on this machine (F-10.10) |
| F-9.1 smaller repro | Not done (F-10.11) |
| `Postgres.Timestamptz` (03 R24) | Not done |
| A basic-webserver PostgreSQL adapter | Not in the row; not done |
| TLS, cancel | Not in the row; not done (§6) |

## Phase 10 follow-up

Date: 2026-11-25. Same compiler and engines as above. This section records the items of §6 and §7 that the follow-up (05 §15, Phase 10b) built, against 03 R24 and R80 to R92. 03 and 05 were not changed here.

### 10b.1 What was built

| Item | Where | Commit |
| --- | --- | --- |
| `Postgres.Timestamptz` binds and reads (03 R24, R88) | `src/Postgres.roc`, `src/Clock.roc`, `Dialect.Spec.functions` | `fff105b` |
| The basic-webserver PostgreSQL driver `PgServer` (03 R82) | `adapters/basic-webserver/PgServer.roc` | `f1142d0` |
| The shared session part `PgSession` (the login, the busy guard, the value mapping); `PgCli` uses it | `adapters/postgres/` | `f1142d0` |
| The login allow-list (03 R92) and the SASLprep hint (03 R85) | `postgres-wire/src/PgWire.roc` | `f1142d0` |
| The no-TLS warning (03 R91) | `README.md` ("The PostgreSQL driver"), the module docs of `PgCli`, `PgServer`, `PgSession` | `f1142d0` |
| The e2e app on basic-webserver with PostgreSQL | `examples/e2e/server_pg.roc` | `f1142d0` |
| Two runners that interleave sections (17 F-10.8) | `examples/e2e/race.roc`, `scripts/race.sh postgres-interleave` | `6e6ff43` |
| A 10-line repro of F-9.1 | F-10b.9 (below) | this commit |

### 10b.2 Findings

#### F-10b.1 `Postgres.Timestamptz`

| Item | Choice |
| --- | --- |
| Value | `{ micros : I64, offset_minutes : I16 }`: the instant in UTC and the offset it was written with |
| Constructors | `from_str` (`T` or space, then `Z`, `+HH`, `+HH:MM`, `+HHMM` or `+HH:MM:00`; no offset is refused), `from_micros` and `from_timestamp` (UTC), `at_offset` (at most 15:59) |
| Readers | `micros`, `offset_minutes`, `to_timestamp`, `to_str` (`YYYY-MM-DDTHH:MM:SS.ffffff+HH:MM`, the local time at the offset) |
| `==`, `<`, `<=`, `>`, `>=` | By the instant, as PostgreSQL compares `TIMESTAMPTZ`. Two values with other offsets and one instant are `==` |
| Binding (03 R88) | `encoder_for` writes `to_str`; the renderer writes `$1::TIMESTAMPTZ` (the type is in `Postgres.spec.types`); the driver sends text with type OID 0 |
| Reading | `parser_for` reads PostgreSQL's text (`2024-02-29 00:00:00+00`). The session has `TimeZone = 'UTC'`, so a value read back has offset 0 |
| In a lambda | `Postgres.spec.functions` lowers the five comparisons (`same_instant`, `ordered`): `==` as `Eq`, `MaybeEq` or `Same` by which side may be absent (03 U7), the orders as `<` or `<=` with the operands swapped for `>` and `>=`; an absent operand of an order is refused, as for the builtins |

`Sql.column_type_prims` cannot name `Postgres.Timestamptz` (`Postgres` imports `Sql`), so the dialect needs its own functions. `Dialect.Spec` has a new optional field `functions ?: List(Dialect.Function)`; the translator's functions are the dialect's, then the plugins' (`Sql.env_for`). `Sqlite` and the toy dialect do not change (Q-10b.2).

| Test | Result |
| --- | --- |
| `src/Clock.roc` expects: offsets `+00`, `+05:30`, `-0130`, `Z`; no offset, `+16:00` and seconds refused; the text form | Pass (150 expects in `src/internal.roc`) |
| Differential (fixture `zoned`, PostgreSQL only): after, `==` at another offset, `<=`, a nullable `==`, both in an output | 5 golden lines; pass through `psql` and through the driver (12 `column_types` checks each) |
| e2e through the driver (`BankPg`, both `cli.roc pg` and `server_pg.roc`): `insert_many` at three offsets, read back as instants with offset 0, the decoded value `==` the bound one, a filter on a captured value at +05:30, an update with a captured value at -08:00 | 4 checks, pass |
| Mutant: the parsed offset's sign inverted | e2e: 2 checks fail (the read-back instants), and the golden inputs change |
| Mutant: `is_gt` lowered without the swap | differential through `psql`: 1 check fails |

#### F-10b.2 The basic-webserver driver: one session per `acquire!`, no pool

The platform has no mutable value that two handlers share, so a pool of sessions cannot record which session is free. A shared session is not safe either:

| Way to share | What goes wrong |
| --- | --- |
| Two handlers on one session | `StreamBusy` guards one read or one write. Handler B's Parse..Sync can go between handler A's write and A's read, and A reads B's reply. B's statements also run inside A's transaction |
| Probe the status first (the busy guard) | The probe and the next statement are two operations; another handler can come between them |
| A list of sessions in the context, try the next on `StreamBusy` | The same: a session is free between two operations of a transaction, not only when no operation runs |

So `PgServer.driver(config)` opens one TCP session per `acquire!`, as `PgCli` does: `Sql.connect!` in the handler, `conn.close!()` at its end. 03 R82 (1) holds by construction: `migrate!` runs on the one session of its `Conn`. The cost of a session is a TCP connect and a login: the driver checks with ten more logins (three of them SCRAM-SHA-256) took 54 ms more than without them (0.126 s and 0.072 s), so about 5 ms per login on this machine. A pool needs a platform lease or a per-connection state cell (§6 of the follow-up).

| Item | `PgServer` |
| --- | --- |
| Transport | `Tcp.connect!(host, port)`; `read_exactly!`, `write!` |
| Timeouts | The platform's 30 s for connect, read and write (PgCli: 10 s and 120 s). No setting in 0.22.0 |
| A message larger than 8 MiB | Fails: `read_exactly!` is a materialised read, and the platform limits those to 8 MiB (`ReadLimitExceeded`). `PgWire` reads a message body in one read. PgCli has no such limit |
| The 65th stream | `Connection("cannot connect to ..: CapacityExhausted")` (Q-10b.4) |
| Nonce | 12 bytes of `/dev/urandom`, read with `File.open_reader!` and `read_line!`: basic-webserver 0.22.0 has no random module (Q-10b.5) |
| `sleep!` | `Sleep.millis!` (03 R82 (2)) |

`examples/e2e/server_pg.roc` runs, in `init!`, `BankPg.run_all!` (with the Timestamptz checks), the deadlock check, `Migrations.run_all!` (v1 to v10) and the stream limit: 97 checks, 0 failed. Mutant: the busy guard off in `PgSession`: "a Conn captured by the body is refused" fails.

#### F-10b.3 A platform stream is freed by its last reference, not by `release!`

The first stream-limit check opened 64 sessions, released the first one (Terminate) and dropped it from the list with `drop_first(1)`; the next connect still failed with `CapacityExhausted`. `release!` ends the PostgreSQL session but not the TCP stream: the platform closes a stream when the last reference to it goes, and a list made by `drop_first` still refers to the dropped element. The check now releases a session held in its own name, after which the next connect succeeds. For apps: let the `Conn` go at the end of the handler; a `Conn` kept in a list or in the context keeps its stream.

#### F-10b.4 The login allow-list (03 R92) and the SASLprep hint (03 R85)

| Item | Choice |
| --- | --- |
| Type | `PgWire.Method : [Scram, Md5, Cleartext]`; `PgWire.Login.allow ?: List(PgWire.Method)` and `PgSession.Config.allow ?:` (also `PgCli.Config`, `PgServer.Config`) |
| Default | `[Scram]`. A server request for `md5` or cleartext is `Auth("the server asks for md5 authentication, which this login does not allow (the option `allow`; the default is SCRAM-SHA-256 only)")`, before any password byte is sent. trust is not affected |
| Hint | A server error during startup after SASL started, with a password that has a byte above 127: the message gets "(the password is not ASCII, and this client does not apply SASLprep: ..)" |

| Test (`postgres-wire/tests/driver.roc`) | Result |
| --- | --- |
| The `md5` and cleartext cases with `allow` | Pass (4 checks, as before) |
| `md5` and cleartext with no `allow`: refused, the message names the method and the option | Pass (2 new checks) |
| A wrong non-ASCII password for the SCRAM role: 28P01 and "SASLprep" in the message | Pass (1 new check) |
| Mutant: the default allows all three; the hint off | The 3 new checks fail |

#### F-10b.5 The no-TLS warning (03 R91)

The README has a section "The PostgreSQL driver" with the four points of R91 (plain text; SCRAM does not protect the session; same host, private network or a local TLS tunnel; TLS-only hosted services refuse it). The module docs of `PgCli`, `PgServer` and `PgSession` say the same. The full text is Phase 11.

#### F-10b.6 Two runners that interleave sections

The race of F-10.8 did not interleave: the runner that holds the lock takes it again at once. `race pg-interleave` gives each runner a driver that, after `pg_advisory_unlock`, asks whether its session wrote the newest row of `race_log`, and if so waits 400 ms (the driver's `sleep!`). The other runner, which tries every 50 ms, then takes the lock and the next section. `race pg-check-interleaved` wants each section once, both history rows complete, the concurrent index valid, and two sessions in `race_log`.

| Attempt | Result |
| --- | --- |
| Wait after every unlock | No interleaving in 3 runs: the runner that only skipped also waited, so the runner that ran the last section always woke first. The check failed ("written by 1 sessions"), which shows the check has teeth |
| Wait only after a section this session wrote | Pass, 3 runs; both runners report both files in `ran` |
| Mutant: a section does not read its history row again in the transaction (`Ok(k - 1)`) | Fails: runner A `42P07` (`race_log` made twice), runner B "the history has no row of 0001_race" |

Each run is under the race script's limits (each runner 120 s, capped at 1 GB). `scripts/e2e.sh postgres` runs it after `race.sh postgres`. The SQLite race does not interleave (no session lock to wait after); left (§10b.5).

#### F-10b.7 Shared code: `adapters/postgres/`

`PgSession` (151 lines) holds what `PgCli` held apart from the platform calls: `start!` (the login with the allow-list), `connection` (the busy guard), `run!`, `failure`, the parameter and cell mapping and their expects, and `nonce_of`. It is a package with `pg` and `sql` and no platform (03 R89: `postgres-wire/` still imports neither the package nor a platform). `PgCli` is 88 lines; `PgServer` 92. The apps do not name `pg_session` in their headers. `postgres-wire/scripts/test.sh` checks and tests it, and checks the basic-webserver adapter.

#### F-10b.8 Budget

See §10b.4. The binaries of `static_speed` are the same size; `dynamic_speed` and `runtime_one` are 16,072 and 16,000 bytes smaller, and `dynamic_dev` 712 bytes larger. The run-time code changed only in `Sql.env_for` (compile time) and in the `Spec` record type (the optional field).

#### F-10b.9 F-9.1: a 10-line repro

A function parameter whose argument type is a tag union makes an unrelated `[None]` in the same function unresolved. With no package and no platform (`roc check repro.roc`):

```roc
table : Str, ([A] -> Str) -> Bool
table = |id, _f| {
	identity = if id == "" Err(None) else Ok(id)
	known = |name| identity == Ok(name)
	known("a")
}

main! = |_args| {
	echo!(if table("a", |_| "x") "yes\n" else "no\n")
	Ok({})
}
```

| Variant | `roc check` |
| --- | --- |
| As above | `missing method`: "This == compares values whose type never resolved" at `identity == Ok(name)` (2 errors) |
| `(Str -> Str)` in place of `([A] -> Str)` | Passes; the program prints `yes` |
| `(Str -> [A])` (the union in the result) | Passes |
| `[A]` as a plain parameter, no function | Passes |
| `identity == Ok("a")` with no closure | Passes |
| `identity : Try(Str, [None])` annotated | The error moves to the annotation (as in 16) |
| The parameter used or unused; `List(..)` of the function; the match with `return` of `Schema.table` | Fails the same |

Reduction path: the package with an unused field `probe : List((Dialect.Row -> Dialect.Row))` in `Dialect.Plugin` failed at `src/Schema.roc:194`; `Schema` cut to one function, then `Dialect` to the field alone, then one module. About 15 minutes. Not filed: filing needs the user's go-ahead (05 §16 F9). The workaround of R63 stays.

### 10b.3 Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped), after the Timestamptz commit (09:49 to 09:58 local, load 6.5 to 10.1) | Pass |
| `scripts/all_tests.sh` (capped), after the driver and race commits (10:07 to 10:13, load 5.3 to 7.1) | Pass |
| `postgres-wire/tests/driver.roc` on PostgreSQL 15.18 | 23 checks, 0 failed (20 before; 3 new) |
| `examples/e2e/cli.roc pg` | Pass, with 4 new Timestamptz checks |
| `examples/e2e/server_pg.roc` | 97 checks, 0 failed |
| `scripts/race.sh postgres-interleave` | Pass, 3 runs out of 3 |
| `scripts/ci_local.sh` (capped, 10:17 to 10:43 local, load 3.9 to 6.7) | Pass (exit 0): `all_tests.sh`, engines postgres-15, sqlite-3.37.2 and sqlite-system all ok. PostgreSQL: differential 206 checks through `psql` and 206 through the driver (201 before; 5 new), `cli pg`, `server_pg`, `race.sh postgres` and `postgres-interleave`, the driver's 23 checks. SQLite 3.37.2: differential 202. The script's server was stopped at the end |

### 10b.4 Budget

`scripts/build_budget.sh`, 2026-11-25 08:13 to 08:16 UTC, one build at a time, after the three commits. Within the limits of 05 §14.3.

| Build | Time (s) | Limit (s) | Peak memory (GB) | Load (1 min) | Binary (bytes) | Phase 10 (s) |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| static_speed | 15.6 | 30 | 1.12 | 5.91 | 1,410,696 (same) | 17.4 |
| dynamic_speed | 99.8 | 150 | 2.00 | 7.19 | 3,866,736 | 116.2 |
| dynamic_dev | 13.0 | 15 | 1.76 | 5.54 | 4,664,312 | 14.6 |
| runtime_one | 10.5 | 30 | 0.57 | 7.04 | 1,017,560 | 11.8 |

Load before the run 5.91 (5-minute 5.97), after it 6.50. Other jobs of the machine ran at the same time (Wasm builds of another repository).

### 10b.5 Open questions (decided provisionally)

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| Q-10b.1 | basic-webserver: a pool of sessions or one session per `acquire!` | One session per `acquire!`; the docs say: connect in the handler, never keep a `Conn` in the context | No shared mutable state on the platform, and a shared session mixes two handlers' messages and transactions (F-10b.2). About 5 ms per login. A pool waits for a platform lease or state cell |
| Q-10b.2 | `Dialect.Spec.functions`: optional or required | Optional (`?:`), as `Driver.sleep!` (03 R86) | A third-party dialect (the toy) does not change; the field is read at compile time only |
| Q-10b.3 | `Timestamptz` `==` by instant or by instant and offset | By instant | The SQL compares instants; a lambda must give the same answer as plain Roc (03 U7) |
| Q-10b.4 | `CapacityExhausted`: `Connection` error or `Busy(Pool)` | `Connection`, with the platform's word in the text | 03 R17 waits for a platform that reports pool saturation; this is a stream limit, not a pool |
| Q-10b.5 | The SCRAM nonce on basic-webserver | `/dev/urandom` through `File` | The platform has no random module; a nonce from the clock is guessable. Not portable to a host without `/dev/urandom` |
| Q-10b.6 | `allow` an optional field (`?:`), or a required one | Optional, with the safe default `[Scram]` | Existing configs compile and get the safe default; an app opts in to `md5` or cleartext by name (03 R92) |
| Q-10b.7 | Where the shared PostgreSQL session code lives | `adapters/postgres/` (`PgSession`), a package with no platform | One busy guard and one value mapping for both platforms; `postgres-wire/` keeps no package import (03 R89) |
| Q-10b.8 | `Timestamptz.from_str` without an offset | Refused | A text without an offset names no instant; `Sql.Timestamp` is the type for UTC text |

### 10b.6 New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| A pool for basic-webserver PostgreSQL | One login per request (F-10b.2); needs a platform lease or a per-connection state cell (user's go-ahead) | Platform request |
| `PgWire` reads of a message larger than 8 MiB on basic-webserver | `read_exactly!` is limited to 8 MiB; read in parts with `read_up_to!` | Phase 11 |
| A concurrency check of `PgServer` through HTTP requests (two handlers at once, each with its own `Conn`) | `server_pg.roc` checks in `init!` only | Phase 11 |
| `Timestamptz` in `tests/writes` and `tests/schema` (golden DDL with a `TIMESTAMPTZ` row read back) | Covered by the differential and e2e cases only | Phase 11 |
| A SQLite race that interleaves sections | F-10b.6 is PostgreSQL only | Later |
| File F-9.1 with the repro of F-10b.9 | Needs the user's go-ahead | When approved |
| pgvector on an engine (03 R69) | Skipped: the image pull is not approved | When approved |
| 05: `Dialect.Spec.functions`, `PgSession`, `PgServer`, `PgWire.Method` and `Login.allow`, `race.sh postgres-interleave` | The design text does not have them | The next revision of 05 |

### 10b.7 What is left of Phase 10b

| Item | State |
| --- | --- |
| `Postgres.Timestamptz` (03 R24) | Done |
| basic-webserver PostgreSQL driver, busy guard, same session for `migrate!` (03 R82) | Done (one session per `acquire!`) |
| A race where runners interleave sections | Done on PostgreSQL |
| F-9.1 smaller repro | Done (10 lines); not filed |
| 03 R92 allow-list, R85 hint, R91 docs | Done |
| pgvector on an engine (03 R69) | Not done: the image pull is not approved |
| TLS, cancel, statement cache, pool | Not done (platform requests or Later) |
