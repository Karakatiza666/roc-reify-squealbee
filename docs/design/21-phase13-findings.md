# Phase 13 findings: `DISTINCT ON`, the filtered unique index, and the examples

Sections 1 to 5 are Phase 13a; sections 6 to 8 are Phase 13b, the overhaul of `examples/`.

Phase 13a builds the two features that the user asked for after the 0.0.1 preparation: the typed `DISTINCT ON` builder (03 R191) and an opt-in unique index that SQL Server writes as a filtered index (03 R192), with the change to `Sql.create` that the second needed (03 R193). This file gives what was built, what was measured, and the facts each decision rests on.

## 1. `DISTINCT ON`

### 1.1 What was built

| Part | Where |
| --- | --- |
| `Selected.distinct_on(key, direction)`, gated by `{ distinct_on : {}, ..c }` | `src/Sql.roc` |
| `set_distinct_on`: `DistinctOn(keys)`, and the key's orderings in front of the `ORDER BY` | `src/Sql.roc` (compile-time builder step) |
| Three differential cases, rule `distinct_on` (and one `paged`), on PostgreSQL and DuckDB; two expects on the text | `tests/differential/Translated.roc` |
| `mysql_distinct_on`, `mssql_distinct_on`, with controls | `tests/must-not-compile/`, `tests/must-compile/` |
| The queries guide (a section and a snippet with an expect), two rows of the error catalogue, the MySQL and SQL Server pages | `docs/guide/` |

```roc
latest_per_author : Sql.Prepared(Pg, List(Post))
latest_per_author =
	Sql.from(posts)
		.select(|p| p)
		.distinct_on(|p| p.author, Asc)
		.order_by(|p| p.id, Desc)
		.ready()
# SELECT DISTINCT ON ("t1"."author") .. ORDER BY "t1"."author" ASC, "t1"."id" DESC
```

### 1.2 Facts

F-13a.1. PostgreSQL 15 refuses a `DISTINCT ON` whose `ORDER BY` does not start with its expressions: `SELECT DISTINCT ON (team) id FROM p ORDER BY score DESC, team` is `ERROR: SELECT DISTINCT ON expressions must match initial ORDER BY expressions`. `ORDER BY team DESC NULLS LAST, score` is accepted: the direction and the `NULLS` placement of the prefix are free. So the builder may write the key with the R3 placement and the caller's direction (R191 (2)).

F-13a.2. The case `distinct_on_best` is the revert check of the prefix: without it its `ORDER BY` starts with `score DESC`, the statement of F-13a.1.

F-13a.3. DuckDB 2.0.1 runs the same text with the same rows (the three cases pass on both engines). `counted` drops the `ORDER BY`; `DISTINCT ON` with no `ORDER BY` is valid on both, so `ready_paged` counts the keys (case `distinct_on_paged`: total 4, the absent team being one key).

F-13a.4. The type error on MySQL and SQL Server is the method gate's: `type mismatch` with `distinct_on: {}` and `Mysql.Caps({})` (or `Mssql.Caps({})`), and a second error for the `ready` call on the unresolved value (`errors: 2`, as `mysql_full_join`).

## 2. `unique_index`

### 2.1 What was built

| Part | Where |
| --- | --- |
| `Def.unique_index(key)`; `Draft.unique_indexes`; `Table.index_keys` | `src/Sql.roc`, `src/Schema.roc` |
| `Dialect.Migrations.unique_nulls ?: [Many, One]` (optional, default `Many`); `Mssql` sets `One` | `src/Dialect.roc`, `src/Mssql.roc` |
| The filter `c IS NOT NULL` for each nullable key column where `unique_nulls` is `One` | `src/Schema.roc` |
| `Mssql.index_filter`: `NOT (c IS NULL)` written `c IS NOT NULL`, `AND` without parentheses | `src/Mssql.roc` |
| The refusal of a foreign key to a `unique_index` key, in the checks of a schema list | `src/Schema.roc` (`text`) |
| `Schema.statements` runs `Schema.text` first (R193) | `src/Schema.roc` |
| The schema suite: a schema of its own (`contacts`, two `unique_index` keys), four cases | `tests/schema/main.roc` |
| v11 and v12 in the migration plans of all five dialects; expects for the refusal through `Sql.create` and for the SQL Server snapshot line | `tests/migrate/main.roc` |
| v11 and v12 in the SQL Server migration e2e, with five checks | `examples/e2e/Migrations.roc` (`ms_versions`, `ms_steps`, `ms_unique_index!`) |
| `schema_fk_unique_index` with its control; the SQL Server page; two rows of the error catalogue | `tests/`, `docs/guide/` |

```roc
contact_def = |{}| contacts({}).define().identity(|c| c.id).unique_index(|c| c.?phone).unique_index(|c| (c.?area, c.?ext)).done()
```

| Dialect | The DDL of `unique_index(|c| (c.?area, c.?ext))` |
| --- | --- |
| PostgreSQL, SQLite, DuckDB | `CREATE UNIQUE INDEX "contacts_area_ext_unique" ON "contacts" ("area", "ext")` |
| MySQL | ``CREATE UNIQUE INDEX `contacts_area_ext_unique` ON `contacts` (`area`, `ext`)`` |
| SQL Server | `CREATE UNIQUE INDEX [contacts_area_ext_unique] ON [contacts] ([area], [ext]) WHERE [area] IS NOT NULL AND [ext] IS NOT NULL` |

### 2.2 Facts

F-13a.5. SQL Server 2022 (the local container): a unique index with no filter refuses a second `NULL` with 2601 (`Cannot insert duplicate key row in object 'dbo.t1' with unique index 'i1'. The duplicate key value is (<NULL>).`). This is the revert check of the filter: the case `unique_index_absent` fails without it.

