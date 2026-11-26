# Build time of optimised builds: roc-reify-sql-builder

Status: investigation of risk V3 / M8 / U3 from [`02-detail-pass.md`](02-detail-pass.md). Date: 2026-11-19.
Compiler: `nightly-reify-2026-11-15-ee91030` (the binary in `.tmp/compiler/`). Fork source: a local checkout of `Karakatiza666/roc`, HEAD `ee91030491d78fa5367d82222cb4c2fe0781c5cb`, which matches the binary's version string. The only local change in that checkout is to `build.zig` (strip flag for release builds), which does not affect the compiler's behaviour.

## 0. Result in one page

**The time goes into one LLVM pass, `MemCpyOptPass`, running over one huge function.** At 200 queries it takes 48 of the 59 seconds. Parsing, type checking, the reify translation and Roc's own lowering stay between 1.5 and 2.5 s at every size from 25 to 200 queries.

**Why the function is huge.** In an optimised build, every query function is inlined into its call site in `main`. Each query brings with it code that rebuilds, at run time, the whole compile-time value of its `Prepared`: the `Ast.Stmt` tree, the record and the `read` closure. That code is mostly `alloca`, `memcpy` and `memset`. At 50 queries, `main` is 28,000 LLVM instructions, including 5,700 `memcpy` calls. That is 64% of the program. `MemCpyOptPass` is superlinear in the size of a single function, so the build grows roughly as n^2.3 to n^3.4.

**This is not specific to reify.** The same `Ast` values written as ordinary Roc literals, with no `Code` and no `Code.Bound`, grow just as fast: 23 s at 100 queries and 75 s at 200. Binding them to top-level constants does not help (69 s at 200). roc-reify-surrealdb shows the same growth (48 s at 100, 105 s at 200). The trigger is in the fork's optimised pipeline, together with LLVM. Nothing the reify translator does is the cause.

**The package can avoid it.** Do two things in `ready()` (variant **SB**):
- Render the SQL text at compile time, inside the translator.
- Put the `Prepared` payload behind `Box`: `Code.Bound(Box({ pg, lite, read }))`.

With both, an optimised build takes 4.1 s at 100 queries, 4.6 to 5.5 s at 200, 6.3 s at 400 and 10.1 to 11.5 s at 800. Growth is close to linear, and peak memory is 1.1 GB at 800. The output of the 12-query check program is byte-identical to the baseline's. Each change alone helps much less (§5).

| Variant (`--opt=speed`) | 100 | 200 | 400 | 800 |
| --- | --- | --- | --- | --- |
| Baseline prototype (AST in `Prepared`, rendered at run time) | 10.5 to 19.6 s | 58.8 to 100.8 s | over 280 s (02) | |
| **SB: SQL text rendered at compile time, payload in `Box`** | **4.1 s** | **4.6 to 5.5 s** | **6.3 s** | **10.1 to 11.5 s** |

**Confidence.**
- The phase (LLVM `MemCpyOptPass`) and the code shape (one giant `main` built from inlined per-query construction code): **high**. Both are measured.
- That the growth is not reify-specific: **high**. The controls are measured.
- Which compiler step decides to inline, and why the constant is rebuilt rather than read from static data: **medium**. This is inferred from the source and from the `Box` experiments. My attempt to confirm it with a patched compiler hit the 600 s build limit twice (§4.4).

**Update (§11).** Applying SB to roc-reify-surrealdb showed that `Box` alone is not enough there. The second cause is the inline policy of the fork's LLVM backend: it marks every small function (32 LIR statements or fewer, no loop) `alwaysinline` in a speed build, so the whole small-function path from a query's call to its request is copied into `main` at each call site **[source: backend/llvm/MonoLlvmCodeGen.zig:3997-4012, 4111]**. The package fix is to make that path one function that is too large to copy. With `Box`, that, and less generic code in `Ql.cbor`, 400 queries build in 29 to 31 s instead of 200 to 255 s.

**Recommendation.** Change the `Prepared` representation as in SB before Phase 2 (§6). Treat the compiler behaviour as fork issue F5, with the reproductions in §7. Do not rely on chunking `main`, on splitting modules, or on top-level constants. None of them helps.

## 1. Evidence labels

| Label | Meaning |
| --- | --- |
| **[measured: script]** | I ran it. The path is relative to `.tmp/build-time/`. Each line of raw output is in `.tmp/build-time/results.txt`, and the `--timings` output is in `logs/<label>.log` |
| **[source: file:line]** | Read in the fork source at `ee91030`. Paths are relative to `src/` of the fork's checkout |
| **[inferred]** | My conclusion from the evidence above it. Not verified directly |

### 1.1 Method

- **Build command**, from `m.sh` **[measured: m.sh]**:

  ```
  systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout $LIMIT \
    /usr/bin/time -f '%M' -o logs/LABEL.rss \
    .tmp/compiler/roc_nightly-reify-linux_x86_64-2026-11-15-ee91030/roc \
    build --opt=speed --timings --output=bins/LABEL.bin FILE.roc
  ```

  The environment is `TMPDIR=.tmp/tmp`, and `ROC_CACHE_DIR` and `XDG_CACHE_HOME` point to a fresh directory per build. Every build is therefore cold, and nothing is written to `/tmp`. The cache variables are read at `compile/cache_config.zig:439` and `:446` **[source]**. For roc-reify-surrealdb, `XDG_CACHE_HOME` points to a copy of the cached `roc-cbor` package, so nothing is downloaded.
