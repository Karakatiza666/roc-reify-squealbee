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

