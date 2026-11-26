# Phase 2 findings

Date: 2026-11-22. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Engines: PostgreSQL 15.18 (the private server of `scripts/pg15_local.sh`), SQLite 3.37.2 built from the pinned amalgamation without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 2 (05 §15: "`Translate`, `Builtins`, the statement states of §4.3; reads: filter, select, order, limit, joins, aggregates, windows, subqueries, CTEs, set operations; alias renumbering and refusals") built, where 05 was incomplete or wrong, and the smallest faithful choice made in each case. As with 06 and 07, 05 stays the design; these entries are inputs to its next revision. Entries marked **Open question** were the user's to decide; all six are now decided (03, "Decisions on Phase 2", R1 to R6), and §7 records what the decisions changed.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| Golden tests: the expected SQL per dialect | **Pass.** 101 translated cases rendered for each of their targets (201 lines: 101 PostgreSQL, 93 SQLite, 5 SQLite with `json1`, 2 SQLite 3.39+) in `tests/expected/differential.jsonl`, which `scripts/all_tests.sh` diffs against a fresh run. Three `expect`s pin a statement's text and inputs |
| Refactor tests: equivalent Roc spellings give the same SQL | **Pass.** 9 `expect`s in `tests/differential/Translated.roc`, on both dialects: `a > b` and `b < a`; a named function and the inline lambda; `!=` and `!(==)`; two `filter`s and one with `and`; a local definition and its value written out; `?? d` and its `match`; `if c Bool.False else Bool.True` and `!c`; record fields in either order; a pair pattern and `.0`/`.1`. A deliberately false `expect` fails, so they run |
| Must-not-compile tests, with good messages (05 §10) | **Pass.** 7 new cases, each with a control: an unmapped builtin (`//`), `json1` missing on SQLite, `right_join` on SQLite, a filter over a window function, an outer join of a table with no required column, a captured `List(F64)`, `ORDER BY` a captured value. The harness runs 29 cases, 0 failed. The messages are in §3 |
| Differential suite: every mapped builtin and every Phase 2 feature, against plain Roc | **Pass.** PostgreSQL 15.18: 163 checks; SQLite 3.37.2 (no JSON1): 163; SQLite 3.46.1: 163; 0 failed (`scripts/ci_local.sh`, all four steps `ok`). Of these, 101 on PostgreSQL and 100 on each SQLite are translated cases (the rest are Phase 1's). Corrupting one value in the first expected row of every translated case failed every translated SQLite check that has rows (96 of 96, measured before the three width cases were added), so the comparison has teeth |
| `scripts/all_tests.sh` and the engine jobs | **Pass** (`scripts/capped.sh 16G .. bash scripts/all_tests.sh`; `scripts/ci_local.sh`) |
| Build budget holds; the renderer is absent from a static binary | **Pass**, §4. The static program now uses the package: 8.3 s (limit 30 s). The one-statement run-time app is in the budget: 8.5 s (limit 30 s). The static binary holds none of the renderer's or translator's message texts; the run-time app's binary does |

How the translated cases run: each query in `tests/differential/Translated.roc` is written once, generic over the dialect (`Sql.Prepared(Sql.Db(d, c), out) where [d.Sql.Dialect]` by inference), and rendered at each target by a helper whose annotation fixes the database type (`pg`, `lite`, `lite_json`, `lite_new`). Where plain Roc can run a lambda, it is a named function used both in the query and in the expected rows, so the SQL is compared with the meaning of the same code; where it cannot (a table's `rows()`, a window function), plain Roc computes the expected rows over the fixture lists. The expected rows are JSON objects from `Encoding.Json`; `tests/differential.py` orders their fields by name, as the translator orders output columns, and compares numbers by value. The fixture `roc` adds absent values, an empty string, Unicode, a value of 10^12, negatives, duplicate names, a team with no people and people whose team has no row.

| Feature | Cases (each on PostgreSQL and SQLite unless noted) |
| --- | --- |
| Builtins | comparisons and arithmetic on `I64`, `I32`, `U8`, `U64`, `F64`, `F32` (compare), `Dec` (PostgreSQL); `to_f64`; `Str.concat` and interpolation; `starts_with` and `ends_with` (empty, Unicode, longer than the string); `count_utf8_bytes`; `Str.is_empty`; `Bool.not`; `==` and `!=` on `Str`, `I64`, `Bool` |
| Nullable values | `?:` columns, captured `Try`, `??`, `is_ok`, `is_err`, `map_ok`, `match`, `if` (value and negation), `Sql.null` |
| Lists | captured `List(I64)` and `List(Str)` (`= ANY` / `json_each`), under `!`, empty; literal lists |
| Order, limit | `order_by` (two keys, a nullable key either way), `limit`, `offset`, `offset` alone, `distinct` |
| Joins | inner, left, left filtered on absence, right and full (SQLite 3.39+), cross, self, three tables |
| Aggregates | `group_by` on a nullable key and on a record key; `len`, `sum`, `max_of`, `min_of`, `avg_of`, `count_distinct`, `keep_if` as `FILTER`, `any`; `HAVING`; `totals`, also over no rows; an ordered aggregate |
| Windows | `rank`, `dense_rank`, `row_number`, `lag`, `lead`, `count_over`, `sum_over`; `ROWS`, `RANGE`, `GROUPS` frames, `EXCLUDE TIES` |
| Subqueries | `EXISTS`, `NOT EXISTS`, scalar `count`/`sum`/`max_of`, `contains` over a query (nullable too), `where_in` (nullable too), nested correlated, a nested chain renumbered, a derived table |
| CTEs | one CTE joined, two CTEs, a recursive CTE |
| Set operations | `union_all`, `union`, `intersect`, `except`, a nested compound, `order_by` and `limit` on a compound, an arm with its own `limit` |
| Polarity (05 §5.4) | the 26 cases of Phase 1, now from Roc lambdas |

## 2. Findings

### F-2.1 How `ready()` refuses: `refuse_at` in the translator, a compile-time `crash` in `ready()` (05 §4.6, §10; F1)

Two mechanisms, both at compile time, both easy to move to F1's `refuse_or`:

- **The translator** (`Translate.lowered`) refuses with `code.refuse_at({ row, node }, why)` at the node that has no SQL form. The graph gives no source position (F2), so `locate` finds the first node of the lambda that is the refused primitive (`Prim(id)`) or field (`Field(name)`, `OptField`); the compiler maps it to the source, and the caret falls on the call (`p.score // 2`, `xs.contains(...)`). Report title: "translation refused".
- **The builders and the renderer** (a filter over a window function, an outer join without a presence test, a render error such as a missing `json1`) cannot point at a node: the error is about the chain. Each builder records the reason in the chain's state, and `ready()` (`Sql.ready_of`) calls `Render.finished` and turns any error into `crash "translation refused: <why>"`. As `Prepared` is a `Code.Bound` of a compile-time chain, the crash is a compile-time error ("compile time crash") whose caret covers the chain. This is what resolves 07 F-1.4: `json1` and the other render refusals are now must-not-compile cases.

**F1 migration**: two call sites, `Translate.lowered` (`refuse_at`) and `Sql.ready_of` (`crash`). With `refuse_or` both become `refuse_or(fallback, why)` and a dynamic fallback can be offered (05 §10).

**Decided** (03 R4): the "compile time crash" title for chain-level refusals is accepted until F1 lands.

### F-2.2 Builtins are keyed by `Code.prim`; `Dec` and the floats keep `is_gt` (05 §8.5, §12)

`Builtins.table` holds 113 entries (`{ prim : Code.PrimId, form : Builtins.Form }`); `Sql.intrinsics` adds 22 for the package's own functions (`Sql.null`, `max_of`, `min_of`, `avg_of`, `count_distinct`, `Table.rows`, the window functions and `Over` methods). The translator looks a primitive up by identity (`==` on `PrimId`, at compile time only); its message names the definition by owner and method (`` `Num.I64.div_trunc_by` has no SQL form ``).

reifying.md says `a > b` arrives as `is_lt(b, a)`. That holds for the integers but not for `Dec`, `F32` and `F64`, which arrive as `is_gt` and `is_gte`. The table therefore maps `is_gt`/`is_gte` of every numeric type (`Gt`, `Ge`, rendered swapped as `<` and `<=`).

Absent on purpose, with the reason in `Builtins.roc`'s header: division and remainder (division by zero differs: an error, `NULL`, a crash), `I128`/`U128`, `F32` arithmetic (Roc rounds each step to single precision), `Dec` multiplication (scale), the locale-dependent case functions, `Str` ordering (Roc has none).

The cut (`code_primitives = Sql.cut` on every `Code` the builders take) lets `Sql.max_of`, `avg_of` and the others have Roc bodies, so plain Roc can run the same aggregate lambda the translator reads (the differential cases depend on this), while they still arrive as primitives.

### F-2.3 The SUM and AVG casts move from the renderer to the translator (07 F-1.10 item)

07's renderer cast every `sum` to `BIGINT`, which is wrong for a float sum. **Decision (recorded here)**: the translator owns the casts, because it knows the Roc result type. `rows.map(f).sum()` becomes `COALESCE(CAST(SUM(x) AS T), 0)` where `T` is the SQL type of the Roc element type (`BIGINT`/`INTEGER` for the integers, `DOUBLE PRECISION`/`REAL` for `F64`, `NUMERIC` for `Dec`) and the zero is `0` or `0.0`; `Sql.avg_of` becomes `CAST(AVG(x) AS DOUBLE PRECISION)`; `Sql.sum_over` likewise. `Dialect.aggregate` now renders an aggregate as written. Phase 1's hand-built case `sum_avg` builds the same cast nodes, so its golden SQL is unchanged. Tested: `totals` (`fsum`, a float sum, and `top`), `totals_empty` (both sums are 0 over no rows), `frames`.

### F-2.4 `v IN (q)` and lists under `NOT` follow Roc's `contains` (07 F-1.10 item)

Roc's `List.contains` is true for `Err(Null)` in a list holding `Err(Null)`, never unknown. The translator therefore:
- renders `contains` over a query (`table.rows().map(f).contains(v)`) and `where_in` as `v IN (q)` only when both `v` and the query's value are required; otherwise as `EXISTS (SELECT .. WHERE <value> IS NOT DISTINCT FROM v)` (`IS` on SQLite). Under `NOT` this is `NOT EXISTS`, which is two-valued, so `!contains` keeps Roc's meaning too. Cases: `contains_nullable`, `where_in_nullable`, `not_exists`;
- binds a captured list (`= ANY($1)` on PostgreSQL, `IN (SELECT value FROM json_each(?1))` on SQLite) only when the element type is a required integer or `Str` and the tested value is required. Then neither side is ever `NULL`, so the forms are two-valued and `NOT` is exact. A nullable tested value is refused, not lowered. Cases: `captured_not_in`, `captured_empty_not`.

### F-2.5 RIGHT and FULL JOIN are gated by the type and by the config (07 F-1.10 item)

`Query.right_join` and `full_join` require the capability in the database type: `where` the caps are `{ right_join : {}, ..c }`. `Postgres.Caps` has `right_join` (and `Postgres.config` lists it, so `examples/database_types` prints it). For SQLite, `Sqlite.right_join` is a plugin with only that capability, for 3.39 and newer (`Sqlite.config([Sqlite.json1, Sqlite.right_join])`, caps `{ json1 : {}, right_join : {} }`). As every capability check does, the builder also checks the config at `ready()`, so a database type whose caps claim it without the plugin is refused. On `Sqlite.Db({})` the call is a type error. The message is a plain type mismatch, but it names `right_join: {}` (§3). The runner checks that on 3.37.2 the 3.39+ cases fail on the engine. **Decided** (03 R2): `right_join` is public API, in `Postgres.Caps` and as `Sqlite.right_join`; the code already matches.

### F-2.6 Where the API differs from 05 §3 and §4.3 (Open questions)

- **`Sql.with_cte(..).and_cte(..).then_from(..)`**. 05 §3.5 writes `.with_cte(..).from(..)` on the CTE builder, but a method of a type declared inside `Sql` cannot have the name of an item of `Sql` ("duplicate definition"; builds exit 2 on warnings). The least-committal rename was made. **Decided** (03 R1): these names are accepted; the code already matches.
- **`Sql.Build`** (the shared state of `Query` and `Selected`) is a public type alias of `Sql`, because the nominal builder types are backed by it. Nothing documents it as API.
- **Plain `Code`, not `Code.Binds`**, until Phase 4 fixes the bind format; `Prepared.inputs()` returns the captured values (`List(Code.Value)`). (Since 12 F-5.9, the clause and write positions are `Code.Binds(Code(..), Bind.Format)`, and a captured value whose type holds a column type of the package arrives there as `Encoded` bytes.)
- **Deferred**: `filter_with`, `select_with`, `Scope` and plugin functions inside lambdas (05 §7.6); `intersect_all`, `except_all`; reading rows (`Prepared` has no decoder until Phase 4, and `to_sql` works).
- **`order_by` on a nullable key** renders an explicit `NULLS FIRST` when ascending and `NULLS LAST` when descending, so both engines agree (by default PostgreSQL puts NULLs last ascending, and SQLite puts them first). Roc has no order on `Try`, so this is a choice. **Decided** (03 R3): this default stays, and the explicit placement API exists now (F-2.17).

### F-2.7 An outer-joined table needs a required column (05 §3.2)

`t.map_ok(..)` on the nullable side of an outer join needs a test for "the row is absent". The translator uses the first required, non-`Try` column of that table: `CASE WHEN NOT (t2.k IS NULL) THEN .. END`. A table whose row has no such column is refused ("a table whose row has no required column cannot be outer-joined: nothing tells an absent row from a row of NULLs"). A primary key would be the natural test; Phase 3's schema can supply it.

### F-2.8 Where a refusal is reported

A chain is usually evaluated at its definition, and the report points there, even if the definition is unused. Two exceptions:
- the outer join of F-2.7, and some other chains, are evaluated only where they are used, so the report points at the use (`q({}).to_sql()`), and an unused definition is not reported. The must-not-compile case uses its query.
- In a query that is generic over the dialect and has no annotation, a translator refusal appears as "compile time crash … in the module Builtin" with the reason, at the use site, and not as the located "translation refused". With an annotation (any concrete or generic `Sql.Prepared(..)` type), the refusal is located.

### F-2.9 A table read with `rows()` inside a lambda of a dialect-generic query must name its database

In `Sql.from(teams({})).filter(|t| people({}).rows().any(..))`, nothing ties `people({})`'s `db` to the outer query, so the reified lambda stays polymorphic ("cannot reify a polymorphic function"). An application names its tables' database anyway (`Sql.Table(Pg, ..)`), so this only hits generic code; the tests use handles of a fixed type (`people_sub : Sql.Table(Sub, ..)`). Mixing databases is not checked: a lambda may read a table of another database type. **Decided** (03 R6): `rows` is tied to the outer query's database, by a scope witness, which also removes the annotation burden (F-2.19).

### F-2.10 A compiler segfault on an inconsistent builder (worked around)

When `left_join` refused (no presence test) but left the row value unwrapped, the next lambda's type and the translator's value disagreed, and `roc check` crashed with SIGSEGV ("No compiler work was recorded"). The builder now always builds the row the type says and only records the reason, so the program gets the refusal of F-2.7. The original program no longer reproduces with the fixed package; nothing was filed.

### F-2.11 SQL spellings chosen for Roc's meaning

| Roc | PostgreSQL | SQLite |
| --- | --- | --- |
| `s.starts_with(p)` | `substr(s, 1, length(p)) = p` | same |
| `s.ends_with(p)` | `length(p) = 0 OR right(s, length(p)) = p` | `.. OR substr(s, -(length(p))) = p` (no `right`) |
| `s.count_utf8_bytes()` | `octet_length(s)` | `length(CAST(s AS BLOB))` (no `octet_length` before 3.43) |
| `x.to_f64()` | `CAST(x AS DOUBLE PRECISION)` | `CAST(x AS REAL)` |
| `-x` | `0 - x` | same |
| `rows.any(f)` in a group | `0 < count(*) FILTER (WHERE f)` | same |
| `Sql.count_over(w, o)` | `count(*) OVER (..)` | same; PostgreSQL rejects `count()` |
| `table.rows()…` as a value | a scalar subquery, aliases `s1`, `s2`, … | same |

`LIKE` is not used for `starts_with`: `%` and `_` in a captured prefix would be patterns, and PostgreSQL's `LIKE` depends on the collation.

### F-2.12 `Dec` on SQLite is only partly refused (05 §8)

05 §8 refuses `Dec` on SQLite by default, until the storage choices `Sqlite.DecText`, `DecScaled` and `DecReal` exist. Phase 2 refuses a captured `Dec` (a parameter: "a Dec parameter (choose Sqlite.DecText, DecScaled or DecReal) has no form on sqlite") and a `NUMERIC` type. It does not refuse a `Dec` literal or a `Dec` column read: Phase 1's golden `literals` case renders a `Dec` literal on SQLite, and Phase 4's decoder will refuse a `Dec` output without a storage choice. **Decided** (03 R5): refuse `Dec` on SQLite fully, now. Done (F-2.18); the paragraph above describes Phase 2 before the decision.

### F-2.13 Narrow integer overflow differs (05 §8 table)

SQL computes `I32`, `U8` and the others in 64 bits, where Roc crashes on overflow (`tiny + 100` with `tiny = 200`). 05 §8 accepts this: the value does not fit the result type, and Phase 4's decoder rejects it. The tests keep their values in range. `U64` above `I64` max cannot be stored at all.

### F-2.14 What a lambda may capture

A captured value is a parameter if its type is a scalar (`I64` and narrower, `U64` and narrower, `F64`, `F32`, `Dec`, `Bool`, `Str`), `List(U8)` (bytes), a `Try(scalar, [Null])` (a nullable parameter), or a `List` of integers or `Str` (F-2.4). A record read whole, or a list of anything else, is refused at the capture ("a captured list of F64 cannot be bound as one parameter; lists of integers and of `Str` can"). The fork inlines a block-local value computed from a capture (`n = args.len().to_i64_wrap()` inside `main!`) over the raw input, so the tests capture function parameters.

### F-2.15 Alias renumbering (05 §5.6)

A chain nested in another (`from_query`, `where_in`, a CTE body, a set-operation arm) is renumbered after it is built: `Translate.renumber` collects the aliases the nested statement defines and renames each, with its references, to the next free `tN` of the outer chain. The rename walk is first-order (an explicit list of renames, no function arguments). Subqueries from `rows()` use `s1`, `s2`, … by depth. Case `renumbered_where_in` nests a chain whose filter has its own correlated subquery.

### F-2.16 The test harness for translated statements

`Case.Tr` and `Case.R` (tests/differential/Case.roc), `tr_line` in `main.roc`, and `expect_objects` in the runner. The runner also has the target `sqlite+new` (JSON1 and `right_join`, 3.39+) and the fixture `roc`. One gotcha for future cases: `|n| { n }` is a block returning `n`, not a record; write `{ n: n }`.

## 3. The refusal messages (05 §10)

| Case | Title and caret | Reason as reported |
| --- | --- | --- |
| `refuse_unmapped_builtin` | translation refused, at `p.score // 2` | `` `Num.I64.div_trunc_by` has no SQL form `` |
| `refuse_float_list` | translation refused, at `.to_f64()` inside `xs.contains(..)` | a captured list of F64 cannot be bound as one parameter; lists of integers and of `Str` can |
| `refuse_json1` | compile time crash, the chain | translation refused: a list bound as one parameter (`IN` over a captured list) needs the capability `json1`, which this sqlite database type does not declare |
| `refuse_window_filter` | compile time crash, the chain | translation refused: a filter over a window function's result has no SQL form in the same query; read the query with `Sql.from_query` and filter that |
| `refuse_outer_join_no_required` | compile time crash, the use | translation refused: a table whose row has no required column cannot be outer-joined: nothing tells an absent row from a row of NULLs |
| `refuse_order_by_constant` | compile time crash, the chain | translation refused: ORDER BY a parameter or a literal sorts by a constant |
| `refuse_right_join_sqlite` | type mismatch, the chain | the found type names `right_join: {}`; the annotation says `Sql.Prepared(Lite, ..)` |

The type-level gates (window functions only inside `select_w`, since `Sql.rank` needs the `Win(row)` that only `select_w` provides; statements of one database on a connection of another) are type errors and need no translator.

## 4. Build budget

`scripts/build_budget.sh` at the end of Phase 2 (cold, one build at a time, each capped at 16 GB; load average 4.4 to 6.5):

| Build | Limit | Phase 2 | Phase 1 (07) |
| --- | --- | --- | --- |
| 400 static queries, `--opt=speed`, **now the package** | 30 s, 4 GB | **8.3 s**, 1.14 GB, binary 557 KB | 7.06 s, 0.84 GB (prototype) |
| 400 dynamic queries, `--opt=speed` (still the prototype) | 150 s, 4 GB | 91.4 s, 1.68 GB | 83.3 s, 1.64 GB |
| 400 dynamic queries, `--opt=dev` (still the prototype) | 15 s, 8 GB | 6.27 s, 0.97 GB | 6.31 s, 1.00 GB |
| One statement rendered at run time (`runtime_one`, new, 08 §7) | 30 s, 4 GB | **8.5 s**, 0.42 GB, binary 816 KB | (08: 8.0 s) |

The renderer check (08 §7): after each build the script looks in the binary for texts that only the renderer, translator or builders hold (`RENDERER_MARKERS`: two renderer error messages, "translation refused", and the outer-join reason). The static binary has none of them, and the `runtime_one` binary has one, which shows that the check can see a renderer. A static program whose binary keeps any of them fails the budget.

The 08 §7 rules for code reachable at run time hold. Phase 2 changed only two run-time-reachable modules: `Dialect.aggregate` lost its casts, and `Sqlite`'s override gained three `match` arms. The translator and builders run only inside `ready()`, at compile time, where `==` on `PrimId` and `contains` on strings cost nothing at run time; the static binary shows they are not linked.

## 5. What remains

- Phase 3's schema for primary-key presence tests (F-2.7). (`Dec` on SQLite is now refused fully, F-2.18.)
- `filter_with`, `select_with`, `Scope`, plugin functions in lambdas, `intersect_all`, `except_all` (F-2.6).
- The budget's dynamic programs still use the prototype until Phase 3.

## 6. Open questions for the user (decided)

All six were decided on 2026-11-22 (03, "Decisions on Phase 2"):

| # | Question | Decision | What the code does |
| --- | --- | --- | --- |
| 1 | The CTE builder's method names `and_cte` / `then_from` (F-2.6) | R1: accept | Unchanged; it already matched |
| 2 | `right_join` as public API (F-2.5) | R2: add it | Unchanged; `Postgres.Caps` and `Sqlite.right_join` already matched |
| 3 | Nullable `ORDER BY` keys (F-2.6) | R3: the fixed default, and the explicit API now | F-2.17 |
| 4 | Chain-level refusals reported as "compile time crash" until F1 (F-2.1) | R4: accept | Unchanged |
| 5 | `Dec` on SQLite (F-2.12) | R5: refuse now, literals and column reads too | F-2.18 |
| 6 | `rows()` inside a lambda (F-2.9) | R6: tie it to the outer query's database | F-2.19 |

New questions raised by applying them are at the end of §7.

## 7. After the decisions (03 R1 to R6)

Date: 2026-11-22; the compiler and engines of §1.

### F-2.17 Explicit placement of absent values in `ORDER BY` (03 R3)

The default stays: a key that may be absent puts its absent rows first when ascending (`NULLS FIRST`) and last when descending (`NULLS LAST`), on both engines. The explicit API follows the existing ordering API, with one more argument written at the call:

| Where | Default | Explicit |
| --- | --- | --- |
| A read, a projection, a set operation | `.order_by(\|r\| k, Asc)` | `.order_by_nulls(\|r\| k, Asc, NullsLast)` (on `Query`, `Selected` and `Compound`) |
| A window | `Sql.over(w).order_asc(k)`, `.order_desc(k)` | `.order_asc_nulls(k, NullsLast)`, `.order_desc_nulls(k, NullsFirst)` |

`order_by(k, Asc)` is exactly `order_by_nulls(k, Asc, NullsFirst)`, and `Desc` is `NullsLast`; the same holds for the window methods (refactor `expect`s). A key that is never absent has nothing to place, so it gets no `NULLS` clause, whatever was asked (also an `expect`): its text stays what a plain index on the column serves. SQLite has `NULLS FIRST`/`LAST` since 3.30, so 3.37.2 needs no capability.

Building the API found three places where the R3 default was **not** applied, now fixed. Each was a silent difference between the engines:
- **window `ORDER BY`** rendered no placement at all, so a nullable window key ordered differently on PostgreSQL and SQLite;
- **a record or tuple key** (`order_by(|p| { a: p.?team, b: p.id }, ..)`) got no placement on any column: the placement was chosen for the whole key, and only a bare nullable value matched. Each column is now placed by itself (`Translate.order_keys`);
- **`order_by` on a set operation** never placed a nullable output column.

A bad key's message said "a group key must be ..."; it now says "an ORDER BY key must be ...".

Cases, each on PostgreSQL 15, SQLite 3.37.2 and the current SQLite against plain Roc (rule `order_nulls`): `nulls_last_asc`, `nulls_first_desc`, `nulls_record_key`, `nulls_after_select` (`Selected`), `nulls_compound` (`Compound`), `nulls_window` (the default and both explicit placements in one projection). Three `expect`s pin the rendered text.

### F-2.18 `Dec` on SQLite is refused everywhere (03 R5)

Whether a dialect has a form for `Dec` is read from the dialect: `env_for(cfg)` in `Sql` asks the config's renderer for the SQL type of `Dec` (`NUMERIC(39, 18)`). SQLite's `sql_type` refuses it, so `Translate.Env.dec` holds the reason. Nothing in the translator names SQLite: a third-party dialect without an exact decimal is refused the same way, and the future storage choices only have to give `NUMERIC` a form. The translator refuses:

| What | Where the report points | Case |
| --- | --- | --- |
| A `Dec` literal | translation refused, at the literal (`rate: 0.5`) | `refuse_dec_literal_sqlite` |
| A read of a `Dec` field (`.` or `.?`) | translation refused, at the read (`i.price`) | `refuse_dec_column_sqlite` |
| A captured `Dec` | translation refused, at the capture's use | `refuse_dec_capture_sqlite` |
| A result with a `Dec` column (such as a whole row) | compile time crash, at the use (F-2.8) | `refuse_dec_result_sqlite` |

The reason, in every case: "Dec (SQLite has no exact decimal type; until the Dec storage choices of 05 §8 exist, store an I64 in fixed units or an F64) has no form on sqlite". The renderer refuses the same things in a hand-built statement (`Sqlite.literal`, a `Numeric` slot, the `NUMERIC` type) with the same text (`Sqlite.dec_refused`). Each must-not-compile case has its control: the same query on PostgreSQL compiles.

**Phase 1's `literals` case changed** (recorded here, as 03 R5 asks): it now runs on PostgreSQL only, where its golden SQL is unchanged. SQLite runs `literals_no_dec`, the same statement without the `Dec` literal, and `literal_dec_refused`, which expects the refusal. The `expect` in `tests/differential/main.roc` that pinned the SQLite text with `2.25 AS "dec"` now pins `literals_no_dec` and the refusal.

Observed: when a lambda reads the refused field several times (`i.price > i.price + i.price`), the compiler reports one "translation refused" per read (three reports), not one. The must-not-compile case reads it once.

### F-2.19 `rows` is tied to the outer query by a scope witness (03 R6), and F-2.9 is gone

A lambda's type is only `row -> ..`, so nothing in it can carry the outer query's database to a table read inside it; a witness parameter can. The package now has `Sql.Scope(db)`, the witness that 05 §3.13 and §4.5 already plan for plugin functions (`filter_with(|db, u| Postgres.ilike(db, ..))`), and:

- `Sql.Table.rows : Table(db, row, new), Sql.Scope(db) -> List(row)`: a subquery is `people.rows(s)`;
- `Query.filter_with : Query(db, row), Code((Sql.Scope(db), row -> Bool)) -> Query(db, row)`, `Selected.filter_with` (also `HAVING`), and `Query.select_with : Query(db, row), Code((Sql.Scope(db), row -> out)) -> Selected(db, out)`: the builders that give their lambda the scope.

So `Sql.from(people).filter_with(|s, p| lite_people.rows(s).any(..))` in a PostgreSQL query is a type error: "The value this method is called on and the first argument of this call to rows have types that conflict with each other", showing `Sql.Table(Lite, Person, Person)`, `Sql.Scope(Sql.Db(Postgres.Plain, Postgres.Caps({})))` and the signature of `rows` (`refuse_subquery_other_db`, with its control).

**F-2.9 outcome: the annotation burden is gone.** The scope unifies the inner table's database with the outer query's, so the reified lambda is no longer polymorphic. All nine subquery cases of `tests/differential/Translated.roc` now read the same generic handles as the outer query (`people({})`, `teams({})`), with no annotation; the fixed-type handles `people_sub` and `teams_sub` (of the non-database type `Sub`) are deleted. The rendered SQL of those cases is byte for byte what it was. `tests/must-compile/subquery_generic.roc` is a generic, unannotated query with a subquery, rendered at both dialects by its `expect`s.

**What it costs** (a breaking change; nothing is released): `rows()` without a scope no longer exists, and a subquery can only be written in a lambda that has a scope: `filter_with` (on reads and projections) and `select_with`. A subquery in a `join` condition, `aggregate`, `totals`, `group_by`, `order_by` or `select_w` had no test before and has no scoped builder now; `select_with` followed by `order_by` or `filter` over its output covers most of these.

### What did not change

- R1 (`with_cte(..).and_cte(..).then_from(..)`) and R2 (`right_join` in `Postgres.Caps`, `Sqlite.right_join` for 3.39+) already matched the code; the README now names both.
- R4 needs no change.

### Exit test after the decisions

| Part | Result |
| --- | --- |
| Golden tests | **Pass.** 107 translated cases (213 lines: 107 PostgreSQL, 99 SQLite, 5 SQLite with `json1`, 2 SQLite 3.39+); Phase 1's `literals` split as above; 339 lines in all in `tests/expected/differential.jsonl` |
| Refactor tests | **Pass.** 13 `expect`s in `Translated.roc`: the 9 of §1; explicit default placement equals the implicit one for a read, a projection and a window; a placement on a required key changes nothing. 3 more pin the placement text |
| Must-not-compile | **Pass.** 40 cases, 0 failed: 5 new negative cases (4 for `Dec`, 1 for a subquery of another database), each with its control, and the control `subquery_generic` |
| Differential suite | **Pass.** PostgreSQL 15.18: 169 checks; SQLite 3.37.2 (no JSON1): 170; SQLite 3.46.1: 170; 0 failed (`scripts/ci_local.sh`, all four steps `ok`). The 6 new `order_nulls` cases and Phase 1's split `literals` account for the growth from 163 |
| `scripts/all_tests.sh`, capped | **Pass** |
| Build budget | **Pass** (`scripts/build_budget.sh`, alone, load 4 to 6): static 7.45 s, 1.42 GB, binary 557 KB, no renderer marker; dynamic `--opt=speed` 83.1 s; dynamic `--opt=dev` 6.3 s; `runtime_one` 8.55 s, 0.42 GB. The generator's subquery shape (`scripts/gen_budget.py`, the third of `STATIC_SHAPES`) now writes `filter_with(\|s, u\| posts.rows(s)..)`; the old `rows()` no longer compiles |

### New questions for the user

1. **Scoped builders beyond `filter_with` and `select_with`** (F-2.19). Should `join`, `aggregate`, `totals`, `order_by` and `select_w` get a scope too, as `*_with` variants or by giving `select_w`'s lambda a scope next to `Win`? Today a subquery cannot be written there.
2. **A placement on a required key is dropped** (F-2.17): `order_by_nulls(|p| p.id, Asc, NullsLast)` renders `ORDER BY "t1"."id" ASC`. The alternatives are to render it anyway (harmless, but it can keep PostgreSQL from serving the order from a plain index) or to refuse it.
3. **The `Dec` message names storage choices that do not exist yet** (F-2.18). It says so ("until the Dec storage choices of 05 §8 exist") and offers `I64` in fixed units or `F64` meanwhile.