- **Phases** come from the compiler's own `--timings` flag. It prints Roc's phases and LLVM's pass timing report **[source: cli/main.zig:9839-9867]**. `phases.py` extracts them.
- **LLVM IR.** `--keep-temp` keeps the bitcode the compiler writes before LLVM optimises it **[source: cli/main.zig:9827-9837, cli/builder.zig:562]**. I disassembled it with `zig clang -cc1 -emit-llvm -disable-llvm-passes` (Zig 0.17.1). `fnsizes.py` counts the instructions of each function. These sizes are therefore before any LLVM inlining. The summaries are in `ir/summary.txt`.
- **Sizes and limits.** Sizes grew in steps (25, 50, 100, 150, 200, then 400 and 800 only for variants that had become fast). Each series stopped at its first build over 300 s. Builds ran one at a time.
- **Exit codes.** Exit code 2 means the build succeeded with warnings. The warnings are unused `min` parameters in the window-function shape.
- **Timing noise.** Other jobs were running on the machine (load average about 6 on 24 cores). The same 100-query baseline took 11.8 s in one run and 19.3 to 19.6 s in three later runs. Where a point was repeated I give the range. The ratios between variants were stable across repeats.
- **Program.** The probe is the 02 scaling program: six query shapes cycling (join with order and limit, group and aggregate, `EXISTS` subquery, window, left join, CTE). Each query is a function `q_i = |min| ….ready()`, and `main` calls each one once with a run-time value: `echo!(Sb.show("q_i", q_i(n)))`. `gen.py` reproduces `gen_scale3.py` of 02 and adds one option per factor.

## 2. Reproduction and phase breakdown

### 2.1 Baseline reproduction **[measured: gen_scale3.py, m.sh, phases.py]**

| Queries | Wall | Peak RSS | Type checking | Shared lowering + compile-time eval (reify translation) | Specializing (LIR) | LLVM optimise + emit | of which `MemCpyOptPass` | Binary |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 25 | 4.3 s | 0.50 GB | 0.29 s | 1.49 s | 0.03 s | 2.38 s | 0.28 s | 0.32 MB |
| 50 | 5.5 s | 0.53 GB | 0.16 s | 1.57 s | 0.04 s | 3.62 s | 0.93 s | 0.46 MB |
| 100 | 10.5 s (repeats: 11.8, 19.3, 19.6) | 0.56 to 0.61 GB | 0.17 s | 1.29 s | 0.06 s | 8.87 s | 4.63 s | 0.74 MB |
| 150 | 29.0 s | 0.65 GB | 0.24 s | 1.64 s | 0.09 s | 26.9 s | 20.7 s | 1.02 MB |
| 200 | 58.8 s (repeats: 95.7, 100.8) | 0.85 GB | 0.19 s | 1.78 s | 0.10 s | 56.6 s | 48.4 s | 1.30 MB |

- Parsing, type checking, the compile-time translation and Roc's lowering together stay under 2.5 s and barely grow. Linking takes under 25 ms.
- All of the growth is in "LLVM Optimize + Emit", and most of that is `MemCpyOptPass`. Its time grows by 3.3x, 5.0x, 4.5x and 2.3x per step. Fitted between 100 and 200 queries, it grows as n^3.4, and the whole build as n^2.3 to n^2.5. The next passes, instruction selection and `InstCombinePass`, grow roughly linearly (0.83 s to 1.54 s, and 0.68 s to 1.29 s).
- Memory stays under 1 GB, so this is a time problem, as 02 found.
- Dev builds (`--opt=dev`) take 2.4 s at 200 and 3.5 s at 400 **[measured: m.sh y200dev, y400dev]**. The dev backend does not use LLVM.

The earlier figure in 02 (23.6 s at 100) falls inside the range I measured. The machine load explains the spread.

### 2.2 Where the code is **[measured: ir.sh, fnsizes.py, ir/summary.txt]**

Pre-optimisation LLVM IR of the baseline:

| Program | Functions | Instructions in all | Largest function (`main`) | `memcpy` / `alloca` / `memset` in `main` |
| --- | --- | --- | --- | --- |
| 1 query | 277 | 16,447 | 1,352 | |
| 6 queries | 279 | 19,025 | 3,337 | |
| 50 queries | 296 | 44,363 | **28,328** | 5,732 / 5,635 / 4,527 |

- Each query adds about 550 instructions to `main`, and nothing to the other functions. The library functions (translator, renderer) are fixed in size.
- `main` contains 1,158 calls to `roc_builtins_allocate_with_refcount`, about 23 per query, and no calls to the `q_i` functions. In the IR, small-string literals and tag discriminants are stored into 112-byte tag-union slots, which are then boxed. That is the `Ast.Stmt` tree being built field by field at run time.
- **Calling each query twice doubles `main`** (3,523 to 6,809 instructions at 6 queries), and the build at 100 queries goes from 11.8 to 69.3 s **[measured: gen.py --calls 2]**. So the query body is copied into every call site. It is not shared.

## 3. One factor at a time

All rows are at 100 queries, with `--opt=speed` and run-time arguments, unless stated otherwise. The baseline at 100 is 10.5 to 19.6 s.

