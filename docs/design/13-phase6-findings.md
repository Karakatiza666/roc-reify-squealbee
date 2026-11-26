# Phase 6 findings

Date: 2026-11-24. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Platforms: basic-cli 0.28.1 (SQLite 3.49.1). Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 6 (05 §15: "dynamic queries") built, where 05 was incomplete or wrong, and the smallest faithful choice made in each case. As with 06, 07 and 09 to 12, 05 stays the design, and these entries are inputs to its next revision. Entries marked **Open question** are the user's to decide.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| A search example with optional filters and a page total, end to end | **Pass on all three SQLite builds.** `examples/search/` (`Search.roc`, `cli.roc`): a catalogue table, a form of five optional filters (a name prefix, a list of categories joined with `Sql.Clause.any_of`, a minimum and a maximum price, a minimum rating over a nullable column), four sorts (one by a nullable key in each direction), and pages of three, run with `ready_paged`. 15 searches, each compared with the same search in plain Roc over the fixture rows with the same predicate functions (rows and total), plus one check that a quote in a captured value is a parameter: 16 checks. All pass on basic-cli (3.49.1) and in pipe mode on 3.37.2 and 3.46.1. `scripts/e2e.sh` builds and runs it with the e2e app; `all_tests.sh` checks it |
| The dynamic budget | Pass after R25 (§3.1, F-6.11). `dynamic_speed` (400 dynamic queries on the package, with a `map_selects` plugin transform at run time) builds in 95.4 s at load 3.3 (limit 150 s); memory 1.8 GB of 4. At the Phase 6 checkpoint it took 234.4 s at load 5.6 (§3). The limit and the budget program were not changed |
| Golden SQL per dialect for each combination of present and absent clauses | **Pass.** `tests/differential/Translated.roc`, section `dynamic`: the 8 combinations of three optional clauses (a prefix, a minimum, a list of teams as one `any_of`), each rendered for PostgreSQL and SQLite; their SQL and bound values are golden lines of `tests/expected/differential.jsonl` (48 new lines; no existing line changed). Expects check that a dynamic statement's SQL is the SQL of the static chain with the same conditions and keys, on both dialects; that each clause's values follow the values before it; that `LIMIT` and `OFFSET` are placeholders after them; and the `COUNT(*)` statement of a page |
| Differential checks on PostgreSQL 15 and both SQLites against plain Roc filtering, sorting and paging, with nullable sort keys in the R3 placement | **Pass on all three engines.** 19 `dynamic` cases (the 8 combinations; score and a nullable team ascending and descending, absent teams first ascending and last descending; three pages, one past the end; `any_of([])`; a projection as the base; a left join written again in each clause, with and without the clause) and 5 `paged` cases (`ready_paged` of a static query, a static projection, and three dynamic statements; the runner compares the rows of both steps). Expected rows come from plain Roc with the same predicate functions and a hand-written comparator for the R3 placement. Results: PostgreSQL 15.18, 201 checks; SQLite 3.37.2, 202; SQLite 3.46.1, 202; 0 failed. Two mutants (one case's rows reversed, one page's total changed) failed on exactly those cases |
| Must-not-compile cases, with controls | **7 new cases, each with a control** (`tests/must-not-compile/dyn_*.roc`, `tests/must-compile/dyn_*.roc`): a builtin with no SQL form in a clause; `ORDER BY` a captured value (a constant); a captured list in a clause on SQLite without `json1`; a `Dec` column in a clause on SQLite (R5); a clause of another table, and of another database, at `filter` (type errors); an inline clause that captures a name bound by a `match` pattern (F3). The renderer refusals are made while the compiler runs, where the clause or key is written (F-6.4) |
| `all_tests.sh`, `ci_local.sh`; the static budget and the renderer check; Phases 1–5 green | **Pass.** `all_tests.sh`: the format check, the package's 122 expects (113 before), 185 differential expects (176), the golden diff, the write and runner cases, 110 must-not-compile cases and controls with 0 failed, and the e2e and search apps on basic-cli. `ci_local.sh`: all four steps `ok`: differential 201, 202 and 202 checks; DDL 29, 27, 27; writes 30, 30, 30; the pipe e2e and search apps on 3.37.2 and 3.46.1; 0 failed. `static_speed` 15.8 s (limit 30 s), **0 of 4 renderer markers**; `runtime_one` 10.0 s, 1 of 4 markers |

