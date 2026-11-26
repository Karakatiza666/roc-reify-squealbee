# Build cost of the run-time renderer (07 F-1.13)

Date: 2026-11-21. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`, the binary in `.tmp/compiler/`). Fork source read at commit `ee91030`.

## 0. Result

**The renderer is not the cost.** The dialect hooks, open recursion, `Pieces`, the plugin node dispatch and the DDL renderer together come to about 25,000 LLVM instructions. The 150 s came from two other things on the run-time path:

1. **`==` on AST values** (about 800,000 instructions, 43% of the program). Six comparisons such as `q.limit != Err(None)`, `j.on == Natural` and `cell == Default` each derive the structural equality of the whole `Ast.Expr`/`Ast.Stmt` group. The compiler emitted 24 copies of `Try.is_eq` (25,000 to 117,000 instructions each) and 34 copies of `List.is_eq`.
2. **The shape of null lowering in `Render.roc`** (about 1,000,000 instructions). The code passes functions as arguments inside a recursive group: `x.map_ok(Render.pos)`, `xs.map(Render.exact)`, `|x| Render.lower_expr(x, p)`, and `Ast.map_children(other, Render.exact, Render.lower_nulls)`. The compiler specialises each callee for each function argument and inlines the known function at the call, so the recursion is unrolled. `Render.lower_select` alone was 150,000 instructions, with 728 inlined calls of `exact` and 32,000 `alloca`s.

**The fix is local and keeps every design guarantee.** Match instead of `==` (5 places in `Dialect.roc`, `Render.roc` and `Sqlite.roc`), and null lowering written first-order (explicit `match` and `for` loops, no function arguments). This cuts the one-statement app from **1,844,417 to 49,047 IR instructions**, and its build from **186 s / 2.5 GB to 8.0 s / 0.44 GB**. The differential suite builds in **12.8 s** (07: 156.5 s). That is below the prototype's ~20 s. The change is in `src/`, and `scripts/all_tests.sh` passes (§6).

**Compile-time rendering keeps the renderer out of the binary.** A translator that takes a `Code` lambda and renders inside it builds in 1.4 s to a 35 KB binary, even with the unfixed renderer (§4). Static statements (Phase 2) are therefore safe whatever the renderer costs.

## 1. Method

- **IR counts.** `.tmp/rc/irq.sh LABEL APP` starts a capped `--opt=speed --keep-temp` build and waits for `roc_app_llvm*.bc`, which the compiler writes before LLVM optimises (04 §1.1). It then stops the build and disassembles the file with `zig clang -cc1 -emit-llvm -disable-llvm-passes`. That takes about 3 to 11 s instead of a full build. With `--debug` the IR carries `DISubprogram` names, so `named.py` reports sizes by Roc function name and `lines.py` reports which inlined source lines a function's instructions come from. These counts are before LLVM inlining.
- **Timed builds.** `.tmp/rc/tb.sh LABEL APP [OPT]`: one cold build (a fresh `ROC_CACHE_DIR` and `XDG_CACHE_HOME`), capped at `MemoryMax=16G`, `MemorySwapMax=0`, 600 s, with `--timings`. Peak RSS comes from `/usr/bin/time`. Each line also records the load average before and after, and the binary's output. All lines are in `.tmp/rc/results.txt`, and the logs are in `.tmp/rc/logs/`. Builds ran one at a time. Another session was using the machine (load 6 to 20 on 24 cores), so treat the times as ±30%. The IR counts are deterministic.
- **Program.** The one-statement app of 07 (`.tmp/rc/apps/one.roc`, the same as `.tmp/p1/one/main.roc`): one `Select` with a `MaybeEq` filter, rendered at run time through `Sql.from_ast` for `Postgres.Plain`. Variants are scratch copies of `src/` under `.tmp/rc/<variant>/`.

## 2. Where the instructions were

Baseline IR, by Roc function (both the `.fast` body and its wrapper are counted; "copies" is the number of specialisations):

| Function | Instructions | Copies |
| --- | ---: | ---: |
| `Builtin.Try.is_eq` (derived, over `Try(Ast.Expr, _)` and similar) | 428,188 | 24 |
| `Render.lower_select` | 298,593 | 4 |
| `Builtin.List.is_eq` (derived, over AST lists) | 263,330 | 34 |
| `Render.lower_nulls` | 223,106 | 4 |
| `Render.lower_expr` | 187,756 | 14 |
| `Render.lower_ddl` | 100,210 | 2 |
| unnamed specialisations (lowering helpers) | about 200,000 | |
| **The whole renderer**: `std_expr`, `std_stmt`, `select_text`, `insert_text`, `std_ddl`, `std_source`, `Pieces.*`, `ext_node`, `Postgres.*`, … | **about 25,000** | 2 |
| **Program total** | **1,844,417** (946 functions) | |

The `--timings` output agrees with 07: LLVM optimisation and emission take 180 of the 186 s, spread over InstCombine 20 s, instruction selection 18 s, LoopRotate 10 s, register allocation 10 s, SimplifyCFG 10 s, SROA 7 s and MemCpyOpt 6 s. No single pass is superlinear. The time follows the volume of code.

## 3. Bisection

All variants are `--opt=speed`, cold and capped. "IR" counts instructions before LLVM optimisation.

| Variant (scratch copy) | IR instructions | Build | Peak RSS | Load (1 min, before) | Output |
| --- | ---: | ---: | ---: | --- | --- |
| `base`: `src/` as of 07 | 1,844,417 | **186.3 s** (07: 150.5 s at load 6) | 2,523 MB | 19.2 | correct |
| `noeq`: base, with the six `==` on AST values replaced by `match` / `is_ok` | 1,041,249 | 115.7 s | 1,724 MB | 20.2 | correct |
| `nolow`: noeq, with null lowering removed (a diagnostic only, so the SQL is unlowered) | 36,389 | 11.1 s | 407 MB | 19.1 | `IS NOT DISTINCT FROM`, as expected unlowered |
| `hof_nomapch`: noeq, lowering keeps `map_ok(Render.pos)` / `.map(Render.exact)` but not `Ast.map_children` | 240,263 | (IR only) | | | |
| `fo_mapch`: noeq, lowering first-order except one `Ast.map_children(other, Render.exact, Render.lower_nulls)` | 257,646 | (IR only) | | | |
| **`fo`: noeq plus first-order lowering (the change adopted)** | **49,047** | **7.9 s** | **416 MB** | 19.4 | correct |
| `fo`, `--opt=dev` | | 0.7 s | 259 MB | 19.4 | correct |
| `src/` after the change, one-statement app | 49,047 | **8.0 s** | 441 MB | 8.3 | correct |
| `src/` after the change, `--opt=size` | | 3.7 s | 357 MB | 9.1 | correct |
| `src/` after the change, `tests/differential/main.roc` (five database types, every case) | | **12.8 s** (07: 156.5 s) | 526 MB | 8.5 | 125 lines, identical to `tests/expected/differential.jsonl` (speed build) |

What the table shows:
- **The two causes add up.** Equality accounted for about 800,000 instructions and 70 s. Lowering accounted for about 1,000,000 instructions and 108 s.
- **Inside the lowering, the two higher-order patterns multiply.** Either one alone gives about 250,000 instructions. Together they give 1,000,000. With neither, lowering is about 13,000 instructions (`lower_expr` 1,951, `lower_nulls` 1,124, `lower_select` 927, `lower_ddl` 967).
- **The renderer's own size is too small to matter.** With equality and lowering removed, the whole program is 36,000 instructions.

### Ruled out (not the cost)

All of the following live inside the ~25,000 instructions of §2. Stubbing them would save at most a few seconds, so I measured nothing further on them:
- The hook record and its open recursion (`r.spec.compiler.expr`, the lambda sets of `Dialect.Compiler`). `std_expr` is 2,799 instructions; each `Renderer.*` method is a handful.
- The plugin node dispatch (`ext_node`: 224).
- The DDL renderer (`std_ddl` 1,368, `column_def` 397, `constraint` 735).
- `Pieces` concatenation (`Pieces.concat` 376, `Pieces.join` 253).
- `Box` around the hook record or renderer. There is no blow-up left for it to contain.
- Postgres-only against both dialects. The one-statement app reaches only PostgreSQL. The differential app reaches five database types and builds in 12.8 s against 8.0 s.

## 4. Compile-time rendering keeps the renderer out of the binary

These probes used the **unfixed** renderer (`.tmp/rc/base/`, the 186 s one), so they show that nothing of it reaches the binary:

| Probe | Build | Binary | IR | Output |
| --- | ---: | ---: | ---: | --- |
| `probe_code2.roc`: `q = \|n\| Sql.probe(\|x\| x > n)`. `probe : Code(I64 -> Bool) -> Sql.Prepared(..)` (added to a scratch `Sql.roc`) builds the AST from the `Code` value (`code.version()`), calls `Render.finished` and returns `Prepared.(code.bound(Box.box(payload)))`. The lambda captures a run-time value | 1.4 s, 523 MB | 35 KB | | `… WHERE ("t1"."a" = 45)`, lowered |
| `probe_code.roc`: the same with a non-capturing lambda and a fixed statement | 1.2 s, 543 MB | 24 KB | 326 instructions, 16 functions | lowered |
| `probe_const.roc`: a top-level `prepared = Sql.from_ast(<constant AST>, …)` | 1.3 s, 536 MB | 24 KB | 326 instructions | lowered |

The translator, null lowering and renderer ran while the compiler ran, and the binary holds only the finished `Box`. Phase 2's `ready()`, which runs `Render.finished` in the translator, gets the static budget whatever the renderer costs, as long as nothing reaches the renderer at run time. 07's point stands: a static program that keeps the renderer in its binary must fail the budget. With the fix it would no longer be slow enough to notice, so the check should look at the binary (for example, its size, or the absence of the renderer's symbols in a `--debug` IR dump), not only at time.

## 5. The compiler-side pattern, and a minimal repro

**Equality.** Each `==` on a value of the recursive `Ast` group instantiates the derived `is_eq` of `Try`/`List`/records over the whole group. The six call sites gave 24 `Try.is_eq` and 34 `List.is_eq` specialisations, each 15,000 to 117,000 instructions. In a small repro (`.tmp/rc/repro/gen.py eq K`, two values of a small recursive type compared with `==`) equality cost 5,000 to 15,000 instructions and grew linearly with the type. I did not reproduce the multiplication into dozens of large copies outside the package. Its cause (which compiler step clones the equality per site) is **unverified**. The package-side rule is enough: no `==` on AST values on the run-time path.

**Function arguments in a recursive group.** `.tmp/rc/repro/gen.py` generates a 60-line program: an expression type `E` with a `Sub(S)` case, a statement type `S` with K record variants of `Try(E, [None])` and `List(E)` fields, and a polarity walk written two ways:
- `hof`: `lower_s` uses `v.f.map_ok(pos)` and `v.g.map(exact)`, and `lower` falls back to `map_children(other, exact, lower_s)`, the shape of `Render.roc` before the change.
- `fo`: the same walk with explicit `match` and `for` loops.

| K | `hof` IR | `fo` IR | `hof` build | `fo` build |
| ---: | ---: | ---: | ---: | ---: |
| 4 | 184,100 | 15,667 | 15.4 s, 774 MB | 1.3 s, 187 MB |
| 8 | 49,873 | 26,094 | | |
| 16 | 91,617 | 49,214 | | |

Both programs print the same result. In `hof4`, `lower_s` is 122,000 instructions, and `lines.py` shows `lower_s` inlined into itself, together with `map_children` and `List.map`: the known function argument `lower_s` is inlined at `map_children`'s call `st(s)`, which unrolls the recursion. The size does not grow steadily with K (K = 4 is the worst), which suggests a size budget in the specialiser's or inliner's admission rule rather than a fixed rule. I read `postcheck/solved_inline.zig` (wrapper and single-use inlining) and the header of `postcheck/monotype_lifted/spec_constr.zig` (call-pattern specialisation, which specialises on known constructors and known functions) at `ee91030`. Which of the two does the unrolling is **unverified**. The repro is under `.tmp/rc/repro/` (`hof4.roc`, `fo4.roc`, `gen.py`), and nothing was filed upstream.

## 6. The change made to `src/`

The change is self-contained, and no public type or function changed. The originals are kept in `.tmp/rc/src_orig/`.

- `src/Dialect.roc`: `j.on == Natural` becomes a `match`. `q.limit != Err(None) or q.offset != Err(None)` in `arm` becomes `q.limit.is_ok() or q.offset.is_ok()`. `q.filter == Err(None)` in `insert_text` becomes `q.filter.is_err()`. A comment above the standard compiler states the rule.
- `src/Sqlite.roc`: the `OFFSET`-without-`LIMIT` guards use a new private `offset_only` (a `match` on the two `Try`s). `c.generated == Identity` and `k == PrimaryKey([key])` become `match`es (`PrimaryKey(cols) => cols == [key]`, which compares only a `List(Str)`).
- `src/Render.roc`: `shapes` uses a private `is_default : Ast.Cell -> Bool` instead of `row.contains(Default)` and `cell == Default`. Null lowering is rewritten first-order with the same rules: new `lower_list`, `lower_opt`, `lower_rows`, `lower_windows`, `lower_window`, `lower_bound`, `lower_opt_source`, `lower_column` and `lower_constraints`; `for` loops instead of `List.map`; `match` instead of `Try.map_ok`; and `lower_expr` handles every `Expr` case itself instead of calling `Ast.map_children`. The polarity table, its comments and its `expect`s are unchanged.

**Test result.** `ROC=.tmp/compiler/…/roc scripts/all_tests.sh` passed: fmt, check, `roc test` of both package headers, the differential expects, the golden diff, the examples, must-compile and must-not-compile (15 cases, 0 failed). The log is `.tmp/rc/all_tests.log`. Separately, an `--opt=speed` build of the differential program printed output byte-identical to `tests/expected/differential.jsonl`. I did not rerun the engine jobs (`scripts/ci_local.sh`). They run that golden file, which is unchanged.

**Design guarantees.** None had to bend. Plugin hooks stay open (`Dialect.Compiler` and `Node.render` are unchanged), overrides still recurse through the finished renderer, and `Pieces` stays opaque. Only internal code style changed.

## 7. Recommendations

1. **Keep the change** (done). It makes 05 §18 Q2 moot for now: dynamic statements cost about 8 s of fixed build time, not 20 s or 150 s. 05 §14 and 07 F-1.13 should be updated with these numbers.
2. **Two coding rules for code reachable at run time** (the renderer, null lowering, `Render.finished`, the dialects, and Phase 6's `Dynamic`):
   - No `==` or `contains` on AST values. Use `match`, `is_ok` or `is_err`.
   - No function arguments in recursive walks (`map_ok(f)`, `List.map(f)`, `map_children(e, f, g)`, closures that capture a polarity). Write the walk first-order.
   `Ast.map_children`, `Ast.map_window` and `Ast.map_selects` remain as the plugin-facing walker (05 §7.3). A plugin transform that uses `map_selects` at run time (Phase 6, a dynamic statement on a config with transforms) will meet the same pattern. That case is **not measured here**, and Phase 6 should include it in its budget program.
3. **Guard it in the budget.** Add the one-statement run-time program (`.tmp/rc/apps/one_src.roc`) to `scripts/build_budget.sh` with a limit of about 30 s. A regression of this kind costs an order of magnitude, so a loose limit catches it, and an IR count (`irq.sh` takes about 3 s) is a cheaper second check.
4. For Phase 2: the static budget program should also check that a static program's binary does not contain the renderer (§4). Once the renderer is small, a time limit alone no longer catches that.
5. **Run-time code and builtins** (added 2026-11-25 by 03 R171, from 20 F-12.2b.5). In code that runs when the program runs:

   | Rule | Measured cost in 12.2b (`static_speed`) |
   | --- | --- |
   | No `List.sort_with`, and no other builtin that takes a comparator. Write the sort as loops (`Batch.sorted_keys`) | About 190 KB |
   | No builtin that the program may not hold yet. Use one that the run-time path already calls (`Str.concat` in place of a `List.concat` of bytes) | `roc_builtins_list_concat`: 21,608 bytes |
   | No call of a large package function for a small part of it. Write the small part | `Bind.param`: about 61 KB |
   | Code that only some statements need is reached through a value that the renderer writes for those statements only, so a program without them does not hold it (03 R166) | The R147 check: about 22 KB of code in every program with a captured insert |
   | Measure the bytes of a new run-time function in `static_speed` alone (`KEEP_BIN_DIR`, `nm -S`) before the commit | |
