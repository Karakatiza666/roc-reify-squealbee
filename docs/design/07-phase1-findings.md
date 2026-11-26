# Phase 1 findings

Date: 2026-11-19. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (the private server of `scripts/pg15_local.sh`), SQLite 3.37.2 built from the pinned amalgamation without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 1 (05 §15: "`Ast`, `Dialect.Spec`, `Pieces`, the default `Compiler`, both dialects, null lowering, finishing and the plan, from hand-built ASTs; every rule of §5.5") built, where 05 was incomplete or wrong, and the smallest faithful choice made in each case. As with 06, 05 stays the design; these entries are inputs to its next revision.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| Rendered SQL runs on both engines | **Pass.** 62 checks on PostgreSQL 15.18, 63 on SQLite 3.37.2 (no JSON1), 63 on SQLite 3.46.1, 0 failed (`scripts/ci_local.sh`, all four steps `ok`) |
| The polarity tests of §5.4 pass on both | **Pass.** 26 cases (the 23 of g6 plus three `CASE` cases) × 3 engines = 78 checks, all agree with plain Roc |
| Revert check: every null-safe form rendered as `=` | **Caught.** 20 of the 26 cases fail on each engine, 60 of 78 checks (`tests/polarity_mutant.sh postgres sqlite system sqlite .tmp/sqlite-3.37.2/libsqlite3.so.0`). The six that survive render `=` already (`c01`, `c07`, `c12`, `cap_eq`) or compare in a positive context where `NULL` and `false` both drop the row (`cap_opt_eq_one`, `k1`). The g6 probe's mutant failed 52 of 69 |
| Every rule of §5.5: a golden test and an engine execution | **Pass**, table in §3 |
| Build budget still holds | **Pass** (§4); but the package's renderer, compiled into a binary, costs about 150 s under `--opt=speed` (F-1.13) |

