# Phase 0 findings

Date: 2026-11-19. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Machine: the development machine of 05 (24 cores; load average 4.7 to 6.7 during the runs).

This file records what Phase 0 (05 §15) found while building the package skeleton, the build budget, the must-not-compile harness and the CI. Where 05 turned out to be incomplete or wrong, the entry says what was done instead; each choice is the smallest one faithful to 05. 05 stays the design; these entries are inputs to its next revision.

## 1. Exit test

| Part of the exit test (05 §15) | Result |
| --- | --- |
| Both budget programs build within the limits of 05 §14.3 | **Pass**, twice (table below) |
| The harness runs the probes of 05 | **Pass**: the 6 must-not-compile probes of Appendix A and 4 of its compiling probes as controls, plus 3 package cases and 2 package controls; 15 of 15 |

Build budget (`scripts/build_budget.sh`; cold cache, one build at a time, each in its own 16 GB scope):

| Build | Limit | Run 1 (17:37 UTC) | Run 2 (17:45 UTC, from `scripts/ci_local.sh --budget`) | 05 §14.3 |
| --- | --- | --- | --- | --- |
| 400 static queries, `--opt=speed` | 30 s, 4 GB | 6.89 s, 0.83 GB | 6.31 s, 0.82 GB | 8.2 s, 0.83 GB |
| 400 dynamic queries, `--opt=speed` | 150 s, 4 GB | 82.3 s, 1.66 GB | 79.7 s, 1.63 GB | 91 s, 1.7 GB |
| 400 dynamic queries, `--opt=dev` | 15 s, 8 GB | 6.32 s, 1.00 GB | 6.44 s, 1.02 GB | 7.0 s, 1.0 GB |

Memory is the peak RSS of the largest process (as 05 measured it with `/usr/bin/time`); the script also records the scope's `memory.peak`, which was lower in every run. Every query of every program rendered (400 `SQL` lines, no render or bind error).

## 2. Findings

### F-0.1 Stock SQLite 3.37.2 has no `json_each`; the floor needs JSON1 (affects 05 §5.3, §8, 03 U1)

The 3.37.2 that 02 and 05 tested is Ubuntu 22.04's build (the `libsqlite3.so.0` of the core22 snap, package `3.37.2-2ubuntu0.7`). It is compiled with `ENABLE_JSON1` and `MAX_VARIABLE_NUMBER=250000`, among others (`PRAGMA compile_options`). The official amalgamation of 3.37.2 compiled with no options, as a user who builds SQLite or embeds the amalgamation gets it, differs in two ways that the design depends on:

| Feature | Ubuntu 3.37.2 | Stock 3.37.2 amalgamation | Where 05 uses it |
| --- | --- | --- | --- |
| `json_each` | yes | **`no such table: json_each`** | List slots on SQLite: `IN (SELECT value FROM json_each(?1))` (§5.3); JSON columns (§8.3) |
| `?32767` and above | yes (250,000) | **`variable number must be between ?1 and ?32766`** | `Adapter.max_params` and batch-insert splitting (§11) |

JSON1 became part of the default build only in 3.38.0 [unverified: from memory of the SQLite release notes]; at 3.37 it is a compile-time option. Evidence: `tests/smoke.py` on a plain `zig cc -O1 -shared sqlite3.c` build failed the `json_each` check; the limits were checked with `SELECT ?32766`, `?32767`, `?250000` on three libraries (stock build, the CI build, the snap library).

Choice made in Phase 0: the CI builds 3.37.2 with Ubuntu's options (`scripts/sqlite_3372.sh`), so the matrix tests what 02 and 05 tested. **Open for the design:** state the floor as "3.37 with JSON1" (all major distributions enable it), or make list slots a capability (`json1 : {}`) with a fallback. `Sqlite.spec`'s `max_params` must be 32,766 unless the application declares more.

### F-0.2 `Dialect.Spec` needs the dialect's capability names (05 §4.1, §7.1)

05 gives `Config` a `caps_seen : List(Str)` but `Spec` has no capability list to fill it from, and the conflict check of §7.6 needs to know the dialect's own capabilities to reject a plugin that redeclares one. Phase 0 adds `capabilities : List(Str)` to `Dialect.Spec` (the field names of the dialect's `Caps` record) and calls the `Config` field `capabilities` (the dialect's, then each plugin's). The duplication between the `Caps` alias and this list is the price; the capability-lie check of Phase 2 (§4.1) compares the `Caps` record, read with `Code.ty_of`, against this list.

### F-0.3 One conflict rule added (05 §7.6)

§7.6 rejects two plugins that declare one capability. Phase 0 also rejects a plugin that declares a capability the dialect already has (for example a plugin named `returning`), with the same compile-time crash. The other rules implemented: the same plugin twice, one capability twice, one extra name twice. The rules about `PrimId`, `TypeId` and node renderers wait for those plugin fields (Phases 2 and 9).