| Factor | Variant | Time | Peak RSS | `MemCpyOptPass` | Script / label |
| --- | --- | --- | --- | --- | --- |
| Optimisation | `--opt=dev`, 200 queries | 2.4 s | 0.61 GB | n/a | repeat.sh `g200dev` |
| Arguments | literal arguments (`q_i(0)`) | 2.3 s | 0.53 GB | none | gen.py `--args const` (`k100`) |
| Captures | no captured value at all | 1.7 s | 0.54 GB | none | gen.py `--args none` (`z100`) |
| Call sites | each query called twice | 69.3 s | 0.76 GB | 59.1 s | gen.py `--calls 2` (`c2_100`) |
| Size of each query | +4 `.filter` steps each | 10.5 to 15.3 s | 0.61 GB | | gen.py `--filters 4` |
| One result type | shape 0 only (largest AST) | 30.4 s | 0.62 GB | 22.5 s | gen.py `--shapes 0` |
| Shape, 50 queries each | shapes 0 / 1 / 2 / 3 / 4 / 5 | 9.1 / 7.4 / 10.0 / 3.5 / 5.7 / 5.3 s | 0.49 to 0.51 GB | | gen.py `--shapes k` (`sh*_50`) |
| Modules | queries in 5 modules | 18.1 to 21.9 s | 0.59 GB | 13.5 s | gen.py `--modules 5` |
| `main` split | 20-query helper functions | 14.0 to 23.3 s | 0.59 GB | | gen.py `--chunk 20` |
| Consumer | `show_inputs` (never reads the statement) | 4.2 to 5.0 s | 0.53 GB | 0.71 s | gen.py `--show Sb.show_inputs` |
| Consumer | `show_ok` (matches `Ok`/`Err` only) | 5.5 s | 0.53 GB | 1.24 s | gen.py `--show Sb.show_ok` |
| `read` closure | `Prepared` without the closure | 9.3 s | 0.58 GB | 3.80 s | `vN/` |

What the table shows:

- **Run-time captures trigger the growth.** With literal arguments, or with no captures, the whole call is evaluated at compile time and `main` stays small. This confirms 02. Shape 3 captures nothing, and at 50 queries it is the cheapest shape (3.5 s) for the same reason **[measured]**.
- **Neither the number of result types nor the number of modules matters.** One shape with one result type is slower, not faster, because shape 0 has the largest AST. Splitting into modules or into helper functions leaves the time within the noise. The helpers are each called once and are inlined back into `main` **[measured; the reason is inferred from §4.1]**.
- **The size of the AST value matters.** The shapes differ by up to 2.9x at equal counts, and the order follows the size of their AST.
- **Most of the cost comes from rebuilding the statement, not from rendering it.** A consumer that never reads the statement still pays something (4.2 to 5.0 s against 1.7 s with no captures), and the full renderer pays more. `main` at 50 queries is 15,174 instructions with `show_inputs` and 28,328 with `show` **[measured: ir/summary.txt]**.
- **The `read` closure is not the cause.** Removing it changes nothing measurable (vN: `main` 28,914 instructions at 50).

### 3.1 Controls without reify **[measured: gen_ctl.py, scale_ctl.sh]**

These programs contain the same `Ast.Stmt` values the translator produced, copied from `Str.inspect` output into `ctl/dump.out`, as ordinary Roc literals. Each `q_i = |min| { stmt: <literal>, inputs: [min + i] }` is called once from `main` and rendered with `Sb.stmt_text`. No `Code`, `Code.Bound` or reify translation takes part. On the 12-query check the rendered SQL has the same structure as the baseline's. Only the per-query integer constants differ, because the generator varies them differently.

| Control | 50 | 100 | 200 | 400 | 800 |
| --- | --- | --- | --- | --- | --- |
| `ast`: AST literal in the function | 5.8 s | 20.3 to 22.8 s (`MemCpyOpt` 9.2 s) | 75.1 s (`MemCpyOpt` 37.3 s), 0.77 GB | | |
| `topast`: AST literal as a top-level constant `a_i` | | 18.0 s | 68.8 s (`MemCpyOpt` 33.5 s) | | |
| `boxast`: AST literal behind `Box.box` | | 2.1 s | 2.3 s | 2.8 s | 4.3 s, 0.62 GB |
| `str`: SQL text literals | | 2.9 s | 4.4 s | 7.6 to 8.0 s | 14.5 s, 0.69 GB |

- Plain Roc grows exactly like the reify version, and slightly faster. **Reify is not the cause [measured].**
- A top-level constant behaves like the inline literal. Its binary is the same size as the inline literal's at both sizes (0.85 MB at 100, 1.52 MB at 200), so the constant is rebuilt at each use as well **[inferred]**.
- Putting the same value behind `Box` makes the growth disappear in plain Roc.

### 3.2 roc-reify-surrealdb **[measured: surreal/gen_surreal.py]**

I copied `src/` of roc-reify-surrealdb at `879a986` to `.tmp/build-time/surreal/`. The original was not touched. The probe generates N queries in four shapes taken from its `tests/CapturedTest.roc`, each with run-time arguments, and prints `to_script()`.

| Queries | 8 | 25 | 50 | 100 | 200 | 200, `--opt=dev` |
| --- | --- | --- | --- | --- | --- | --- |
| Time | 23.4 s | 27.0 s | 37.8 s | 47.9 s | 105.1 s | 3.8 s |
| `MemCpyOptPass` | | | | 9.2 s | 30.0 s | |
| `SROAPass` | 2.1 s | 2.7 s | 4.2 s | 5.1 s | 17.5 s | |
| Peak RSS | 0.89 GB | 0.99 GB | 1.04 GB | 1.22 GB | 1.52 GB | 0.76 GB |

Its `Ready` also carries a structured `statement` (`src/Surreal.roc:1798`). It has a larger fixed cost (23 s at 8 queries) and the same superlinear tail. `SROAPass` grows superlinearly there as well.

## 4. The cause

