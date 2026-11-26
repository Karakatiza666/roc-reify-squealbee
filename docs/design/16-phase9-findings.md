# Phase 9 findings: plugins

Date: 2026-11-25. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what the plugin part of Phase 9 (05 §15, §7) built, where 05 was incomplete or could not be built as written, and the choice made in each case. The migration items of Phase 9 (03 R46, R47, R50) are not in this file; a later agent does them. As with 06 to 15, 05 stays the design, and these entries are inputs to its next revision. Under the working mode of 03 (2026-11-25), open questions were decided provisionally; each is in §5 (Q-9.x) with its choice and reason, for the user or the design agent to confirm or overrule.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| The public plugin API of 05 §7.3 to §7.8 | Built, with the changes of §5 (table §2.1) |
| The walker | `Ast.map_selects` (every `SELECT`) and the new `Ast.map_stmts` (every statement, writes too), each with the CTE names in scope |
| pgvector, FTS5, soft delete, tenancy, camelCase outside the core | Built in `external/src/` (table §2.2) |
| A toy dialect that fills every `Adapter` field, `alter` and `catalog` too (03 R54) | `external/src/Toy.roc`. Its SQL runs on SQLite; its migration plan is in the golden file |
| "A plugin and a toy dialect in a separate repository pass CI" | `external/` is a separate Roc package that imports the package by path, through `src/main.roc` only (no internal module). It has its own test script (`external/scripts/test.sh`), engine script (`external/scripts/engines.sh`) and CI job (`external` in `.github/workflows/tests.yaml`). No repository was created and nothing was pushed (the brief) |
| Golden tests | `external/tests/expected/plugins.jsonl` (37 lines: 16 engine cases on SQLite, 11 on PostgreSQL, 8 golden-only lines) and `external/tests/expected/runner.txt` |
| Must-compile and must-not-compile cases for conflicts and refusals | 8 negative cases and 7 controls in `external/tests/`, run by the package's harness with `--root` (table §1.2) |
| The budget still holds | See §3 |

### 1.1 Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped, 06:50 to 07:10 local, load 4 to 6) | Pass. The package's expects (137 in `src/internal.roc`, 7 new: function, node and type conflicts, a core override, `Sql.shape`, `Ast.map_stmts`); every golden file unchanged (differential, schema, writes, runner, migration plans); must-not-compile 127 cases, 0 failed; `external/scripts/test.sh`: format, check, both golden files, 7 controls' expects, 15 harness cases, 0 failed; e2e and the snapshot check |
| `external/scripts/engines.sh` on PostgreSQL 15.18 | 11 checks, 0 failed |
| `external/scripts/engines.sh` on SQLite 3.37.2 (no JSON1) | 16 checks, 0 failed |
| `external/scripts/engines.sh` on SQLite 3.46.1 | 16 checks, 0 failed |
| `scripts/ci_local.sh` (capped, 07:16 to 07:32 local, load 4.8 to 5.8) | Pass (exit 0): `all_tests.sh`, engines postgres-15, sqlite-3.37.2 and sqlite-system all ok. The external cases ran in each engine step: PostgreSQL 15.18 11 checks, SQLite 3.37.2 16, SQLite 3.46.1 16, 0 failed. The PostgreSQL server was stopped at the end |

Mutants (each run against its test with a time limit, then reverted):

| Mutant | Caught by |
| --- | --- |
| `Pushdown`: the test of a left-joined table goes in `WHERE`, not in `ON` | engine case `soft_left_join` (the join drops `cy`) |
| `Render.finished`: the transforms get no table shapes | 8 engine cases (`soft_*`, `tenant_read`, `tenant_delete`) |
| The runner does not apply `transform_row` | `external/tests/runner.roc` (prints `FAIL`; golden diff) |
| `Sql.conflicts`: no check of two plugins lowering one function, and of one node twice on one dialect | 2 package expects (`src/Sql.roc`) |

### 1.2 Conflicts and refusals

