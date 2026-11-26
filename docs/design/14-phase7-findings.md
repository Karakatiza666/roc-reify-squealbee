# Phase 7 findings

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Platforms: basic-cli 0.28.1 and basic-webserver 0.22.0, each bundling SQLite 3.49.1. Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 7 (05 §15: "transactions") built, where 05 was incomplete or could not be built as written, and the smallest faithful choice made in each case. As with 06 to 13, 05 stays the design, and these entries are inputs to its next revision. Under the working mode of 03 (2026-11-25), open questions were decided provisionally against 03 and 05; each is in §5 with its choice and reasoning, for the user to confirm or overrule.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| Scripted-driver tests with a golden transcript | **Pass.** `tests/runner/main.roc` has 16 new cases (33 in all), and `tests/expected/runner.txt` holds every statement each one sends: commit; rollback on a server error; rollback on the application's error; a `COMMIT` answered with the tag `ROLLBACK`; a serialisation failure, then a retry that commits; retries exhausted at `BEGIN` (SQLite busy) and at `COMMIT` (PostgreSQL deadlock, with `ROLLBACK` after each); a savepoint released; a savepoint rolled back inside a transaction that commits; nested savepoints; the application's error inside a savepoint; the busy guard; `atomic()` inside a transaction; a split write inside a transaction that fails in its second statement; the options on `BEGIN` of each dialect; a failure at `BEGIN` that is not retried. The 17 cases of Phases 4 and 5 and their transcript lines are unchanged |
| Real engine, SQLite: retry and rollback through both platforms and in pipe mode | **Pass on all four SQLite builds.** `examples/e2e/Bank.roc` holds 22 checks, run by basic-cli (3.49.1), basic-webserver (3.49.1), and basic-cli's app in pipe mode on 3.37.2 and 3.46.1 (`scripts/e2e.sh`). A second connection to the same database file provokes `SQLITE_BUSY_SNAPSHOT` (it commits after the transaction read) and `SQLITE_BUSY` (it holds the write lock), each followed by a retry that commits, and retries exhausted while it holds the lock. The checks also cover a commit, logic between statements, rollbacks on the application's and the server's error with the table checked afterwards, savepoints, a split write undone to its savepoint, a read-only transaction, and a `Conn` captured by a body (F-7.1) |
| Real engine, PostgreSQL 15: retry and rollback | **Pass.** `examples/e2e/BankPg.roc` holds 19 checks, run by the same basic-cli app in `pipe-pg` mode against PostgreSQL 15.18, through `tests/tx_pg.py` (`scripts/e2e.sh postgres`). A second session provokes a serialisation failure (`40001`), followed by a retry that commits, and on every attempt until the retries are exhausted. The checks also cover a `COMMIT` answered with `ROLLBACK`, a savepoint that makes the transaction usable after a failed statement, `atomic()` inside a transaction, `READ ONLY` (`25006`) and the busy guard. What this proves and does not is in F-7.6 |
| Must-not-compile cases, with controls | **7 new cases, each with a control**, and 1 more control (`tests/must-not-compile/tx_*.roc`, `tests/must-compile/tx_*.roc`): a transaction started on a `Tx`; a `Conn` passed where a `Tx` is needed, and the reverse; `savepoint!` on a `Conn`; a statement of another dialect in a transaction; an isolation level the options do not have; a body error that is neither `Db(..)` nor `App(..)`. The extra control, `tx_captured_conn`, shows that a body capturing its `Conn` compiles (03 Q5) |
| `all_tests.sh`, `ci_local.sh`; Phases 1–6 green | **Pass.** `all_tests.sh` (03:56–04:00, load 3.5–4.2): the format check, the package's 130 expects (122 before; 8 new for `Postgres.begin` and `Sqlite.begin`), the differential, schema and write goldens unchanged, the runner's 33 cases against their golden file, 125 must-not-compile cases and controls (110 before) with 0 failed, and the e2e apps: basic-cli 61 checks (39 + 22), basic-webserver 39 + 22, search 16. `ci_local.sh` (04:00–04:16, load 4.0–8.1): all four steps `ok`; differential 201, 202 and 202 checks; DDL 29, 27, 27; writes 30, 30, 30; the pipe e2e (61 checks) and search apps on 3.37.2 and 3.46.1; the 19 PostgreSQL transaction checks on 15.18; 0 failed anywhere |
| The budget | **Pass**, and unchanged by IR count (§3): `dynamic_dev` 12.7 s at load 5.1 (limit 15 s; 13.1 s before) |

