# F1: `Code.refuse_or`, a refusal that is a compile error or a value

Status: implemented in the fork at 087c3cb249 (2026-11-28), and the package uses it. Filed as https://github.com/Karakatiza666/roc/issues/9 on 2026-11-19 (the public issue omits local paths and references to the design documents). Written in Phase 0 of roc-reify-sql-builder (05 §15, §16 F1), as the user decided in 03 U4 and P3.
Compiler: the `reify` fork at `ee91030491d78fa5367d82222cb4c2fe0781c5cb` (`nightly-reify-2026-11-15-ee91030`). Source references below are `path:line` at that commit (read with `git show ee91030:<path>` in a local checkout of `Karakatiza666/roc` that is at a later commit).

## 1. The problem

A translator refuses a function it has no form for in one of two ways, and each is wrong in one of the two regimes in which a translator runs (`docs/langref/reifying.md`, "Refusals"):

| | Compiler runs the translator (a top-level value, a bound chain) | Program runs the translator |
| --- | --- | --- |
| `code.refuse_at(at, why)` | `translation refused` at the source line of the node. **Wanted** | **The program crashes** with `why`. No report, no way to recover |
| `Err(Unsupported(why))` | The build succeeds; the error surfaces only when the program runs. **Compile error lost** | A value the caller can handle. **Wanted** |

A translator cannot pick per regime, because nothing tells it which regime it is in. `refuse_at`'s own documentation states the split (`src/build/roc/Builtin.roc:23933-23939`): "A translator that runs while the compiler evaluates a top-level value stops there ... A translator that runs when the program runs crashes with `message`."

For a query builder this matters. roc-reify-sql-builder renders every statement at compile time, so almost every refusal is a compile error. But a chain can still run when the program runs: a local builder under a run-time `if`, or a chain whose receiver depends on a run-time value (01 §7.3, probes `f_a`, `f_b`). There, an unsupported clause crashes the application instead of returning `Err(Unsupported)`. 02 §4.2 tried three package-side workarounds; none kept both behaviours:

| Attempt | Result |
| --- | --- |
| Make every builder step a `Code.Bound` | Compile errors kept, but chains with several captures break (`cannot bind this captured value`) |
| Return `Err` instead of refusing | No crash, but compile errors are lost |
| Keep `refuse_at` | The crash stays |

The package's API keeps users out of the run-time regime by a rule (05 §10.3: no builder function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes a plain run-time argument outside a lambda), but a rule is not a guarantee, and `expect` tests of a translator cannot test a refusal at all (they run in the run-time regime, §2).

## 2. Reproduction

Three files, in `docs/proposals/F1-refuse-or/`. `Calc.roc` is a translator that turns `|x| x + 1` into SQL text and refuses anything else with `refuse_at`:

```roc
Calc :: {}.{
	to_sql : Str, Code(F64 -> F64) -> Str
	to_sql = |label, code| {
		row = code.graph().root_row()
		match Calc.root(row) {
			Ok(text) => "${label}: ${text}"
			Err({ node, why }) => code.refuse_at({ row: row.id, node }, why)
		}
	}
	# root and node_sql walk row.nodes and name the refused node (see the file)
}
```

`at_build.roc` calls it in a top-level constant, so the compiler runs it:

```roc
at_build : Str
at_build = Calc.to_sql("const", |x| x.sqrt())
```

`at_run.roc` calls it with a label known only at run time, so the program runs it:

```roc
at_run : Str -> Str
at_run = |label| Calc.to_sql(label, |x| x.sqrt())

main! = |args| {
	label = if (args.len() > 1) "many" else "one"
	echo!("before\n")
	echo!("${at_run(label)}\n")
	echo!("after\n")
	Ok({})
}
```

Output on the pinned compiler (2026-11-19):

```text
$ roc check at_build.roc
── ✗ translation refused ───────────────────────────────────── at_build.roc:6:37

A translator refused code that this expression built.

at_build = Calc.to_sql("const", |x| x.sqrt())
                                    ^^^^^^^^

The translator gave this reason:

    `sqrt` has no SQL form

── 1 error and 0 warnings ───────────────────────────────────────── at_build.roc
[exit 1]

$ roc check at_run.roc
No errors found in 32ms for at_run.roc
[exit 0]

$ roc at_run.roc
before
Roc application crashed with this message:

	`sqrt` has no SQL form

[exit 1]
```

`roc build --opt=speed` of `at_run.roc` gives the same crash when the binary runs. An `expect at_run("t") == "t: x + 1"` under `roc test` also crashes ("Roc application crashed ... ✗ fail"), so expects run translators in the run-time regime: today a test can observe neither a refusal nor a fallback.

## 3. Proposed API

**A breaking change: `refuse_or` replaces `refuse_at`.** The fork then has one refusal primitive, not two. The fallback is a function, called only when the program runs the translator:

```roc
## Refuse node `at.node` of row `at.row` when the compiler runs this translator:
## the build stops with `message` at every place in the source the node came
## from. When the program runs the translator, return `fallback({})`.
refuse_or : Code(_fn), { row : U32, node : U32 }, Str, ({} -> a) -> a
refuse_or = |Code.(inner), at, message, fallback| code_refuse_or(inner.site, at.row, at.node, message, fallback)
```

It goes in place of `refuse_at` on `Code` (`Builtin.roc:23933-23941`), `Code.Inlined`, `Code.Outlined` and `Code.Lawful` (`Builtin.roc:24698-24701`, `24770-24774` and `24817-24821`). `refuse_at` is removed, with no wrapper.

A translator writes its error once and gets both behaviours:

```roc
Err({ node, why }) => code.refuse_or({ row: row.id, node }, why, |_| Err(Unsupported(why)))
```

A translator that has no value to return (for example a generic result type `a`) states the crash explicitly. That is today's `refuse_at` behaviour, now visible at the call site:

```roc
code.refuse_or(at, why, |_| crash why)
```

**Why the fallback is a function.** Roc evaluates arguments eagerly. With a plain value, a fallback that crashes would crash while the compiler runs the translator, before the refusal is reported, so `refuse_at` could not be expressed at all. With `{} -> a`, the compiler never calls the fallback, and the program calls it only at a refusal.

**Why not keep `refuse_at`.** Its only distinct behaviour is crashing at run time, and `|_| crash why` expresses that. Keeping both would leave two primitives, two lowerings and two sets of docs for one concept. It would also make the crash the default that every new translator reaches for first.

**Migration.** Each call site changes mechanically from `code.refuse_at(at, why)` to `code.refuse_or(at, why, |_| crash why)` (unchanged behaviour). A site whose result is a `Try` should change to `|_| Err(..)` instead. Known call sites at `ee91030` (`git grep -c refuse_at`):
- the four definitions in `src/build/roc/Builtin.roc`;
- the refusal tests in `test/cli/` (`StagedRefusal*.roc`, `staged_refusal/`, `StagedCut/`, `StagedChainRootRefusal.roc`, `StagedBoundGenericRefused.roc`, `StagedBuiltinRefusalNoHint.roc`, `StagedIntrinsicRefusalHint.roc`, `StagedCodeHiddenHelpers.roc`, `IntrinsicPackage/refused.roc`);
- the LSP tests that list `Code` members (`src/lsp/test/headerless_app_test.zig`, `completion_modules_test.zig`);
- `docs/langref/reifying.md`, `docs/reifying-overview.md`, and the `examples/reifying/*/README.md` files;
- outside the fork: 4 call sites in roc-reify-surrealdb, and 1 in this package's frozen prototype (`proto/`).

In roc-reify-sql-builder this is the one change that turns the remaining run-time crash into `Err(Unsupported(..))`: `Prepared` already holds `Try(Payload, Sql.Error)` inside its `Box` for this reason (05 §4.6), and `run!` returns that error.

**Rejected alternative: a public regime query** (`Code.regime : {} -> [CompileTime, RunTime]`, the "equivalent" in 05 §16). It is more general, and that is the problem: any translator could then compute different results in the two regimes, so a value computed at compile time could differ from the same expression computed at run time. `refuse_or` confines the difference to one place: the run-time result is `fallback` exactly where the compile-time result is a compile error, so no program ever observes both.

## 4. Semantics in both regimes

| Regime | When | `code.refuse_or(at, message, fallback)` |
| --- | --- | --- |
| Compile time | The compiler evaluates the translator: a top-level value, a chain bound with `Code.Bound` whose inputs it can fix, a chain called with constants (`roc check`, `roc build`, `roc run`, `roc test` alike) | Exactly `refuse_at`: the evaluation stops, the compiler reports `translation refused` with `message` at the node's sources and the calls that reached it, and the command fails. `fallback` is never called |
| Run time | The program evaluates the translator: a chain that depends on a run-time value, and top-level `expect`s under `roc test` (§2) | Returns `fallback({})`. Nothing is printed, and nothing crashes unless the fallback itself crashes |

Properties:
- **No observable difference except at refusals.** A program in which no translator refuses behaves as today.
- **Every compile-time refusal is still an error.** A build cannot succeed with a `fallback` computed at compile time, because the compile-time regime never returns it.
- **Translators become testable.** An `expect` under `roc test` sees `fallback`, so a translator's refusal reason can be asserted (`expect at_run("t") == Err(Unsupported("`sqrt` has no SQL form"))`), which `refuse_at` cannot offer (`reifying.md`, "Test with `expect`: No").
- **The type is the fallback's.** `refuse_or` returns `a`, the fallback's result type, so the translator's result type stays honest. A crashing fallback (`|_| crash why`) still fits any type.
- **Constant folding.** If an optimisation evaluates a run-time call with constant arguments at compile time, that evaluation is in the compile-time regime and refuses, which is what `refuse_at` does today (05 §4.8: "A chain the compiler can evaluate with constant arguments also runs at compile time"). An optimiser must not fold a `refuse_or` in a way that picks `fallback` at compile time; the implementation below makes that impossible because the choice is made by the host, not by the code.

