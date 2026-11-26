# Phase 8 findings

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Platforms: basic-cli 0.28.1 and basic-webserver 0.22.0, each bundling SQLite 3.49.1. Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 8 (05 §15: "migrations") built, where 05 was incomplete or could not be built as written, and the smallest faithful choice made in each case. As with 06 to 14, 05 stays the design, and these entries are inputs to its next revision. Under the working mode of 03 (2026-11-25), open questions were decided provisionally against 03 and 05; each is in §5 with its choice and reasoning, for the user to confirm or overrule.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| R43: no top-level `RolledBack` | Pass. `transaction!` returns `Try(a, [Db(Sql.Error), App(e), TooManyRetries(Sql.Error)])`; a `COMMIT` answered `ROLLBACK` is `Err(Db(RolledBack))` (`src/Sql.roc`, `transaction!`). The runner golden, `examples/e2e/BankPg.roc` and `README.md` changed with it |
| R39: `PRAGMA query_only = OFF` on every exit path | Pass. 4 new scripted cases (`tests/runner/main.roc`, t20 to t23): `BEGIN` fails, the body fails, a leave statement fails, `COMMIT` fails. Each transcript ends with `PRAGMA query_only = OFF`. Before: a failed leave statement after `COMMIT` left the rest of the leave statements unsent (F-8.9) |
| Plan, files, apply, verify across a version sequence, both engines | Pass. `examples/e2e/Migrations.roc`: 8 versions of one schema (table F-8.1), each planned, written, filled in where a file asks for a value, applied by `conn.migrate!`, compared by `conn.verify!` and checked by `Sql.check`, with data checks after each step. Run on PostgreSQL 15.18 (`tests/tx_pg.py`), SQLite 3.37.2 and 3.46.1 in pipe mode, and basic-cli (3.49.1) natively. Counts in §1.1 |
| Data preserved; history and checksums; an edited applied file refused; an idempotent rerun; the SQLite foreign key check | Pass, in the same app on each engine: the rows written at v1 to v7 are read back after each step (renamed column, converted type, rebuilt table, kept `posts` rows that reference rebuilt `users`); `_reify_sql_migration` holds one row per file with its checksum and `done = sections`; a file changed after it ran is `Migration({ problem: Changed })` and nothing runs; a second `migrate!` runs nothing; a history row with no file is `ahead`; a rebuild whose rows break a foreign key is `ForeignKeyCheck` and rolled back (SQLite) |
| The snapshot check fails when it must | Pass. `scripts/snapshot_check.sh` (was SKIPPED): runs `roc test` on each app with `Sql.check(` (now `examples/migrate.roc`), then adds a column to a copy of `examples/Blog.roc`: `roc test` must fail on both `Sql.check` expects, and `migrate.roc -- check` must exit 1 and name `ALTER TABLE "tags" ADD COLUMN "note" TEXT` |
| Golden plan and file text per dialect | Pass. `tests/migrate/main.roc` prints each step's file and snapshot for both dialects to `tests/expected/migrate_plans.txt` (168 lines), and holds 30 expects (parse, decide, mark, renames, `MaybeRenamed`, `Unplanned`, bad snapshot lines) |
| Must-not-compile, with control | Pass. `tests/must-not-compile/migrate_on_tx.roc` (`migrate!` on a `Tx`: "does not have a method named migrate!") and its control `tests/must-compile/migrate_on_tx.roc` |
| `all_tests.sh`, `ci_local.sh`, Phases 1 to 7 green | See §1.1 |
| The budget | See §3 |

### 1.1 Test numbers

`all_tests.sh` (05:05 to 05:13 local, load 4.7 to 5.7): pass. Format check; the package's 130 expects; differential, schema and write goldens unchanged; the runner's cases against `tests/expected/runner.txt` (4 R39 cases and 7 migration cases new); `tests/migrate/main.roc` 160 expects and its golden `tests/expected/migrate_plans.txt`; `examples/migrate.roc` 134 expects; must-not-compile 127 cases (125 before), 0 failed; e2e basic-cli 111 checks (61 before; 50 new migration checks), basic-webserver 39 + 22, search 16; the snapshot check and its teeth test.