How it runs: `tests/differential/main.roc` (an app over `src/internal.roc`) holds the cases as hand-built ASTs. The polarity cases evaluate each predicate in plain Roc on the 18 rows of the fixture; the rule cases state the rows Roc means. The program renders each case for each target through `Sql.from_ast` at a database type (`Postgres.Plain`, `Sqlite.Plain`, or test dialect types with a test plugin, and `Sqlite.Json1`'s capability) and prints one JSON line per case and target. `scripts/all_tests.sh` checks that output against `tests/expected/differential.jsonl`, and the engine jobs run `tests/differential.py` over that golden file, so they need no compiler. Its `expect`s hold the golden SQL of every rule.

## 2. Findings

### F-1.1 The renderer's hooks receive the finished renderer, not the `Compiler` (05 §7.1)

05 §7.1 types each hook as `Compiler, Ast.X -> Try(Pieces, RenderError)`. The default renderer cannot work from the `Compiler` alone: it needs the spec's facts (`quote_ident`, `literal`, `typed_placeholder`, `null_safe_eq`), the capabilities of the config (§4.5, and `json1` below) and the plugins' node renderers. The hooks receive `Dialect.Renderer` instead: `{ spec, capabilities, nodes }`, whose methods `r.expr(e)`, `r.stmt(s)`, `r.ident(n)`, `r.literal(l)`, `r.supports(cap)` dispatch through `r.spec.compiler`, so open recursion works as 05 intends: an override handles its nodes and calls `(Dialect.standard.expr)(r, e)` for the rest, and nested nodes come back to the override. `Compiler` stays a plain record of five hooks (`stmt`, `expr`, `source`, `sql_type`, `ddl`). 05's own wording, "an override receives the finished renderer", is what this does. (`has` is a reserved word, hence `supports`.)

### F-1.2 The default compiler is in `Dialect`, and `Render` is internal (05 §12)

05 §12 puts the default `Compiler` in the internal `Render.roc` and requires `Postgres` and `Sqlite` to use only the public API. Both cannot hold: the dialects need the default compiler to build their spec. And `Pieces` is opaque (§7.2): only the module that defines it can make a placeholder. So `Dialect.roc` holds `Pieces`, the default compiler (`Dialect.standard`, its helpers private to the module) and `Pieces.finish`; `src/Render.roc` (internal) holds the pipeline (`Render.finished`: transforms, null lowering, the row-shape split, rendering, finishing, the `max_params` check) and null lowering. A plugin's node renderer receives its arguments as `Pieces` and cannot make a placeholder, as §7.2 wants.

### F-1.3 `Pieces` makes the byte-1 refusal unnecessary (05 §4.6)

05 §4.6 refuses a literal or identifier containing byte 1, because the prototype marks slots with byte 1 in text. `Pieces` keeps a placeholder as its own element, so no text is ever scanned for marks and byte 1 is harmless. Refused instead: byte 0 in a text literal or identifier (neither engine keeps it), an empty identifier, an integer literal outside 64 bits, and a NaN or infinite float.

### F-1.4 A render error is a value; the compile-time refusal of `json1` arrives with `ready()` (03 P1)

03 P1 says a list parameter without `json1` is "a compile error that names the capability". Phase 1 renders hand-built ASTs, and a `Prepared` keeps its error inside (`Try(Payload, Sql.Error)`, 05 §4.6), so the refusal is a value: `Err(Unsupported("a list bound as one parameter (`IN` over a captured list) needs the capability `json1`, which this sqlite database type does not declare"))`. It becomes a compile error when Phase 2's `ready()`, which runs the same `Render.finished` inside the translator, turns a render error into `refuse_at` with that message. No type enforces it (the capability is read from the config, as every capability check of the renderer is), so **the must-not-compile harness gains no case in Phase 1**; Phase 2 should add `json1` (and the other render refusals) there.

How `json1` is declared: `Sqlite.json1` is a plugin with no fields but its capability, and `Sqlite.Json1` is a dialect type whose config has it: `Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))`. An application with other plugins writes `Sqlite.config([Sqlite.json1, ..])`. On PostgreSQL a list parameter is `(x = ANY($1::BIGINT[]))` with no capability; on SQLite with `json1`, `(x IN (SELECT value FROM json_each(?1)))`; the plan entry has the type `ArrayOf(item)` either way. On the plain 3.37.2 build, the `json1` cases fail with `no such table: json_each`, which the runner checks, so the capability is shown to be needed.

### F-1.5 The CI's SQLite 3.37.2 is now a plain build (03 P1, 06 F-0.1)

`scripts/sqlite_3372.sh` no longer passes `ENABLE_JSON1` and `MAX_VARIABLE_NUMBER=250000`. `tests/smoke.py` checks, at 3.37.2, that `json_each`, `?32767` and `RIGHT JOIN` are missing and `?32766` works; from 3.38 it checks that `json_each` works. `Sqlite.spec.adapter.max_params` is 32,766, and `Render.finished` refuses a step with more placeholders (`TooManyParams`). PostgreSQL's 65,535 is still unverified (05 §19.2).

### F-1.6 AST additions (05 §5.2)

All of 05 §5.2's additions are in `Ast.roc`: `Expr.Keyword`, `Source.Ext({ node, alias })`, `Ddl.Ext`, `Cte.materialized`, typed `Select.locks`, `Insert.rows`. Also needed, and added:

| Addition | Why |
| --- | --- |
| `Insert.alias` | `ON CONFLICT .. DO UPDATE` refers to the target row; `INSERT INTO "w" AS "t1"` runs on both engines, 3.37.2 included |
| `Delete.using` | The rule "a joined delete renders `DELETE .. WHERE EXISTS`" needs the joined source in the AST |
| `Update.from` | `UPDATE .. FROM`, which the walker of §7.3 must visit; SQLite has it from 3.33 |
| `Ast.Compound` as a named record | Shared by the renderer and null lowering |
| `Ast.select` | An empty `SELECT` to update: `{ ..Ast.select, outputs: [..] }` |
| `Ast.Scope`, `map_selects`, `map_children`, `map_window` | The package-supplied walker (below) |

`Source.Ext` has no `row : Code.Ty` yet: nothing reads it before `Sql.from_fn` (Phase 9), and a `Code.Ty` in the AST would be the first non-SQL value in it.

### F-1.7 The walker is a module function, not a `TransformContext` field (05 §7.3)

`Ast.map_selects(stmt, |scope, select| ..)` visits every `SELECT` of a statement: CTE bodies, set-operation arms, derived tables, subqueries in any expression, `INSERT .. SELECT`, `UPDATE .. FROM`, `DELETE .. USING`, and `Ext` arguments; inner statements first. `scope.ctes` lists the CTE names in scope, with SQL's rule: a CTE's body sees the CTEs before it and, only when recursive, itself; so `WITH users AS (SELECT .. FROM users)` filters the inner read (the table) and not the outer one (the CTE) (`expect`s in `Ast.roc`). Because the package supplies it, a transform calls it directly; `TransformContext` is `{ dialect : Str }` until `Sql.schema` gives it the table shapes (Phase 3).

### F-1.8 The plugin record of Phase 1 (05 §7.3, §7.6)

`Dialect.Plugin` gains `nodes` and `transforms`; `functions` and `types` wait for the translator. `Dialect.plugin(name, capability)` makes an empty plugin to update, so a plugin written now keeps compiling as fields are added; the examples and the harness cases use it (`plugin_conflict.expected` moved from line 20 to 21 with the added import). A node is keyed by its owning plugin's name (`ExtNode.plugin`), so 05 §7.6's "two plugins render one `Ext` node on one dialect" cannot happen and has no check.

### F-1.9 Null lowering: positions 05 does not list

05 §5.4's table covers queries. The pass also had to place: `CHECK` constraints start at **Neg**, because a `CHECK` passes unless its test is `FALSE` (the mirror of `WHERE`); a partial index's `WHERE` and `ON CONFLICT .. DO UPDATE .. WHERE` start at Pos; `SET` values, `RETURNING`, `VALUES` cells, `LIMIT`, `OFFSET`, window partitions and frame bounds, defaults and generated columns are Exact. The `CHECK` placement is reasoned, not engine-tested (DDL is Phase 3).

### F-1.10 How some §5.5 rules were made concrete

| Rule | Choice |
| --- | --- |
| Wrap nested compounds and arms with `ORDER BY`/`LIMIT` | Also an arm with `OFFSET` or its own `WITH`. The wrapper is `SELECT * FROM (..) AS "arm"`. The renderer does not know when a compound is a recursive CTE's body, where a wrapped arm would hide the recursive reference; such arms have none of these clauses, so they are not wrapped, but nothing checks it |
| `ORDER BY` of a compound | A key must be `Column` with an empty `source` (an output name); anything else is `Invalid` |
| `RETURNING` unqualified | Columns whose source is the written table's alias or name lose the qualifier; other sources (`excluded`, a `FROM` source) keep it |
| `INSERT .. SELECT .. ON CONFLICT` | `WHERE TRUE` (`WHERE 1` on SQLite) when the query has no `WHERE`; a set operation is wrapped in `SELECT * FROM (..) AS "src" WHERE TRUE` |
| `SUM`, `AVG` | Applied to any `Aggregate` named `sum` or `avg`. **The `BIGINT` cast is wrong for a float sum**; the AST has no result type, so Phase 2's translator must not emit `sum` for floats as is (a cast node around a plain call, or a result type on `Aggregate`) |
| `NOT IN` over a possibly-null set | Every `Not(InQuery)` renders `NOT EXISTS (SELECT 1 FROM (q) AS "nin" WHERE "nin"."col" <null-safe> v)`. The positive `v IN (q)` with a nullable `v` and the PostgreSQL `= ANY` and SQLite `json_each` list forms under `NOT` have the same three-valued problem; they are the translator's to lower (Phase 2) and are not tested here |
| `ORDER BY` a parameter | Also a literal: an integer literal there is a column position |
| An alias over 63 bytes | Every identifier on PostgreSQL (`Postgres.quote_ident`); SQLite does not truncate, so it allows them |
| Identity on SQLite | The `Sqlite` compiler's `ddl` override rewrites the column to exactly `INTEGER PRIMARY KEY`, drops the matching table `PRIMARY KEY`, refuses an identity that is not the whole key, and appends `STRICT` (05 §8.1) |
| `OFFSET` alone on SQLite | The `Sqlite` compiler's `stmt` override adds `LIMIT -1`, for a `SELECT` and a set operation |
| Absent `?:` fields on SQLite | `Render.shapes`: one insert per distinct set of absent columns, in order of first appearance; a shape with no column left is `DEFAULT VALUES`, one row per step. With `RETURNING`, the rows come back in step order, not input order (Phase 5 must decide whether that matters) |
| The `I64` check of a run-time limit | `Bind.limit : U64 -> Try(Dialect.Param, Str)` (internal `src/Bind.roc`), the one binding rule of §5.5; the runner of Phase 4 calls it |
| `jsonb_exists` instead of `?` | A `Call` or `Aggregate` name must be letters, digits, `_` and `.`; `?` is refused with a message pointing at `jsonb_exists` |
| Capabilities checked by the renderer | `DISTINCT ON` (`distinct_on`), row locks (`row_locks`), `RETURNING` (`returning`), CTE materialisation hints (`cte_hints`, which neither dialect declares yet), list parameters on SQLite (`json1`). Joins are not gated: `RIGHT`/`FULL JOIN` on SQLite 3.37 is the translator's to refuse |

### F-1.11 `Sql.from_ast` is public

A `Prepared` is opaque, so the function that builds one from an AST has to be in `Sql`. `Sql.from_ast(stmt, read)` is what `ready()` will call last; it reads the dialect from the type (`D.sql_config({})`, at run time here, which 05 §14.2 listed as unverified for `Dynamic.rendered`: it works) and stores `Code.Bound.of(Box.box(Try(payload)))` with `pre: []`. It is also the escape hatch for a statement the builders cannot express, documented as such; it is not more powerful than `Sql.Unchecked.query` of 05 §3.13.

### F-1.12 Smaller points

- `Spec` has the fields Phase 1 reads, plus `adapter` without `begin` (it needs the transaction `Options` of Phase 7). `classify`, `introspection` and `on_connect` arrive with the runner (Phases 4 and 8).
- `Sql.Error` and `Dialect.RenderError` derive `is_eq`, so tests compare them.
- `expect` is a reserved word, so a record field cannot be named `expect` (the case field is `want`).
- The engine runner loads one SQLite library per process: `ctypes` returns the already loaded library for a second `libsqlite3.so.0` with the same soname, so a test that loads two in one process silently runs the first twice.
- Facts the rules rest on, run again on this machine without the renderer's fix: `A UNION B INTERSECT C` gives `1, 2, 3` on PostgreSQL and `2, 3` on SQLite; a parenthesised arm, `INSERT .. SELECT .. FROM p ON CONFLICT` without `WHERE`, and `OFFSET` alone are syntax errors on SQLite 3.37.2 and 3.46.1; `NOT (x IN (SELECT team ..))` with a `NULL` team returns no row on all three; a recursive CTE seeded with an untyped `0` fails on PostgreSQL (`column 1 has type integer in non-recursive term but type bigint overall`); `sum` of no rows is `NULL` on all three.
- The rule cases' expected rows are written by hand (the Roc meaning of each statement); only the polarity cases compute theirs by evaluating Roc functions, as 05 §13.1 describes for the translator-backed suite of Phase 2.
- The polarity mutant is a script (`tests/polarity_mutant.sh`), not part of CI: it patches a copy of the package under `.tmp/mutant/` and exits 1 if the mutant survives.

## 3. The rules of §5.5: golden tests and engine runs

"Golden" counts the `expect`s that compare rendered text (in `src/Postgres.roc`, `src/Sqlite.roc`, `src/Bind.roc`, `tests/differential/main.roc`); every case is also a line of the golden file `tests/expected/differential.jsonl`, per target. "Engine" counts the cases run on each engine (PostgreSQL 15.18 / SQLite 3.37.2 / SQLite 3.46.1); "+ r" is a case that checks the refusal.

| Rule (05 §5.5) | Case rule id | Golden `expect`s | Engine runs (pg / 3.37.2 / 3.46.1) |
| --- | --- | --- | --- |
| Wrap every nested compound | `wrap_nested_compound` | 1 | 2 / 2 / 2 |
| Wrap an arm with its own `ORDER BY` or `LIMIT` | `wrap_arm_order_limit` | 1 | 1 / 1 / 1 |
| `ORDER BY` on a compound: output names only | `compound_order_by_names` | 2 | 1 + r / 1 + r / 1 + r |
| `RETURNING` unqualified | `returning_unqualified` | 1 | 1 / 1 / 1 |
| `INSERT .. SELECT .. ON CONFLICT` emits `WHERE TRUE` | `insert_select_where_true` | 2 | 1 / 1 / 1 |
| Joined delete as `WHERE EXISTS` | `joined_delete_exists` | 1 | 1 / 1 / 1 |
| `DO UPDATE` names a conflict target | `do_update_target` | 2 | 1 + r / 1 + r / 1 + r |
| Absent `?:` fields: `DEFAULT`, or one step per shape | `absent_fields_default` | 3 | 1 / 1 / 1 |
| Identity: `INTEGER PRIMARY KEY` / `GENERATED BY DEFAULT AS IDENTITY` | `identity_column` | 2 | 1 / 1 / 1 |
| Integer literal in an output typed | `typed_output_literal` | 2 | 1 / 1 / 1 |
| `SUM` and `AVG` casts | `sum_avg_casts` | 2 | 2 / 2 / 2 |
| `And` and `Or` flat | `flat_and_or` | 1 | 1 / 1 / 1 |
| `NOT IN` as `NOT EXISTS` | `not_in_not_exists` | 1 | 1 / 1 / 1 |
| `OFFSET` alone: `LIMIT -1` on SQLite | `offset_limit_minus_one` | 3 | 1 / 1 / 1 |
| Run-time limit checked against `I64` max | `limit_i64_check` | 3 (`Bind`) | 1 / 1 / 1 |
| No `ORDER BY` a parameter | `order_by_no_param` | 1 | 1 + r / 1 + r / 1 + r |
| Alias over 63 bytes refused | `alias_max_63` | 3 | 1 + r / 2 / 2 |
| PostgreSQL slot typed: `$1::BIGINT` | `typed_placeholder` | 4 | 1 / 1 / 1 |
| `jsonb_exists`, not `?` | `jsonb_exists_not_question` | 3 | 1 + r / r / r |
| Polarity (§5.4) | `polarity` | 10 (`Render`) + 3 | 26 / 26 / 26 |
| Identifier quoting | `identifier_quoting` | 2 | 1 / 1 / 1 |
| Placeholder numbering per dialect | `placeholder_numbering` | 4 | 1 / 1 / 1 |
| Literal rendering | `literals` | 4 | 1 / 1 / 1 |
| List parameter, `json1` and its refusal | `json1_list_param` | 6 | 2 / 2 must fail + r / 2 + r |
| Extras from a transform | `extras` | 2 | 1 / 1 / 1 |
| A plugin's `Ext` node | `ext_node` | 1 | 1 / 1 + r / 1 + r |
| Also: empty `IN` list, window function, keyword | `in_list_empty`, `window`, `keyword` | | 1 each |

## 4. Build budget

`scripts/build_budget.sh` at the end of Phase 1 (cold, one build at a time, each capped at 16 GB; load average 5.7 to 6.3):

| Build | Limit | Phase 1 (19:00 UTC) | Phase 0 run 2 (06) |
| --- | --- | --- | --- |
| 400 static queries, `--opt=speed` | 30 s, 4 GB | 7.06 s, 0.84 GB | 6.31 s, 0.82 GB |
| 400 dynamic queries, `--opt=speed` | 150 s, 4 GB | 83.3 s, 1.64 GB | 79.7 s, 1.63 GB |
| 400 dynamic queries, `--opt=dev` | 15 s, 8 GB | 6.31 s, 1.00 GB | 6.44 s, 1.02 GB |

Within the limits. These programs are still generated for the prototype (06 F-0.7), so they do not measure the package's renderer; the next finding does.

### F-1.13 The package's renderer, compiled into a binary, costs about 150 s of LLVM (affects 05 §14, 03 Q2, Phase 6)

**Resolved (2026-11-21), see `08-renderer-build-cost.md`.** The renderer was not the cause: derived `==` on AST values and higher-order recursion in null lowering were. After the fix the one-statement app builds in 8.9 s / 441 MB (cold, `--opt=speed`). The analysis below is kept as it was written.

Measured once each, cold, capped, load about 6 (not part of the budget script):

| Program | `--opt=speed` | `--opt=dev` |
| --- | --- | --- |
| A 20-line app (scratch, under `.tmp/p1/one/`, not kept in the repository): one hand-built statement rendered at run time through `Sql.from_ast` for `Postgres.Plain` | **150.5 s, 2.75 GB peak RSS**, 9.5 MB binary | 1.4 s, 0.55 GB |
| `tests/differential/main.roc` (all cases, five database types) | 156.5 s, 2.75 GB, 11 MB | |
| The one-statement program with `--specialize=no` (boxy lowering) | **killed at the 600 s time limit** (peak 0.34 GB at that point) | |

`--timings` of the differential build: LLVM optimisation and emission 142.6 s of the 150; the passes are spread (InstCombine 16 s, instruction selection 14 s, loop rotation 9 s, register allocation 8 s, SimplifyCFG 7 s, SROA 6 s, MemCpyOpt 4 s), so this is the amount of code, not one superlinear pass as in 04. The cost is fixed (one statement or sixty), and it comes from the renderer, null lowering and the pipeline being reachable at run time. 05 §14.2 measured the prototype's run-time pipeline at about 20 s; the package's renderer is complete (every node, DDL, `Pieces`, the plugin hooks, a record of hooks with open recursion) and costs about seven times that.

What it means:
- **Static statements (Phase 2) are unaffected only if `ready()` runs the renderer at compile time and nothing reaches it at run time.** The static budget program must be switched to the package as soon as the translator exists, and a static program that keeps the renderer in its binary must fail the budget, not just be slow.
- **Dynamic statements (Phase 6) render at run time**, so every optimised build that uses one pays this, before the per-query cost: 150 s is already the whole of the dynamic budget's limit. 03 Q2 accepted "about 20 s"; this is the number to put to the user again, with the options of 05 §18 Q2 (a separate module for dynamic statements, so only apps that use them pay), and work on the renderer's size (fewer hook indirections, one `match` per node kind) measured with `bt/ir.sh`-style IR counts.
- Not isolated further in Phase 1: which part (the hook record and its lambda sets, the `Pieces` list concatenations, the DDL renderer, the dialect overrides) dominates.