## 2. Findings

### F-6.1 "cannot bind this captured value" with `tbl({})` in an annotated function — a fork bug

Phase 5 met this limit (12 F-5.9) as: a chain whose table comes from a call such as `people({})` is refused inside an annotated function. The minimal repro needs no package, so it is on the fork's side:

```roc
Handle(row) :: { name : Str }.{
	render : Handle(row), Code(I64 -> Bool) -> Code.Bound(Str)
	render = |h, code| Code.bound(code, "${h.name} ${code.graph().rows().len().to_str()}")
}

handle : {} -> Handle([A, B])
handle = |{}| Handle.({ name: "t" })

closed : Handle([A, B])
closed = Handle.({ name: "t" })

via_call : I64 -> Code.Bound(Str)
via_call = |n| handle({}).render(|x| x > n)        # refused: cannot bind this captured value

via_constant : I64 -> Code.Bound(Str)
via_constant = |n| closed.render(|x| x > n)        # accepted
```

- **Trigger**: the receiver of a capturing chain is a call whose annotated return type has a **structural tag union** in a phantom type parameter. A union in a return type is open (`[A, B]..`), so the binder sees an unsealed tag-row variable, and takes it for a capture it cannot bind. The capture itself (`n : I64`) is ordinary.
- **Not a trigger**: the same chain on a constant of the same type; a phantom of `Str`, `Bool`, `Try(I64, Str)`, `Sql.Date`, or a nominal union `Ab := [A, B]` (controls `control_str.roc`, `control_nominal.roc`); an unannotated function.
- **In the package**: `tbl : {} -> Sql.Table(_, Row, Row)` where `Row` has a `Try(I64, [Null])` or `[A, B]` field, then `Sql.from(tbl({})).filter(|r| ..capture..)` in an annotated function. A concrete database and an `I64` capture are enough. `Sql.Table`'s type cannot avoid it: the row type is the user's.
- **Workarounds**: a table constant (`users : Sql.Table(Pg, User, User)`, the documented form), a nominal union, or leaving the function unannotated. The differential cases use unannotated helpers over `cards({})` and `people({})`; the example uses constants.
- **Repro**: `.tmp/p6/repro/fork/` (`open_row.roc`, the two controls, `arg_pos.roc` for the unrelated F3 refusal, and `README.txt`). **Not filed.** Recommendation: report it to the fork with this repro; the fix is probably to close (or default) the tag-row variables of a bound chain's receiver type before the binder looks for unbindable captures.

### F-6.2 A lambda-free chain is not bound, and a generic function is copied into each use

05 §4.7 says `t.dynamic()` "is evaluated at compile time, so its base AST is a constant". It is not: a chain is evaluated while the compiler runs only when it holds a lambda (or is a closed constant). `users.dynamic()` inside a function that depends on run-time values runs when the program runs. So does `Dynamic.filter`, `order`, `limit`, `offset` and `ready` (by design: they take values).

What that costs depends on how much code each use pulls in. Two behaviours of the compiler make the cost per call site rather than per program:

1. A generic function that reads `Code.ty_of` is specialised at each use (the proxy's type is described at each use). The first version of `Table.dynamic` built the base `SELECT` there (`start`, `body_of`, the renderer's trial run), so each use carried its own copy of the builders.
2. The fork's LIR inliner inlines every procedure that has exactly one call (`src/lir/single_use_inline.zig`), and the dynamic wrappers' specialisations each had one. Passing a closure (the decoder) to a large worker also specialised the worker per site.