| Case (`external/tests/must-not-compile/`) | Where the build stops | Message |
| --- | --- | --- |
| `function_conflict` | the config constant | `plugin conflict: the plugins pgvector and pgvector_copy both lower the function Pgvector.cosine_distance` |
| `core_override` | the config constant | `plugin conflict: the plugin negate lowers Bool.not, which the package already translates; ..` |
| `node_twice` | the config constant | `plugin conflict: the plugin twice renders the node x twice on postgres` |
| `capability_missing` | the scope argument of the call | type mismatch, `This record is missing the field: pgvector` |
| `fts5_on_postgres` | the scope argument of the call | type mismatch, `This record is missing the field: sqlite` |
| `plugin_absent` (the type has the capability, the config has no plugin that lowers the function) | the call | `translation refused`: `` `Pgvector.cosine_distance` has no SQL form `` |
| `lowering_refused` (the plugin's lowering returns `Err`) | the call | `translation refused`: `` `Pgvector.cosine_distance`: this build has no cosine distance `` |
| `transform_crash` | the crash in the transform | `compile time crash`: `the broken transform ran` |

Golden refusals (`plugins.jsonl`): a plugin node rendered on a dialect it does not list (`pgvector_node_on_sqlite`: `the node pgvector.cosine has no form on sqlite`), and a statement that needs the tenant, bound without it (`tenant_missing`: a `Bind` error that names `tenant`).

## 2. What was built

### 2.1 The plugin API (`src/Dialect.roc`, `src/Sql.roc`, `src/Ast.roc`, `src/Translate.roc`, `src/Render.roc`)

| 05 §7.3 field or item | Built as | Runs (05 §7.4) |
| --- | --- | --- |
| `functions` | `List(Dialect.Function)`, `Function : { prim, name, lower : Dialect.Lowering -> Try(Ast.Expr, Str) }`. The function is declared with no body in the plugin's module and found by `Code.prim` | Translator, compile time (also for a `Clause`) |
| `Lowering` | `{ args, nullable, result }`: the arguments as `Ast.Expr` (a whole row as `RowRef`, the `Sql.Scope` witness left out), whether each may be absent, and the result's `Code.Ty`. A `Try(a, [Null])` result is nullable (Q-9.2) | |
| `types` | `List(Dialect.ColumnType)` as before. A value binds through the type's own `encoder_for : Sql.BindFormat -> ..` with `Sql.bind_text` (Q-9.3) | Translator; bind at run time |
| `nodes` | unchanged (`name`, `dialects`, `render`) | `ready()`; `Dynamic.ready()` at run time |
| `transforms` | unchanged signature; `TransformContext` is `{ dialect, tables }` (Q-9.4, Q-9.5) | same |
| `extras` | unchanged | Bind, run time |
| `ddl` | `List(Ast.Ddl)`, rendered by the new `Sql.setup({})` (Q-9.6) | `Sql.setup`, compile time in a constant |
| `on_connect` | unchanged | `Sql.connect!` |
| `transform_row` | `List(Dialect.RowTransform)`, a nominal wrapper (`Dialect.RowTransform.from(f)`, F-9.1) | `run!` and `tx.run!`, before decoding |
| The walker | `Ast.map_selects` (as before) and `Ast.map_stmts` (new: every statement, inner first, the CTE names in scope) | |
| `TransformContext.tables` | `Dialect.TableShape : { name, columns, nullable }`, from a table handle by `Sql.shape(t)`, given to `Sql.config_with(spec, plugins, shapes)` (and `Postgres.config_with`, `Sqlite.config_with`) | |
| Conflicts (05 §7.6) | Added: two plugins lower one function; a plugin lowers a function the package translates; a plugin maps a type the package or the dialect maps; a plugin renders one node twice on one dialect. Kept: the same plugin twice, one capability, one extra, one type | The config constant |
| Extras without a connection | `Prepared.params_with(extras)` (new), next to `params()` | |

Other new public names: `Sql.BindFormat`, `Sql.bind_text`, `Sql.bind_refused`, `Sql.setup`, `Sql.shape`, `Sql.config_with`, `Sql.Config.tables`, `Postgres.config_with`, `Sqlite.config_with`, `Prepared.params_with`, `Dialect.Function`, `Dialect.Lowering`, `Dialect.TableShape`, `Dialect.RowTransform`, `Ast.map_stmts` (Q-9.9).

### 2.2 The external package (`external/`)

| Module | Uses | Tested |
| --- | --- | --- |
| `Pgvector` | `functions` (3 distances), `types` (`Pgvector.Vector`, `$1::vector`, its own `encoder_for` and `parser_for`), `nodes` (`<=>`, `<->`, `<#>`, `CREATE EXTENSION`), `ddl` | Golden SQL and bound values only (Q-9.13) |
| `Fts5` | `functions` with a whole-row argument (`RowRef`), `nodes`, `ddl` (`CREATE VIRTUAL TABLE` from table shapes) | SQLite 3.37.2 and 3.46.1: match, rank order (`bm25`), `highlight` |
| `SoftDelete` | `transforms` with `Ast.map_stmts` and `TransformContext.tables`, `Expr.Keyword(CurrentTimestamp)` | Both engines: a read, a left join (test in `ON`), an `EXISTS` subquery, `DELETE` becoming `UPDATE`, an `UPDATE` that skips deleted rows |
| `Tenancy` | `transforms`, `extras`, `Tenancy.scoped(conn, id)` | Both engines: read, insert (the column is added), delete; a missing tenant (golden) |
| `CamelCase` | `transforms` over reads, writes, upserts and the package's DDL | Both engines: read with a captured value, upsert with `RETURNING` |
| `Pushdown` | A helper for transforms: a test in `WHERE`, or in the `ON` of an outer join | Through soft delete and tenancy |
| `Toy` | A dialect: every `Spec` and `Adapter` field; `:p1` placeholders | SQLite 3.37.2 and 3.46.1: a read with a reused placeholder, `insert_many` split by row shape; its two-file migration plan (golden) |

`external/tests/runner.roc` runs the run-time hooks through `Sql.connect!` and a scripted driver on the toy dialect: a plugin's `on_connect` after the dialect's, the tenant bound from `Tenancy.scoped`, a missing tenant refused before any statement is sent, and `transform_row` upper-casing each text cell before decoding.

## 3. Findings

### F-9.1 A function of a `Row` in `Dialect.Plugin` breaks type inference elsewhere (compiler bug, worked around)

Adding the field `transform_row : List((Dialect.Row -> Dialect.Row))` to `Dialect.Plugin` makes `roc check src/main.roc` fail in an unrelated module:

```text
── ✗ missing method ── src/Schema.roc:194:62
This == compares values whose type never resolved to a concrete type, so they
have no is_eq method for == to call.
has_default = |name| defaults.any(|x| x.column == name) or identity == Ok(name)
```

Annotating `identity : Try(Str, [None])` moves the error to the annotation (`[None]` "never resolved"). Bisection on a copy of `src/` (`.tmp/bis/`):

| Field type in `Plugin` | `roc check` |
| --- | --- |
| `List((Dialect.Row -> Dialect.Row))` | the error |
| `List((Dialect.Cell -> Str))` | the error |
| `List((Dialect.Reply -> Dialect.Reply))` | the error |
| `Dialect.Row -> Dialect.Row` (no list) | the error |
| `List((Str -> Dialect.Row))` | passes |
| `List((Str -> Str))`, `List((U64 -> Str))`, `List(Dialect.Row)` | passes |
| `List(Dialect.RowTransform)`, a nominal record holding the function | passes |

So a function that takes a value whose type holds `Dialect.Cell` (a closed tag union with `Null`), stored in the plugin record, makes an unrelated `[None]` in `Schema` unresolved. Workaround: the nominal `Dialect.RowTransform :: { apply : Dialect.Row -> Dialect.Row }` with `from` and `apply`. A two-module repro with the same shapes (a closed tag union with `Null` in a function type of a record field, and an `Err(None)` compared with `==` in another module, `.tmp/f91/`) does not fail, so the trigger needs more of the package; a smaller repro was not found. Not filed (the brief).

### F-9.2 A plugin function is a function with no body in the plugin's module

`cosine_distance : Sql.Scope(Sql.Db(d, { pgvector : {}, postgres : {}, ..c })), Pgvector.Vector, Pgvector.Vector -> F64`, with no body, in `external/src/Pgvector.roc`, compiles in a package outside this one, and the translator receives the call as `Prim` with that function's id. `Code.prim(Pgvector.cosine_distance)` names it in the plugin record. The compiler's refusal report adds "Pgvector.cosine_distance is an intrinsic: it has no Roc body. A translator binds it by id, as it binds a builtin." No `code_primitives` list is needed (that list is for functions with a body, 00 §8.1).

### F-9.3 A plugin type binds through its own encoder

05 §7.3 has `types[].to_param : Bind.Value -> Try(Dialect.Param, Str)`. Since Phase 5 a captured value of an opaque type reaches the statement through `Code.Binds` and the type's `encoder_for`, which the compiler runs when the program runs. A plugin type does the same: `Pgvector.Vector.encoder_for : Sql.BindFormat -> ..` writes `[1,0.5]` with `Sql.bind_text`, and the plan's SQL type (`Named("vector")`) gives `$1::vector`. `Bind` is internal, so `Sql.BindFormat` (an alias of `Bind.Format`) and the two writers are the public route. Decoding needs nothing new: a `parser_for` written against the structural `parse_str` requirement works (`Pgvector.Vector.parser_for`).

### F-9.4 Table shapes come from handles, not from the schema list

05 §7.3 says `TransformContext.tables` holds "the shapes from the schema list". The schema list is `List(Sql.Defined(db))`, and `define()` reads the dialect's config (`D.sql_config({})`), so a config built from the schema list is a cycle of top-level constants. A table handle (`Sql.table("users")`) reads no config, and holds its row type (`Code.Ty`, Phase 6). So `Sql.shape(handle)` gives `{ name, columns, nullable }`, and the application lists the shapes in its config constant: `Postgres.config_with([SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])`. The shapes reach every transform in `Render.finished` and `Render.template`. The schema's own DDL is rendered with no shapes (`Schema.rendered`).

### F-9.5 Plugin DDL is outside the schema text and the plan

`CREATE EXTENSION vector` and FTS5's `CREATE VIRTUAL TABLE` are not tables of the schema list. The snapshot parser (15 F-8.2) refuses a line of another form, and the plan cannot compare plugin objects. So `Plugin.ddl` is rendered by `Sql.setup({})`, a `Prepared(db, {})` of one atomic statement, written as a top-level constant so it renders while the compiler runs. An application runs it before `Sql.create` (tests), or writes the same statements at the top of its first migration file.

### F-9.6 Soft delete, tenancy and camelCase: what each rewrites

| Statement | Soft delete | Tenancy | camelCase |
| --- | --- | --- | --- |
| `SELECT` (any depth) | `deleted_at IS NULL` per table (in `ON` for an outer join) | `tenant_id = <tenant>` the same way | column names of tables, not of derived tables or CTEs |
| `INSERT .. VALUES` | none | adds the column with the tenant | column names, conflict target and `SET`, `RETURNING` |
| `INSERT .. SELECT` | the `SELECT` | the `SELECT`; the column is not added (not done) | as `SELECT` |
| `UPDATE` | skips deleted rows | `WHERE` | `SET` columns, `WHERE`, `RETURNING` |
| `DELETE` | becomes `UPDATE .. SET deleted_at = CURRENT_TIMESTAMP` (`USING` becomes `FROM`) | `WHERE` | `WHERE`, `RETURNING` |
| The package's DDL | none | none | columns, keys, index keys |

camelCase keeps the constraint names the package derives from the field names (`camel_users_displayName_unique`); they are quoted, so they work. A table named like a CTE in scope is the CTE, and is left alone by all three (the walker's scope).

### F-9.7 FTS5: column order, rank values

A shape's columns are in the order `Code.Ty` gives a record's fields, which is by name: the virtual table is `fts5("body", "title")`, so `highlight(row, 0, ..)` marks `body`. `bm25` gives the same values on SQLite 3.37.2 and 3.46.1 for the test rows (the ordered case compares them to 9 decimals).

### F-9.8 The toy dialect

`Toy.spec` writes every field of `Spec` and of `Adapter` (`alter: Rebuild`, `catalog: SqliteSchema`, `migration_lock: BeginImmediate`, `max_params: 999`) and reuses `Sqlite.compiler` and `Sqlite.literal`, which are public (05 §7.1: "a near relative overrides fields"). Its placeholder is `:p1`; one capture read three times is one placeholder (`toy_read`). `Sql.plan` gives its migration files with the dialect name `toy` in the header, and the second file adds an index in its own section, through `Adapter.alter` and the rest of the adapter only: the core names no dialect.

### F-9.9 The capability record is still not compared with the config

05 §4.1 ("the capability lie") is still not built. A plugin function with no plugin in the config is refused at the call (`plugin_absent`). A database type that names the capability of a plugin with only transforms, while its config lacks the plugin, compiles and runs without the transforms. See Q-9.11.

## 4. Budget

`scripts/build_budget.sh`, 2026-11-25 05:13 to 05:15 UTC, one build at a time, "within the limits of 05 §14.3". Load is the 1-minute load average at the start of each build (other sessions ran; it did not go below 4).

| Build | Time (s) | Peak memory (GB) | Limit | Load | Phase 8 (s, load) | Binary (bytes) |
| --- | ---: | ---: | --- | ---: | --- | ---: |
| static_speed | 15.3 | 1.11 | 30 s, 4 GB | 4.62 | 14.1, 4.32 | 1,410,696 (same); renderer markers 0 of 4 |
| dynamic_speed | 110.7 | 1.93 | 150 s, 4 GB | 4.86 | 99.1, 6.04 | 3,882,808 (3,808,032) |
| dynamic_dev | 12.6 | 1.81 | 15 s, 8 GB | 5.25 | 12.4, 4.46 | 4,663,600 |
| runtime_one | 9.9 | 0.55 | 30 s, 4 GB | 6.56 | 10.0, 4.39 | 1,033,560 |

`static_speed` exits with code 2 in this run and in the Phase 8 run (`.tmp/budget/results.txt`); its binary runs and prints every query, as the script checks. The static binary is byte-size identical to Phase 8's: the static path did not change.

IR of the 100-query dynamic program (the method of 15 "IR counts", `.tmp/p7/irc.sh`; log `.tmp/irc_p9.log`):

| Package | Pre-LLVM, module | Pre-LLVM, largest function | After `alwaysinline`, module | After `alwaysinline`, largest function |
| --- | ---: | ---: | ---: | ---: |
| `e3ed374` (Phase 8) | 180,677 | 15,704 | 398,990 | 29,804 |
| this phase | 187,599 | 15,704 | 414,493 | 29,804 |

The function that holds the queries (`main!`) is the same size, so the per-query cost did not change. The module grew by 6,922 instructions before LLVM (3.8%): fixed code that each dynamic program compiles once, from the generic walker behind `Ast.map_selects` (which the budget program's transform calls), the larger plugin and config records, and `rows_transformed` in the runner. The 11.6 s rise of `dynamic_speed` is within the spread of one commit at this load (15: 91 to 117 s for one unchanged commit); the limit holds with 39 s to spare.

## 5. Open questions (decided provisionally)

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| Q-9.1 | How does a plugin name the functions the translator lowers? | A function with no body in the plugin's module, found by `Code.prim`; `Function.name` names it in a conflict | The fork binds a body-less function by identity (F-9.2); a name in the record is needed because a `PrimId` has no text |
| Q-9.2 | `Lowering` has `{ args, arg_types, result, evidence, row_refs }` in 05 | `{ args, nullable, result }` | `args` already holds a whole row as `RowRef`; the five plugins need nothing else. Add fields when a plugin needs one (the record is open to growth, not to removal) |
| Q-9.3 | `types[].to_param` | Dropped; a plugin type binds through its own `encoder_for : Sql.BindFormat -> ..` and `Sql.bind_text` (F-9.3) | One route for every opaque type, already tested since Phase 5; a function in the config that only binding reads would grow the run-time config |
| Q-9.4 | `TransformContext.walk` | Not a field: the walkers are the module functions `Ast.map_selects` and the new `Ast.map_stmts` | A function in the context adds nothing a module import does not give; fewer function values in the run-time path (08 §7) |
| Q-9.5 | Where `TransformContext.tables` comes from | Shapes of table handles (`Sql.shape`), listed in `Sql.config_with` (F-9.4) | The schema list depends on the config, a cycle |
| Q-9.6 | Plugin DDL | `Sql.setup({})`; not in `schema_text`, the snapshot or the plan; the docs say to put it at the top of the first migration file (F-9.5) | The plan cannot compare plugin objects, and the snapshot parser refuses unknown lines |
| Q-9.7 | `transform_row` type | `List(Dialect.RowTransform)`, a nominal wrapper, until F-9.1 is fixed | Compiler bug |
| Q-9.8 | Node conflicts between two plugins | Nodes are keyed by the plugin that owns them (`ExtNode.plugin`), so two plugins cannot render one node; the check is one node twice on one dialect inside a plugin | Keying by owner makes the conflict of 05 §7.6 impossible by construction |
| Q-9.9 | The new public names of §2.1 | Accept | Each is used by an external plugin or test |
| Q-9.10 | `Source.Ext` through `Sql.from_fn` (FTS5's `docs(?)`, `json_each`) | Not built; FTS5 reads its virtual table as an ordinary table, and `MATCH` takes the row | The five plugins do not need a table-valued function; the renderer already renders `Source.Ext`. Build `from_fn` when a real need appears |
| Q-9.11 | The capability lie (05 §4.1) | Leave it unbuilt; a plugin function is refused at the call without its plugin (F-9.9) | A comparison in `Sql.from` costs every chain; the dangerous case (a plugin of transforms only) is rare and visible in the config. Record as new work |
| Q-9.12 | Where "the separate repository" lives | `external/` in this repository, a package with its own header, scripts and CI job; it reuses the package's harness and write runner from the package checkout (`SQL_PACKAGE`) | The brief forbids a new repository; a real separate repository checks out the package anyway to import it |
| Q-9.13 | pgvector on an engine | Golden SQL and bound values only | Neither the CI image nor `scripts/pg15_local.sh` has the extension; 02 already ran the operator text against a stand-in |
| Q-9.14 | The toy dialect reuses `Sqlite.compiler` | Accept | 05 §7.1 names this case ("a near relative"); the point of the toy is the `Spec` and `Adapter` fields, which it writes itself |

## 6. New work found

- F-9.1: a smaller repro, and a fork issue with the user's go-ahead; then `transform_row` can take a plain function.
- The capability lie check (05 §4.1, Q-9.11).
- `Sql.from_fn` for table-valued functions (Q-9.10).
- Tenancy for `INSERT .. SELECT` (F-9.6).
- A pgvector engine run when an image with the extension is available (Q-9.13).
- 05 §7.3 to §7.8 to be updated to the built API (§2.1), as the design agent did for earlier phases.

## Phase 9 migration items

Date: 2026-11-25. This section records the migration items of Phase 9 (05 §15, Phase 9 row; 03 R46, R47, R50). The plugin part is §1 to §6 above.

### M.1 Exit test

| Part | Result |
| --- | --- |
| R46: `MaybeRenamedTable`, `Plan.renaming_table`, `--rename-table`, `ALTER TABLE .. RENAME TO` on both dialects | Built (F-9.m1 to F-9.m3) |
| R47: a kept `NOT NULL` column with no default becomes nullable in the same file, and in the snapshot | Built (F-9.m4) |
| R50: the docs say to apply SQLite migrations for a basic-webserver app with the basic-cli tool's `up` before the server starts | `README.md` (the "Deploy" row and "On a pool"), the header of `examples/migrate.roc`, the doc of `adapters/basic-webserver/SqliteServer.roc` |
| The golden plans cover a table rename and a kept `NOT NULL` column | `tests/expected/migrate_plans.txt`: steps `0009_rename_tables` and `0010_keep_rank`, both dialects. `tests/migrate/main.roc`: 7 new expects (table F-9.m5) |
| `examples/e2e/Migrations.roc` exercises both on the engines | Versions v9 and v10, 8 new checks (table F-9.m5). Results in M.2 |

### M.2 Test numbers

| Run | Result |
| --- | --- |
| `scripts/all_tests.sh` (capped, 07:45 to 07:55 local, load 9.6 to 19.7) | Pass (exit 0). `tests/migrate/main.roc` 173 expects (166 before) and the golden file with the two new steps; `examples/migrate.roc` 146 expects; every other golden file unchanged; e2e basic-cli and basic-webserver; the snapshot check and its teeth test. Run before the F-9.m6 fix; that fix and its expect (174) then passed `roc test` and the golden diff alone, and again in `ci_local.sh` |
| `examples/e2e/Migrations.roc`, basic-cli (SQLite 3.49.1) | 123 checks, 0 failed (12 of them are the steps 0009 and 0010 and the v9 and v10 data checks) |
| The same app in pipe mode, SQLite 3.37.2 (no JSON1) and 3.46.1 | 123 checks each, 0 failed |
| The same app on PostgreSQL 15.18 (`tests/tx_pg.py`) | 79 transaction and migration checks, 0 failed (12 new) |
| `scripts/ci_local.sh` (capped, 08:01 to 08:25 local, load 6.1 to 10.5) | Pass (exit 0): `all_tests.sh`, engines postgres-15, sqlite-3.37.2 and sqlite-system all ok. The PostgreSQL server of the script was stopped at the end |

### M.3 Findings

#### F-9.m1 What a table rename writes

`Plan.renaming_table(from, to)` (`src/Sql.roc`, `Plan.renaming_table`; `src/Migrate.roc`, `renaming_table`) refuses a `from` that the snapshot does not have or that the schema still has, a `to` that the schema does not have or that the snapshot already has, and a second rename of either name. The plan reads the snapshot with the table renamed (`rename_table_one`), then diffs as before; the statements come first in section 1 (`table_rename_items`).

| Item | PostgreSQL (`InPlace`) | SQLite (`Rebuild`) |
| --- | --- | --- |
| The table | `ALTER TABLE "from" RENAME TO "to"` | Same |
| Foreign keys of other tables that reference it | Nothing to write (the engine keeps them by OID); the model's `REFERENCES "from"` becomes `"to"` | Nothing to write (SQLite 3.26+ rewrites `REFERENCES` in the other tables while `legacy_alter_table` is off, which the runner restores after each rebuild); the model changes the same way |
| Primary key | `RENAME CONSTRAINT "from_pkey" TO "to_pkey"` | Nothing (no name) |
| A column `CHECK` | `RENAME CONSTRAINT "from_c_check" TO "to_c_check"` | Nothing |
| A constraint `from_x` when the schema has `to_x` | `RENAME CONSTRAINT` | Nothing to write; the model takes the new name (Q-9.m2) |
| An index `from_x` when the schema has `to_x` | `ALTER INDEX "from_x" RENAME TO "to_x"` | `DROP INDEX` in section 1, `CREATE INDEX` in the last section (SQLite has no index rename) |
| A name that does not follow the table | `DROP CONSTRAINT` and `ADD` with the schema's name, as for any changed constraint | Rebuild, as for any changed constraint |

The PostgreSQL renames are needed, not cosmetic: later plans address the primary key as `<table>_pkey` and a column check as `<table>_<column>_check` (15 F-8.4). Without them the next change of that key or check would fail on a name that is not there.

#### F-9.m2 A table rename and a column rename in one plan

`Plan.renaming(table, from, to)` now looks up the table in the snapshot after the table renames, so it names the table by its new name (Q-9.m1). The plan writes the table renames before the column renames, so on PostgreSQL the column check is first `<from>_<c>_check` to `<to>_<c>_check`, then `<to>_<c>_check` to `<to>_<new c>_check` (expect "PostgreSQL: a table rename renames the column checks", `tests/migrate/main.roc`). The tool applies `--rename-table` before `--rename` in the same order.

#### F-9.m3 `MaybeRenamedTable`

A table that the plan drops (after the renames it was told about) and a table that it creates, with the same column names and types in the same order, give `MaybeRenamedTable({ from, to })` (`src/Migrate.roc`, `same_columns`). Constraints, defaults and indexes are not compared (Q-9.m4). Its line: "the table `users` is dropped and the table `members` is new, with the same columns: for a rename, plan again with the rename (`Plan.renaming_table`), which keeps the rows".

#### F-9.m4 R47: a kept `NOT NULL` column with no default

A column that the schema dropped, that `KeepData` keeps, and that is `NOT NULL` with no default and not an identity is "loose" (`src/Migrate.roc`, `loose`, `loosened`).

| Where | PostgreSQL | SQLite |
| --- | --- | --- |
| The file | `ALTER TABLE "t" ALTER COLUMN "c" DROP NOT NULL`, after the constraint drops of that table | A rebuild of the table, with the column nullable in `CREATE TABLE "t_reify_new"` and its values copied |
| The snapshot | The column without `NOT NULL` | Same |
| `DropData` | `DROP COLUMN`, as before | As before |

The next plan sees a nullable kept column, so it writes nothing more for it. A column with a default or an identity keeps `NOT NULL`: an insert without it works already. A whole kept table is not changed: the app writes nothing into it. The `Dropped` warning text changed to say what `KeepData` does now: "DropData removes it and its data; KeepData keeps both, and makes a kept NOT NULL column with no default nullable, so that inserts without it work".

Effect on an existing project: a snapshot written by Phase 8 with a kept loose column now fails `Sql.check` with `Unplanned(["ALTER TABLE .. DROP NOT NULL"])` (or the SQLite rebuild) until a new file is planned. That is the fix arriving, not a false alarm (Q-9.m7).

#### F-9.m5 The new versions and checks

The sequence of `tests/migrate/main.roc` and `examples/e2e/Migrations.roc` has two more versions:

| Step | Change | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `0009_rename_tables` (`--rename-table users=members --rename-table posts=articles`) | A parent and its child renamed; the child's foreign keys, check and the parent's index follow | `RENAME TO` x2, `RENAME CONSTRAINT` x6, `ALTER INDEX .. RENAME TO`; 1 section | `RENAME TO` x2, `DROP INDEX`; `CREATE INDEX` in a 2nd section |
| `0010_keep_rank` (`KeepData`) | `members.rank` (`NOT NULL`, no default) leaves the schema | `ALTER COLUMN "rank" DROP NOT NULL` | Rebuild of `members` (the parent of `articles`, `ON DELETE RESTRICT`) |

| New check | Where |
| --- | --- |
| A plan without the renames warns `MaybeRenamedTable` for both pairs | expect, `tests/migrate/main.roc` |
| With the renames: `RENAME TO`, no `CREATE TABLE` or `DROP TABLE`, no warning, and the check passes | expect |
| `renaming_table` refuses unknown names, a table the schema keeps, and two renames of one table | expect |
| A table rename renames the column checks; a column rename after it uses the new table name | expect (table `ones` to `twos`, an `I8` column) |
| `KeepData`: `DROP NOT NULL`, the snapshot nullable, the check passes with `members.rank` pending; `DropData`: `DROP COLUMN` | expect |
| A kept nullable column gets no statement | expect |
| The Phase 8 expect "KeepData: the dropped column stays in the snapshot" now wants `"title" TEXT, ` (nullable) | changed expect |
| `--rename-table`, `--rename`, `--drop` parsed; a missing or malformed value refused | 5 expects, `examples/migrate.roc` |
| v9: the renamed tables keep their rows; the foreign key follows the renamed parent (a delete is refused, `RESTRICT`) | e2e, each engine |
| v10: a row without the kept column is written; the rows stay | e2e, each engine |
| `verify!` after a `KeepData` step: only the kept columns, as `ExtraColumn` | e2e, each step (was "no drift"; Q-9.m6) |

Mutants (each run against its tests with a time limit, then reverted):

| Mutant | Caught by |
| --- | --- |
| `loose` is always false (no R47) | 2 expects, the golden file; e2e basic-cli: 4 checks fail ("v10: a row without the kept NOT NULL column is written": `Err(Server(NotNull))`) |
| A table rename does not move `REFERENCES` in other tables | 1 expect, the golden file |
| No `MaybeRenamedTable` warning | 1 expect |
| PostgreSQL: only `RENAME TO`, no constraint and index renames | the golden file |
| PostgreSQL: no column check rename | 1 expect |

#### F-9.m6 An empty migration file never gets a history row (Phase 8 bug)

Found by the R47 mutant: with no `DROP NOT NULL`, the plan of `0010_keep_rank` had no statement, and the e2e app still applied the file. `Migrate.parse` gives such a file 0 sections; `migrate!` runs no section, so it writes no history row (`ran` is `[]`). On the next run, `Migrate.decide` saw a file with no row before an applied file and returned `OutOfOrder`: every later `migrate!` failed. A file with no section comes from a hand-written file of comments only, or from the tool, which writes both dialects' files when only one plan has statements.

Fix (`src/Migrate.roc`, `decide`): a file with no row and no section is no action and is never out of order. It still gets no history row (Q-9.m9). New expect: `decide([row("b", 1, 1)], [file("a", 0, []), file("b", 1, [])])` is `Ok({ actions: [], ahead: [] })`; it fails with the fix reverted.

#### F-9.m7 Build cost

`src/Migrate.roc` is not reachable from a statement's `ready()` (its header says so): the plan runs in the tool and in the snapshot check, the runner in `conn.migrate!`. No budget program calls them, so the new code does not enter the budget's programs. The rules of 08 §7 and 13 F-6.11 apply to run-time statement code; the new functions are plan code. Budget in M.4.

### M.4 Budget

`scripts/build_budget.sh`, 2026-11-25 05:56 to 05:59 UTC, one build at a time, just after `all_tests.sh` (load 5.4 to 7.3; 9.4 over 15 minutes, from other sessions). Two builds were over their limits. The cause is load, not this change:

| Build | Time (s) | Limit | Load | Plugin part, §4 (s) | Binary (bytes) |
| --- | ---: | --- | ---: | ---: | --- |
| static_speed | 21.7 | 30 s | 7.31 | 15.3 | 1,410,696 (same) |
| dynamic_speed | 159.5 | 150 s | 5.82 | 110.7 | 3,882,808 (same) |
| dynamic_dev | 19.0 | 15 s | 5.73 | 12.6 | 4,663,632 (4,663,600) |
| runtime_one | 18.1 | 30 s | 5.39 | 9.9 | 1,033,560 (same) |

| Evidence | Result |
| --- | --- |
| IR of the 100-query dynamic program (`.tmp/p7/irc.sh`, log `.tmp/irc_m9.log`) | The same as the plugin part, to the instruction and the function hashes: 187,599 pre-LLVM, largest function 15,704; 414,493 after `alwaysinline`, largest 29,804 |
| `runtime_one`, which no migration code reaches, also went from 9.9 s to 18.1 s | All four builds were slower by the same factor |
| `dynamic_dev`, alternating with a worktree of `09ab924` (before this section), 06:00 to 06:02 UTC | `09ab924`: 19.5 s (load 8.2), 18.4 s (10.7). This change: 19.8 s (8.1), 18.9 s (12.0). The same within the spread |

So the limits hold for the same program at a lower load (§4: 110.7 s and 12.6 s). A clean budget run needs a quiet machine; this agent could not get one (the load did not go below 5).

### M.5 Open questions (decided provisionally)

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| Q-9.m1 | Which name does `Plan.renaming(table, ..)` take when the table is also renamed? | The new name (the schema's); table renames first, in the API and in the tool | The column rename then reads like the schema; one order, no guess |
| Q-9.m2 | SQLite cannot rename a constraint: after `RENAME TO`, the live DDL keeps `CONSTRAINT "posts_author_fkey"` while the snapshot says `articles_author_fkey` | Accept | SQLite addresses no constraint by name; `verify!` compares keys by columns; the next rebuild of the table writes the snapshot's names |
| Q-9.m3 | Which constraint and index names follow a table rename? | Those that start with `<from>_` and whose `<to>_` form the schema has; on PostgreSQL also `<from>_pkey` and `<from>_<c>_check`. Other names are dropped and added | These are the names the package derives; a person's own name that does not start with the table name stays |
| Q-9.m4 | `MaybeRenamedTable` criterion | The same column names and types, in order | A stricter test (constraints too) misses a rename with a changed key; a looser one warns on unrelated tables |
| Q-9.m5 | A separate warning when R47 writes `DROP NOT NULL`? | No; the `Dropped` text says it | One warning per dropped column is enough to review |
| Q-9.m6 | `verify!` reports a kept column as `ExtraColumn` | Unchanged (05 §9.6); the e2e app expects exactly the kept ones | A kept column is in the database and not in the schema; hiding it needs the snapshot at run time |
| Q-9.m7 | A Phase 8 snapshot with a kept loose column now fails `Sql.check` | Accept; the fix is one more planned file | Pre-release; the failure names the statement |
| Q-9.m8 | The tool's `plan` options | Strict: each `--rename` and `--rename-table` takes one value; an unknown word is an error | The Phase 8 parser took every other word as a rename; a typo became a rename error later |
| Q-9.m9 | An empty file (F-9.m6) | No action and no history row; never `OutOfOrder` | Writing a row needs a transaction for nothing; the file's checksum is not checked, but a file with no statement changes nothing in the database |

### M.6 New work found

- Index renames on SQLite are a drop and a create: on a large table this rebuilds the index. SQLite has no `ALTER INDEX .. RENAME`; a rename by `sqlite_schema` edit is unsafe. Leave it.
- A two-dialect plan writes a file for a dialect whose plan is empty (the tool writes both when one is not empty). See F-9.m6.
- 05 §9.3 to be updated: the R46 and R47 rows are built (this section), as the design agent did for earlier phases.

## Budget at the end of Phase 9

Rerun on 2026-11-25 06:26 to 06:28 UTC by `scripts/build_budget.sh`, after the over-limit run of the migration items (load 5.4 to 7.3). Within the limits of 05 §14.3.

| Build | Time (s) | Limit (s) | Load |
|---|---|---|---|
| static_speed | 15.4 | 30 | 4.69 |
| dynamic_speed | 112.0 | 150 | 5.47 |
| dynamic_dev | 13.1 | 15 | 8.62 |
| runtime_one | 11.3 | 30 | 7.99 |