`ci_local.sh`: passed (exit 0, 2026-11-25 05:30 local): `all_tests.sh`, engines postgres-15, sqlite-3.37.2 and sqlite-system all ok. The engine runs of `examples/e2e/Migrations.roc` (PostgreSQL 15.18, SQLite 3.37.2 and 3.46.1 in pipe mode) passed earlier in the phase, one at a time.

Mutants (each run against its test, then reverted):

| Mutant | Caught by |
| --- | --- |
| R39: `tx_commit!` sends the leave statements only when `COMMIT` succeeds | runner golden ("read-only, leave fails", "read-only, COMMIT fails") |
| Rebuild pragmas restored only on success | runner golden ("broken key": the transcript has no `PRAGMA foreign_keys = ON` after the rollback) |
| No `PRAGMA foreign_key_check` in a rebuild | runner ("broken key") and e2e `broken_rebuild!` |
| `Migrate.mark` never skips a done section | runner ("another runner did it") |
| The teeth of the snapshot check: a schema change with no file | `scripts/snapshot_check.sh` itself (it fails if `roc test` passes) |

## 2. Findings

### F-8.1 The version sequence

One schema, `users`, `posts`, `tags`, goes through 8 versions. Each step is one file per dialect. The text of each file is in `tests/expected/migrate_plans.txt`.

| Step | Change | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| 0001_init | 2 tables, an index | `CREATE TABLE` x2; `CREATE INDEX` in a 2nd section | the same |
| 0002 | add table; add NOT NULL column with default; add nullable column | `CREATE TABLE`, `ADD COLUMN` x2 | the same |
| 0003 (DropData, `--rename posts.title=headline`) | rename a column; drop a column | `RENAME COLUMN`, `DROP COLUMN` | the same (SQLite 3.35+) |
| 0004 | `score` I32 to I64 | `ALTER COLUMN .. TYPE BIGINT` | rebuild of `posts` (the range CHECK on the column goes) |
| 0005 | drop an index, add an index | `DROP INDEX`; `CREATE INDEX` in a 2nd section | the same |
| 0006 | FK `ON DELETE CASCADE` to `RESTRICT`; new FK column `SET NULL` | `DROP CONSTRAINT`, `ADD COLUMN`, `ADD CONSTRAINT` x2 | rebuild of `posts` |
| 0007 | NOT NULL column with no default | `-- reify: edit` on `DEFAULT (NULL)`, then `DROP DEFAULT` | rebuild of `users` (referenced by `posts`), `-- reify: edit` on the copied `NULL` |
| 0008 (DropData) | drop a table | `DROP TABLE` | the same |

### F-8.2 The plan reads our own DDL, not a second model

The surrealdb plan compares two models it builds from the schema. Here the old side is a text: the committed snapshot. So `Migrate.read` (`src/Migrate.roc`, `read`) parses the snapshot back into a `Model` of tables, columns, constraints and indexes, and the new side is the same parse of `Schema.text` of the Roc schema. The plan diffs two values of one type, and the parser only has to read what `Sql.schema_text` writes: one `CREATE TABLE` or `CREATE INDEX` per line, quoted names, constraint names from 05 §9.4. A line of another form is `Text("..")`, which names the line. A hand-edited snapshot outside that form is an error, not a guess.

Cost: the parser is about 250 lines. Gain: no second description of the schema, `Sql.check` is "plan is empty", and a KeepData snapshot (with kept columns) is written by the same `text_of`.

### F-8.3 PostgreSQL in place, SQLite in place or rebuilt (05 §9.5)

The dialect's adapter now says which (`Dialect.Adapter.alter : [InPlace, Rebuild]`):

| Change | PostgreSQL | SQLite |
| --- | --- | --- |
| Add column | `ADD COLUMN` | `ADD COLUMN` when SQLite allows it (nullable or with a constant default, no key, no FK with a default); else rebuild |
| Drop column | `DROP COLUMN` | `DROP COLUMN` when not in a key, index or constraint; else rebuild |
| Rename column | `RENAME COLUMN` | `RENAME COLUMN` |
| Type, NOT NULL, default, a column CHECK | `ALTER COLUMN` forms; a column CHECK by PG's name `<t>_<c>_check` | rebuild |
| Table constraint (FK, UNIQUE, CHECK, PK) | `DROP CONSTRAINT` / `ADD CONSTRAINT` | rebuild |
| Index | `DROP INDEX` / `CREATE INDEX` (last section) | the same |