### 4.1 Mechanism, step by step

1. **The bound value is restored from the compiler's constant store.** Each call of a bound chain is lowered as `{ value: <restored compile-time value>, inputs: [..] }`. The input list is built from the captured locals **[source: postcheck/monotype/lower.zig:39213-39370, `boundCodeValue` / `boundCodeValueWith`]**. The restored value goes through `restoredStaticDataCandidateNode`. That produces a `static_data_candidate` holding two forms: a static-data id, and a `.runtime` form that rebuilds the value with constructors **[source: postcheck/monotype/lower.zig:49919-49968]**.
2. **Optimised builds expose that structure to SpecConstr.** `specConstrCloneInliningForOpt` gives `.all_calls` for `speed` and `size`, but only iterator fusion for `dev`: "Optimized builds let SpecConstr's value-aware clones chase known values through any direct call" **[source: cli/main.zig:13871-13881]**. SpecConstr models a candidate as a value tree with a `structure` pointer **[source: postcheck/monotype_lifted/spec_constr.zig:558-590]**, and builds constructor frames from the candidate's `.runtime` form **[source: spec_constr.zig:1886-1895]**. A frame like that lets a known record or tag be passed component by component into specialised clones. That would explain the field-by-field construction seen in the IR **[inferred]**.
3. **Bodies are copied into each call site.** In `speed` the inline mode is `.wrappers`: "Inline wrappers, and bodies the whole program calls exactly once" **[source: cli/main.zig:13863-13868, postcheck/solved_inline.zig:22-23, 235-260]**. A single-use `q_i` or `part_k` is therefore inlined into `main`. The `--calls 2` result shows the copy happens even when a query has two call sites. That points at SpecConstr's per-call clones rather than at the single-use rule. I could not separate the two (§4.4). **Later finding (§11.2):** a third step copies bodies too, after Roc: the LLVM backend marks small functions `alwaysinline` and the others `inlinehint` in a speed build, and LLVM's inliner copies them into each call site. This alone explains the `--calls 2` result.
4. **Static data is used only when nothing sees the structure.** When LIR lowering reaches a `static_data_candidate`, it emits a static-data read for any aggregate. It takes the `.runtime` form only for immediates or inside a static initialiser **[source: postcheck/solved_lir_lower.zig:7424-7451]**. So the construction code in `main` must come from step 2, before LIR lowering **[inferred]**. Behind a `Box`, the value stays a leaf. In `boxast` and SB the per-query code shrinks to about 50 to 76 instructions **[measured: vB50, vSB200]**.
5. **LLVM `MemCpyOptPass` is superlinear in function size.** The resulting `main` has thousands of `alloca`-to-`alloca` `memcpy` calls in straight-line code. The pass time grows about n^3 while its input grows linearly **[measured]**. The likely reason is that MemCpyOpt's MemorySSA clobber walks and its stack-move optimisation each scan uses or instructions across the whole function, once for each `memcpy`. That gives quadratic or worse behaviour in a single huge basic-block chain **[inferred, not profiled: the shipped binary is stripped, and no `opt` tool was available]**.

### 4.2 A second superlinear phase in Roc itself **[measured]**

When the LLVM cost is removed, Roc's own LIR passes ("Specializing → LIR Passes" in `--timings`) also become superlinear on a large `main`:
- SN variant (text rendered at compile time, no `Box`): 0.9 s at 400 queries and 17.6 s at 800, although the count of prepared statement rows only doubles (158,092 to 302,668).
- Minimal reproduction A (§7.1): 0.13 s at 50, 2.7 s at 100, 10.3 s at 200 and 16.5 s at 400.

The `--timings` counters do not say which LIR pass is responsible. The ones that rewrite on this input are join-parameter pruning and range proving **[inferred candidates]**. With the payload in `Box` (SB), "Specializing" stays at 0.1 s even at 800 queries.

### 4.3 Inherent in the fork, or fixable in the package?

- **The trigger is in the compiler**: Roc's optimised lowering together with LLVM. It happens with no reify at all (§3.1). It also happens in roc-reify-surrealdb (§3.2). I did not test whether stock upstream Roc behaves the same. The code involved (SpecConstr, static-data candidates, the inline policy) is general compiler code, not reify code **[inferred]**.
- **The package can avoid it** by keeping what each call rebuilds small and opaque to SpecConstr (§5).

### 4.4 What I could not determine

- **The exact step that copies the query body per call site** (SpecConstr clone, or single-use inline). Partly answered in §11.2: LLVM inlining, driven by the backend's `alwaysinline` and `inlinehint` attributes, does it at least for the code that uses the value. A build with every function `noinline` (`--debug`) takes 11 s instead of 26 s at 8 queries. The test was a patched compiler: the pinned source exported with `git archive`, with environment switches `ROC_PROBE_SPEC=iter` and `ROC_PROBE_INLINE=procedures` in the two policy functions. Its `zig build build-release -j6 --maxrss 38000000000`, capped at 40 GB, hit the 600 s time limit twice, with no output. I did not extend the limit, and I deleted the copy. This is the next step if a firmer diagnosis is needed. Build it on a machine without the time limit, or with a warm Zig cache.
- **Which part of `MemCpyOptPass` is quadratic.** There are no symbols in the release binary and no LLVM `opt` on the machine.
- **Whether upstream (non-fork) Roc has the same behaviour.**
- **Whether "+4 filters per query" matters.** The result (10.5 to 15.3 s) is inside the noise of the baseline.

## 5. Workarounds in the package design **[measured: scale.sh, repeat.sh]**

