# Phase 11 findings: the release, part A (first half)

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), PostgreSQL 15 with pgvector (`pgvector/pgvector:pg15`), SQLite 3.37.2 without JSON1, the system SQLite 3.46.1, and the SQLite of basic-cli 0.28.1 and basic-webserver 0.22.0.

This file records what the first half of Phase 11 part A (05 §15, the "11. Release" row) built, against 03 R61, R67, R69, R93 to R102. 03 and 05 were not changed. Docs, the error catalogue and the bundle are the next agent's work.

## 1. What was built

| Item | Where | Commit |
| --- | --- | --- |
| R102: `PgServer` reads a message larger than 8 MiB in parts of at most 8 MiB | `adapters/basic-webserver/PgServer.roc` (`read_parts!`) | `28dd961` |
| R101: the HTTP stream check on a running `PgServer` app | `examples/e2e/serve_pg.roc`, `tests/http_pg.py`, `scripts/e2e.sh postgres` | `b57d8b1` |
| A concurrency check of `PgServer` through HTTP (17 §10b.6) | the same app, path `/pair` | `b57d8b1` |
| `Postgres.Timestamptz` in `tests/schema` and `tests/writes` (17 §10b.6) | `tests/schema/main.roc`, `tests/writes/main.roc`, the golden files | `98f192b` |
| R61 (missing shape) and R67 (capability lie): compile-time crashes in `define()` | `src/Sql.roc` (`Sql.config_problems`) | `1ddee33` (F-11.9: fixed; the history was split before any push) |
| Tenancy adds its column to `INSERT .. SELECT` (16 F-9.6) | `external/src/Tenancy.roc` | `78cdfd1` |
| R69: the pgvector cases on PostgreSQL 15 with the extension | `external/tests/main.roc`, `tests/writes.py`, `scripts/ci_local.sh`, the `external` CI job | `fb9d4f9` |

## 2. Findings

### F-11.1 R102: reads in parts of 8 MiB

`PgServer.open!` gives `PgWire` a `read!` that reads `n` bytes with one `read_exactly!` when `n` is at most 8 MiB, else in parts of 8 MiB that it joins. `PgWire` did not change.

| Test (`examples/e2e/server_pg.roc`, in `init!`) | Result |
| --- | --- |
| `SELECT repeat('x', 9437184)` (a 9 MiB `TEXT`) and `SELECT decode(repeat('ab', 5242880), 'hex')` (a 5 MiB `BYTEA`, 10 MiB as hex), each compared whole | Pass |
| Mutant: one `read_exactly!` of `n` | Fails: `Connection("ReadLimitExceeded")` for both |

The whole `server_pg` run (98 checks) took 0.7 s.

### F-11.2 R101: the stream check on a running app

`examples/e2e/serve_pg.roc` serves on `127.0.0.1:55443` (`HTTP_PORT`). The context holds only the `PgServer.Config` (R93). Each handler makes its own `Conn`. `max_handlers` is 80 (the default 32 would queue the 64 at once). `tests/http_pg.py` sends about 140 requests, each with a time limit of 20 s or less, and no loop without a bound.

| Path | Requests | Result | Stream kept? |
| --- | ---: | --- | --- |
| `/close`: a read, then `close!` | 17 | 200 | No |
| `/early`: a read, then return with no `close!` | 17 | 200 | No |
| `/login`: a role that does not exist (28000) | 16 | 200, `Server(Other(28000))` | No |
| `/txerr`: a unique violation inside `transaction!`, returned as the handler's error | 16 | 500 (the platform logs the error) | No |
| 64 `/hold` at once (each holds its `Conn` 4 s) | 64 | 200 each | No |
| The 65th request while the 64 hold | 1 | 503, `CapacityExhausted`, at once (no hang) | No |
| `/close` after them | 1 | 200: a new `Conn` opens | No |
| `/crash`: a Roc `crash` while a `Conn` is held | 1 | No answer: the process ends (exit 1, `[ROC CRASHED]`) | Not applicable |

No path keeps its stream. The 64 `/hold` requests after the 66 in sequence are the proof: one stream kept by any earlier request makes one of the 64 fail with 503.