### F-0.4 The config check works as 05 says, through the type

A dialect type whose `sql_config` returns a top-level constant built by `Postgres.config([a, b])` with conflicting plugins fails `roc check` with `compile time crash ... plugin conflict: the plugins vector_a and vector_b both declare the capability vector` at the constant (`tests/must-not-compile/plugin_conflict.roc`). `Sql.config_of(table)`, which reads the dialect from the table's `Db(d, c)` type with `D : d; D.sql_config({})`, gives the right config for `Postgres.Plain`, `Sqlite.Plain` and an application type (expects in `src/` and `examples/`), and a dialect type without `sql_config` is a `missing method` error (`not_a_dialect.roc`). So 05 §4.1's mechanism, verified in the prototype, holds in package form.

### F-0.5 A function field of a record is called with parentheses

`spec.placeholder(0)` is a static-dispatch call of a method named `placeholder` and fails (`missing method`); a record field that holds a function is called as `(spec.placeholder)(0)`. 05 §7.1's `Spec` and `Compiler` are records of functions, so every renderer and override will write this form. Not a problem, but worth a line in the dialect-author docs.

### F-0.6 `systemd-run` rewrites `$$` in arguments

The memory-capped scope (`systemd-run --user --scope`) expands `$$` to `$` (and `${NAME}`) in the command line unless given `--expand-environment=no`. A smoke query with PostgreSQL's `$$` quoting failed until the flag was added. `scripts/capped.sh` passes it when `systemd-run` supports it (systemd 254 and later). The prototype's `run.sh` and `bt/m.sh` do not, which did not matter for their arguments (file names).

### F-0.7 The probes run against the v6 prototype library

Every must-not-compile probe of 05 Appendix A needs the translator, which the package does not have until Phase 2, so all six run against the prototype. The repository keeps one frozen copy of it in `proto/`: the library of `.tmp/proto-v2/bt/v6/` (the variant 05 adopts) plus `Dl.roc`, `Dl2.roc`, `Duck.roc` and `Tenancy.roc` from `.tmp/proto-v2/`. 05 ran the g1 and g4 probes against `.tmp/proto-v2/Sb.roc`, which differs from v6's in the dynamic API and in nullable slots only; on v6 the five probes whose reports 05 kept (`out_g1_variants.txt`, `out_factory.txt`, `out_g4_crash.txt`) give the same error at the same line and column (the harness copies carry two header lines, so their lines are 2 higher), and `g1_db_param_nocapture_refuse.roc` gives the `translation refused` that 05 §4.1 describes. The static budget program likewise builds against v6, where 05 built it against v2 (same static path; 6.3 to 6.9 s against 05's 8.2 s).

The one row of 05 §10.2 the package can already test is the dialect mismatch (`Conn(Lite)` running a `Prepared(Pg, _)`): `tests/must-not-compile/dialect_mismatch.roc`, `type mismatch` at the `run!` call, with both types named.

### F-0.8 Expects run translators in the run-time regime

`roc test` of `expect at_run("t") == ..`, where `at_run` reaches a `refuse_at`, crashes the expect ("Roc application crashed", then `✗ fail`), rather than reporting `translation refused`. So expects cannot test refusals today, and with F1 they would see the fallback. Recorded in the F1 proposal (`docs/proposals/F1-refuse-or.md` §2, §4).

### F-0.9 Smaller points

- **`roc build` exits 2 on warnings.** The prototype's static program has 67 warnings (unused names), so the budget accepts exit 2 when the log says `0 errors`, as `bt/m.sh` did implicitly (its `sb_v2_400` line has `rc=2`).
- **Memory limits.** 05 §14.3 sets 4 GB for each optimised program and 8 GB for "any program". The script applies 4 GB to the two `--opt=speed` builds and 8 GB to the `--opt=dev` build.
- **CI runners are smaller.** The limits were measured on 24 cores; a 4-core GitHub runner will be slower. The CI budget job runs weekly or on request, and its failure means "rerun locally", where the phase gate is.
- **`Conn.run!` is a stub.** It exists so the dialect-mismatch case types against the real signature, and returns `Err(Unsupported("Sql.Conn.run! arrives in Phase 4"))`. `Conn` has no constructor until Phase 4.
- **`Ast` holds only `SqlType` and `Literal`**, because `Sql.Slot` and `Dialect.Plugin.extras` name `Ast.SqlType` (05 §4.6, §7.3). The rest of 05 §5.2 is Phase 1.
- **05 §15 says the F1 proposal is "sent to the fork".** Per the user's instruction for this phase it is written (`docs/proposals/F1-refuse-or.md`) and not sent.
- **The fork checkout is not at the pin.** The local checkout of `Karakatiza666/roc` is at `1439171`; the F1 proposal cites the source at `ee91030` through `git show`.