All of these ended up in one function (the budget program's `main!`, which inlines its single-use query functions), where LLVM's `MemCpyOptPass` grows faster than linearly with the function's size.

The choices, measured with 08's IR-count method (instructions in the unoptimised LLVM IR; `--debug` attributes them to source lines):

| Change | Largest function at 100 queries | Whole program |
| --- | --- | --- |
| `Str.inspect` of the AST for the shape (F-6.3) removed; table base deferred (`TableRows`) | 79,283 | 255,650 |
| The table handle carries its row type (`Sql.Table :: { name, ty : Box(Code.Ty) }`), evaluated with the table constant; `dynamic()` reads it | 55,033 | 231,402 |
| Appending through non-generic workers over `Box(DynBody)` (`dyn_table`, `dyn_pushed`, `dyn_filtered`, `dyn_sorted`); `ready()` passes no function and reads no `Code.ty_of` (the value carries the decoder's nullable columns) | 39,533 | 216,092 |

At 100 queries, `MemCpyOptPass` went from 23.4 s to 6.2 s of a 100-query build. What remains per use is the record and box building of each step (about 400 instructions per query, mostly `memcpy` of small records and the `Code.Bound.of` wrapper), which a library cannot remove: the wrappers must exist at each use.

The value is a small record: `start` (one box: the `SELECT` or the table's name and row type, the shape, the nullable columns), `held` (the inputs of the chain that started it, moved there at its first step) and `parts`, a list of appended filters, sorts, limits and offsets. `ready()` builds the `SELECT` of a table base, appends the parts, binds the limits, and renders, in `dyn_rendered`, one function per database type.

**Consequence for users**: `Sql.table(name)` now reads its row type, so its use must fix the row type, which every annotated table does (`users : Sql.Table(Pg, User, User)`). An unannotated `Sql.table("x").name()` is now the compiler's "Give the proxy a type annotation" error. **Open question** (Q-6.3 below).

### F-6.3 `Str.inspect` of an AST is expensive

The first shape check (F-6.5) compared `Str.inspect` of the base query. `Str.inspect` of the AST types is about a million IR instructions; reached from run-time code, it took the 8-query program from 253K to 1.33M instructions. The shape is now a short first-order string (`shape_of`: the source tables with their aliases and kinds of join, then `alias=source.column` for each output). This adds to 08 §7's rules: **no `Str.inspect` of AST values in run-time code.**

### F-6.4 Clauses and keys are refused where they are written

A clause or key is translated while the compiler runs (its chain has a lambda), but the renderer runs when the statement is finished, at run time. A renderer refusal (`ORDER BY` a constant, a list without `json1`, `Dec` on SQLite) would therefore be a run-time `Unsupported` error. `clause_built` and `order_built` also make a **trial render** while the compiler runs: they add the clause or key to the base query and run the transforms, the null lowering and the renderer, and crash with the reason when it fails. So each of those refusals is a compile-time error with the caret on the clause or key (must-not-compile `dyn_order_constant`, `dyn_json1`; `dyn_dec_sqlite` and `dyn_unmapped_builtin` are refused by the translator itself). What remains at run time is what only the combination can show: a shape mismatch (F-6.5) and a limit the engines cannot bind.

### F-6.5 Clauses and keys must be written over the statement's query

A `Clause(db, row)` carries only its database and row types. Two queries with the same row type can differ (a table, and a join projected to the same record), and a clause's column references (`t1`, `t2`) mean different things in each. Each clause and key records the **shape** of the query it was written over (F-6.3). `ready()` compares it with the statement's and gives `Unsupported("a clause written over another query than this dynamic statement's")` when they differ. A table's clause has the shape of the table's own `SELECT`, the same as `table.dynamic()`'s; only `any_of([])` has no shape and matches any statement. This is the run-time half of 03 Q3: the join is written again in each clause, and a clause over a different join is refused, not silently wrong.

### F-6.6 `Sql.Clause.any_of`

05 names `any_of` in §3.8 without its edge cases:

- no clause: `FALSE` (as `List.any` of nothing);
- one: that clause;
- several: one `OR`, each clause's slots shifted after the inputs of the ones before it.

Clauses of different shapes, or a mix of a row clause and a group clause (`HAVING`), are an `Unsupported` error.

### F-6.7 Slots of a dynamic statement (`Shift`)

Each clause and key is its own bound root, whose slots are numbered from 0. The finished statement concatenates their inputs in the order they were appended, so each fragment's slots are shifted by the number of inputs before it. `src/Shift.roc` (new, internal) moves every `Slot` and `InSlot` of an expression or an ordering by a fixed offset. It is first-order and walks every expression variant, including subquery statements (08 §7: no function arguments in a run-time walk). Then `rebased` moves `Input(k)` to `Pre(k)` as for a static `then`. `LIMIT` and `OFFSET` are the last two placeholders; each is checked with `Bind.limit` (above the largest `I64` is a `Bind` error).

The SQL equals the static chain's: the conjunction is built as static `filter` builds it, and the null lowering runs on the whole statement.

### F-6.8 `ready_paged` (03 Q7)

`ready_paged()` on a query, a projection, a set operation or a dynamic statement gives `Prepared(db, Sql.Page(row))`, with `Sql.Page(a) : { rows : List(a), total : U64 }`. It has two steps: the page, and `SELECT count(*) AS "total" FROM (<the query without ORDER BY, LIMIT and OFFSET>) AS "t1"`. Both steps share one input list, so the count binds the same values. On a static chain both are rendered while the compiler runs. The reader decodes the page and then the count's one row.

### F-6.9 `run_dynamic!` is not provided

05 §3.8 writes `conn.run_dynamic!(search(form))`. A dynamic statement's `ready()` gives an ordinary `Prepared`, so `conn.run!(search(form).ready())` already runs it, and `then`, `all` and `atomic` compose it with static statements. Adding `run_dynamic!` would be a second name for the same thing. **Open question** (Q-6.4).

### F-6.10 F7: a shared base (03 Q3) — still there, cause not found

03 Q3 asked to investigate F7 in Phase 6. The 8-query dynamic budget program (the package, with the `tenancy` plugin) writes the joined base inline in each clause and key. With that base written once instead, the program's unoptimised IR is (IR-count method of 08; programs in `.tmp/p6/bud/`):

| Base | Functions | IR instructions | Output |
| --- | --- | --- | --- |
| Inline in each chain (`Sql.from(users).left_join(posts, ..).clause(..)`) | 1,472 | 179,774 | 8 statements |
| A top-level constant (`joined = Sql.from(users).left_join(..)`, `joined.clause(..)`) | 1,884 | 980,847 | the same 8 |
| A function (`joined = \|{}\| ..`, `joined({}).clause(..)`) | 1,884 | 980,998 | the same 8 |

So 05 §14.2's observation holds for the package: a shared base, as a constant or a function, puts about 400 more functions (the translator and builders) into the program, although every statement is still the one the compiler built. Why the receiver's origin matters was not found in this phase; with F-6.1, it is a second case where a bound chain's receiver coming from somewhere other than the chain itself changes what the compiler does. **The docs keep 03 Q3's rule: write the base inline in each chain.** Recommendation: report it to the fork with F-6.1, since both are about the receiver of a bound chain.

### F-6.11 Each step of a dynamic statement must keep one call at its call site

The dynamic budget failed (§3) because the code of each step was copied into the budget program's `main!`, not because the records were large: `ClauseBody`, `OrderBody` and `DynBody` were already boxed. Three copy rules of the compiler apply to a small function that a call site calls (fork `ee91030`):

| Rule | Where | Admits | What stops it |
| --- | --- | --- | --- |
| SpecConstr | Roc, `postcheck/monotype_lifted/spec_constr.zig` | a call that passes a record built at the site to a function that takes it apart | pass a `Box` of the record |
| Single use | Roc, `postcheck/solved_inline.zig` (`singleUseCandidate`) | a specialisation with one call in the program. `ready()` is a wrapper, so it is copied into every use, and its one call of `dyn_ready` is copied with it | a `return` (or `?`) in the body (`contains_return`) |
| Wrapper or leaf | LLVM backend, `MonoLlvmCodeGen.zig` (`computeInlineEverywhere`) | `alwaysinline` for a body of 32 LIR statements or fewer with no loop, and for a body of 400 or fewer that calls nothing | more than 32 statements or a loop, and a call to a function that is not inlined (a function that calls itself is never inlined) |

The package now satisfies all three for each step (`src/Sql.roc`, the `dyn_*` functions):

- `Table.dynamic()` reads a start that `Sql.table` built with the handle (`Table`'s new field `dyn`), so the call site builds no box.
- `filter`, `order`, `limit` and `offset` box the `Code.Bound` records and call `dyn_filtered`, `dyn_sorted` or `dyn_bounded`, which move the inputs with `moved`, a function that calls itself.
- `ready()` and `ready_paged()` box the value and call `dyn_ready` or `dyn_ready_paged`, which return early on an error, loop over the steps, and call the non-generic `dyn_rendered`.

Each change was measured alone (§3.1). A step that breaks one rule is copied into each call site again, so each function's comment names the rule its shape satisfies. The public API, the SQL and the golden lines did not change.

## 3. Budget

Full run at 05:36–05:41 (`scripts/build_budget.sh`; load at each start in the table):

| Build | Time | Peak memory | Limit | Load | Renderer markers |
| --- | --- | --- | --- | --- | --- |
| `static_speed` | 15.8 s | 1.04 GB | 30 s, 4 GB | 4.89 | 0 of 4 |
| `dynamic_speed` | **234.4 s** | 2.53 GB | 150 s, 4 GB | 5.55 | 2 of 4 |
| `dynamic_dev` | 11.2 s | 1.53 GB | 15 s, 8 GB | 4.96 | 2 of 4 |
| `runtime_one` | 10.0 s | 0.55 GB | 30 s, 4 GB | 4.61 | 1 of 4 |

The load was above 4 for the whole run (other sessions' compiler builds; it could not be waited out). On the quieter run of 12 (load 3.6–5.9) `static_speed` took 12.7 s, so this run's load costs about 25%: `dynamic_speed` would still be about 190 s. An earlier run of `dynamic_speed` (before the last two changes of F-6.2, load 4.8 rising to 18) took 294 s. **The dynamic budget fails, and the limit was not loosened.**

**Causes**, from a 400-query build with `--timings` (load 18–21, 252 s) against a 100-query build (load 10–15, 48 s):

| Phase | 100 queries | 400 queries | Growth for 4× the queries |
| --- | --- | --- | --- |
| Roc LIR passes (`Specializing`) | 7.7 s | 68.3 s | 8.9× |
| LLVM `MemCpyOptPass` | 3.6 s | 92.2 s | 25× |
| LLVM `SROAPass` | 2.3 s | 26.1 s | 11× |
| LLVM optimise and emit, in all | 32.9 s | 167.4 s | 5.1× |

The per-query code is linear (about 395 IR instructions per query; F-6.2's table), but the compiler inlines every query function, each called once, into one function (`main!`), and these three passes grow with the square of that function's size. At 400 queries the function is about 160,000 instructions, 20% of them `memcpy` and 19% `alloca`: the small records of each step (`Code.Bound` values, `DynBody` boxes, `DynPart` tags) passed by value.

The design prototype's dynamic program (05 §14.2), which passed at 71.7 s in 12, has a **larger** per-query IR (about 520 instructions; 52,109 in its largest function at 100 queries against the package's 39,533; 12,781 `memcpy` against 8,005) and built 100 queries in 34.8 s against the package's 47.6 s at the same load. So the difference is not the per-query size alone; the package's fixed part (the whole renderer, plugin transforms, `Batch`, the decoders: 180K instructions at 8 queries) and the shape of each step's code both contribute, and a 400-query `--timings` run of the prototype, which was not made in this phase, is the next measurement.

**What would fix it**, in order of expected effect:

1. **The fork: do not inline single-use procedures into a function past a size** (`src/lir/single_use_inline.zig` admits every single-use candidate). The query functions would stay separate, and every quadratic pass would see 400 small functions. This is the one change that makes the cost linear.
2. The package: fewer by-value records per step (pass the `Code.Bound` value's box and inputs, not the record; keep `DynPart` in a `Box`). This shrinks the constant, not the square.
3. The budget program: the generator's query functions are what is inlined. Changing the generator to defeat the inliner would measure something else than an application of 400 queries, so it was not done.

**Recommendation (checkpoint):** treat the dynamic budget as blocked on fork change (1), recorded as a new fork change next to F7; keep the limit. R25 chose change (2) first; §3.1 has the result.

### 3.1 After R25: one call per step

Method: 08 §1. "Pre-LLVM" is the bitcode that Roc writes before LLVM optimises (`.tmp/rc/irq.sh`). "After `alwaysinline`" is that bitcode after `zig clang -cc1 -O0`, which runs only LLVM's always-inliner, so it shows what the backend's `alwaysinline` attributes copy into `main!`. "O3" is `zig clang -cc1 -O3 -ftime-report` on the same bitcode: the CPU time of LLVM's middle end, without code generation. Tools in `.tmp/bx/tools/` (`measure.sh`, `o3.sh`, `mainlines.py`, `callees.py`, `noinl.py`).

IR of `main!` at 100 queries (the generator of `scripts/gen_budget.py`):

| Variant | Pre-LLVM | After `alwaysinline` | `memcpy` after | Cause of the difference |
| --- | ---: | ---: | ---: | --- |
| Checkpoint (`081d3de`) | 36,529 | 75,729 | 16,430 | `dyn_pushed` (121 instructions, 175 calls) and `dyn_table` (62, 125 calls) are leaves; `Try.map_ok` of `ready()` at each use |
| Workers take the `Code.Bound` records | 90,229 | 140,554 | 25,330 | SpecConstr copies each worker into each call site |
| Workers take boxed records, with a loop | 41,854 | 146,154 | 26,155 | the workers are leaves (330 instructions, `alwaysinline`) |
| And `moved` calls itself | 42,004 | 87,204 | 16,355 | `dyn_ready` is copied into each use (single use, through the wrapper `ready()`) |
| And `dyn_ready` returns early (final) | 15,704 | 29,804 | 5,455 | each step is one call |
| Final without `moved` | 15,554 | 59,529 | 11,855 | the step workers are leaves again |
| Final without the box in `ready()` | 27,354 | 41,204 | 8,405 | SpecConstr |
| Prototype (`.tmp/p6/proto/p100.roc`) | 49,555 | 67,380 | 16,256 | |

At 400 queries:

| Program | Pre-LLVM `main!` | Roc until the bitcode | O3, all passes | O3, `MemCpyOptPass` |
| --- | ---: | ---: | ---: | ---: |
| Checkpoint | 145,954 | 86 s | 72.8 s | 54.0 s |
| Checkpoint, every `alwaysinline` callee of `main!` made `noinline` in the bitcode | 145,954 | | 18.8 s | 8.0 s |
| Prototype (`p400.roc`, the generator of 12) | 181,580 | 33 s | 15.9 s | 3.6 s |
| Final | 62,654 | 53 s | 11.8 s | 3.1 s |

So the checkpoint's `MemCpyOptPass` time came from the step functions that LLVM copied into `main!`, not from the size of `main!` before LLVM (the prototype's is larger). The `noinline` row was a test on the bitcode only.

Timed builds of the final package (cold cache, capped, one at a time):

| Build | Time | Peak memory | Limit | Load | Renderer markers |
| --- | --- | --- | --- | --- | --- |
| `static_speed` | 14.0 s | 1.05 GB | 30 s, 4 GB | 3.18 | 0 of 4 |
| `dynamic_speed` | 95.4 s | 1.83 GB | 150 s, 4 GB | 3.29 | 2 of 4 |
| `dynamic_dev` | 11.6 s | 1.68 GB | 15 s, 8 GB | 4.17 | 2 of 4 |
| `runtime_one` | 10.0 s | 0.51 GB | 30 s, 4 GB | 3.91 | 1 of 4 |

`scripts/build_budget.sh`, 2026-11-24 20:30 to 20:32 UTC. The load did not go below 3 in 10 minutes of polling, so this is the quietest run available. An earlier `dynamic_speed` of the same code took 102.8 s at load 3.47.

`--timings` of the final 400-query program (86.3 s, load 4.2 to 3.5) against 100 queries (27.3 s, load 3.1):

| Phase | 100 queries | 400 queries | Growth for 4x the queries |
| --- | ---: | ---: | ---: |
| Roc LIR passes (`Specializing`) | 3.5 s | 38.7 s | 11x |
| Roc lowering and compile-time evaluation | 4.7 s | 12.3 s | 2.6x |
| LLVM optimise and emit, in all | 18.5 s | 33.8 s | 1.8x |
| of which `MemCpyOptPass` | | 9.8 s | |

What remains: Roc's LIR passes still grow with the square of `main!`, which is now mostly the budget program's own code (`echo!`, `show`, `t != ""`) and the input lists that the binder builds for each clause (about 150 pre-LLVM instructions per query, about 8 of them from `src/`). The package cannot make this smaller. A size limit on single-use inlining in the fork (`src/lir/single_use_inline.zig`, change (1) above) would make it linear. It is no longer needed for the 150 s limit, but it is needed for programs much larger than 400 queries.

## 4. What remains for later phases

- The fork bug of F-6.1 (a report, and the fork's fix).
- Clauses over groups combined with row clauses in `any_of` (refused).
- A shared base without the per-site cost (F7, F-6.10).

## 5. Open questions (summary)

1. **New public names** (Q-6.1): `Sql.Clause`, `Sql.Order`, `Sql.Dynamic`, `Sql.Page`; `clause`, `clause_with`, `order`, `order_nulls`, `dynamic` on tables, queries and projections; `Sql.Clause.any_of`; `Dynamic.filter`, `order`, `limit`, `offset`, `ready`, `ready_paged`; `ready_paged` on queries, projections and set operations. `order_nulls(code, NullsFirst | NullsLast)` is not in 05: it gives a key with an explicit placement in both directions. **Recommendation:** accept.
2. **Internal records made public by Roc's visibility** (Q-6.2): `Sql.ClauseBody`, `Sql.OrderBody`, `Sql.DynBody`, `Sql.DynPart` must be nameable for the nominal types' payloads. **Recommendation:** accept them as internal, documented as such, as `Sql.Write` (12) was.
3. **`Sql.Table` carries its row type** (Q-6.3, F-6.2): a table's use must fix its row type. **Recommendation:** accept; tables are annotated in every documented form.
4. **`run_dynamic!`** (Q-6.4, F-6.9). **Recommendation:** drop it from 05; `ready()` and `run!` are enough.
5. **`any_of([])` is `FALSE`** (Q-6.5, F-6.6). **Recommendation:** accept; it is `List.any`'s answer.