## 5. Where it goes in the fork

`refuse_at` today: `Builtin.roc:23940-23941` calls the low-level `code_refuse` (`src/base/LowLevel.zig:672-677`, effect class at `:1444`; name table `src/canonicalize/BuiltinLowLevel.zig:192`). Lowering turns it into a `crash` statement whose `CrashExtra.refusal` names the site, row and node: `src/postcheck/solved_lir_lower.zig:8741-8749` and `src/postcheck/boxy/body.zig:9959-9968`. No backend sees the operation (`src/eval/interpreter.zig:6432`, `src/backend/llvm/MonoLlvmCodeGen.zig:5804`, `src/backend/dev/LirCodeGen.zig:4909`, `src/backend/wasm/WasmCodeGen.zig:13181`). At run time the crash reaches `roc_builtins_code_refused_str` (`src/builtins/dev_wrappers.zig:688-694`), which first tells the compiler's process which node was refused, through a recorder resolved weakly (`dev_wrappers.zig:674-687`; the symbol `roc_code_refused`, `src/builtins/in_process_host.zig:56-69`), and then crashes. The compile-time host keeps that node to report it (`src/eval/compile_time_host.zig:146-149`). "Anywhere else it is an ordinary crash" (`dev_wrappers.zig:690-691`).

So the fork already distinguishes the regimes in one place: whether a refusal recorder is installed. Two ways to build `refuse_or` on that:

**A. Ask the host (recommended).** Add a low-level `code_refuse_or(site, row, node, message, fallback)`. Lower it, in both lowerings where `code_refuse` is lowered today, to:

```text
if roc_code_refusal_active() then <the code_refuse crash statement, as today> else fallback({})
```

`code_refuse_or` replaces `code_refuse`; the low-level `code_refuse` and its name-table entry are removed with `refuse_at`.

where `roc_code_refusal_active` is a builtin that returns whether `in_process_host.codeRefusalRecorder()` (or the weak `roc_code_refused` symbol) is present, resolved exactly as `codeRefusalRecorder` is. The compile-time host installs the recorder, so the compiler refuses; a built program has none, so it returns `fallback`. One lowering serves every backend and every opt level, and the generated code is the same in both regimes, which matters because compile-time code is "the code a dev build compiles" (`src/eval/compile_time_finalization.zig:929-950`, comment in `compileTimeTarget`). Open point for the maintainer: whether the recorder can be installed while a program (not a compile-time evaluation) runs inside the compiler's process, for example `roc run` or `roc test` with the dev backend. If it can, the predicate must be "a compile-time evaluation is active" (the `enter`/`leave` state of `in_process_host`), not merely "a recorder exists"; §2 shows `roc test` expects currently crash rather than report, which suggests the recorder is not active there.

**B. A lowering flag.** Add a `TargetConfig` field, as `zero_dict_seed` is (`src/lir/checked_pipeline.zig:223`, passed to the lowerer at `:1755` as `dict_seed_mode`, `solved_lir_lower.zig:67-70`, used at `:8751`), set only in `compileTimeTarget`. The lowerer turns `code_refuse_or` into the refusal crash for the compile-time target and into `fallback` otherwise. Simpler, but `zero_dict_seed` is also set for dev builds (`src/cli/main.zig:13883-13890`, `zeroDictSeedForOpt`), so it cannot be reused; and any reuse of lowered or compiled procedures between the compile-time target and a program target (dev code keys, `siteCodeKeysForOpt`) would have to key on the new flag.

Either way: `Builtin.roc`'s four `refuse_at`s become `refuse_or`s with docs; `reifying.md` "Refusals" is rewritten around the one primitive; tests in `src/cli/test/parallel_cli_runner.zig` beside the existing refusal tests (`:4183`, `:4393`, `:4399`, `:4586`): `roc check` of `at_build` with `refuse_or` reports `translation refused` at 6:37; `roc run`, `roc build --opt=dev` and `--opt=speed` of `at_run` print the fallback and exit 0; `roc test` of an `expect` over `at_run` passes against the fallback.

## 6. What the package does until then

It keeps `refuse_at` and the API rule of 05 §10.3, and documents the crash. When `refuse_or` lands, the translator's refusal sites change from `refuse_at(at, why)` to `refuse_or(at, why, |_| Err(Unsupported(why)))`, and the package's must-not-compile harness gains a run-time case that asserts `Err(Unsupported)`.