Each variant is a copy of the prototype with only `ready()` and the `Prepared` type changed. All produce byte-identical output to the baseline on the 12-query check (`logs/base12.out`). `--opt=speed`, run-time arguments, one call per query.

| Variant | `Prepared` payload | 100 | 200 | 400 | 800 | Peak RSS at largest | Binary at largest |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Baseline | `{ stmt : Try(Ast.Stmt, Str), read }`, rendered at run time | 10.5 to 19.6 s | 58.8 to 100.8 s | over 280 s (02) | | 0.85 GB (200) | 1.30 MB (200) |
| N | `{ stmt, keep }`, no closure | 9.3 s | | | | | |
| B | `Box({ stmt, read })` | 8.2 s | 11.4 to 11.8 s | 28.5 s | 94.6 s | 1.97 GB | 5.2 MB |
| S | `{ pg : Try(Str, Str), lite : Try(Str, Str), read }`, rendered in `ready()` | 2.8 s | 5.2 to 6.0 s | 12.2 s | 54.4 s | 1.13 GB | 1.33 MB |
| SN | S without `read` | 2.6 s | 4.1 s | 7.2 to 7.4 s | 31.6 s (LIR passes 17.6 s) | 1.07 GB | 0.91 MB |
| **SB** | **`Box({ pg, lite, read })`, rendered in `ready()`** | **4.1 s** | **4.6 to 5.5 s** | **6.3 s** | **10.1 to 11.5 s** | **1.08 GB** | **1.38 MB** |
| SB, `--opt=dev` | | | | | 5.8 s | 1.08 GB | 2.7 MB |

- **SB is the only variant that stays close to linear up to 800 queries.** It keeps the `read` closure, so result decoding is unaffected. `main` still holds all the queries, but at about 50 instructions each (10,160 at 200 queries), and no single pass dominates.
- **S alone** removes the AST from run time and makes the build about 10x faster at 200. The record and the closure are still rebuilt per call, though, so `MemCpyOpt` returns at 800.
- **B alone** hides the AST, but still grows to 95 s at 800. The boxed AST makes the binary much larger, and render specialisations remain.
- **Not workarounds.** Chunking `main`, splitting into modules, top-level constants, removing the closure, and a single result type all failed (§3).
- **A side benefit of SB.** Rendering moves from run time to build time. 02 measured that rendering costs 15 to 404 µs per call.

## 6. Recommendation for the package design

1. **`Prepared` should carry finished text, not an AST.**
   - `ready()` runs the renderer inside the compile-time translator, for the dialect the `db` type names. The prototype rendered both of its dialects.
   - The payload is the SQL text, the slot plan (the order of the input slots and their types) and the `read` decoder.
   - The `Ast` stays a compile-time data structure for translators, plugins and transforms.
   - This means plugin node rendering and statement transforms must run at compile time. 02 already places them in the translator. A `Prepared` built at run time (the dynamic `Dyn` path) can still render at run time, since it has no compile-time value to rebuild.