A rebuild section holds only the two statements a person may need to edit (`CREATE TABLE "<t>_reify_new"`, `INSERT .. SELECT`). The runner adds the rest (`mig_rebuild!` in `src/Sql.roc`), so a file cannot forget a step:

```
outside the transaction   PRAGMA foreign_keys = OFF; PRAGMA legacy_alter_table = ON
BEGIN IMMEDIATE
  PRAGMA foreign_keys            -> still 1? refuse (a pool, F-8.5)
  save indexes and triggers of <t> from sqlite_schema
  the file's CREATE and INSERT
  DROP TABLE <t>; ALTER TABLE <t>_reify_new RENAME TO <t>
  the saved CREATE INDEX / CREATE TRIGGER
  PRAGMA foreign_key_check       -> a row? ForeignKeyCheck(<t>), ROLLBACK
  history row: done + 1
COMMIT
outside, on every path    PRAGMA legacy_alter_table = OFF; PRAGMA foreign_keys = ON
```

`legacy_alter_table = ON` stops SQLite 3.26+ from rewriting the FKs of other tables to point at `<t>_reify_new`. PRAGMA `foreign_keys` is a no-op inside a transaction, so it must be set outside; that is why a rebuild section is the only part of the runner that sends statements outside `transaction!`.

### F-8.4 Renames: a warning, then `Plan.renaming`

A dropped and an added column with the same type cannot be told from a rename. The plan reports `MaybeRenamed({ table, from, to })` and writes drop and add. The person replans with `Plan.renaming(table, from, to)` (`--rename t.from=to` in the tool), which makes it `RENAME COLUMN` and keeps the values. `renaming` refuses a column that is not dropped or not added. The surrealdb port has no rename; it was added because the brief asks that no data be lost by drop and add.

On PostgreSQL a column CHECK has the default name `<t>_<c>_check`, and later plans drop and add it by that name. `RENAME COLUMN` does not rename the constraint, so the plan also sends `RENAME CONSTRAINT "<t>_<old>_check" TO "<t>_<new>_check"` when the column has a CHECK (`src/Migrate.roc:923`, `check_name` at line 929).

### F-8.5 A rebuild needs the connection with foreign keys off

`PRAGMA foreign_keys = OFF` is a property of a connection. On basic-cli and in pipe mode there is one connection, so the pragma before `BEGIN` and the transaction share it. On basic-webserver's pool, the pragma and `transaction!` can lease different connections. The runner checks `PRAGMA foreign_keys` inside the transaction and refuses the section (`Text("foreign keys are on in the transaction that rebuilds ..")`, `src/Sql.roc:3772`) instead of rebuilding with cascades on (a `DROP TABLE` with `ON DELETE CASCADE` children would delete their rows). The scripted runner case "keys on" shows it. See Q-8.6.

### F-8.6 basic-cli refuses `ALTER TABLE .. ADD COLUMN .. CHECK` on a table with rows

SQLite 3.37+ checks the new column's CHECK against the existing rows with an internal query, and `sqlite3_step` then reports a row. basic-cli's `execute!` returns `SqliteErr(ReturnsRows)`. `adapters/basic-cli/SqliteCli.roc:66` runs the statement again with `query_all!` and drops the rows. This is safe: the first `execute!` failed before it changed anything. The driver's Protocol errors now name the statement (`failure`, line 107), which found this.

### F-8.7 SQLite's RESTRICT foreign key failure was not a `ForeignKey`

`SQLITE_CONSTRAINT_TRIGGER` (1811) is the extended code for "FOREIGN KEY constraint failed" from `ON DELETE RESTRICT`. `Dialect.sqlite_classify` mapped only 787 (`SQLITE_CONSTRAINT_FOREIGNKEY`). It now maps 1811 when the message starts with `FOREIGN KEY`. Found by step 0006 (RESTRICT) in the e2e app.