| Mutant | Result |
| --- | --- |
| A `Conn` kept in the context (what R93 forbids) | 63 of 64 open; the check fails |
| `max_handlers: 1` | The pair check fails (no overlap, and B sees A's committed row); the 64 time out in the queue |

A handler crash is not covered in sequence: basic-webserver 0.22.0 ends the process at a Roc `crash` in `respond!`. The process exit frees every stream. The check sends `/crash` last and records that the server stopped. For apps: a crash in a handler stops the whole server, so a supervisor must restart it (docs, Phase 11).

A `Conn` in the context compiles. R93 is a rule of the docs, not of the types.

### F-11.3 Two handlers at once

`/pair?tag`: a `REPEATABLE READ` transaction that inserts `tag`, notes the time, waits 500 ms, reads the rows it sees, and notes the time again before `COMMIT`. Two requests at once pass when each sees only its own row and each insert (where the snapshot is taken) comes before the other's read, and so before the other's `COMMIT`: `max(inserted) < min(read)`. A third request then sees both committed rows. This shows each handler has its own session: a shared session would mix the two transactions.

| Version | Result |
| --- | --- |
| First version: `READ COMMITTED`, start time before `BEGIN` | Passed 4 times, then failed once in `scripts/ci_local.sh` (load about 7): B's read came 2 ms after A's `COMMIT`, so B saw A's committed row. A flaw of the check, not of the driver |
| `REPEATABLE READ` and the times above | Pass, 3 runs out of 3, then in the rerun of `scripts/e2e.sh postgres` |
| Mutant: `max_handlers: 1` (one handler at a time) | Fails: B sees A's row, and no overlap |

### F-11.4 `Postgres.Timestamptz` in `tests/schema` and `tests/writes`

| Suite | Case | Read back by |
| --- | --- | --- |
| `tests/schema` | `money_timestamptz`: the `money` table gets a nullable `TIMESTAMPTZ` column `due`; three rows written as text at +02, -02, +05:30 and Z | `due == Ok(at)` and `at > (due ?? at)` in SQL, against the same lambda on the parsed values in Roc |
| `tests/writes` | `insert_timestamptz`, `update_captured_timestamptz`, `delete_captured_timestamptz`: a `zoned` table written from captured values at +05:30, -01:00 and +00 | Five comparisons with a captured probe at +05:30 (`==`, `>`, `<=`, a nullable `==`, `is_err`) |

The comparisons do not depend on the session's `TimeZone`, so `psql` in CI (UTC) and locally give the same rows. Golden DDL: `"at" TIMESTAMPTZ NOT NULL, "due" TIMESTAMPTZ`.

| Mutant | Result |
| --- | --- |
| `Timestamptz.is_gt` lowered without the operand swap | `money_timestamptz` and the three `zoned` cases fail on PostgreSQL 15 |

An inverted offset sign in `zone_minutes` is not caught here: the bound text and the Roc value move together. The e2e read-back (17 F-10b.1) catches it.

### F-11.5 R61 and R67: one check in `define()`

`Sql.Table.define` now reads the capability record of the `db` type (`Code.ty_of` of a proxy of `c`) and the config, and adds problems to the draft; `done()` crashes with them (`schema refused: the table `x`: ..`). A schema list in a top-level constant therefore stops the build.

| Check | Rule | Message |
| --- | --- | --- |
| R67 | Each field of the capability record must be in `config.capabilities()` (the dialect's and the plugins') | ``the database type names the capability `tenancy`, but its config has no plugin `tenancy`: add the plugin to the config, or take `tenancy` out of the type`` |
| R61 | When a plugin of the config has transforms, the table must have a shape in `config.tables()` | ``the config has plugins with transforms (audit) but no shape of this table, so they would not see it: add `Sql.shape(..)` of it to the shapes of `config_with` `` |

| Case | Result |
| --- | --- |
| `tests/must-not-compile/capability_lie.roc` (control `tests/must-compile/capability_kept.roc`) | Pass |
| `tests/must-not-compile/missing_shape.roc` (control `tests/must-compile/shape_listed.roc`) | Pass |
| `external/tests/must-not-compile/tenancy_absent.roc` (control `external/tests/must-compile/tenancy_present.roc`): the real Tenancy plugin | Pass |
| Mutant: `config_problems` gives no problem | The three negative cases compile; the harness fails them |

`define()` is where the capability record can be read with the config, so the check is not in the translator of `Sql.from` (R67's fallback was not needed). Consequences:

| Item | Effect |
| --- | --- |
| A program with queries but no schema list (the list in another program, such as a migration tool) | Not checked. The same database type in the migration tool is checked when its schema list is evaluated (Q-11.2) |
| camelCase | Has transforms, so R61 applies to it although it reads no shape. `external/tests/main.roc` now lists the shape of `camel_users` (Q-11.1) |
| Run-time cost | None for a schema list in a constant; the static and dynamic query paths do not change |
| New public name | `Sql.config_problems` (next to `Sql.conflicts`) |

### F-11.6 Tenancy and `INSERT .. SELECT`

`Tenancy.rewrite` now appends the column to an `INSERT .. SELECT` and the tenant (`Extra`) as one more output of the query, in each branch of a set operation (`Tenancy.with_output`). The walker visits the inner `SELECT` first, so its read is limited to the tenant too:

```sql
INSERT INTO "notes" AS "t1" ("body", "tenant_id") SELECT "t2"."body" AS "body", $1::BIGINT AS "tenant_id" FROM "notes" AS "t2" WHERE ("t2"."tenant_id" = $1::BIGINT)
```

| Test | Result |
| --- | --- |
| `tenant_insert_from` (PostgreSQL 15, SQLite 3.37.2, system SQLite): tenant 7 copies its rows `a`, `c`; the copies have `tenant_id` 7; tenant 8's `b` is not copied | Pass |
| Mutant: `Query(_) => s` (the old code) | Fails: the copies get the default `tenant_id` 0 |

### F-11.7 R69: pgvector on an engine

The user approved the image `pgvector/pgvector:pg15` (pulled by the coordinator, 03 "Requests and issues filed later"). No other pull was made.

| Item | Choice |
| --- | --- |
| Target | `postgres+pgvector` in `external/tests/expected/plugins.jsonl`; `tests/writes.py CASES pgvector` (and `external/scripts/engines.sh pgvector`) runs only that target, through `$PSQL` |
| Setup | `Sql.setup({})` of the pgvector config (`CREATE EXTENSION IF NOT EXISTS vector`), then the package's DDL of `items` (`"embedding" vector NOT NULL`) |
| Rows | `[1,0]`, `[0,1]`, `[-1,0]`, so each distance to the probe `[1,0]` is exact (0, 1, 2) |
| Local | `external/scripts/pgvector_local.sh`: a container with no published port, `--memory 2g`, ready when the image's first start is over (at most 30 s), the cases under `timeout 300`, stopped and removed on exit. `scripts/ci_local.sh` runs it when docker has the image, else records a skip |
| CI | The `external` job has the image as a service on `127.0.0.1:5433` (health check `pg_isready`); the step has a 5 minute limit |

| Case | Result (PostgreSQL 15.20, pgvector image) |
| --- | --- |
| `pgvector_knn_engine`: `ORDER BY embedding <=> $1 LIMIT 2` returns `(1, 0)`, `(2, 1)` in order; the check reads `l2 < 0.5 and negative inner product < 0`: id 1 | Pass |
| `pgvector_insert_engine`: a captured vector inserted (`$1::vector`), read back by distance 0 | Pass |
| Mutant: the cosine and L2 operators swapped in `Pgvector.plugin` | `pgvector_knn_engine` fails |

The golden pgvector cases stay as before.

### F-11.8 The compiler crashes on some type errors

While `serve_pg.roc` was written, `roc check` crashed (`SIGSEGV` in `post-check boxy_lowering`) instead of reporting two type errors (a one-field record `{ owner }`, which this compiler reads as a block, and a config record with no `allow` field). With the errors fixed it compiled. Not reduced; not filed (needs the user's go-ahead).

### F-11.9 A hunk in the coordinator's commit

The coordinator committed `c939a7b` ("Record fork issue #13", 03 only) while this work ran. A `git commit --amend` meant for `1ddee33` amended `c939a7b` instead, so the R61 change to `external/tests/main.roc` (the shape of `camel_users`) is in `c939a7b`. Nothing was pushed. Between `1ddee33` and `c939a7b`, `external/scripts/test.sh` fails on that config (the R61 crash); at `c939a7b` and later it passes. History was not rewritten.

## 3. Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped, 11:04 to 11:15 local, load 6.0 to 10.0), after the R61/R67 change and the camelCase shape | Pass |
| `examples/e2e/server_pg.roc` | 98 checks, 0 failed (97 before; the 8 MiB check is new) |
| `tests/http_pg.py` on `serve_pg` | 7 checks, 0 failed, about 6 s, and the crash note (after the fix of F-11.3) |
| `tests/schema.py` on PostgreSQL 15.18 | 30 checks, 0 failed (`money_timestamptz` new) |
| `tests/writes.py` on PostgreSQL 15.18 | 33 checks, 0 failed (3 `zoned` cases new) |
| must-not-compile, package | 2 new cases and 2 new controls, pass |
| `external/scripts/test.sh` | 17 cases, 0 failed (2 new) |
| External engine cases | PostgreSQL 15.18: 12 checks; system SQLite: 17 checks; pgvector: 2 checks; 0 failed |
| `scripts/ci_local.sh` (11:21 to 11:43 local, load 5.9 to 7.5) | Exit 1: `all_tests.sh`, pgvector, SQLite 3.37.2 and the system SQLite ok; postgres-15 failed on the pair check of `tests/http_pg.py` (F-11.3, the check's flaw). Everything before it in that step passed: smoke, differential 206, schema 30, writes 33, external 12, `cli pg`, `server_pg` |
| After the fix: `scripts/e2e.sh postgres` and `postgres-wire/scripts/engines.sh` on the same server (the rest of the postgres-15 step) | Pass: `cli pg`, `server_pg`, the HTTP checks, both races, the driver's checks, differential 206 through the driver. The server was stopped at the end |

## 4. Budget

`scripts/build_budget.sh`, 2026-11-25 09:18 to 09:21 UTC, one build at a time, after the R61/R67, tenancy and pgvector commits: "within the limits of 05 §14.3". Load before 6.49 (5-minute 8.41), after 5.96. Other jobs of the machine ran at the same time.

| Build | Time (s) | Limit (s) | Peak memory (GB) | Load (1 min) | Binary (bytes) | Phase 10b (s) |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| static_speed | 17.7 | 30 | 1.11 | 6.49 | 1,410,696 (same); renderer markers 0 of 4 | 15.6 |
| dynamic_speed | 114.9 | 150 | 1.94 | 6.22 | 3,866,736 (same) | 99.8 |
| dynamic_dev | 13.6 | 15 | 1.77 | 5.27 | 4,664,344 (+32) | 13.0 |
| runtime_one | 12.2 | 30 | 0.59 | 5.96 | 1,017,560 (same) | 10.5 |

The budget programs define no table, so the R61/R67 check in `define()` is not in them; three binaries are the same size as in Phase 10b, and the rises are in the spread of one commit at this load (15 "Phase 9 follow-up": 87 to 117 s for `dynamic_speed`). `dynamic_dev` has 1.4 s to spare.

The cost of the check itself: `roc check tests/schema/main.roc` (7 tables, three schema lists) with a cold cache, alternating, load 5.9 to 6.3:

| Package | Runs (s) | Mean (s) |
| --- | --- | ---: |
| With the check | 3.84, 3.62, 3.76 | 3.74 |
| Without it (`config_problems` gives `[]`) | 3.72, 3.94, 3.52 | 3.73 |

No measurable cost, so R67's fallback (the translator of `Sql.from`) and its budget condition do not apply.

## 5. Open questions (decided provisionally)

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| Q-11.1 | R61 for a plugin with transforms that reads no shape (camelCase) | Apply the rule to every plugin with transforms | A plugin cannot say whether its transforms read shapes; one rule is simple and safe. The cost is one `Sql.shape` per table in the config |
| Q-11.2 | Where the capability lie check runs | In `define()`, where the schema list is evaluated (R67's first place) | The capability record and the config are both there; no cost in `Sql.from`. A program with no schema list is not checked; the docs say to keep the schema list in the program that runs the queries, or in a shared module that both import |
| Q-11.3 | A handler crash stops basic-webserver 0.22.0 | Record it; the docs say a supervisor restarts the server | The platform's behaviour, not the package's. Streams are freed at process exit |
| Q-11.4 | `Sql.config_problems` public | Public, as `Sql.conflicts` | A tool or a test can call it with a config and a capability list |
| Q-11.5 | The HTTP check runs about 140 requests, more than the brief's 70 to 130 | Keep: more than 64 in sequence, 64 at once, and the fixed extras | Each part needs its count; every request has a time limit |

## 6. New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| The docs: a crash in a handler ends the basic-webserver process (F-11.2); `max_handlers` must be above the number of concurrent `Conn`s that should get 503 instead of waiting | F-11.2 | Phase 11 docs |
| The docs: R61 and R67 messages in the error catalogue; `config_with` lists a shape for every table when a plugin has transforms | F-11.5 | Phase 11 docs |
| A smaller repro of F-11.8 | Compiler crash | When approved |
| 05: `Sql.config_problems`, the check in `define()`, `Tenancy.with_output`, the target `postgres+pgvector` | The design text does not have them | The next revision of 05 |

## 7. What is left of Phase 11 part A

| Item | State |
| --- | --- |
| R102 8 MiB reads | Done |
| R101 HTTP stream check | Done, all paths free their stream; a crash ends the process |
| `PgServer` concurrency through HTTP | Done |
| `Timestamptz` in `tests/writes` and `tests/schema` | Done |
| R61, R67 must-not-compile cases | Done |
| Tenancy `INSERT .. SELECT` | Done |
| R69 pgvector on an engine | Done: 2 engine cases on `pgvector/pgvector:pg15`, local and CI |
| Docs, error catalogue, bundles (R99, R89, R68), local bundle test | Not done (the next agent) |
| The busy guard in the drivers (R33), basic-webserver migrations (R50) | Wait for platform requests (the user's go-ahead) |

Resolved: the local history was rebuilt before any push. The `camel_users` shape is now in `1ddee33`, and `c939a7b` holds only the 03 line.

## ci_local after the pair-check fix

`scripts/ci_local.sh` at `7d0d4c2` plus doc commits, 2026-11-25 11:52 to 12:12 local, load 9.9 at start, 6.2 at end: exit 0. Steps: `all_tests.sh`, postgres-15, pgvector, sqlite-3.37.2, sqlite-system all ok.

## Part A: docs and bundles

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030`. This part builds the rest of 05 §15.1: the user docs (DOC1 to DOC29), the error catalogue (ERR1 to ERR4), the release bundles (B1) and the local bundle test (B2), with the user's decisions of this session: the release is 0.0.1; `postgres-wire/` is its own package, `roc-postgres-wire` 0.0.1, released first from its own repository; the bundles name each other by URL, and the URL is a parameter of the build. 03 and 05 were not changed.

### 11b.1 What was built

| Rows | Where | Snippet files (`docs/guide/snippets/`) |
| --- | --- | --- |
| README | `README.md`: version 0.0.1, the known limits at the top, an example, a map of the guide, development, layout | `queries.roc` |
| Setup, DOC29 | `docs/guide/setup.md`: the compiler, the five bundles and which to import, the header with the release URLs, database types, connect, notes on this compiler (`{ name: name }`, Karakatiza666/roc#14; `.map_err(\|e\| Db(e))`; a tag for `Sql.Error` with `?`) | `bundle_header.txt`, `bundle_app.roc`, `connect_cli.roc`, `record_field.roc` |
| DOC27, DOC28 | `docs/guide/queries.md` | `queries.roc` |
| Writes | `docs/guide/writes.md` | `writes.roc` |
| DOC13, DOC14 | `docs/guide/types.md` | `timestamptz.roc` (expects) |
| DOC15, DOC16, DOC17 | `docs/guide/transactions.md` | `transactions.roc` |
| DOC20, DOC24, DOC25, DOC26 | `docs/guide/migrations.md` | `snapshot_check.roc` (expects), `db/postgres/schema.sql`, `db/postgres/migrations/0001_init.sql`, `deploy.sh` |
| DOC18 to DOC23 | `docs/guide/plugins.md` | `AppDb.roc` (the schema module), `plugins.roc` (expects) |
| DOC6 to DOC12 | `docs/guide/postgres.md` | `connect_cli.roc`, `driver.roc` |
| DOC1 to DOC5 | `docs/guide/basic-webserver.md` | `webserver.roc` |
| ERR1 to ERR4 | `docs/guide/errors.md`: 15 type-error rows, 8 refused-translation rows, 17 schema and config rows, 15 run-time rows | 5 new must-not-compile cases with controls |
| B1 | `scripts/bundle.sh`; `postgres-wire/scripts/bundle.sh` | |
| B2 | `scripts/bundle_test.sh`, in `scripts/ci_local.sh` (postgres-15 step) and CI (the PostgreSQL job) | |
| roc-postgres-wire | `postgres-wire/`: `README.md`, `LICENSE`, `.roc-version`, `.gitignore`, `examples/hello.roc`, `tests/wire.roc`, `scripts/` (`env.sh`, `capped.sh`, `test.sh`, `engines.sh`, `bundle.sh`, `snippets.py`) | `examples/hello.roc` (in its README) |

The snippet rule is `scripts/doc_snippets.py`, run by `scripts/all_tests.sh`:

| Check | Fails when |
| --- | --- |
| A block after `<!-- snippet: FILE -->` or `<!-- snippet: FILE#CUT -->` | Its text differs from the file, or from the lines between `# snippet: CUT` and `# snippet end: CUT` (common indentation removed) |
| A ` ```roc ` block | It has no marker |
| A table row that names `tests/must-not-compile/NAME.roc` | A code span of its message cell is not in `NAME.expected` (which the harness checks against the compiler's report) |
| Each snippet app | `roc check` fails; `roc test` when it has an `expect`; `bash -n` for a shell snippet |

Mutants: one changed line in the block of `postgres-wire/README.md` fails the check; two changed messages in `errors.md` fail it (`.. is not in tests/must-not-compile/misspelled_column.expected`); the last line of `snippets/db/postgres/schema.sql` removed makes `roc test snapshot_check.roc` fail.

New must-not-compile cases (each with a control in `tests/must-compile/`), for the §10.2 rows that had none:

| Case | §10.2 row | Message |
| --- | --- | --- |
| `misspelled_column` | Misspelled column | `This record does not have a field named emial.` |
| `nullable_as_required` | Nullable read as required; result type against the annotation | `This expression is used in an unexpected way.` |
| `clause_state` | A clause in the wrong state | `does not have a method named filter`, on `Sql.Grouped(..)` (2 errors) |
| `forgotten_null` | A forgotten `Sql.null` | `does not have a method named parser_for`, `{ nick: Try(Str, [MissingField]) }` |
| `refuse_generic` | A refusal inside a generic query | `translation refused`, caret inside the generic function |

### 11b.2 Findings

#### F-11b.1 What `roc bundle` makes, and the URL rules

| Item | Fact (pinned compiler; fork source `src/base/url.zig`, `src/compile/package_resolution.zig`, `src/cli/main.zig` `rocBundle`) |
| --- | --- |
| Format | `<hash>.tar.zst` (zstd), not `.tar.br`. The hash is base58 of the content. Only `.roc` files go in (and the files that `import "x" as ..` names) |
| Content | The package's `main.roc` and the modules it reaches. A dependency named by URL is not in the bundle; a file outside the package's folder is refused, so a relative path to another package cannot be bundled |
| Deterministic | Same sources, same hash: `roc-postgres-wire` is `7sXM6K8Mk8xRn2AHegggsixhLa63KnfDigD88bRhheKU` from both scripts and from a copy of `postgres-wire/` alone; `sql` is `DfZJ4WMwZZBn4oRHntfw4acmUW72Ee8aUpR9TtnuAyN5` |
| URL | The hash is the trailing base58 run of the file name, so a prefix that ends in `-` is allowed (`sql-<hash>.tar.zst`). One `MAJOR.MINOR.PATCH` before it is the version; `0.0.0` is refused (the lowest is `0.0.1`) |
| Package identity | The URL without the version and the hash, plus the major version. Two bundles of one release with the same file-name prefix would be one package with two hashes ("Conflicting Package Contents"). So this repository's four bundles have the prefixes `sql-`, `pg-session-`, `basic-cli-`, `basic-webserver-` |
| Schemes | `http://` only to `127.0.0.1`, `localhost` and `[::1]`; `https://` to any host (not a bracketed IPv6 address). Proxy variables apply to `https://` to other hosts only |
| Cache | By hash, `$XDG_CACHE_HOME/roc/packages/<hash>` with a `.deps` file. A URL whose hash is cached is not downloaded, whatever its host |

#### F-11b.2 `roc bundle` resolves the dependencies, so the bundles are built in order

`roc bundle` compiles the package, so each dependency URL must resolve while it bundles, and `roc bundle` has no `--replace-dep`. A dependent bundle's hash depends on its dependencies' URLs (they are in its header), so it is built after them.

`scripts/bundle.sh` builds all five before anything is published. After each bundle it serves the output folder on `127.0.0.1` and fetches the new bundle once through that local URL (a `roc check` of a one-line package); that puts it in the cache by hash, so the next bundle's release URL resolves from the cache. The build uses a private cache (`OUT/cache`: basic-cli 0.28.1, basic-webserver 0.22.0 and `roc-lang/http` copied from `.cache/xdg`) and a closed proxy (`https_proxy=http://127.0.0.1:9`), so no download from the network can happen: a missing package fails the build. A run takes about 1 s.

| Bundle | Built from | Header in the bundle |
| --- | --- | --- |
| `roc-postgres-wire` | `postgres-wire/src` | No dependencies |
| `sql-` | `src` | No dependencies |
| `pg-session-` | a copy of `adapters/postgres` | `pg`, `sql` by URL |
| `basic-cli-` | a copy of `adapters/basic-cli` | `pf` (basic-cli 0.28.1), `pg`, `pg_session`, `sql` by URL |
| `basic-webserver-` | a copy of `adapters/basic-webserver` | `pf` (basic-webserver 0.22.0), `pg`, `pg_session`, `sql` by URL |

The script fails when a built `main.roc` names a relative path; none does. The in-repository headers keep their relative paths.

#### F-11b.3 `--replace-dep` for the consumers

The consumers (`external/`, `postgres-wire/tests/wire.roc`, the e2e apps) keep their relative paths; the bundle test gives `--replace-dep OLD NEW` to `check`, `test`, `build` and run.

| Rule | Effect |
| --- | --- |
| OLD is a file, resolved from the current directory | `../../src/main.roc` from the repository root fails ("could not be resolved to an existing file"); the absolute path works and replaces every header that names that file |
| A replacement that nothing uses is an error ("unused dependency replacement") | Each app has its own list |

#### F-11b.4 B2: the local bundle test

`scripts/bundle_test.sh`: a local HTTP server on `127.0.0.1` (a random port, `timeout 1200`, stopped on exit) with the layout `<repository>/0.0.1/<file>`; the five bundles built with that server's URLs as the URL bases; then a new, empty package cache (the platforms copied in), and:

| Consumer | Bundles | Result |
| --- | --- | --- |
| `external/`: `check src/main.roc`; `tests/main.roc` and `tests/runner.roc` against their golden files | `sql-` | Pass |
| `postgres-wire/tests/wire.roc`: check; with `PGHOST`, build and run | `roc-postgres-wire` | Pass; 20 checks on PostgreSQL 15.18 |
| `examples/e2e/cli.roc` (SqliteCli, PgCli): build, run on SQLite; with `PGHOST`, `cli pg` | `basic-cli-` (with `pg-session-`), `sql-`, `roc-postgres-wire` | Pass: 134 SQLite checks; the PostgreSQL checks |
| `examples/e2e/server_pg.roc` (PgServer): check; with `PGHOST`, build and run | `basic-webserver-`, `sql-`, `roc-postgres-wire` | Pass: 98 checks |
| The docs' app: `bundle_header.txt` (the release header, its URLs replaced by the local ones) and the body of `bundle_app.roc` | `basic-cli-`, `sql-` | Pass: prints `from the bundles` |
| Every bundle came over HTTP (the server's log) | | 5 of 5 |

About 2 minutes. `URLS=.tmp/bundles/urls.txt scripts/bundle_test.sh` runs the same consumers against the published URLs (part B; it downloads).

#### F-11b.5 `postgres-wire/` on its own

The tests that need `PgCli` and the package (`driver.roc`, `differential.roc`) moved to `adapters/postgres/tests/`, run by `scripts/pg_driver.sh` (the old `postgres-wire/scripts/engines.sh`). `postgres-wire/` has only its own tests now:

| Test | What | Result |
| --- | --- | --- |
| `postgres-wire/scripts/test.sh` | Format, `check` and 31 expects, `tests/wire.roc` and `examples/hello.roc` compile, the README's Roc block is `examples/hello.roc` | Pass, also from a copy of the folder alone (with the platform from the shared cache) |
| `postgres-wire/scripts/engines.sh` (`tests/wire.roc`, basic-cli `Tcp` only) | Parameters and rows, column names, SQLSTATE, the session after an error, the simple protocol, a command tag, the three transaction states, `COMMIT` of a failed transaction, 20,000 rows, SCRAM/md5/cleartext with a right and a wrong password, md5 and cleartext refused by default, the SASLprep hint | 20 checks, 0 failed (PostgreSQL 15.18) |
| Mutant: `PgWire.allowed` accepts every method | | 2 checks fail ("refused by default") |
| `scripts/pg_driver.sh` | The driver's checks and the differential suite through it | Pass, 206 differential checks |

The login checks need three more `pg_hba.conf` lines (roles `wire_scram`, `wire_md5`, `wire_clear`): added to `scripts/pg15_local.sh auth` and the CI step.

`LICENSE` of this repository is the Roc project's UPL 1.0 text, with its copyright line "Copyright © 2019 Richard Feldman and subsequent Roc authors". It was copied to `postgres-wire/LICENSE` unchanged (Q-11b.4).

#### F-11b.6 A refusal inside a generic query: two reports

| Use of the generic query | Report |
| --- | --- |
| With a run-time value (`pg_halves(args.len().to_i64_wrap())`) | `translation refused`, caret inside the generic function (as 05 §10.2) |
| With a constant (`pg_halves(1)`), which the compiler evaluates | `compile time crash` at the use, the same reason, no caret in the generic function |
| No use | Nothing: the query is never translated |

`tests/must-not-compile/refuse_generic.roc` covers the first form; the catalogue names both.

#### F-11b.7 Method-gate messages

05 §10.2 and ERR3 say a method-gate capability error is "has an incompatible type, no hint". On this compiler it is `type mismatch`, "This expression is used in an unexpected way", with the gated capability as a field of the found type (`right_join: {}`). The catalogue quotes the real text.

#### F-11b.8 Shared bases: only the inline form is shown

DOC27 says "write the base inside each chain, or use a generic helper". A helper that returns the base has a receiver that comes from a call, the F7 case (13 F-6.10). No helper form was measured in this part, so the docs show only the inline base (Q-11b.3).

#### F-11b.9 Privacy scan before publication

Tracked files, searched for `/home/`, `/tmp/claude`, the user name, e-mail addresses, host names and names of other private projects:

| File:line | Text | Action |
| --- | --- | --- |
| `docs/design/04-build-time.md:4` | The fork's checkout as an absolute path in the home directory | Now "a local checkout of `Karakatiza666/roc`" |
| `docs/design/04-build-time.md:39` | The same path with `src/` | Now "`src/` of the fork's checkout" |
| `docs/design/06-phase0-findings.md:77` | The same path | Now "The local checkout of `Karakatiza666/roc`" |
| `docs/proposals/F1-refuse-or.md:4` | The same path | Now "a local checkout of `Karakatiza666/roc`" |
| `docs/design/05-design.md:16` | The fork's and roc-reify-surrealdb's absolute paths | Not changed: 05 is not this agent's (Q-11b.6) |
| Git history | The author e-mail of every commit; the old text of the four lines above | Not changed (Q-11b.5) |

No `/tmp/claude` path, e-mail address, host name or name of another private project is in a tracked file. `scripts/ci_local.sh:33,91` names `~/.local/zig` (no user name): kept. `roc-reify-surrealdb` is named in the design documents and three source comments: kept (Q-11b.7).

### 11b.3 Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped, 12:41 to 12:47 local, load 5.1 to 9.3) | Pass. Must-not-compile harness 141 cases (package), 17 (external), 0 failed; the docs checks; postgres-wire's own checks |
| `scripts/bundle_test.sh` without PostgreSQL, and with PostgreSQL 15.18 (`scripts/pg15_local.sh`, stopped after) | Pass both |
| `postgres-wire/scripts/engines.sh`, `scripts/pg_driver.sh` on PostgreSQL 15.18 | Pass: 20 wire checks; the driver's checks; 206 differential checks |
| `scripts/build_budget.sh` (12:48 to 12:50 local; load 9.33 at start, 5.62 at end) | "within the limits of 05 §14.3": static_speed 21.5 s (limit 30), dynamic_speed 96.5 s (150), dynamic_dev 12.6 s (15), runtime_one 9.6 s (30); binaries the same size as Phase 11 |
| `scripts/ci_local.sh` (12:50 to 13:13 local; load 5.7 at start, 6.7 at end) | Exit 0: `all_tests.sh`, postgres-15 (now with `postgres-wire/scripts/engines.sh`, `scripts/pg_driver.sh` and `scripts/bundle_test.sh` with `PGHOST`), pgvector, sqlite-3.37.2, sqlite-system all ok. The private server was stopped at the end |

### 11b.4 Open questions (decided provisionally)

| # | Question | Default | Reason |
| --- | --- | --- | --- |
| Q-11b.1 | The file names of the release assets | `<hash>.tar.zst` for roc-postgres-wire; `sql-`, `pg-session-`, `basic-cli-`, `basic-webserver-` and the hash for this repository | Four packages in one release need four URL identities (F-11b.1) |
| Q-11b.2 | Publish `pg-session-` as its own asset | Yes | The adapters import it by URL; an app never names it |
| Q-11b.3 | A "generic helper" for a shared base (DOC27) | Not shown; inline base only | Not measured (F-11b.8) |
| Q-11b.4 | The copyright line of `LICENSE` (Roc's), in both packages | Kept | The brief says match this repository's license and invent none; the user may want a line of their own |
| Q-11b.5 | The author e-mail in every commit | Not changed | History is not rewritten; publishing the repository publishes it. The user decides before the push |
| Q-11b.6 | `05-design.md:16`: two absolute home-directory paths | Left for the coordinator | Same rewording as 04 and 06 |
| Q-11b.7 | Mentions of `roc-reify-surrealdb` | Kept | The user's own package and the model of the migrations (03 U5) |
| Q-11b.8 | `external/` as a bundle | Not released | R68 keeps it here as the third-party test; the docs call its plugins examples |
| Q-11b.9 | A CI workflow for the roc-postgres-wire repository | Not written | It needs `.github/actions/setup-roc` of this repository; copy both when the repository exists. It runs `scripts/test.sh` and `scripts/engines.sh` |

### 11b.5 New work found

| Work | Why | Suggested phase |
| --- | --- | --- |
| 05: §10.2 (the method-gate text, the two generic-query reports), the bundle names and build order of F-11b.2, `scripts/pg_driver.sh`, `adapters/postgres/tests/` | The design text does not have them | Next revision of 05 |
| The hashes in `docs/guide/snippets/bundle_header.txt` and its block in `docs/guide/setup.md` | The docs show `<hash>` until the release build | Part B, before the tag |
| A CI workflow for roc-postgres-wire (Q-11b.9) | Its repository has none | Part B |

### 11b.6 Release steps (part B)

| # | Step |
| --- | --- |
| 1 | Decide Q-11b.4 (license line) and Q-11b.5 (author e-mail) |
| 2 | `scripts/bundle.sh` (default URL bases: `https://github.com/Karakatiza666/roc-postgres-wire/releases/download/0.0.1` and `https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/0.0.1`). Output: `.tmp/bundles/urls.txt` and the five files. Bundle hashes do not depend on the docs, so the docs can change after this step |
| 3 | Put the `squealbee-` and `basic-cli-` file names of `urls.txt` in place of `squealbee-<hash>` and `basic-cli-<hash>` in `docs/guide/snippets/bundle_header.txt` and in the same block of `docs/guide/setup.md`; run `scripts/all_tests.sh`; commit |
| 4 | Create `Karakatiza666/roc-postgres-wire` from `postgres-wire/` (as its root; `git subtree split --prefix=postgres-wire` keeps its history); add a CI workflow (Q-11b.9); push; tag `0.0.1` |
| 5 | Release `0.0.1` of roc-postgres-wire with the asset `.tmp/bundles/roc-postgres-wire/<hash>.tar.zst`, file name unchanged |
| 6 | Push this repository; tag `0.0.1`; release `0.0.1` with the four assets of `.tmp/bundles/roc-reify-squealbee/` (`squealbee-`, `pg-session-`, `basic-cli-`, `basic-webserver-`), file names unchanged |
| 7 | Part B's test: `URLS=.tmp/bundles/urls.txt scripts/bundle_test.sh` (with `PGHOST` for the PostgreSQL apps). It downloads the five bundles from GitHub |