2. **Put the payload behind `Box`:** `Prepared(db, out) :: Code.Bound(Box({ sql : Try(Str, Error), slots : …, read : … }))`. The accessors unbox. That hides the payload from SpecConstr's value chase and keeps each call to an input list and one static-data read.
3. **If a structured statement must reach run time** (for example for `then`/`transaction` composition, as in roc-reify-surrealdb's `Ready.statement`), keep it inside the same `Box`, and prefer text fragments to an AST. Variant B shows that a boxed AST is acceptable to about 400 queries but not beyond.
4. **Keep the per-call path one large function** (§11.2). A method that a query's call site calls, such as `request` or `run!`, must not be a chain of small functions: in a speed build each small function is copied into every call site. Put the chain in one body of more than 32 LIR statements, or with a loop, so that the call site keeps a call.
5. **Keep sorts, `Str.inspect` of large types and other large generic code out of the run-time path where a simpler form does the job** (§11.3). Each element type of `List.sort_with` adds 10,000 to 18,000 LLVM instructions to every program.
6. **Add a release-build budget test to Phase 0, as 02 M8 proposes.** Build a generated 400-query program with `--opt=speed` and fail above, say, 30 s. SB takes 6.3 s at 400.
7. **Report the compiler behaviour as fork issue F5** using §7 (not filed, as instructed). The package workaround does not depend on the fix.

## 7. Minimal reproductions (no reify)

### 7.1 Reproduction A: one file, Roc's LIR passes **[measured: repro/gen_repro.py]**

`python3 repro/gen_repro.py N r.roc 8` writes one headerless file (default Echo platform). It contains:
- a nominal `Expr` tag union (`Col`, `Lit`, `Cmp`, `All`, `Call` with six record fields);
- a recursive `render : Expr -> Str`;
- N functions `q_i = |x| All([...8 Cmp nodes..., Cmp({ op: "=", left: Col(..), right: Lit(x) })])`, each called once from `main!` as `echo!(render(q_i(n)))`.

| N | 50 | 100 | 200 | 400 |
| --- | --- | --- | --- | --- |
| `roc build --opt=speed` | 1.2 s | 4.6 s | 15.0 s | 26.6 s |
| "Specializing" (LIR passes) | 0.13 s | 2.7 s | 10.3 s | 16.5 s |

The variant with a wider node type gives the same numbers (1.3 / 4.4 / 15.5 s at 50 / 100 / 200, `repw*`).

### 7.2 Reproduction B: plain-Roc constant aggregates, LLVM `MemCpyOpt` **[measured: gen_ctl.py ast]**

`python3 gen_ctl.py N c.roc ast` in `.tmp/build-time/ctl/`. It needs `Ast.roc` (plain data types) and uses `Sb.stmt_text` only as an ordinary renderer.

- **Times:** 5.8 s at 50, 20 to 23 s at 100, and 75 s at 200. `MemCpyOptPass` takes 1.0 s, 9.2 s and 37.3 s of that.
- **Box contrast:** the same program with `Box.box` around each literal (`gen_ctl.py N c.roc boxast`) takes 2.1 to 4.3 s from 100 to 800.

An attempt to make B self-contained by printing with `Str.inspect` instead of the renderer failed as a reproduction. The derived `inspect` code dominated (40 to 60 s flat), so that variant does not isolate the problem.

### 7.3 Sketch of a compiler fix **[inferred]**

1. **SpecConstr:** do not expand a `static_data_candidate` (or a closed constant aggregate) into constructor frames when it exceeds a node budget. Treat it as an opaque leaf, as it already treats a stored list (`spec_constr.zig:1800-1810`), so that the value is read from static data. A small known record can still be scalarised.
2. **Closed constant aggregates in function bodies** (control `ast`): hoist them to static data in optimised builds, as is already done for values restored from the constant store.
3. **Inline policy:** add a size budget to single-use inlining and to SpecConstr's `all_calls` chase. In the LLVM backend, `computeInlineEverywhere` (`backend/llvm/MonoLlvmCodeGen.zig:4036`, rule at 4111) marks every wrapper of 32 statements or fewer `alwaysinline` with no count of call sites, and all other functions `inlinehint` (§11.2). A wrapper that has many call sites, or whose callees are wrappers too, should not be forced inline. The current rule is "deliberately complete rather than budget-based" (`lir/single_use_inline.zig:3`; `solved_inline.zig` has no budget). A large `main` should keep calls to large single-use bodies.
4. **LLVM side:** emit fewer `alloca`-to-`alloca` `memcpy` calls when building aggregates (store fields directly into the destination). An alternative is to cap MemorySSA walks for very large functions. The quadratic behaviour of `MemCpyOptPass` on huge straight-line functions could also be reported to LLVM. That needs a profile, which I could not take.
5. **Roc LIR passes:** find the pass that is superlinear in procedure size (reproduction A, `--timings` "LIR Passes"). Join-parameter pruning and range proving are the candidates.

## 8. Files

All of these are in `.tmp/build-time/`:

| Path | Purpose |
| --- | --- |
| `m.sh` | One capped, cold build with `--timings`. Appends to `results.txt` |
| `phases.py` | Phase rows and top LLVM passes from a `--timings` log |
| `ir.sh`, `fnsizes.py`, `ir/summary.txt` | Pre-optimisation LLVM IR and per-function sizes |
| `gen.py`, `gen_scale3.py` | Probe generators (02 baseline plus one option per factor) |
| `scale.sh`, `scale_ctl.sh`, `repeat.sh` | Size series and repeats |
| `Sb.roc` (+ `show_inputs`, `show_ok`), `vN/`, `vS/`, `vSN/`, `vB/`, `vSB/`, `vM/` | Prototype copies, one per variant (`Sb.roc` differs) |
| `gen_ctl.py`, `ctl/` | Non-reify controls, and `dump.out` with the AST literals |
| `surreal/` | Copy of roc-reify-surrealdb `src/` and its probe generator |
| `repro/gen_repro.py` | Reproduction A |
| `results.txt`, `logs/` | Raw results and `--timings` output |

Build outputs, caches, IR files and the fork source copy were deleted after measurement.

## 9. Stock upstream Roc **[measured: .tmp/build-time/upstream/run.sh, upstream/results.txt]**

Added after the main investigation. Three compilers, on the same two no-reify reproductions, with `--opt=speed` and cold caches, one capped build at a time:
- **fork**: the pinned reify nightly `ee91030`.
- **s15**: the stock upstream nightly `nightly-2026-11-15-f25da45`. Commit `f25da45` is the upstream base of the fork pin.
- **s18**: the stock upstream nightly `nightly-2026-11-18-a520eed`, the newest one.

Reproduction B (`c_ast_N`) uses a plain copy of the renderer (`upstream/Sb.roc`, lines 930 to 1169 of `ctl/Sb.roc`), which has no `Code` types. On the 12-query check, all three compilers print byte-identical output.

| Program | fork | s15 | s18 |
| --- | --- | --- | --- |
| A `r50` / `r100` / `r200` | 0.9 / 3.5 / 11.1 s | 0.9 / 3.4 / 10.8 s | 0.9 / 3.4 / 10.0 s |
| A "Specializing" at 200 | 7.4 s | 7.5 s | 6.6 s |
| B `c_ast_50` | 5.5 s (`MemCpyOpt` 0.9 s) | 5.0 s (0.7 s) | 10.1 s (4.0 s) |
| B `c_ast_100` | 17.1 s (5.1 s) | 19.3 s, 17.2 s, 19.8 s (6.3, 5.3, 7.2 s) | 53.8 s, 44.5 s, 44.3 s (35.5, 28.8, 27.3 s) |
| B `c_ast_200` | 90.4 s (54.9 s), 0.78 GB | 96.6 s (59.4 s), 0.76 GB | 223.4 s (179.7 s), 1.05 GB |
| B boxed, `c_boxast_200` | 2.1 s | 2.2 s | 2.8 s |

- **Stock upstream at the fork's base behaves the same as the fork.** Both reproductions match within noise. The growth is upstream Roc behaviour, not something reify added **[measured]**.
- **The newest upstream nightly is worse.** For reproduction B, `MemCpyOptPass` takes 3 to 5x longer and the whole build 2 to 2.5x longer. The two repeats at 100 queries confirm this (44 s against 17 to 20 s). Reproduction A, the LIR-pass growth, is unchanged **[measured]**. There are 902 upstream commits between the two nightlies, with no nightlies in between, so the change is not bisected. The candidates are the `backend-perf-3` and `backend-perf-4` merges (#13108) and `in-place-list-update-loops` (#13090) **[inferred from merge titles only]**. When the fork is next rebased onto upstream, it will inherit this regression.
- **The `Box` workaround holds on all three compilers** (2.1 to 2.8 s at 200).
- Another session's `zig build` ran on the machine throughout. Treat single points as ±30%; the regression is larger than that and repeats.

## 10. Upstream regression issue **[measured: .tmp/regression-repro/gen.py, m.sh, run.sh, results.txt]**

Filed as https://github.com/roc-lang/roc/issues/13234. The issue body is `.tmp/regression-repro/issue.md`. No existing issue matched: #13180 (LLVM cost in general) and the closed #12505 (SpecConstr aggregate copies) are related, but neither is this regression.

The reproduction is one headerless file with no imports, written by `gen.py N out.roc [box]`. It has an 8-field `Select` record inside `Stmt := [Select(..)]` and `Try(.., Str)`, a 6-variant `Expr`, and a renderer that returns `Try(Str, Str)`. N single-use `q_i` return the constant tree with `inputs: [x + i]`. Results with `--opt=speed`, cold cache, stock nightlies (total, then `MemCpyOptPass`):

| N | 11-15 (`f25da45`) | 11-18 (`a520eed`) |
| --- | --- | --- |
| 100 | 7.6 / 6.3 s (0.15 / 0.11 s) | 10.8 / 10.3 s (1.9 / 2.6 s) |
| 200 | 32.6 / 22.0 s (1.3 / 0.3 s) | 41.4 / 32.0 s (12.0 / 8.0 s) |
| 300 | 33.0 s (0.9 s) | 59.5 s (24.3 s) |
| 400 | 38.0 / 39.0 s (1.3 / 1.0 s) | 140.4 / 102.4 s (88.4 / 50.7 s) |
| 200 / 400 with `Box.box` | 1.0 / 1.7 s | 1.3 / 1.8 s |

- Both nightlies print byte-identical output at N = 400.
- Most of 11-15's own time is "Specializing" (4 s at 100, 29 s at 400), the LIR-pass growth of §4.2 and §7.1. It is the same on both nightlies.
- In the reproduction, 11-15's `MemCpyOptPass` stays near 1 s, so the reproduction mainly shows the part that is new in 11-18. The pre-existing `MemCpyOpt` growth on 11-15 shows only in the larger programs of §9.
- Reduction findings **[measured, intermediate variants in .tmp/regression-repro/exp/]**:
  - With the tree as a bare record (no `Stmt` and no `Try` wrapper), both nightlies are slow in `MemCpyOptPass`.
  - With a `Str`-returning renderer, or with a smaller tree and record, the growth is no longer superlinear.
  - The `Dialect` record, `I128` and the closure field are not needed.

## 11. roc-reify-surrealdb: the fix applied **[measured: .tmp/build-time/box/run.sh, m.sh, results.txt labels `box_*`]**

Added after §10. I applied the `Box` workaround of §5 to roc-reify-surrealdb (`src/` at `879a986`), measured it, and then removed the bottlenecks that remained. The probe is `surreal/gen_surreal.py` of §3.2: four shapes from `tests/CapturedTest.roc`, each query called once with run-time arguments, its `request()` printed with `to_script()`. Fork compiler `ee91030`, `--opt=speed`, cold cache, 16 GB cap, one build at a time, load average 3 to 6.

### 11.1 Results

| Variant of `src/` | 8 | 100 | 200 | 400 | 800 |
| --- | --- | --- | --- | --- | --- |
| Before (`879a986`) | 29.5 s | 44.1, 53.3 s | 80.5 s | 200.1, 255.3 s (`MemCpyOpt` 95 to 144 s) | not run |
| `Box` only: `Code.Bound(Box(Try(..)))` for `Prepared` and `Watch` | 33.7 s | 54.4, 54.8 s | 78.6 s | 154.9, 170.0 s | |
| `Box` and a self-calling `filled_binds` | 25.9 s | 27.9, 28.4 s | 34.6 s | 42.8, 47.5, 49.3 s (`MemCpyOpt` 9.3 s) | 106.4 s (`MemCpyOpt` 45.5 s) |
| `Box` and one-call `request` (v2) | 27.0, 28.0 s | | 28.4 s | 33.3 s (`MemCpyOpt` 1.6 s) | 46.0 s (`MemCpyOpt` 8.1 s) |
| v2 and no `ValueMap.from_list` in `Ql.cbor` (v3) | 22.0, 22.6 s | | | 31.2 s | 45.5 s |
| v3 without the self-calling `filled_binds` (v4, **final**) | 22.6, 23.2 s | 23.5 s | 25.0 s | 29.4, 29.7, 31.0 s | 44.3 s (`MemCpyOpt` 8.5 s) |

- **Final:** 400 queries build 7 to 8 times faster, and 800 queries in 44 s. Peak memory at 400 is 1.25 GB, against 2.4 to 2.5 GB before.
- **Other modes at 400, before against final:** `--opt=dev` 4.6 s against 4.1 s, `--opt=size` 14.6 s against 12.5 s. Dev binaries are larger with the `Box` (3.7 MB against 2.1 MB).
- **Output:** the 100-query probe prints byte-identical output before and after, in dev and speed builds, with 0 and with 3 arguments.
- **The shape now:** most of the time is a fixed cost of about 22 s (the library's own code, §11.3). From 400 to 800 queries, `MemCpyOptPass` still grows (1.6 s to 8.5 s), on the code that remains per call site (§11.2).

### 11.2 Second cause: the LLVM backend's inline policy **[source, measured]**

`Box` alone gave little here: no gain at 100, and 155 to 170 s at 400. The constant payload was no longer rebuilt, but each call site still had about 1,350 machine instructions in `main` **[measured: disassembly of the 50-query binaries]**. The cause is after Roc's own passes:

1. In a speed build, `addInliningAttrs` marks each procedure `alwaysinline` when `computeInlineEverywhere` selects it, and `inlinehint` otherwise. A size build adds neither. A diagnostics build (`--debug` with the default platform) marks all `noinline` **[source: backend/llvm/MonoLlvmCodeGen.zig:3997-4012; cli/main.zig:9787]**.
2. The selection takes every "wrapper", a body of 32 LIR statements or fewer with no loop, with no count of call sites. It also takes every "leaf" of 400 expanded statements or fewer that calls nothing **[source: MonoLlvmCodeGen.zig:245-249, 4111-4116]**.
3. roc-reify-surrealdb's `Prepared.request` was a chain of wrappers: `request` → `statement` → `ready_statement(ready_of(..)?)` → `Statement.request` → `Request.of` → `Ql.vars`. All of them were copied into each call site, together with the moves of the large `Try` values between them. That was about 430 instructions per query even after `filled_binds` (below) kept the inner slot loop out of line.
4. LLVM never inlines a function that calls itself, and it keeps a call to an `inlinehint` function whose cost is high at a site that is not the only one.

Evidence:
- The same 400-query program with 2 call sites instead of 400 builds in 42.8 s before and 46.7 s with `Box`.
- With every function `noinline` (`--debug`), the 8-query probe builds in 11.0 to 11.3 s, against 26.2 s without it. `--debug` is not a fix: it is a diagnostics build.
- **Package fix (final):** `Prepared.request` and `Prepared.statement` call one function each (`prepared_request`, `prepared_statement`). Each does the work of `ready_of`, `ready_statement` and `Statement.request` in one body. That body is more than 32 statements, so it is `inlinehint`, and LLVM keeps the call. Each call site then has about 120 instructions: the input list that the compiler builds for `Code.Bound`, one call, and the caller's own code.
- **Intermediate fix, removed:** a non-tail-recursive `filled_binds` (LLVM does not inline a function that calls itself) gave 43 to 49 s at 400. With the one-call `request` it makes no difference (v3 against v4), so the final code uses the original `fold`.

### 11.3 The fixed cost **[measured: `--debug --keep-temp` IR, DISubprogram names]**

At 8 queries the program has 191,000 LLVM instructions in 1,067 functions before optimisation.

- **The builtin sort is the largest part: about 84,000 instructions** (`quad_swap`, `flux_partition`, `tail_swap`, `cross_merge` and others). There are two copies, one per element type, of 11,000 to 18,000 instructions for `quad_swap` alone. Their callers are all in roc-cbor:
  - `Cbor.encode` (Cbor.roc:1248), which compiles the sort of the `Sorted` key order also when the order is `Given`.
  - `Cbor.parse_with` → `dedup_entries` (`canonical_with`), the duplicate-key check of the reader.
  - `Cbor.ValueMap.from_list` → `first_duplicate`, which shares a copy with `Cbor.encode`.

  These are on the paths that send a request and read result rows (`row_of`, `result_rows`), which every program has: each `Prepared` holds its `read` closure in the static payload. Removing them needs a change in roc-cbor, for example an encoder path that does not refer to `sort_maps`, and a duplicate-key check that does not sort. **Not done; a roc-cbor finding.**
- **`Ql.cbor` used `Cbor.ValueMap.from_list` for every object**, so also for the `vars` of every request. Its error carried the key as a `Cbor.Value`, and `Ql.cbor` printed it with `Str.inspect`. That pulled in the inspect code of any `Cbor.Value` (two functions of 2,600 instructions, `Cbor.ValueMap.to_inspect` 1,950), the key encoder `put_value` (1,920) and `first_duplicate`. **Package fix:** a check of the names with `List.any` (an object has few fields), then `ValueMap.empty()` and `insert`, as `Diff.vmap` already did. The error text is built from the name, and a test checks that it equals the old `Str.inspect` text and names the same field. The IR loses 9,400 instructions, but only 2,100 of them are sort code. Build time at 8 queries: 22.0 to 23.2 s against 27.0 to 28.0 s.
- The other large items are `Str.inspect` of the probe's own error branch (6,900 instructions, not the library), `Translate.captured` (3,300), `Ql.cbor` and `Ql.literal`.

### 11.4 What a package can do, in short

1. Put the payload of a `Code.Bound` behind `Box` (§5).
2. Make the per-call path one function of more than 32 LIR statements. A chain of small methods is copied into every call site.
3. Keep large generic code, such as sorts and `Str.inspect` of large types, out of what every program compiles.
4. Measure with a budget test. roc-reify-surrealdb has `scripts/build_budget.sh`: 400 queries with `--opt=speed` in 60 s, opt-in with `BUILD_BUDGET=1 scripts/all_tests.sh`.