F-13a.6. SQL Server refuses `NOT` in a filtered index: `CREATE UNIQUE INDEX i2 ON t2 (a) WHERE NOT (a IS NULL)` is error 156 (`Incorrect syntax near the keyword 'NOT'`). `WHERE (a IS NOT NULL)` is accepted and stored as `([a] IS NOT NULL)` in `sys.indexes.filter_definition`. Hence `Mssql.index_filter`. The standard renderer writes `Not(IsNull(x))` as `(NOT (x IS NULL))` and was not changed, so no golden line of another statement changes.

F-13a.7. SQL Server refuses a foreign key to a filtered unique index with 1776 (`There are no primary or candidate keys in the referenced table 't4' that match the referencing column list in the foreign key ..`), then 1750. R192 (5) refuses it at build time on every dialect.

F-13a.8. A write to a table with a filtered index in a session with `QUOTED_IDENTIFIER OFF` fails with 1934. `sqlcmd` without `-I` has it off; the relay and `scripts/mssql_local.sh` pass `-I`, and current drivers turn it on (19 §4). A row on the SQL Server page says so.

F-13a.9. PostgreSQL 15: with a partial unique index `ON c (p) WHERE p IS NOT NULL`, `INSERT .. ON CONFLICT (p) DO NOTHING` is `ERROR: there is no unique or exclusion constraint matching the ON CONFLICT specification`. A partial index would break an upsert on the key; the plain unique index already holds many `NULL`s. So PostgreSQL and SQLite get no `WHERE` (R192 (3)).

F-13a.10. DuckDB 2.0.1: `CREATE UNIQUE INDEX i ON t (a) WHERE a IS NOT NULL` is `Not implemented: Creating partial indexes is not supported currently` (`Duckdb` already refused a filtered `CreateIndex` with `NoForm`). The brief listed DuckDB among the engines with partial indexes; it has none. A plain unique index on DuckDB holds many `NULL`s and is an `ON CONFLICT` target (case `unique_index_upsert`).

F-13a.11. The schema suite on the five engines (PostgreSQL 15.18, SQLite 3.46.1 and 3.37.2, DuckDB 2.0.1, MySQL 8.4.13, SQL Server 16.0.4325.4): `unique_index_absent`, `unique_index_repeat` and `unique_index_repeat_pair` pass on all, `unique_index_upsert` on the four with `on_conflict`. Its first version read the ids after the upsert and failed on PostgreSQL and DuckDB: an `ON CONFLICT DO NOTHING` that skips its row still takes a value of the identity sequence (id 4 after a skipped 3). The case reads the names and phones instead; this is the engines' known behaviour, not a difference that the package hides.

F-13a.12. The plan of v12 (`unique(email)` becomes `unique_index(email)`, the same name) is `ALTER TABLE .. DROP CONSTRAINT "members_email_unique"` in the first section and `CREATE UNIQUE INDEX "members_email_unique" ..` in the last, on every dialect (SQLite: a rebuild of `members`; DuckDB: a copy that asks for the section by hand, since `articles` references `members`, as R132). Taking the unique key of `phone` out of the key columns would have made its text unbounded (`NVARCHAR(450)` to `NVARCHAR(MAX)`, a file that asks for an edit): v12 keeps `phone` in a plain index.

F-13a.13. `verify!` on SQL Server needs no change: the catalog query of indexes reads `sys.indexes` with `is_unique_constraint = 0`, which lists a unique index by name, and the snapshot has it as an index line. `classify` already read 2601 (`unique index '<name>'`), with an expect.

## 3. Exit tests

| Test | Result |
| --- | --- |
| `scripts/capped.sh 16G 2400 bash scripts/all_tests.sh` | Passed on `d3eb6ad` (14:13 to 14:30 UTC, load 8 to 12 from other projects); must-not-compile 191 cases, 0 failed (the three new cases and their controls among them) |
| `scripts/ci_local.sh` | On `d3eb6ad` (14:31 to 15:47 UTC): `all_tests.sh` and the engine jobs postgres-15, pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1, mysql-8.4 and mssql-2022 all `ok`; the budget step skipped (§4 is its measure). Differential: PostgreSQL 217 (and 217 through the Roc driver), SQLite 209 each, DuckDB 213, MySQL 203, SQL Server 200 checks, 0 failed. DDL: PostgreSQL 34, SQLite 31 each, DuckDB 29, MySQL 32, SQL Server 31, 0 failed. The SQL Server job runs the migration e2e with v11 and v12 |
| Golden files | Against `8d16f25`: `differential.jsonl` +6 lines, `schema.jsonl` +19, `migrate_plans.txt` +135; no line removed or changed in any golden file |
| Containers | `reify-mysql-local` and `reify-mssql-local` stopped and removed at the end; `.tmp/wt-r0` kept |

## 4. Build cost (R173, R175, R178)

Section sums (R175) of `scripts/build_budget.sh` with `KEEP_BIN_DIR` (13:49 to 13:52 UTC, tree `d3eb6ad`, load 3.4 at the start, 5.8 at the end), against the reference binaries (`scripts/budget_pair.sh bytes`):

| Row | Reference sum | 13a sum | Against ref | 12.5 against ref (20 §55) | Time (s) | Load | Limit |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 1,081,950 | 1,081,966 | +16 | +16 | 15.24 | 3.41 | 30 s, 4 GB, +1,024 bytes: pass |
| `dynamic_speed` | 3,356,758 | 3,344,598 | -12,160 | -12,160 | 97.28 | 4.34 | 150 s, 4 GB, +16 KB: pass |
| `dynamic_dev` | 3,809,006 | 3,815,358 | +6,352 | +6,336 | 12.73 | 5.78 | 20 s, 8 GB, +16 KB: pass (time by the pairs) |
| `runtime_one` | 962,646 | 974,662 | +12,016 | +12,016 | | | 30 s, 4 GB, +16 KB: pass |

Phase 13a adds 16 bytes to `dynamic_dev` and nothing to the other rows: the new builders run while the compiler runs (`set_distinct_on`, `Schema`), and the SQL Server filter is in `Mssql`, which no budget program holds (R124). The renderer markers are as before (0 of 4 in the static binary).