### F-8.8 The file format and the runner

| Part | Form |
| --- | --- |
| Header | `-- reify-sql migration <name> dialect <d> from <sha256 of the old snapshot> [replaces a, b]` |
| Warnings | `-- warning: ..` lines, ignored by the runner |
| Sections | separated by `-- reify: commit`; each section is one transaction |
| Edit marker | `-- reify: edit ..; then remove this line`: `Sql.migration` refuses the file (`Edit`) while one is there |
| Rebuild | `-- reify: sqlite-rebuild "t"` as a section's first line |
| Statement end | a `;` that ends a line, outside quotes and comments |
| Checksum | SHA-256 of the whole text |

History table `_reify_sql_migration (name PRIMARY KEY, checksum, sections, done, kind, applied_at)`. Each section runs in one `conn.transaction!`: PostgreSQL first takes `pg_advisory_xact_lock`, SQLite has `BEGIN IMMEDIATE`. It then reads the row again and `Migrate.mark` decides `Skip` (another runner did it), `Write` or `Fail` (`Changed`). So two runners at once do each section once, and a failure leaves `done` at the last committed section; the next run continues there. Before anything runs, `Migrate.decide` (ported) refuses a changed file, a file older than an applied one (`OutOfOrder`), a file of another dialect, and a squashed file over a partly applied list.

### F-8.9 R39: a failed leave statement skipped the others

Before this phase, when `PRAGMA query_only = OFF` (or another leave statement) failed after `COMMIT`, `tx_commit!` returned at once. The fix: on a leave failure it sends `ROLLBACK` (a no-op after `COMMIT`) and then each leave statement once more, and returns the first error. On a failed enter (`BEGIN` or `PRAGMA query_only = ON`) the leave statements were already sent; t20 now proves it.

### F-8.10 Generic queries in a module crash the compiler

`examples/e2e/Migrations.roc` first had `run_all!` build its data queries from `Sql.Db(d, c)` generically. The compiler crashed: "discovery-only specialization reached at compile time". The fix: per-dialect `Queries` records built in top-level constants (`pg_queries`, `lite_queries`) and passed in. Generic code over the connection works; a query whose dialect is a type variable inside a module does not. To file with the fork's issues (needs the user's go-ahead).

### F-8.11 `verify!`

`conn.verify!(schema)` reads the live schema (`pg_catalog` or `sqlite_schema` with `pragma_table_info`, `pragma_index_list`, `pragma_foreign_key_list`; `Dialect.Adapter.catalog`) and compares it with the Roc schema: tables, columns (type and NOT NULL), primary and unique keys, foreign keys, indexes, and `STRICT`. It returns a `Drift` list; `[]` means "the database is the schema". It does not compare defaults and CHECK texts: the engines store them rewritten (`DEFAULT (TRUE)` reads back as `true`), and a text compare would report drift on every database. The history table is not reported.

### F-8.12 `Sql.create` stays

`Sql.create(schema)` stays for tests and throwaway databases. Its doc now says that an application uses `conn.migrate!`. Removing it would make every test write a migration file.

### F-8.13 A migration is not typed by dialect

`Sql.Migration` holds the file; the dialect is in its header, and `migrate!` refuses a file of another dialect at run time (`Text("..dialect..")`). Typing it as `Migration(db)` would need `Sql.migration` to take a dialect witness, and the files come from `import .. : Str`. The check runs before any statement, so the cost of a wrong list is one error at start.

## 3. Budget

Not run in this phase: `scripts/build_budget.sh` and the IR counts (`.tmp/p7/irc.sh`) are still to do. Expected: unchanged, because no budget program runs `migrate!`, `verify!` or `plan`, and the renderer did not change. `dynamic_dev` was 12.7 s at Phase 7.

## 4. What remains for later phases

- Phase 9 or 11: migrations on basic-webserver's pool (F-8.5): a lease that holds one connection across the pragmas and the transaction.
- Phase 10: the PostgreSQL driver runs the PostgreSQL files (today only `tests/tx_pg.py` does).

## 5. Open questions (decided provisionally)