Mutants (each run against the runner test, then reverted): a retry policy that never retries fails the three retry cases; `COMMIT` without the `ROLLBACK`-tag check fails the two cases whose `COMMIT` is answered `ROLLBACK`; `Busy(InTransaction)` mapped to another error fails the busy-guard case; no savepoint around `atomic()` and split writes in a transaction, and a `savepoint!` that does not roll back, change the golden transcript; an unbounded retry loop crashes on the counter. Real engine: the e2e checks compare the table after each rollback with the rows it must hold.

## 2. Findings

### F-7.1 The busy guard of 03 Q5 cannot be built inside the package — **decided provisionally**

05 §6.3 says: "while a transaction holds the pinned connection, a `run!` on the `Conn` it came from returns `Err(Busy(InTransaction))`". The runner cannot know this:

- A `Conn` is an immutable value. The body's closure captured it before `transaction!` started, and nothing `transaction!` does can change what that value holds.
- Roc has no mutable reference (no cell, no global, no `var` that a closure can write), and the Echo platform, basic-cli and basic-webserver offer no state that a driver could keep it in.
- Neither platform exposes the connection's transaction state: basic-cli's `Sqlite.Db` has no `sqlite3_get_autocommit`, and basic-webserver's pool cannot tell a lease of the same request from another.
- SQLite has no SQL-visible "in a transaction" flag. A probe statement per `run!` would be a round trip on every statement.

**Choice:** the guard is a **driver contract**. `Dialect.DriverError` gains `InTransaction`: a driver that knows that its connection is pinned by an open transaction refuses a statement that did not come through the transaction's `Pinned`, and the runner returns `Busy(InTransaction)` (not retried). What each transport does today:

| Transport | A `Conn` captured by the body | Shown by |
| --- | --- | --- |
| Pipe mode (`tests/e2e.py`, SQLite) | **Refused**, `Busy(InTransaction)`: the script asks its SQLite (`sqlite3_get_autocommit`) | e2e check `a Conn captured by the body (Refused)` |
| PostgreSQL test transport (`tests/tx_pg.py`) | **Refused**: the protocol's `ReadyForQuery` status says the session is in a transaction | `BankPg` check |
| basic-cli (`SqliteCli`) | Runs **inside** the transaction, on its one connection: rolled back and retried with it | e2e check `(Inside)`: the body's own write is visible to it |
| basic-webserver (`SqliteServer`) | Runs **outside** the transaction, on another pooled connection: a read sees committed data; a write waits for the transaction's lock and fails `Server(Busy)` after the busy timeout, which the transaction then retries | e2e check `(Outside)` |
| Scripted driver (`tests/runner`) | A driver that refuses every unpinned statement shows the runner's side | `busy guard` case |

The Phase 10 PostgreSQL driver can refuse as `tx_pg.py` does. basic-cli and basic-webserver need a platform function (see §6). The distinct `Tx` type still makes the other misuses compile errors (F-7.8), and `tests/must-compile/tx_captured_conn.roc` records that capturing the `Conn` compiles.

### F-7.2 The API (05 §3.9, §6.3)

```roc
Sql.TxOptions := {
	retries : U64 ?? 3,
	isolation : [Default, ReadCommitted, RepeatableRead, Serializable] ?? Default,
	sqlite_mode : [Deferred, Immediate, Exclusive] ?? Immediate,
	read_only : Bool ?? Bool.False,
}

Conn.transaction! : Conn(db), Sql.TxOptions, (Sql.Tx(db) => Try(a, [Db(Sql.Error), App(e)])) => Try(a, [Db(Sql.Error), App(e), RolledBack, TooManyRetries(Sql.Error)])
Tx.run! : Tx(db), Sql.Prepared(db, out) => Try(out, Sql.Error)
Tx.savepoint! : Tx(db), (Tx(db) => Try(a, [Db(Sql.Error), App(e)])) => Try(a, [Db(Sql.Error), App(e)])
Tx.attempt : Tx(db) -> U64
Tx.with_extra : Tx(db), Str, Dialect.Param -> Tx(db)
```

Differences from 05 §6.3:

- **`TxOptions` is a nominal record with defaults.** Field defaults (`??`) are allowed only on a nominal record (`:=`); on a structural alias they are a compile error. A record literal converts to it at the call: `conn.transaction!({}, ..)`, `conn.transaction!({ isolation: Serializable }, ..)`. 05 calls it `Options`; `TxOptions` says what it configures in `Sql`'s flat namespace. `read_only` is new (F-7.3).
- **`TooManyRetries` carries the last failure** (`TooManyRetries(Sql.Error)`), so the caller can tell contention on a lock from a serialisation conflict, and log it.
- **`savepoint!` takes no name.** Names are `sp_1`, `sp_2`, .. by depth (F-7.5). A user name would need quoting, and two levels with the same name would shadow each other.
- **`Tx.attempt`** (new) is the number of the running attempt, from 1. It lets a body log a retry, and it let the scripted test write a body that fails only on its first attempt (the Echo platform has no state).
- **`Tx.with_extra`** (new) adds a plugin extra for the transaction, as `Conn.with_extra` does; the `Tx` starts with the connection's extras.

The body's error union is closed (`[Db(Sql.Error), App(e)]`), as 02 Feature 8 found: an open union did not type-check through the retry loop. A bare tag in the body is a type error that names both unions (must-not-compile `tx_body_bare_error`).

### F-7.3 `BEGIN` per dialect and option (05 §7.1)

`Dialect.Adapter` gains `begin : Dialect.TxMode -> Dialect.TxStart`, next to Phase 4's `begin_atomic` (11 F-4.6), where 05 §7.1 had `begin : Options -> Str`:

```roc
Dialect.TxMode : { isolation : [..], sqlite_mode : [..], read_only : Bool }
Dialect.TxStart : { begin : Str, enter : List(Str), leave : List(Str) }
```