IR count, the 100-query dynamic program (`scripts/ir_count.sh`, load 5.0): pre-LLVM 194,437 instructions, the same as 12.5 (-0.63 % against the reference's 195,669); after `alwaysinline` 433,660.

The paired budget of `dynamic_dev` (R173; `.tmp/r0/pairs.md`):

| Run | Start (UTC) | Warm-up ref / new (s) | Pairs ref (s) | Pairs new (s) | Median ref | Median new | Median load ref / new | d |
| --- | --- | --- | --- | --- | ---: | ---: | --- | ---: |
| 1 | 13:52 (load 3.84) | 13.04 / 12.73 | 13.49, 13.08, 22.42, 20.68 | 13.51, 15.58, 31.35, 17.07 | 17.09 | 16.32 | 6.51 / 10.50 | -0.77 s |
| 2 | 14:29 (load 3.36) | 13.13 / 13.37 | 13.35, 12.56, 12.81, 14.18 | 12.99, 12.75, 14.16, 13.27 | 13.08 | 13.13 | 3.62 / 3.90 | +0.05 s |

Run 1 met other projects' builds (the load rose to 37 in pairs 3 and 4), so it is not a measure; the script then waited for a 1-minute load under 3.5 and ran again (run 2, the load stayed under 4.2).

| R173 rule (R178 limits) | Value (run 2) | Result |
| --- | --- | --- |
| Limit: the median of the new tree at most 20 s | 13.13 s | Pass |
| Margin: above 19 s at a median load of 4 or less | 13.13 s at 3.90 | Does not fire |
| Growth: d at most +0.5 s | +0.05 s | Pass |
| Growth: IR count at most +2 % | -0.63 % (the same count as 12.5) | Pass |
| Bytes (R175): `static_speed` at most +1,024, the others at most +16 KB | +16, -12,160, +6,352, +12,016 (13a itself: +16 bytes of `dynamic_dev`) | Pass |

## 5. Notes and new work

| # | Note | Where |
| --- | --- | --- |
| N-13a.1 | The bundle hashes of 20 §56 (`sql`) change with `src/`; nothing was published, so the release step makes them again | Phase 11 part B |
| N-13a.2 | No SQLite must-not-compile case for `distinct_on`: SQLite is refused by the same gate as MySQL and SQL Server (`Sqlite.Caps` has no `distinct_on`), and the brief named the two cases of R182 and R187 | None |
| N-13a.3 | `examples/e2e/Migrations.roc` gained the SQL Server versions v11 and v12 and their checks (`ms_unique_index!`), with no change of its structure; the overhaul of `examples/` should keep them or move them under `tests/` | The examples overhaul |
| N-13a.4 | A general `where:` filter for `index` (a partial index on PostgreSQL and SQLite) is not built: no form on MySQL and DuckDB, and no need yet | Later, on a user's need |

New work for 05 §15: none beyond the 13a row.

## 6. Phase 13b: the examples

The user asked for an overhaul of `examples/` with at least two apps on different dialects, each with migrations (03 R194 to R198). `src/` is unchanged, so the bundle hashes and the budget of §4 stand.

| Part | Where |
| --- | --- |
| The shop: a JSON API on PostgreSQL and basic-webserver. `Shop.roc` (schema, statements), `server.roc` (routes, a transaction that takes stock), `migrate.roc` (PgCli), `Migrations.roc`, `db/` (`0001_init`, `0002_stock_and_barcodes`) | `examples/shop/` |
| The tasks app: a command-line to-do list on SQLite and basic-cli. `Tasks.roc`, `cli.roc` (with a `check` command), `migrate.roc` (SqliteCli), `Migrations.roc`, `db/` (`0001_init`, `0002_tags_and_refs`) | `examples/tasks/` |
| The tour: one schema's statements on all five dialects | `examples/main.roc`, `tests/expected/main.txt` |
| The guide to the examples | `examples/README.md` |
| The runs against the engines; the shop's HTTP checks | `scripts/examples.sh`, `tests/shop_http.py` |
| The moves | `tests/e2e/`, `tests/search/`, `tests/snapshot/`, `tests/types/` |

Where each feature is shown:

| Feature | Shop (PostgreSQL) | Tasks (SQLite) | Tour |
| --- | --- | --- | --- |
| `distinct_on` | `latest_orders`: the latest order of each customer | (a type error; `next_per_project` uses `row_number` instead) | PostgreSQL, DuckDB; the window form on all five |
| `unique_index` on a nullable column | `products.barcode` (lookup, 409 on a taken one) | `tasks.ref` (an upsert target) | all five (SQL Server's filter) |
| Upsert | `stock_product`: `on_conflict` on `sku`, the stock grows | `import_task`: `on_conflict` on `?ref`; `tag`: `on_conflict_ignore` | `on_conflict` on four, `on_duplicate_key` on MySQL |
| `returning` | upsert, insert, the `UPDATE` that takes stock | insert, upsert, `finish` | four (`OUTPUT` on SQL Server) |
| Paging | `product_page` (`ready_paged`) | `list` (a dynamic statement, `ready_paged`) | all five |
| Window functions | `best_sellers`: `rank` over an aggregate read with `from_query` | `next_per_project`: `row_number`, keep 1 | all five |
| Transactions | `place!`: a short line rolls back the stock already taken; a foreign key failure too | `add!`: project, task and labels; a failed check rolls back the new project | |
| Migrations | two files; `migrate!` in `init!` and the tool's `up` | two files; `migrate!` at open and the tool's `up` | |

## 7. Facts

F-13b.1. basic-cli 0.28.1: `roc app.roc -- up x` gives `main!` the arguments `["--", "up", "x"]`, and the built binary run as `app up x` gives `["up", "x"]`: neither has the program's name. The two-dialect tool's `args.drop_first(1)` drops `--` under `roc` and the command in a binary (its `up` in a binary answered with the usage text). The example apps drop a leading `--` instead (R198).

F-13b.2. In this Roc, `{ id }` with one name is a block whose value is `id`, not a record: `Json.to_str({ id })` is `5`, `Json.to_str({ id: id })` is `{"id":5}` (`roc fmt` keeps the second). Records of two or more punned fields are records.

F-13b.3. On PostgreSQL a unique violation is `Unique({ constraint: "" })` (R137), so the shop cannot say which key was taken (email or barcode); it answers 409 with one message. SQLite gives `tasks.ref` (its column list). A Later item (03, after R198).

F-13b.4. `Str.contains` has no SQL form (`translation refused`); the tasks app filters titles with `starts_with` (`substr(..) = ?`).

F-13b.5. A conflict target over a nullable field, `on_conflict(|t| t.?ref, ..)`, translates to `ON CONFLICT ("ref")` on SQLite, and a row with no `ref` is a plain insert (`NULL` never conflicts). The `unique_index` is the arbiter (no `WHERE`, R192 (3)).

F-13b.6. On PostgreSQL a failed insert still takes a value of the identity sequence (as F-13a.11): the shop's checks put every insert that fails after the inserts whose ids they read. A failed order whose `INSERT` is not reached (a short line) takes none.

F-13b.7. The tour first used `Cascade`: DuckDB refuses it (`ON DELETE CASCADE has no form on duckdb`), and an upsert of `NewProduct` (a `?:` field) on SQL Server (`MERGE has no DEFAULT in its source rows`, R188). Both are build-time refusals with a clear text; the tour uses `NoAction` and an upsert on a table with no `?:` field (R197).

F-13b.8. `Sql.schema_text` of DuckDB and SQL Server is the canonical snapshot (R143), which those engines do not run; the tour prints `Sql.create` on every dialect (R197). A MERGE statement already ends with `;`; the tour adds none after it.

F-13b.9. The plan of the shop's `0002` writes a `-- warning:` line for the new check `products_stock_positive` (it holds: the new column defaults to 0). The line stays in the file as the reviewed note; `Sql.migration` accepts it.

F-13b.10. The disk of the machine was full during the phase (20 KB free): the repository's compile cache `.cache/roc/files-v2` had grown to 14 GB over the phases. It was cleared (it is rebuilt on demand); the first builds after it were cold.

## 8. Exit tests and new work

| Exit test | Result |
| --- | --- |
| `scripts/capped.sh 16G 2400 bash scripts/all_tests.sh` | Passed: the apps and tools checked and tested, `main.roc` equal to `tests/expected/main.txt`, the snapshot checks of `examples/shop/migrate.roc`, `examples/tasks/migrate.roc` and `tests/snapshot/migrate.roc` (with its teeth), every golden unchanged |
| `scripts/ci_local.sh` | Passed, every step: postgres-15 (with `scripts/examples.sh postgres`: 27 of 27 shop checks, the server's `init!` ran no file after `up`; the shop snapshot on PostgreSQL 15.18), pgvector, sqlite-3.37.2 (the tasks snapshot), sqlite-system (the tasks snapshot; `scripts/examples.sh sqlite`: 17 of 17 checks, the second `up` ran no file), duckdb-2.0.1, mysql-8.4, mssql-2022 |
| `scripts/bundle_test.sh` | Passed, in the postgres-15 step of `ci_local.sh` (with PGHOST): the apps and tools of `examples/tasks/` and `examples/shop/` check against the bundles |
| Budget (R173, R178) | Not run: `src/` is unchanged |

| # | Note | Where |
| --- | --- | --- |
| N-13b.1 | N-13a.3 is closed: `tests/e2e/Migrations.roc` keeps v11, v12 and `ms_unique_index!` unchanged | None |
| N-13b.2 | The constraint name of a PostgreSQL unique error (F-13b.3) | Later (03 note after R198) |
| N-13b.3 | `tests/snapshot/migrate.roc` keeps `drop_first(1)` (F-13b.1); it only runs through `roc .. --` | None |

New work for 05 §15: the 13b row, and the PostgreSQL constraint name in the Later row.


## 9. Rename and compiler 1b4adc3

Two tasks before the first push (03 R199, R200): the package is now `roc-reify-squealbee`, and the compiler pin moves to the fork nightly that has `Code.refuse_or` (Karakatiza666/roc#9), `nightly-reify-2026-11-27-1b4adc3` (branch `reify`, commit `1b4adc32e8`). Every run below used the published `linux_x86_64` release asset of that tag (`roc version`: `nightly-reify-2026-11-27-1b4adc3`), not a Debug build.

### 9.1 The rename

Every self-reference changed in place: the README title, the guide, the design documents and the F1 proposal (sentences keep their meaning; a past release plan or bundle table now names the new URL), the comments of the adapters, `scripts/bundle.sh` (default `SQL_URL_BASE` `https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/<version>`, output folder `roc-reify-squealbee/`) and `scripts/bundle_test.sh` (the served folder, the `sed` patterns of the docs' header). The bundle of `src/` is `squealbee-<hash>.tar.zst`, named `squealbee` in `urls.txt` (R200). Not changed: the alias `sql` in app headers, the module names, `postgres-wire/` (roc-postgres-wire 0.0.1 is published; its README and `.roc-version` still name `ee91030`), and the recorded bundle names of 18 and 20 §56 (`sql-<hash>`), which are history.

### 9.2 Tests with the release binary

| Exit test | Result |
| --- | --- |
| `scripts/capped.sh 16G 2400 bash scripts/all_tests.sh` (`RUN_TIMEOUT=2400`, load 10 at the start) | Passed: 191 must-compile and must-not-compile cases, 0 failed (`tx_body_bare_error` still expects `:30:77`, the TODO for roc-lang/roc#13584 stays); `external/` 17 cases; postgres-wire; the snippets; the snapshot checks |
| `scripts/ci_local.sh` | Passed, every step: postgres-15 (with the bundle test on `PGHOST`: `cli pg`, `server_pg`), pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1, mysql-8.4, mssql-2022 (local only). Differential: 217, 217 (Roc driver), 209, 209, 213, 203, 200 checks, 0 failed |
| `scripts/bundle.sh`, then `scripts/bundle_test.sh` (local URLs) | Passed: `external/`, `postgres-wire/tests`, `tests/e2e/cli.roc` on SQLite, the example apps, the docs' app and the engines app |
| Budget (R173, R178) | **Fails `static_speed`**, §9.3 |

A report from another project says that this release build fails expects that its Debug build passes (an optimised-compiler miscompile). None of this package's tests showed it: every expect, golden file and engine check above passed with the release binary.

### 9.3 Build cost

`scripts/build_budget.sh`, the four rows, 00:06 to 00:10 UTC (load 6.0 to 8.6), against the last run with `ee91030` (20 §55 and §4 above, load 3 to 5):

| Row | Limit | `ee91030` (s) | `1b4adc3` (s) | Peak (GB) | Section sum (bytes) `ee91030` → `1b4adc3` | Result |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `static_speed` | 30 s, 4 GB | 15.24 | **87.89** | 2.38 | 1,081,966 → 3,214,366 | **Fail (time)**; markers 0 of 4 |
| `dynamic_speed` | 150 s, 4 GB | 97.28 | 56.61 | 1.85 | 3,344,598 → 2,831,950 | Pass |
| `dynamic_dev` | 20 s, 8 GB | 13.27 | 8.65 | 0.59 | 3,815,358 → 9,688 (file 12,262,000) | Pass |
| `runtime_one` | 30 s, 4 GB | 9.28 | 13.03 | 0.56 | 974,662 → 999,118 | Pass |

A second `static_speed` run with `--timings` was killed at the script's 90 s. Run alone with a 400 s limit: `LLVM Optimize + Emit` 81.8 s of the build (RSS 0.70 to 2.36 GB), every Roc phase under 5 s; the largest LLVM passes are `MemCpyOptPass` 15.0 s, `LoopRotatePass` 9.2 s, `InstCombinePass` 6.5 s, MachineCSE 5.9 s, `SROAPass` 5.3 s.

The pair with the reference tree (R173) could not be built: `.tmp/wt-r0` (`8f48bbe`) calls `code.refuse_at`, which `1b4adc3` no longer has (`missing method`, `src/Translate.roc:79:21`), so all four reference builds fail. The numbers above are absolute only, and the cause is not split between the compiler and the package's own move to `refuse_or` (b380909).

### 9.4 Facts

F-13c.1. The release asset `roc_nightly-reify-linux_x86_64-2026-11-27-1b4adc3.tar.gz` (SHA-256 `e6abfb1f704baf6ab2f21b114e93f17c43d5b276096fce1d23beb17aa742cce7`) holds `roc`, `LICENSE` and `legal_details`; `roc version` prints `nightly-reify-2026-11-27-1b4adc3`.

F-13c.2. `static_speed` takes 5.8 times as long (15 s to 88 s) and its binary's sections triple (1.08 MB to 3.21 MB), with no renderer text in it. The time is LLVM's; `MemCpyOptPass` is the largest pass, the pass of roc-lang/roc#13234 (`scripts/build_budget.sh` names it as the regression to watch when the pin moves to a newer upstream); the fork was rebased on upstream `d5a4f1e9e1` (f3e5272) between the two pins. That #13234 is the cause was not checked. The bigger binary also gives LLVM more to do. Which of the two (the compiler, or the code that `refuse_or`'s fallbacks keep) causes it is open: a reference build needs a `refuse_or` tree on the old compiler or a `refuse_at` tree on the new one, and neither exists.

F-13c.3. `dynamic_dev` gives a 12 MB file whose `.text`, `.rodata` and `.data.rel.ro` sum to 9,688 bytes: the dev backend of `1b4adc3` puts its code in other sections, so R175's byte rule does not measure that row with this compiler.

F-13c.4. The bundle of `src/` is `squealbee-8fQLx82RFxQUr3rV8RXbLZ26jDYSrh9XFFyb4nPJYKWW.tar.zst` (195,356 bytes). It changed from `sql-FCxh..` of d436f7f because `src/` changed with `refuse_or`; the adapters changed because their headers name the new URLs.

### 9.5 Bundles

`scripts/bundle.sh` with the default URL bases, `.tmp/bundles/urls.txt`:

| Bundle | File | Bytes |
| --- | --- | ---: |
| roc-postgres-wire | `7sXM6K8Mk8xRn2AHegggsixhLa63KnfDigD88bRhheKU.tar.zst` (the published 0.0.1, unchanged) | 10,222 |
| squealbee | `squealbee-8fQLx82RFxQUr3rV8RXbLZ26jDYSrh9XFFyb4nPJYKWW.tar.zst` | 195,356 |
| pg-session | `pg-session-ERQrXtWVHJWctcrqCCZPgLdhKioQ6GLjqXhV7ibpj41v.tar.zst` | 2,878 |
| basic-cli | `basic-cli-9FeeggrouynvuNMqxEye9zAavQA1iZRS8SRb9jNfFYvA.tar.zst` | 3,947 |
| basic-webserver | `basic-webserver-7po6KrcsWPbPyrLeCEVgaA57wdDkm3yXUfHMGwskygmQ.tar.zst` | 5,157 |

### 9.6 The pin

The tests pass with the release binary, but the budget does not (`static_speed`, §9.3), and a failed budget blocks a phase (05 §14.3). So the pin (`.roc-version`, the compiler named in the README and in `docs/guide/setup.md`) is on the local branch `pin-1b4adc3`, not on `main`; `main` keeps `ee91030` in those files, although its code needs `refuse_or` and so builds only with `1b4adc3` or later. The CI workflow reads `.roc-version`, so it moves with the branch. The user decides: take the pin with the budget miss (or a new `static_speed` limit), or wait for a compiler that builds `static_speed` inside 30 s.

## 10. static_speed on 1b4adc3

Which of the two causes of §9.3 (F-13c.2) holds: the code `refuse_or`'s fallbacks keep, or the compiler. 2026-11-30, 08:28 to 08:45 UTC, load 6 to 13 (other projects' builds; the times are relative, the bytes exact). Each build is cold, capped at 16 GB, `--opt=speed`, with the program of `scripts/gen_budget.py`; bytes are the section sum of R175.

### 10.1 The method

`refuse_or` appears in three places, all in `src/Translate.roc` (`lowered`, `refuse`). A variant of `src/` replaces each `code.refuse_or(at, why, |_| Err(why))` with `Err(why)`: no refusal and no fallback, and so a tree that builds with both compilers. `src/` of `d436f7f`/`f3e5272` (the last `refuse_at` tree, the `ee91030` row of §9.3) differs from `main`'s only in those lines (b380909). So the variant on the two compilers splits compiler from package on one source.

| Build (400 static queries) | Compiler | Time (s) | Load | Sections (bytes) |
| --- | --- | ---: | ---: | ---: |
| `main` (`refuse_or`) | `1b4adc3` | 101.6 | 10.9 | 3,214,350 |
| variant (no `refuse_or`) | `1b4adc3` | 100.6 | 9.8 | 3,214,350 |
| variant (no `refuse_or`) | `ee91030` | 18.2 | 8.7 | 1,081,950 |

### 10.2 Where the bytes are

`nm --size-sort`: in the `1b4adc3` binary one function, `main!`, is 2,387,323 bytes of the 2,839,494 of `.text`; in the `ee91030` binary `main!` is 111,195 bytes. The growth of `.text` (2.16 MB) is the growth of `main!` (2.28 MB). With `ee91030`, `main!` calls eight functions 50 times each: the program's `show` (`p.to_sql()`, `Str.inspect(p.inputs())`, and `Str.inspect(e)` of a `Sql.Error`), one per `out` type. With `1b4adc3`, the Roc compiler inlines six of the eight into `main!` before LLVM (the bitcode, `scripts/ir_count.sh` method, 50 queries: `main!` 14,882 instructions against 3,077; 38 of 50 call sites inlined, 12 still calls). Each inlined `show` calls the derived `Str.inspect` of `Sql.Error`, a function of about 2,000 instructions that both compilers mark `alwaysinline`; with `ee91030` it is inlined into eight `show`s, with `1b4adc3` into 300 sites of `main!` (`main!` after `alwaysinline`, 50 queries: 90,702 instructions against 9,531). The disassembly of `main!` at 400 queries: 12,899 calls of `strConcatOutOfLine`, 3,600 of `str_escape_and_quote`, 31,802 calls in all.

Variants of the program's `show` (not of the package), 400 queries:

| `show` | `1b4adc3` s / bytes | `ee91030` s / bytes |
| --- | --- | --- |
| as generated | 100.6 / 3,214,350 | 18.2 / 1,081,950 |
| `PARAMS` as a count, not `Str.inspect` of the inputs | 98.5 / 3,235,006 | 18.4 / 1,013,198 |
| no `PARAMS` | 83.3 / 2,985,358 | 20.5 / 1,004,478 |
| `Err(_)` with no `Str.inspect(e)` | 37.7 / 1,409,710 | 24.4 / 1,030,654 |
| neither `Str.inspect` | 32.7 / 1,180,926 | 19.3 / 951,518 |

The derived inspect of `Sql.Error`, copied into each inlined `show`, is 1.8 MB of the 2.1 MB and about 60 s of the 80 s. The rest is `show` itself inlined per call site.

### 10.3 Scaling

| Queries | `1b4adc3` (`main`) s / bytes | `ee91030` (variant) s / bytes |
| ---: | --- | --- |
| 50 | 14.1 / 825,550 | 11.4 / 652,174 |
| 100 | 20.5 / 1,173,198 | 11.8 / 712,046 |
| 200 | 39.9 / 1,843,414 | 14.7 / 835,534 |
| 400 | 101.6 / 3,214,350 | 18.2 / 1,081,950 |

Bytes are linear in both: about 6.7 kB a query with `1b4adc3`, 1.2 kB with `ee91030`. Time is linear with `ee91030` and superlinear with `1b4adc3` (0.12, 0.19, 0.31 s a query between the rows): LLVM's passes on the one `main!` that holds every call site (`MemCpyOptPass`, `LoopRotatePass` of §9.3; each inlined `show` has the loop of `steps.map`).

### 10.4 A package-side fix

None found. A hand-written `Sql.Error.to_inspect` (the same text, each payload through `Str.inspect`) was tried so that the inspect would be one function: `1b4adc3` marks it `alwaysinline` too (1,670 instructions) and inlines it at the 38 sites; 50 queries grew from 825,550 to 897,422 bytes. It was reverted, not committed. The cost is the compiler inlining a caller's helper (`show`) at each call site, and with it an `alwaysinline` callee; the package's code does not choose either. `refuse_or` costs nothing measurable (§10.1). A package-free program (400 call sites of a `show` that inspects a nominal error union, no package) did not reproduce the difference: both compilers inline that `show` alike (about 400 kB, 25 to 60 s at load 12 to 18), so the trigger is a property of the package's `show` that this reduction lost.

### 10.5 Facts

F-13d.1. `refuse_or` is not the cause of §9.3: with no `refuse_or` in `src/` the `1b4adc3` binary is byte for byte as big (3,214,350) and as slow (100.6 s against 101.6 s at load 10). The same source on `ee91030` builds in 18.2 s and 1,081,950 bytes, the `ee91030` row of §9.3. F-13c.2's open question is answered: the compiler.

F-13d.2. With `1b4adc3` the Roc compiler inlines the program's `show` (`Sql.Prepared(Pg, out) -> Str`) at 38 of 50 call sites before LLVM, where `ee91030` calls one specialisation per `out` type; each inlined copy takes the `alwaysinline` derived `Str.inspect` of `Sql.Error` (about 2,000 instructions) with it. `main!` grows from 111 kB to 2.39 MB and is all of the growth.

F-13d.3. Bytes grow linearly with the number of statements on both compilers (6.7 kB against 1.2 kB a statement); time grows superlinearly only on `1b4adc3`, because every statement's code is in one function.

F-13d.4. A program whose `show` does not inspect the error builds 400 statements in 32.7 to 37.7 s on `1b4adc3` (at load 8 to 11), still slower than `ee91030` (19 to 24 s): the inlining of `show` itself costs the rest.

F-13d.5. (Corrected by §11: the package's decoder closure is what differs per site, and a package change fixes `static_speed`.) No package-side fix: a hand-written `to_inspect` for `Sql.Error` is also marked `alwaysinline` and made the program bigger. The fix is in the compiler (do not inline a large helper at every call site, or do not mark a large function `alwaysinline` once its caller has been inlined many times); the budget program, as a user program, should not be changed to hide it.

## 11. The per-site closure

§10 found that `1b4adc3` inlines the program's `show` at 6 of the 8 `out` types; the compiler session traced it to roc-lang/roc#13116 (commit `02b8f17ae3`): a generic function gets one instance per distinct closure it receives, and `singleUseCandidate` (`postcheck/solved_inline.zig`) inlines every instance that has one call. Upstream issue roc-lang/roc#13627; the fork's fix (count the calls of all instances of one source function) goes into the next reify nightly. The question here: which closure is different at each site, and can the package make it the same. 2026-11-30, 10:20 to 11:30 UTC.

### 11.1 The method

Instances were counted with the Debug build of `1b4adc3` (`ROC_PROC_CENSUS=1`, which lists the procedures of the run-time program): a `show` that stays a procedure is listed once per instance; a per-site instance is inlined and not listed. Programs of 2 to 12 statements from `scripts/gen_budget.py`'s shapes, two sites per shape.

| Program (two sites of each shape) | Package | `show` procedures |
| --- | --- | ---: |
| update `RETURNING` (shape 6), filter captures `min` | `main` | 0 (per site) |
| the same, filter without `min` | `main` | 1 |
| insert of a captured row (shape 7) | `main` | 1 |
| update with no `RETURNING` (decoder `Sql.read_written`), filter captures `min` | `main` | 1 |
| shape 6, `min` captured | `Payload.read` replaced by data (no function in the payload; decoding stubbed) | 1 |
| shape 6, `min` captured | as above, plus a field holding the top-level function `noop` | 1 |
| shape 6, `min` captured | `read` boxed: `Box(List(Dialect.Reply) -> ..)` | 0 (per site) |
| shape 6, `min` captured | `RETURNING`'s decoder a top-level generic function with no captures | 1 |
| shapes 0, 1, 2, 4, 5, 6, `min` captured | the prototype (§11.3) | 6 (one per `out`) |

### 11.2 What the closure is

`Prepared`'s run-time value is `{ inputs, value }`: the input slots and the restored compile-time value, `Box(Try(Payload(out), Error))`. The user's lambda is not in it. Its one function is the decoder `Payload.read`, which `ready()` built as a closure that a generic factory returns: `list_reader(nullable)`, `paged_reader(nullable)`, `rows_reader(nullable)` (`|nullable| |replies| ..`, capturing the nullable columns). When the chain's lambda captures a run-time value (`|p| p.score > min + i`), the builder calls are instantiated per site (each receives a different closure), and the inner lambda of the factory becomes a different function at each site. A function value whose lambda is not inside a per-site instance stays one function: `Sql.read_written` (shape 7, and an update with no `RETURNING`), and a top-level generic function (`read_list` below). Boxing the closure does not erase it. So the closure is the package's, not the user's: the user's lambda only makes the instances per site, and the factory's inner lambda carries that into the `Prepared` type.

### 11.3 The prototype

Branch `uniform-reader` (one commit on `main`, `src/Sql.roc` only): `Payload.read` takes the nullable columns as an argument (`read : List(Str), List(Dialect.Reply) -> Try(out, Sql.Error)`) and the payload keeps them as data (`nullable : List(Str)`). The decoders are top-level functions with no captures: `read_list`, `read_paged`, `read_returned`, `read_written_of`, `read_unit` (`create`, `setup`), `read_empty` (`all([])`). The run-time combinators (`map`, `then`, `all`, `from_ast`) still build closures; they run when the program runs, so their closures are the same lambda at every site. No public interface changes: `Prepared` is opaque, `from_ast` and `read_rows` keep their types, and `Payload` is named only inside `Sql`.

Budget (`scripts/build_budget.sh`, 400 statements):

| Row | Compiler | `main` s / bytes (load) | prototype s / bytes (load) |
| --- | --- | --- | --- |
| `static_speed` | `1b4adc3` | killed at 90 s (21.0); §10.1: 101.6 / 3,214,350 (10.9) | **19.35 / 840,222** (10.0) |
| `dynamic_speed` | `1b4adc3` | 56.69 / 2,831,950 (10.5) | 86.01 / 2,831,694 (11.7) |
| `dynamic_dev` | `1b4adc3` | 8.54 / 9,688 (9.6) | 19.39 / 9,688 (18.4) |
| `runtime_one` | `1b4adc3` | 13.55 / 999,118 (8.7) | 21.02 / 999,646 (21.8) |
| `static_speed`, no `refuse_or` (§10.1 variant) | `ee91030` | 19.76 / 1,081,966 (7.9) | 16.58 and 17.39 / 1,027,422 (8.5, 7.9) |

The dynamic and one-statement rows ran while the load rose from 10 to 22 (other projects' builds); their bytes moved by -256 and +528, which is the measure of the change there; their times are not comparable to the `main` runs. `static_speed` meets its 30 s limit on `1b4adc3` again, and is 54,544 bytes smaller than `main` on `ee91030` too: there were already 8 decoder closures per program on the old compiler.

Tests: `scripts/capped.sh 16G 2400 bash scripts/all_tests.sh` with the release binary of `1b4adc3`, on `pin-1b4adc3` with the prototype's commit (load 7.5 at the start, 10 at the end): 191 must-compile and must-not-compile cases, 0 failed; `external/` 17 cases; the e2e, search, snippet and example checks passed. The last step, `scripts/snapshot_check.sh`, failed once on the machine (`inotify_init1 failed: EMFILE`: the compiler could not start its file watcher, the user's inotify instances were used up by other processes); run again alone, it passed.

### 11.4 Facts

F-13e.1. The per-site closure is the decoder `Payload.read` that `ready()` writes into the bound value: a closure returned by the generic factories `list_reader`, `paged_reader`, `rows_reader`. With a run-time capture in the chain, the builder calls are instantiated per site, and the factory's inner lambda with them. The user's lambda is never stored in `Prepared`.

F-13e.2. A function value in the bound value is the same at every site when its lambda is top-level (`Sql.read_written`, a top-level generic function, a monomorphic `noop`); `Box` does not erase a closure's identity.

F-13e.3. The package can make the decoder site-independent without changing its interface (R201): `static_speed` on `1b4adc3` from over 90 s and 3,214,350 bytes to 19.35 s and 840,222 bytes; on `ee91030` 1,081,966 to 1,027,422 bytes, time unchanged.

F-13e.4. This is not the compiler fix, and does not replace it: a user helper that receives a closure of its own per site (as in the issue's package-free program) is still inlined at each site until the fork's fix lands. The prototype only stops the package from adding such a closure to every `Prepared`.

## 12. Release check on 088b758

The pin moves to `nightly-reify-2026-11-27-088b758` (branch `reify`, commit `088b75882c`, on upstream `f79ae91`; it has the fixes of roc-lang/roc#13625, a miscompile, and #13627, the inliner). Every run below used the published release asset (`roc version`: `nightly-reify-2026-11-27-088b758`), not a Debug build, on `main` at 94c5090 (R201) plus the pin.

F-13f.1. The asset `roc_nightly-reify-linux_x86_64-2026-11-27-088b758.tar.gz` has SHA-256 `02fcbd248e28a405a32e9c2eb7778200a4d39329daec63187e14d827e4782940`; it holds `roc` (SHA-256 `71a1807e0949d79eee44f9d9142b726583b3d0c32dd5667c6c7deb08692893ef`), `LICENSE` and `legal_details`.

| Exit test | Result |
| --- | --- |
| `scripts/capped.sh 16G 2400 bash scripts/all_tests.sh` (load 67 at the start, from other jobs on the machine; no `RUN_TIMEOUT` needed) | Passed |
| `scripts/ci_local.sh` | Passed, every step: test, postgres-15 (with the bundle test on `PGHOST`), pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1, mysql-8.4, mssql-2022. Differential: 217, 217 (Roc driver), 209, 209, 213, 203, 200 checks, 0 failed. The whole script under one 5,400 s limit was stopped in the mysql-8.4 step (load 9 to 14); mysql-8.4 and mssql-2022 then ran on their own with the same functions and passed |
| `scripts/bundle.sh`, `python3 -I scripts/doc_snippets.py .`, `scripts/bundle_test.sh` (local URLs) | Passed |

`scripts/build_budget.sh`, one row at a time, 20:08 to 20:10 UTC:

| Row | Limit | `1b4adc3` (s, §9.3) | `088b758` (s) | Peak (GB) | Section sum (bytes) | Load | Result |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 30 s, 4 GB | 87.89 | 11.58 | 0.95 | 840,222; markers 0 of 4 | 3.97 | Pass |
| `dynamic_speed` | 150 s, 4 GB | 56.61 | 50.79 | 1.75 | 2,831,694 | 3.83 | Pass |
| `dynamic_dev` | 20 s, 8 GB | 8.65 | 7.45 | 0.56 | 9,688 (file 12,262,752; F-13c.3) | 4.04 | Pass |
| `runtime_one` | 30 s, 4 GB | 13.03 | 11.46 | 0.56 | 999,646 | 4.12 | Pass |

No reference pair (R173): the reference tree does not build on this compiler (§9.3). `static_speed` exits 2, a build with warnings, as before.

F-13f.2. The bundles, `.tmp/bundles/urls.txt` (the docs' header now names the new `squealbee-` and `basic-cli-` files):

| Bundle | File | Bytes |
| --- | --- | ---: |
| roc-postgres-wire | `7sXM6K8Mk8xRn2AHegggsixhLa63KnfDigD88bRhheKU.tar.zst` (the published 0.0.1, unchanged) | 10,222 |
| squealbee | `squealbee-F8UR9KfPdMecwQ7qx2FWpzjBigy9aA34ahuMzBcDmxDX.tar.zst` | 195,802 |
| pg-session | `pg-session-A1GQv3qpo5uY76Co8Lb1LdKjY7AknbrWP86TwyAnBs2q.tar.zst` | 2,875 |
| basic-cli | `basic-cli-2WHWRKBjC1z2oFMJhQWKp2VqxCS5zVwfRXyKioHkMzH2.tar.zst` | 3,942 |
| basic-webserver | `basic-webserver-CDestjJ3uC1wobsv85fFjc7MHeU3JVCjsyGsissfqNa9.tar.zst` | 5,157 |

The pin is on `main` (`.roc-version`, the README, `docs/guide/setup.md`); `postgres-wire/` still names `ee91030`, as its published 0.0.1 does.