| # | Question | Choice | Reasoning |
| --- | --- | --- | --- |
| Q-8.1 | Where the old schema comes from | The committed snapshot, parsed (F-8.2) | 03 Q4 and Q8: one snapshot per dialect, checked in CI. One model type for both sides |
| Q-8.2 | Renames (not in the surrealdb port) | `MaybeRenamed` warning plus `Plan.renaming` (F-8.4) | No guessing; the person states the rename; no data lost |
| Q-8.3 | KeepData default | KeepData keeps dropped columns and tables in the database and the snapshot; DropData drops them | 05 §9.3. The warning says that a kept NOT NULL column with no default makes every insert fail |
| Q-8.4 | Rebuild steps in the file or in the runner | The file has only the CREATE and the copy; the runner adds the rest (F-8.3) | The steps a person may edit are visible; the steps that must not change cannot be lost |
| Q-8.5 | Section boundaries | Index builds in a last section; each rebuild its own section | An index build failure does not undo the table changes; one rebuild per transaction keeps the FK check per table |
| Q-8.6 | A rebuild on a pool | Refuse when foreign keys are on inside the transaction (F-8.5) | Rebuilding with cascades on deletes rows; refusing loses nothing |
| Q-8.7 | `verify!` scope | Structure only, no defaults or CHECK texts (F-8.11) | The engines rewrite those texts |
| Q-8.8 | `Sql.create` | Keep, for tests (F-8.12) | The brief asks for a decision; tests need it |
| Q-8.9 | Migration typed by dialect | No: a header check at run time (F-8.13) | Files are `Str` imports |
| Q-8.10 | New `Adapter` fields `alter` and `catalog` | Added to `Dialect.Adapter` | The dialect, not the runner, knows how it changes a table and where its catalog is; a third dialect fills them |
| Q-8.11 | basic-cli `ReturnsRows` on `execute!` | Fall back to `query_all!` in the driver (F-8.6) | The platform's behaviour is correct for its API; the driver knows the statement returns no rows to the caller |
| Q-8.12 | Two runners at once | PG advisory lock per section; SQLite `BEGIN IMMEDIATE`; re-read `done` (F-8.8) | Tested with a scripted runner that sees a section done by another; not with two processes (§6) |

## 6. New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| Sections that run outside a transaction (`CREATE INDEX CONCURRENTLY`, `VACUUM`) | PostgreSQL refuses these in a transaction; large tables need them | Phase 10 |
| Table renames | Today a renamed table is drop plus add (with a `Dropped` warning); `Plan.renaming` covers columns only | Phase 9 |
| Triggers and other statements with a `;` inside a line | The statement splitter ends at a `;` that ends a line; a trigger body written over several lines breaks it | When triggers enter the schema |
| Migrations on basic-webserver | F-8.5 | Phase 9 or 11 |
| A real two-process race test | Q-8.12 | Phase 10 (with the PostgreSQL driver) |
| The PostgreSQL driver runs the files | Only the test transport does today | Phase 10 |
| Generated columns in the plan | Not in the schema yet; the parser would refuse them | When the schema has them |
| `verify!` for defaults and checks, normalised per engine | F-8.11 | Later |
| File the compiler crash of F-8.10 | Needs the user's go-ahead | Now |
| 05 §9 and §3.12: the file format, `Plan.renaming`, `Adapter.alter`/`catalog`, `Sql.Applied`, `Drift` | The design text no longer matches what compiles | The next revision of 05 |

## Budget at the end of Phase 8

Run on 2026-11-25, load 4.4 to 8.9, by `scripts/build_budget.sh`.

| Build | Time (s) | Limit (s) | Phase 7 (s) |
|---|---|---|---|
| static_speed | 14.6 | 30 | 14.4 |
| dynamic_speed | 116.6 | 150 | 91.2 |
| dynamic_dev | 13.2 | 15 | 13.1 |
| runtime_one | 11.9 | 30 | 12.4 |

dynamic_speed went up by 25 s. Part of this can be machine load. Phase 9 must find the cause before more run-time code is added (see 05 §15).

## Phase 9 follow-up: dynamic_speed rise