`begin` is the text that `Connection.begin!` receives (so basic-webserver's driver still picks its platform mode from it); `enter` runs on the pinned connection after it; `leave` runs before `COMMIT` or `ROLLBACK`.

| Options | PostgreSQL | SQLite |
| --- | --- | --- |
| `{}` | `BEGIN` | `BEGIN IMMEDIATE` |
| `isolation: Serializable` | `BEGIN ISOLATION LEVEL SERIALIZABLE` | ignored (SQLite is serialisable) |
| `sqlite_mode: Deferred` / `Exclusive` | ignored | `BEGIN DEFERRED` / `BEGIN EXCLUSIVE` |
| `read_only: Bool.True` | `BEGIN [ISOLATION LEVEL .., ]READ ONLY` | `BEGIN DEFERRED`, then `PRAGMA query_only = ON`; `PRAGMA query_only = OFF` before the end |

`SET TRANSACTION` is never sent (05 §6.3). PostgreSQL accepts the comma between modes (run: 15.18). SQLite has no read-only transaction; `PRAGMA query_only` makes a write fail (`SQLITE_READONLY`) as `READ ONLY` does on PostgreSQL (`25006`), and the e2e checks show that the connection writes again afterwards on all four SQLite builds. Both failures classify as `Other`, with the code.

### F-7.4 Retries (05 §6.3)

- **Retryable:** `Server(Serialization)` (`40001`), `Server(Deadlock)` (`40P01`), `Server(Busy)` (5) and `Server(BusySnapshot)` (517). `Busy(InTransaction)`, `Timeout` (basic-webserver's pool saturation) and every other error are not.
- **Where:** a retryable failure at `BEGIN` (SQLite's `BEGIN IMMEDIATE` after its busy timeout), in the body (the body returns `Err(Db(e))`), or at `COMMIT` (PostgreSQL reports some serialisation failures there) starts a new attempt. After a failed `COMMIT`, the runner sends `ROLLBACK`: SQLite keeps the transaction open after a busy `COMMIT`; on PostgreSQL the `ROLLBACK` only warns.
- **How many:** `retries` more attempts after the first. A retryable failure of the last attempt is `TooManyRetries(e)`, also with `retries: 0`, so the caller always matches one tag for "gave up under contention".
- **No wait between attempts.** The core imports no platform, so it cannot sleep. SQLite's busy timeout already waits inside `BEGIN IMMEDIATE`; on PostgreSQL an immediate retry is what its documentation describes. A backoff hook is new work (§6).
- **The body runs again.** Effects other than database work repeat; the docs say so, and `tx.attempt()` lets a body see it.
- **Generic code is kept small.** `transaction!` and `savepoint!` are generic over the body, so each use gets its own copy (13 F-6.11). Their bodies are the loop and the call of the body only; `BEGIN`, `COMMIT`, `ROLLBACK` and the savepoint statements are the non-generic `tx_open!`, `tx_commit!`, `tx_rollback!`, `sp_open!`, `sp_release!`, `sp_undo!` and `sp_run!`, and the source comments say so. No budget program uses transactions (§3).

### F-7.5 `atomic()` and split writes inside a transaction: savepoints — **decided provisionally**

A `Prepared` that is all or nothing by itself (`atomic()`, or a write split by row shape or by `max_params`, 12 F-5.5) cannot send its own `BEGIN` inside a transaction. Two choices: run its statements flat in the transaction, or in a savepoint. **Choice: a savepoint** (`SAVEPOINT sp_N`, the statements, `RELEASE SAVEPOINT sp_N`; `ROLLBACK TO SAVEPOINT sp_N` and `RELEASE` on a failure). Flat would keep the first statements of a failed split write when the body goes on, which breaks R20 ("a split write runs in one transaction"); the savepoint keeps it all or nothing on both engines, and on PostgreSQL it also leaves the transaction usable. The cost is two statements, only for such payloads. A plain `Prepared` runs flat. Shown by the scripted cases and on the engines (`a split write is undone to its savepoint`, `atomic() inside a transaction is undone to its savepoint`).

Savepoint names come from the `Tx`'s depth: `savepoint!` at depth d opens `sp_(d+1)` and gives the body a `Tx` of depth d+1, so an `atomic()` payload inside a savepoint uses the next name.

### F-7.6 PostgreSQL through a test transport: what it proves

Phase 10 brings the PostgreSQL driver. Until then, `tests/tx_pg.py` is the transport: `examples/e2e/cli.roc -- pipe-pg` runs `BankPg.run_all!` and writes each request as `{conn, pinned, request}`; the script runs it on a fresh database `sqlb_tx` through the wire protocol (about 150 lines of Python: startup with trust authentication, the extended query protocol with text parameters, `RowDescription`, `DataRow`, `CommandComplete`, `ErrorResponse`, `ReadyForQuery`), one session per connection id.

- **Proves:** the compiled runner's control flow against the engine's real answers. That covers `BEGIN ISOLATION LEVEL ..`, `READ ONLY`, `SAVEPOINT`, `RELEASE` and `ROLLBACK TO` as the package sends them; a `40001` that a second session provokes, classified by `Dialect.postgres_classify`, then retried until it commits or the retries run out; the `ROLLBACK` tag of a `COMMIT` after a failed statement (`RolledBack`); a savepoint making the transaction usable after a failed statement; the package's binding (`$1::BIGINT`) and decoding of these rows.
- **Does not prove:** the Phase 10 driver (its protocol code, its type mapping beyond `int8`, `text` and the other types these checks read, TLS and authentication); deadlocks (`40P01`) on the engine, which need two sessions running at once (the scripted transcript covers the runner's side); concurrency inside one process (the second session runs between the first one's statements).
- The CI's `e2e` job now starts a `postgres:15` container with the port published, and runs `scripts/e2e.sh postgres`; `scripts/ci_local.sh` runs it in its PostgreSQL step.

### F-7.7 SQLite under a second connection

The SQLite checks use a database file in WAL mode with a 100 ms busy timeout:

- **`SQLITE_BUSY_SNAPSHOT`** (05 §6.3's case): a `Deferred` transaction reads, the second connection commits a write, and the transaction's write fails at once. On basic-webserver the platform reports only the primary code, so the error is `Busy`; both are retryable.
- **`SQLITE_BUSY` then success:** the second connection holds the write lock (`BEGIN IMMEDIATE` and a write); the transaction's write waits for the busy timeout and fails; the body (on its first attempt) lets the second connection commit; the retry commits. WAL lets the second connection commit while the first still holds a read snapshot.
- **Retries exhausted:** the second connection holds the lock for the whole transaction; `BEGIN IMMEDIATE` is busy three times with `retries: 2`.

The second connection is a plain `Dialect.Connection` used directly, with the package's statements (`to_sql`, `params`): it must hold a lock across another transaction's body, which `transaction!`'s callback cannot do. On basic-cli it is a second `Sqlite.open!` of the file; on basic-webserver another lease of the same pool; in pipe mode another connection id, which `tests/e2e.py` opens on a file of its own temporary directory.

### F-7.8 What the `Tx` type catches

Compile errors (must-not-compile, each with its control): `transaction!` on a `Tx` (`missing method`); `savepoint!` on a `Conn`; a `Conn` passed where a `Tx` is required, and the reverse; a statement of another dialect in a transaction (the `Tx` carries the database type); an isolation level that does not exist; a body error outside `Db`/`App`. Not a compile error: the body capturing its `Conn` (F-7.1). `migrate!` does not exist yet (Phase 8); 05 §6.3 lists it as a compile error inside a transaction, which Phase 8 must keep by putting it on `Conn` only.

### F-7.9 A failed statement the body goes on from

PostgreSQL aborts a transaction at a failed statement; SQLite does not. A body that ignores an error and returns `Ok` therefore ends differently: PostgreSQL answers its `COMMIT` with the tag `ROLLBACK` (`Err(RolledBack)`, real engine), and SQLite commits the other statements. The runner cannot make them the same without state (F-7.1) or a savepoint around every statement (two more statements each). **Choice:** document it; `savepoint!` is the portable way to go on after a failure, and the `ROLLBACK`-tag check makes the PostgreSQL case visible instead of a silent loss.

Two things answer to "the `ROLLBACK` tag" in this phase: the body's `Err(..)`, which always sends `ROLLBACK`, and the `COMMIT` whose reply tag is `ROLLBACK`, which is `Err(RolledBack)` and is not retried.

### F-7.10 Roc details met

- **A tag is not a function.** `.map_err(Db)` is a type error ("This argument has the type: `[Db]`"); write `.map_err(|e| Db(e))`. 05 §3.9's example uses `.map_err(Db)`; the README's example is corrected.
- **Field defaults need a nominal record** (F-7.2).
- **`roc fmt` puts an `if` condition in parentheses** in single-line form: `if (n < 0) Err(..) else ..`.
- **A name used at top level cannot be a local name anywhere below it** (the shadowing rule of 11 F-4.11): the transaction's `start` became `mode`, because `Sql.roc` has a function `start`.

## 3. Budget

`scripts/build_budget.sh`, 02:16–02:18 UTC (04:16–04:18 local), "within the limits of 05 §14.3":

| Build | Time | Peak memory | Limit | Load | Renderer markers |
| --- | --- | --- | --- | --- | --- |
| `static_speed` | 14.9 s | 1.05 GB | 30 s, 4 GB | 7.44 | 0 of 4 |
| `dynamic_speed` | 105.7 s | 1.86 GB | 150 s, 4 GB | 6.53 | 2 of 4 |
| `dynamic_dev` | 12.7 s | 1.69 GB | 15 s, 8 GB | 5.12 | 2 of 4 |
| `runtime_one` | 11.8 s | 0.52 GB | 30 s, 4 GB | 4.94 | 1 of 4 |

The load was 5 to 7 (other sessions), so the times are compared by IR count instead (08, 13 §3.1; `.tmp/p7/irc.sh`, the 100-query dynamic program of `scripts/gen_budget.py`, built on the package at `53c350e` and on this phase's tree):

| Package | Pre-LLVM, module | Pre-LLVM, largest function | After `alwaysinline`, module | After `alwaysinline`, largest function |
| --- | ---: | ---: | ---: | ---: |
| `53c350e` (Phase 6) | 180,677 | 15,704 | 398,990 | 29,804 |
| Phase 7 | 180,677 | 15,704 | 398,990 | 29,804 |

Identical: no budget program runs a statement, so the runner's new code and `Adapter.begin` are not in their binaries. A program that uses transactions pays for the generic `transaction!` and `savepoint!` loops per use (F-7.4); the e2e binaries built in about 1 min each, as before.

## 4. What remains for later phases

- Phase 8: `migrate!` only on `Conn` (F-7.8).
- Phase 10: the PostgreSQL driver refuses an unpinned statement while its session is in a transaction (`ReadyForQuery` status), as `tests/tx_pg.py` does (F-7.1); `tx_pg.py` can then be replaced by the driver itself.

## 5. Open questions (decided provisionally)

Each was decided by this phase against 03 and 05, under the working mode of 03 (2026-11-25); the user can overrule any of them.

| # | Question | Choice | Reasoning |
| --- | --- | --- | --- |
| Q-7.1 | The busy guard (03 Q5) cannot be built in the package (F-7.1) | **A driver contract:** `Dialect.DriverError.InTransaction`, mapped to `Busy(InTransaction)` and not retried; implemented by the test transports; basic-cli and basic-webserver documented as running the statement inside or outside the transaction | Keeps Q5's error and type, and puts the check where the state is. The alternatives were a round trip per statement, a pure (continuation-passing) body that would make `conn.run!` a compile error but contradicts 05's `tx.run!` and Q5, or state kept in a file or an in-memory database by each driver |
| Q-7.2 | `TooManyRetries` with or without the last error | **`TooManyRetries(Sql.Error)`** | The caller can tell lock contention from a conflict and log it; matching `TooManyRetries(_)` costs nothing |
| Q-7.3 | `savepoint!` with a name (05) or without | **Without**; names `sp_N` by depth | No quoting, no shadowing; an `atomic()` payload inside a savepoint needs a fresh name anyway |
| Q-7.4 | `atomic()` and split writes inside a transaction | **A savepoint** (F-7.5) | Keeps R20's all-or-nothing when the body goes on after the failure; two statements, only for such payloads |
| Q-7.5 | Defaults of `TxOptions` | `retries: 3`, `isolation: Default`, `sqlite_mode: Immediate`, `read_only: False` | 05's example uses 3 retries and `Immediate`; `Default` leaves the server's level |
| Q-7.6 | `TooManyRetries` when `retries` is 0 | **Yes**, for a retryable failure | One tag means "gave up under contention", whatever the bound |
| Q-7.7 | A read-only option (not in 05) | **Added**: `READ ONLY` on PostgreSQL, `PRAGMA query_only` with `BEGIN DEFERRED` on SQLite | The brief asked for it; the same body fails a write on both engines |
| Q-7.8 | The isolation option on SQLite | **Ignored**, as 05 says | SQLite is serialisable; refusing it would break generic code over both dialects |
| Q-7.9 | `Tx.attempt` and `Tx.with_extra` (new) | **Public** | `attempt` makes the rerun visible to the body (05 warns about it); `with_extra` mirrors `Conn` |
| Q-7.10 | A body that goes on after a failed statement | **Documented dialect difference** (F-7.9) | Uniform behaviour would need a savepoint per statement |
| Q-7.11 | `RolledBack` at the top of `transaction!`'s error union (05), although `Sql.Error` also has `RolledBack` (for `atomic()`) | **As 05** | 05's signature; `atomic()` keeps its own |
| Q-7.12 | No wait between retries | **None** in the core | The core imports no platform; SQLite's busy timeout waits already |

## 6. New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| basic-cli: expose the connection's transaction state (`sqlite3_get_autocommit`) on `Sqlite.Db` | The busy guard on basic-cli (F-7.1) | Platform request; the driver change in Phase 9 or 11 |
| basic-webserver: a way to tell that the current request holds a transaction on the pool | The busy guard on basic-webserver, where today the captured `Conn` writes outside the transaction and waits for its lock (F-7.1) | Platform request; driver in Phase 9 or 11 |
| A backoff between retries (`Driver.sleep!`, or an option that the driver honours) | Contention under load (F-7.4) | Phase 10 (with the PostgreSQL driver) |
| The PostgreSQL driver's `InTransaction` refusal | F-7.1, F-7.6 | Phase 10 |
| A deadlock (`40P01`) on the engine | Needs two sessions at once (F-7.6) | Phase 10, if its driver can run sessions concurrently |
| 05 §3.9 and §6.3: `.map_err(|e| Db(e))`, `TxOptions`, `TooManyRetries(Sql.Error)`, `savepoint!` without a name, `Adapter.begin : TxMode -> TxStart`, `DriverError.InTransaction` | The design text no longer matches what compiles (F-7.2, F-7.3, F-7.10) | The next revision of 05 |
| `migrate!` only on `Conn`, with a must-not-compile case on `Tx` | 05 §6.3 (F-7.8) | Phase 8 |