05 §15 Phase 9, first item. Result: the rise from 91.2 s to 116.6 s is not real. It is machine load. No fix is necessary.

### Runs

`scripts/build_budget.sh dynamic_speed` on 2026-11-25, 04:22 to 04:36 UTC, one build at a time. Phase 7 builds from a git worktree of `962a2e9` in `.tmp/wt-p7`. Load is the 1-minute load average when the build starts.

| Commit | Load | Time (s) |
|---|---:|---:|
| `6ba4ef9` (HEAD, Phase 8) | 4.33 | 100.8 |
| `962a2e9` (Phase 7) | 6.78 | 112.6 |
| `6ba4ef9` | 7.40 | 100.6 |
| `962a2e9` | 6.27 | 97.5 |
| `6ba4ef9` | 6.10 | 104.5 |
| `962a2e9` | 5.23 | 87.5 |
| `6ba4ef9` (full budget run) | 6.04 | 99.1 |

| Commit | Runs | Lowest (s) | Highest (s) | Mean (s) |
|---|---:|---:|---:|---:|
| `962a2e9` | 3 | 87.5 | 112.6 | 99.2 |
| `6ba4ef9` | 4 | 99.1 | 104.5 | 101.3 |

The two ranges overlap. The spread of one commit (25 s for Phase 7) is as large as the reported rise. The Phase 8 result (116.6 s, load 4.76) and the Phase 7 result (91.2 s, load 4.93) were single runs at the two ends of this spread. The binary is 3,808,032 bytes at both commits. It has the same size in every `dynamic_speed` run since 2026-11-24 19:58 UTC (`.tmp/budget/results.txt`). The earlier runs of this same binary give the same spread:

| Run (UTC) | Load | Time (s) |
|---|---:|---:|
| 2026-11-24 20:31 | 3.29 | 95.4 |
| 2026-11-24 20:39 (Phase 7 table) | 4.93 | 91.2 |
| 2026-11-25 02:18 (Phase 7, 14 §3) | 6.53 | 105.7 |
| 2026-11-25 04:17 (Phase 8 table) | 4.76 | 116.6 |

### IR counts

The 100-query dynamic program of `scripts/gen_budget.py`, IR-count method of 08 and 13 §3.1 (`.tmp/p7/irc.sh`):

| Package | Pre-LLVM, module | Pre-LLVM, largest function | After `alwaysinline`, module | After `alwaysinline`, largest function |
| --- | ---: | ---: | ---: | ---: |
| `962a2e9` (Phase 7) | 180,677 | 15,704 | 398,990 | 29,804 |
| `6ba4ef9` (Phase 8) | 180,677 | 15,704 | 398,990 | 29,804 |

The two pre-LLVM IR files are the same instruction for instruction, when the hashed symbol names, the backtrace table and the debug metadata are removed. There are two differences, both a field offset (`getelementptr ... i32 48` becomes `i32 50`). Phase 8 added two one-byte tag fields (`alter`, `catalog`) to the adapter record in `src/Dialect.roc`, so a field after them moved by 2 bytes.

### Cause and fix

| Item | Result |
|---|---|
| Cause | Machine load (other sessions, load 4 to 9). The program that LLVM optimises did not change. `Migrate`, the R39 and R43 transaction changes and the new `Sql` code are not in the budget program, because it runs no migration and no transaction |
| Fix | None. No code change |
| Rule for later phases | Compare build times between commits with the IR counts above, or with several alternating runs. One run on a loaded machine is not sufficient (04 §9: about ±30%) |

### Budget at HEAD

`scripts/build_budget.sh`, 04:34 to 04:36 UTC, "within the limits of 05 §14.3":

| Build | Time (s) | Peak memory (GB) | Limit | Load |
|---|---:|---:|---|---:|
| static_speed | 14.1 | 1.05 | 30 s, 4 GB | 4.32 |
| dynamic_speed | 99.1 | 1.80 | 150 s, 4 GB | 6.04 |
| dynamic_dev | 12.4 | 1.66 | 15 s, 8 GB | 4.46 |
| runtime_one | 10.0 | 0.57 | 30 s, 4 GB | 4.39 |
