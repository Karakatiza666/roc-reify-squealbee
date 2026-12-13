# Design: `?` and `Sql.Error` in application code

Status: design, written by the design agent on 2026-12-03 at `4e3fd2d`; second round (§10, option E2) the same day, after the user's review. Decisions R487 to R494 are in §5, R495 to R497 in §10.6; the implementation package (§8, and §10.5 for E2) copies them into [`03-decisions.md`](03-decisions.md).
Binding input: the user's question. In their SurrealDB client, `Surreal.Error` was a nominal tag union; it did not merge with other errors through `?` in user code, and a plain (structural) tag union fixed that. Does this package have the same problem, and what should it do? A break is allowed in 0.0.3 (folded into 0.0.2, 03 R498).
Read with: 03 R43, R233 (`tx.run!` tagged `Db`), 05 §3.9, §6.3, §10.1, [`docs/guide/errors.md`](../../guide/errors.md).

## How to read this document

| Label | Meaning |
| --- | --- |
| [probe] | A small app under `.tmp/ep/` (not committed), checked with `roc check` on both compilers of §2.1 |
| [source: file:line] | Read in this repository at `4e3fd2d` |
| [grep] | A count at `4e3fd2d`, the command in §7 |

## 0. Does `Sql.Error` have to be nominal?

No. Nominal is not needed for the merge: the `Db(..)` tag alone fixes `?` (option C), and a structural `Sql.Error` inside the tag merges just as well (options E and E2). The second round (§10) wrote six realistic apps against the real package under C (nominal top) and E2 (structural top, nominal `Dialect.ServerError` with `info`). They are the same code, line for line, except how the text and the server fields are read. Nominal at the top buys exactly two things; dropping it costs a one-time rename.

| What nominal at the top gives | Under E2 (probed, §10) |
| --- | --- |
| `e.to_str()` and `e.info()` by static dispatch. Static dispatch never reaches a structural union or an alias of one (§10.2, S1 to S3) | `Sql.error_text(e)`, and `s.info()` on the `s` of `Server(s)` (`info` moves to a nominal `Dialect.ServerError`). A user who writes `e.to_str()` out of habit (basic-cli's `IOErr` has `to_str`) gets "missing method" with the whole union spelled out, and no pointer to `Sql.error_text` (M5) |
| Short messages for a mistake at the top level: `Try(a, [Db(Sql.Error)])` (M3, M4) | The union spelled out (11 tags, 9 lines), but with the hint "Maybe Timout should be Timeout?", which a nominal layer never gives (M3). A typo in a server class is the reverse: C hints "Maybe Uniqe should be Unique?", E2 does not (M2) |

What does not decide it: `==`, `Str.inspect`, user matches, generic helpers over the error row, retry loops and hand-built errors in tests are the same under both (§10.3). The "double tag" of 0.0.2 code (E5) is a migration leftover only: under E2 it is caught as soon as the code reads the error as a `Sql.Error` (M6b, M6c), and harmless where it does not (the value is only printed); a migration note and one grep cover it (§10.1).

The design agent's recommendation was C, narrowly: the same user code, `e.to_str()` kept, shorter messages, no rename. **E2 is chosen** (R495), on the user's direction: nominal only the payloads that need methods, and a structural top union. §10.5 is the delta on top of C, built by package E24b.

## 1. The answer

| Question | Answer |
| --- | --- |
| Does this package have the same problem? | Yes. `Sql.Error` is nominal (`Error := [..].{ is_eq, to_str, info }`, [source: src/Sql.roc:3069]). A `main!` that does `conn.run!(q)?` and `Stdout.line!(..)?` does not compile: 4 errors in the probe, one per `Sql.Error` call (§2.2, A1) |
| Why do users not hit it everywhere? | `tx.run!` and `transaction!` already return `[Db(Sql.Error), ..]` (R233, R43), so transaction code merges. Everything else (`Sql.connect!`, `conn.run!`, `migrate!`, `verify!`, ...) returns a bare `Sql.Error`, and the guide works around it with `? \|e\| Db(e)` (23 sites) or `.map_err(\|e\| Db(e))` (17 sites) [grep]; `connect_cli.roc:63` says so: "Each `?` gives the error a tag: `Sql.Error` is not a tag union" |
| Is the SurrealDB fix (a structural union) right here? | No. It merges, but it flattens 11 database tags into the app's own union: a tag of the same name and another payload (`Timeout` without a payload) is a type error with a misleading message, `NotFound` of a missing row and `Sql.Error.NotFound` become one tag, `to_str` and `info` can no longer be methods, and a `main!` that also calls `transaction!` holds the same error in two shapes (flat and inside `Db`) (§2.2, B2 to B5) |
| What then? | Option C: every public function whose error is a `Sql.Error` returns it tagged, `Try(a, [Db(Sql.Error)])`, as `tx.run!` does since R233. `Sql.Error` stays nominal, with its methods. This is basic-cli's own shape: a nominal `IOErr` inside a structural tag (`StdoutErr(IOErr)`, `FileErr(IOErr)`) |

## 2. Probes

### 2.1 Setup

| Item | Value |
| --- | --- |
| Compilers | `x-088b758` (`2026-11-27-088b758`, the default) and `x-ca3c36c` (`2026-11-30-ca3c36c`), from `MAIN/.tmp/compiler/`. Every probe run on both gave the same result on both; C12, E4, E6, E8 and D's C2 and C4 ran on `x-088b758` only |
| Trees | `.tmp/ep/A`: `src/`, `adapters/`, `postgres-wire/` as at `4e3fd2d`. `B`: `Sql.Error` an alias of the same structural union, `to_str` and `info` moved to `Sql.error_to_str` and `Sql.error_info` (the 7 expects of `Sql.roc` that call `e.to_str()` rewritten). `C`: `Sql.connect!` and `Conn.run!` return `[Db(Sql.Error)]` (the body tags with `Db`). `D`: as C, with the open row `[Db(Sql.Error), ..others]` on `Conn.run!`. `E`: B and C together (the SurrealDB choice): `Sql.Error` structural, `Sql.connect!` and `Conn.run!` tagged, `to_str` and `info` as `Sql.error_text` and `Sql.error_info`. `E4`: E with `Dialect.ServerError := [..].{ is_eq, info }` |
| App | basic-cli 0.28.1 with `SqliteCli`, as `docs/guide/snippets/connect_cli.roc`: `import pf.Path`, `pf.Sqlite`, `pf.Stdout`, `sql.Sql`, `cli_sql.SqliteCli`; one table `notes`; `main! : List(OsStr) => Try({}, _)` |
| Command | `scripts/job.sh heavy --timeout 600 -- roc check FILE` (11 s cold, under 2 s warm) |

The `merge` body, the same in every tree:

```roc
main! = |_args| {
	text = Path.read_utf8!(Path.from_os_str(OsStr.from_str("notes.txt")))?
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([notes.define().identity(|n| n.id).done()]))?
	_ = conn.run!(add(text))?
	_ = conn.transaction!({}, |tx| tx.run!(add("in tx")))?
	bodies = conn.run!(Sql.from(notes).select(|n| n.body).ready())?
	Stdout.line!(Str.join_with(bodies, ", "))?
	Ok({})
}
```

### 2.2 Results

| # | Tree | Probe | Result (both compilers) | Compiler text |
| --- | --- | --- | --- | --- |
| A1 | A | `merge`, no `map_err` | 4 errors: `connect!`, and 3 `conn.run!` | "This ? may return early with a type that doesn't match the function body. [..] payload has this type: `Sql.Error` [..] this function's return type is: `Try({}, [Interrupted, SqliteErr(Sqlite.Err)])`". The `transaction!` line and `Path.read_utf8!` merge |
| A2 | A | `merge` with `? Db` (the short form of `? \|e\| Db(e)`) | Compiles | |
| A3 | A | Match: `Err(Server(Unique(u)))`, `Err(e) => e.to_str()` on `conn.run!`; `Err(Db(Server(Unique(u))))`, `Err(Db(e)) => e.to_str()`, `Err(StdoutErr(_))` on a helper's merged result | Compiles | |
| B1 | B | `merge` | Compiles | |
| B2 | B | Match on the merged result of a helper: `Err(Server(Unique(u)))`, `Err(StdoutErr(_))`, `Err(e) => Sql.error_to_str(e)` | 1 error | "The first argument being passed to this function has the wrong type": the rest is `[App(_e), Bind(..), Busy(..), Connection(Str), Db([Bind(..), .., Unsupported(Str), ..g]), Decode(..), Interrupted, .., StdoutErr(IOErr), Timeout(Str), TooManyRetries([..]), Unsupported(Str)]`, not `Sql.Error`. The database error is in two shapes, flat (from `conn.run!`) and in `Db` (from `transaction!`) |
| B3 | B | An app function `fetch! : Str => Try(Str, [Timeout, NotFound])` and `conn.run!(..)?` in one `main!` | 1 error | "payload has this type: `[NotFound, Timeout]` [..] this function's return type is: `Try({}, Sql.Error)`". The cause is `Timeout` against `Timeout(Str)`; the text does not say so |
| B4 | B | B3 with `[Slow, Missing]` (control) | Compiles | |
| B5 | B | `found = conn.run!(one)?` then `note = found?`, `one` a `ready_one()` (`Try(row, [NotFound])`) | Compiles | The missing row and `Sql.Error.NotFound` are one tag in `main!`'s union |
| B6 | B | `e.to_str()` on a `Sql.Error` | 7 errors in `src/Sql.roc` | "This to_str method is being called on a value whose type doesn't have that method" (a structural union has no methods) |
| C1 | C | `merge`, no `map_err` | Compiles | |
| C2 | C | Match: `Err(Db(Server(Unique(u))))`, `Err(Db(e)) => e.to_str()` on `conn.run!` (exhaustive with these two arms), and the same on a helper's merged result with `Err(StdoutErr(_))`, `Err(_)` | Compiles | |
| C3 | C | B3 (`[Timeout, NotFound]` of the app) | Compiles | |
| C4 | C | A helper still annotated `bodies! : Sql.Conn(Db) => Try(List(Str), Sql.Error)` | 2 errors | "It has the type: `Try(List(Str), [Db(Sql.Error)])` But the annotation says it should be: `Try(List(Str), Sql.Error)`" |
| C5 | C | Old code: `? \|e\| Db(e)` on `connect!` and `run!`, next to `transaction!(..)?` | 1 error | "this function's return type is: `Try({}, [App(_e), Db([Db(Sql.Error)]), ..])`" (as `tx_run_tagged_twice`) |
| C6 | C | Old match: `Err(Server(Unique(u)))`, `Err(e) => e.to_str()` on `conn.run!` | 1 error | "missing method [..] `[Db(Sql.Error), Server([Unique({ constraint: Str, .. })])]`" |
| C7 | C | Old match with `Err(_)` as the last arm | 0 errors, 1 warning; `roc check` exits 2 | "unmatchable pattern [..] The value this pattern matches never has the Server tag" |
| C8 | C | Old comparison `r == Err(RolledBack)`, `r = conn.run!(..)` | Compiles, no warning | Never true when it runs (the case R233 met, 22 F-14f.2) |
| C9 | C | `conn.run!(..)` as the last expression of a `transaction!` body (no `map_err`) | Compiles | |
| C10 | C | `answer!(conn.run!(q).map_err(\|Db(e)\| e))`, `answer! : Try(a, Sql.Error) => Str` | Compiles | A one-tag pattern in a lambda unwraps |
| C11 | C | A user's fake runner `fake_run! : Str => Try(I64, [Db(Sql.Error)])` that returns `Err(Db(Timeout("slow")))` and `Err(Db(RolledBack))`, and `step! : Str => Try(I64, [Db(Sql.Error), Mine(Str)])` with `?` on it, in a `main!` with `conn.run!(..)?` | Compiles | Building an error needs no structural type |
| C12 | C | `roc test` of a no-platform app: `dup == dup`, `dup != late`, `Err(Db(dup)) != Err(Db(late))`, `Str.inspect(late) == "Timeout(\"slow\")"`, `Str.inspect(Db(late)) == "Db(Timeout(\"slow\"))"`, `late.to_str() == "timeout: slow"`, and `dbg Str.inspect(dup)` | All pass | `"Server(Unique({ constraint: \"k\", info: { code: \"23505\", column: \"\", .. } }))"` |
| D1 | D | `merge`, C2, C4, C7 | Same as C1, C2, C4, C7 | The open row changes nothing: a returned union is already open at the call site |
| E1 | E | `merge` | Compiles | |
| E2 | E | C2 with `Err(Db(e)) => Sql.error_text(e)` | Compiles | |
| E3 | E | C4 (a helper annotated `Try(List(Str), Sql.Error)`) | 1 error | "This expression produces the tag Db but the annotated tag union does not list it. [..] It has the type: `Try(List(Str), [Db(Sql.Error)])`": the alias name is kept |
| E4 | E4 | E2 with an arm `Err(Db(Server(s))) => s.info().code` | Compiles (10 warnings: the method's pattern names `info` shadow the method; rename them) | `info` can live on a nominal `ServerError` |
| E5 | E | C5: old `? \|e\| Db(e)` next to `transaction!(..)?` | **Compiles, no warning** (both compilers). With `main!` annotated `[Exit(I32)]`, the compiler shows the old lines' type: `Try({}, [Db([Db(Sql.Error)])])` | The structural `Sql.Error` unifies with `[Db(Sql.Error)]`: the double tag is silent. Under C it is an error (C5) |
| E6 | E | C12 with `Sql.error_text(late)` | All pass, the same `dbg` text | `==` derived, `Str.inspect` unchanged |
| E7 | E | C11 | Compiles | |
| E8 | E | C7 (old `Err(Server(..))` arm, `Err(_)` last) | 0 errors, 1 warning, as C7 | |

## 3. The options

| Option | `?` in `main!` without `map_err` | Specific match | `e.to_str()`, `info()` | Clash with platform or app tags | Shapes of one error in a `main!` | Break |
| --- | --- | --- | --- | --- | --- | --- |
| A. Keep | No (A1). `? Db` per call (A2) | `Err(Server(..))` on a call; `Err(Db(Server(..)))` after the user tags | Yes | None | One, if the user tags every call alike | None |
| B. Structural `Sql.Error` | Yes (B1) | `Err(Server(..))`, flat; `Err(Db(Server(..)))` for transactions | No: functions `Sql.error_to_str(e)`, and no single `e` to give them after a merge (B2) | `Timeout`, `NotFound`, `Connection`, `Unsupported`, `Decode`, `Bind`, `Protocol`, `Busy`, `Server`, `Migration`, `RolledBack` share the app's tag namespace (B3, B5) | Two (B2) | Every method call, every annotation that relies on the nominal, R282's error texts |
| C. Tagged `[Db(Sql.Error)]` | Yes (C1, C3, C9) | `Err(Db(Server(..)))` everywhere, as in a transaction (C2) | Yes | None: one tag, `Db` | One | Annotations (C4), the old tag (C5), old matches (C6, C7 loud; C8 silent) |
| D. C with an open row | As C | As C | As C | As C | As C | As C, and a type variable in 16 signatures for nothing (D1) |
| E. C with a structural `Sql.Error` | Yes (E1) | As C (E2) | No: `Sql.error_text(e)`, `Sql.error_info(e)`, or `s.info()` on a nominal `ServerError` (E4) | None, as C | One | As C, plus every `.to_str()` and `.info()`; and old double-tagging code compiles silently (E5) |

C is the only option that fixes the `?` merge without giving up the nominal type's methods or the tag namespace, and it makes the whole API one shape: R233 already chose it for `tx.run!`.

### 3.1 C against E

| Point | C (tagged, nominal) | E (tagged, structural) |
| --- | --- | --- |
| `?` merges in `main!` | Yes (C1) | Yes (E1) |
| `Err(Db(Server(Unique(u))))` in user code | Works (C2) | Works (E2) |
| Text of an error | `e.to_str()`, unchanged | `Sql.error_text(e)`: a rename in 24 files and the guide |
| Server fields | `e.info()`, unchanged (R283) | `Sql.error_info(e)`; or `s.info()` on `Server(s)` after making `Dialect.ServerError` nominal (E4), which moves the nominal one level down, not away |
| `==` | Derived (C12) | Derived (E6) |
| `Str.inspect` | Unchanged (C12) | The same text (E6); goldens unchanged |
| Messages | `Sql.Error` by name (C4) | `Sql.Error` by name while inside `Db` (E3); spelled out in full where the tags meet others (B2) |
| Old code that tags twice | Type error (C5) | Compiles; `Db(Db(e))` at run time (E5) |
| Building errors in user tests | Works (C11) | Works (E7) |
| Build budget | Unchanged by the type | No gain expected, possibly a small checking cost: §8.3 |

E costs a rename and a silent hole (E5) and buys nothing that C lacks.

## 4. Scope: which functions change

| Group | Functions [source: src/Sql.roc] | Change |
| --- | --- | --- |
| Effectful, on a connection | `Sql.connect!` (2641), `Conn.run!` (2697), `Conn.ping!` (2714), `Conn.prepare!` (2732), `Conn.migrate!` (2859), `Conn.adopt!` (2935), `Conn.verify!` (2969) | `[Db(Sql.Error)]` |
| Migration files and plans, called in `main!` and in a generated `Migrations.roc` | `Sql.plan` (466), `Sql.check` (483), `Plan.renaming` (536), `Plan.renaming_table` (547), `Sql.migration` (581) | `[Db(Sql.Error)]` |
| A statement without a connection | `Prepared.to_sql` (1097), `Prepared.checked` (1108), `Prepared.params` (1121), `Prepared.params_with` (1126) | `[Db(Sql.Error)]`, with the budget gate of R491 |
| Already tagged | `Tx.run!` (3024), `Conn.transaction!` (2780), `Tx.savepoint!` (3042) | None; `TooManyRetries(Sql.Error)` stays |
| The payload of a `Prepared`, written by a dialect or plugin | `Readable.read` (1501), `Sql.read_rows` (1362), `Sql.read_written` (1371), `Sql.from_ast`'s reader (1383), `Payload.empty` (1191), `Payload(out).read` (1080) | None: the runner tags the error, not the reader |
| Taking a `Sql.Error` | `Error.to_str`, `Error.info` (3104, 3109), `Sql.unique_columns` (637) | None: the user calls them on the `e` of `Err(Db(e))` |
| Adapters | `PgCli`, `SqliteCli`, `PgServer`, `SqliteServer`, `PgSession`, the importers | None: they return `Dialect.DriverError` |

## 5. Decisions

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| R487 | The user's questions: does `Sql.Error` stop `?` from merging; does a structural union fix it; does the type have to be nominal? | Yes, it stops it (probe A1, both compilers). `Sql.Error` stays a nominal type with `is_eq`, `to_str` and `info`: it becomes neither structural and untagged (B) nor structural inside the tag (E, the SurrealDB package's choice). Nominal is not needed for the merge (§0); it is kept for the methods, for the type error on a double tag, and for short messages | B merges but puts 11 tags into every app's own union: a payload clash on `Timeout` is a type error that names the wrong cause (B3), a missing row and `Sql.Error.NotFound` merge into one tag (B5), methods are lost (B6), and code with `transaction!` holds two shapes of one error (B2). E merges as C does, but renames `to_str` and `info` and lets old double-tagging code compile (E5); `==`, `Str.inspect` and user matches are the same in both (E2, E6) |
| R488 | The error type of the public functions | Every public function whose error is a `Sql.Error` returns `Try(a, [Db(Sql.Error)])`: the 16 functions of §4 rows 1 to 3. `Sql.Error` appears bare only in `TooManyRetries(..)`, as the argument of `to_str`, `info` and `unique_columns`, and in the payload readers of §4 row 5. Supersedes R233's "`Conn.run!` keeps `Try(out, Sql.Error)`" and its not-built `Sql.tagged` | One rule for the whole API, the tag that `tx.run!` and `transaction!` already give (U8, R233), so `?` merges in `main!`, in a handler and in a transaction body alike (C1, C9). It is basic-cli's shape (`StdoutErr(IOErr)`) |
| R489 | Closed or open in the signature | Closed: `[Db(Sql.Error)]`, as `Tx.run!` writes it. No row variable | Same behaviour (D1: a returned union is open at the call site); the closed form reads as the docs say it |
| R490 | Helpers for user code | None new. The guide shows `Err(Db(e)) => e.to_str()`, `Err(Db(Server(Unique(u))))`, and `.map_err(\|Db(e)\| e)` to pass a result to a function that takes a bare `Sql.Error` (C10) | Each is one pattern of the language; a helper would be a second way |
| R491 | `to_sql`, `checked`, `params`, `params_with` (the budget programs call `to_sql`) | In R488. Gate: `scripts/budget_pair.sh bytes` and `pairs` on the four rows; the rows stay within the limits of 05 §14.3 and 03 R173, and the bytes within 0.5 % of `4e3fd2d`. Fallback, decided now: if the gate fails, these four keep `Try(_, Sql.Error)` and the docs name them as the one exception ("a statement's own text, for tests"); the other 12 functions change anyway | The rule is simplest without exceptions, and `checked()` is meant for a check at start, in `main!`. The budget programs reach `to_sql` and `Str.inspect` its error (`scripts/gen_budget.py:42`), and 21 F-13 found the inspect of `Sql.Error` inlined at each `show` site, so the cost is not zero by reasoning alone |
| R492 | The generated `Migrations.roc` and the migration tool | `MigrateCli` writes `all : Try(List(Sql.Migration), [Db(Sql.Error)])` (both templates, [source: adapters/basic-cli/MigrateCli.roc:113, 618]); its own helpers (`renamed`, `checked`, `up!`, `import!`, `adopt!`) match `Err(Db(..))` and print `e.to_str()` or `Str.inspect(e)` of the untagged `e`, so the tool's output text does not change | An app's `files = Migrations.all?` then merges in `main!`. An existing generated module fails at its annotation (C4) until the next `plan` writes it again, or the one line is edited |
| R493 | Tests and revert checks | §8.2. Golden files (`tests/expected/*`) do not change: a harness that prints an error unwraps `Db` first | The goldens are the check that no text changed |
| R494 | Release | A break of 0.0.3, in the notes as §6. The 0.0.3 notes list R487 to R494 | A break now, while the API is pre-1.0 and R233 set the shape, costs less than one later |

## 6. Text for the 0.0.3 notes

Updated for E2 (§10, 03 R495 to R497). 0.0.3 was folded into 0.0.2 (03 R498): this text goes into the 0.0.2 notes, with the table's columns headed 0.0.1 (the old form) and 0.0.2.

> **Breaking: database errors come tagged `Db(..)`.** `Sql.connect!`, `conn.run!`, `ping!`, `prepare!`, `migrate!`, `adopt!`, `verify!`, `Sql.plan`, `Sql.check`, `Plan.renaming`, `Plan.renaming_table`, `Sql.migration`, `to_sql`, `checked`, `params` and `params_with` now return `Try(a, [Db(Sql.Error)])`, as `tx.run!` and `transaction!` already did. `?` now merges them with other errors in `main!`:
>
> ```roc
> conn = Sql.connect!(SqliteCli.driver(db))?
> rows = conn.run!(q)?
> Stdout.line!("${Str.inspect(rows.len())} rows")?
> ```
>
> **Breaking: `Sql.Error` is a plain tag union** (03 R495). It has the same tags and `==`, and no methods. Its text is a function, and the server's fields are a method of the server error:
>
> | 0.0.2 | 0.0.3 |
> | --- | --- |
> | `conn.run!(q) ? \|e\| Db(e)`, `conn.run!(q).map_err(\|e\| Db(e))?` | `conn.run!(q)?`. The old form tags twice. It is a type error only where the code reads the doubled value as a `Sql.Error` (`Sql.error_text(e)`, or a function of a bare `Sql.Error`: "needs the first argument to be: `Sql.Error`"); where the error is only passed on or printed it compiles, and `Str.inspect` prints `Db(Db(..))`. Search your code for `\|e\| Db(e)` |
> | `f! : .. => Try(a, Sql.Error)` | `f! : .. => Try(a, [Db(Sql.Error)])` |
> | `Err(Server(Unique(u))) =>` on a `conn.run!` result | `Err(Db(Server(Unique(u)))) =>` |
> | `Err(e) => e.to_str()` | `Err(Db(e)) => Sql.error_text(e)`. `e.to_str()` is now "missing method" (03 R496) |
> | `e.info()` (`Ok(info)` or `Err(NotServer)`) | `s.info()` in the arm that matched `Server(s)`: `Err(Db(Server(s))) => s.info().code` (no `Try`; `Dialect.ServerError` is nominal with `info`, 03 R497) |
> | A printer `Err(e) => Str.inspect(e)` of one of the 16 functions | Prints `Db(..)` around the old text; match `Err(Db(e)) => Str.inspect(e)` to keep it |
> | `r == Err(RolledBack)` | `r == Err(Db(RolledBack))`. **The old comparison still compiles and is never true**: search your code for `Err(` followed by a `Sql.Error` tag (`Server`, `Busy`, `RolledBack`, `Timeout`, `Connection`, `Decode`, `Bind`, `Protocol`, `Unsupported`, `Migration`, `NotFound`) |
> | A function that takes a bare `Sql.Error` | Pass `result.map_err(\|Db(e)\| e)` |
> | `Migrations.roc`: `all : Try(List(Sql.Migration), Sql.Error)` | Run `plan` (or `files`) once to write it again, or change the line to `[Db(Sql.Error)]` |
>
> The tags of `Sql.Error` and of the server classes, `==` and the text of an error are unchanged. A server class is still written without a qualifier (`Server(Unique({ constraint, .. }))`), in patterns and in values.

## 7. Call sites at `4e3fd2d`

Counts are lines, from `grep -rE` over `.roc` and `.md` files [grep]; `src/` is the package itself.

| Pattern | src | adapters | tests | examples | docs/guide | external | Total outside src |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `Sql.connect!(` | 1 | 9 | 78 | 5 | 13 | 1 | 106 |
| `.run!(`, not `tx.`, `s.`, `PgSession.`, `PgCli.` | | | | | | | about 487 |
| `.ping!(` / `.prepare!(` / `.migrate!(` / `.adopt!(` / `.verify!(` | 5 | 16 | 65 | 4 | 16 | 0 | 101 |
| `Sql.plan(` / `Sql.check(` / `.renaming(` / `.renaming_table(` / `Sql.migration(` | 8 | 11 | 96 | 6 | 12 | 2 | 127 |
| `.to_sql()` / `.checked()` / `.params()` / `.params_with(` | 14 | 0 | 132 | 7 | 63 | 6 | 208 |
| To edit: `.map_err(\|e\| Db(e))` | 0 | 0 | 7 | 0 | 10 | 0 | 17 |
| To edit: `? \|e\| Db(e)` | 0 | 0 | 0 | 0 | 23 | 0 | 23 |
| To edit: an annotation `Try(.., Sql.Error)` (`.roc`) | 30 in the 16 signatures and internal helpers | 6 | 72 | 1 | 4 | 1 | 84 |
| To edit: an annotation `Try(.., Sql.Error)` (`.md`) | | | | | 4 | | 4 |
| To check: `Err(<Sql.Error tag>(..` not under `Db(` or `TooManyRetries(` (upper bound: includes `DriverError` in adapter tests) | | | | | | | 95 |
| To check: `== Err(<tag>` or `== Ok(Err(<tag>` (compile silently, C8) | | | | | | | 18 |
| Files with `.to_str()` on an error | | | | | | | 24 |
| Must-not-compile cases that name a `Sql.Error` function | | | | | | | 10 (`dialect_mismatch`, `prepare_on_tx`, `refuse_dec_result_sqlite`, `refuse_generic`, `refuse_outer_join_no_required`, `server_error_bare_tag`, `tx_conn_for_tx`, `tx_dialect_mismatch`, `tx_run_tagged_twice`, `tx_tx_for_conn`) |
| Golden lines with an error's inspect text | | | | | | | 14 (`tests/expected/writes.jsonl`, `RENDER ERROR: Unsupported(..)` from `to_sql`) |

Most `.run!(` and `.to_sql()` sites need nothing: `?` inside a function whose union is inferred, `== Ok(..)`, `.is_ok()` and `Str.inspect` keep compiling. The edits are the 128 annotation and tagging lines, plus the matches the compiler or the harness reports (C4 to C7) and the 18 comparisons it does not (C8).

## 8. Implementation package

### 8.1 Files

| File | Change |
| --- | --- |
| `src/Sql.roc` | The 16 signatures of §4; each body tags at its `Err` (`Err(Db(e))`, `.map_err(\|e\| Db(e))`), one place per function, as `Tx.run!` does. Internal callers in `src/` that `?` one of them (`migrate!` and `verify!` through `run!`, `mig_result`) unwrap or call the internal function (`run_payload!`). Doc comments: `Conn.run!` says the error is tagged as `tx.run!`'s; the `Error` comment names `Db(..)`. The expects that compare an error of these functions (`== Err(..)`) |
| `src/Sqlite.roc`, other dialect modules | Any call of `to_sql` that matches its error (`Sqlite.text_of`) |
| `adapters/basic-cli/MigrateCli.roc` | R492: both `Migrations.roc` templates; `renamed`, `checked`, `up!`, `import!`, `adopt!`, `plan!`, `squash!` unwrap `Db`; output text unchanged |
| `adapters/basic-webserver/*`, `adapters/postgres/tests/driver.roc` | Doc examples (`PgServer.roc:15`) and the driver test's `e.info()` (line 769) |
| `examples/shop/server.roc` | `answer!`, `failed!`, `client_fault`, `unavailable!` take `[Db(Sql.Error)]` or the untagged `e` (C10); HTTP bodies unchanged (`tests/shop_http.py`) |
| `examples/tasks/cli.roc`, `examples/tasks/Migrations.roc` | `Migrations.all`'s annotation; the `map_err(Str.inspect)` lines keep compiling, check their output |
| `tests/**` | The 72 annotations, 7 `map_err` tags, the matches the compiler reports, the 18 comparisons; harness printers unwrap `Db` so goldens stay (R493) |
| `docs/guide/snippets/*.roc` | `connect_cli.roc` (the comment at line 63 and its `? \|e\| Db(e)` lines), `transactions.roc` (`wrong!` loses its `map_err`; its text says the captured `conn` now type-checks without one, and is still wrong), `snapshot_check.roc`, the others with `Sql.Error` annotations |
| `docs/guide/errors.md`, `queries.md`, `migrations.md` (line 137), `postgres.md`, `basic-webserver.md`, `README.md` | Every `Sql.Error` result in text, the "how to match" section (`Err(Db(Server(..)))`), the four `.md` annotations |
| `docs/design/05-design.md` | §3.9 (the `map_err` note of 14 F-7.10 becomes history), §6.3, §10.1: the rule of R488 |
| `docs/design/03-decisions.md` | R487 to R494 from §5, in a section "Error merging (2026-12-03)"; a note on R233's row that R488 supersedes its `Conn.run!` sentence |
| `docs/design/23-phase15-findings.md` §22.3 | One row: the break, R488, with §6's text |

### 8.2 Tests and revert checks

| Case | Kind | What it shows | Revert check |
| --- | --- | --- | --- |
| `tests/must-compile/error_merge.roc` | must-compile | A `main!`-like function over a `Sql.Conn(Lite)` and a local effect `say! : Str => Try({}, [Interrupted, StdoutErr(Str)])`: `?` on all 16 functions of §4 (pure ones on a fixed `Prepared` and snapshot), on `transaction!` and on `say!`, no `map_err`; and an app `[Timeout, NotFound]` error (C3) | Put back `Conn.run! : .. => Try(out, Sql.Error)`: the case fails with "payload has this type: Sql.Error" (A1's text) |
| `tests/must-compile/error_match.roc` | must-compile, with expects | `Err(Db(Server(Unique(u))))`, `Err(Db(e)) => e.to_str()` exhaustive over a `conn`-typed result; `.map_err(\|Db(e)\| e)` into a function of `Sql.Error`; an expect `Sql.migration("x", "bad").map_err(\|Db(e)\| e.to_str())` equals the old text | None needed (a control) |
| `tests/must-not-compile/conn_run_tagged_twice.roc` | must-not-compile | C5: `conn.run!(q) ? \|e\| Db(e)` next to `transaction!(..)?`; `.expected` holds `Db([Db(Sql.Error)])` | The same revert as `error_merge`: the case then compiles, so the harness fails it |
| `tests/must-not-compile/conn_error_untagged.roc` | must-not-compile | C4: a helper annotated `Try(List(Str), Sql.Error)` returning `conn.run!(..)`; `.expected` holds `[Db(Sql.Error)]` and `Sql.Error` | As above |
| `conn_run_tagged_twice` (above) as the guard of R487 | must-not-compile | It also fails if `Sql.Error` ever becomes structural (E5) | Make `Error :=` into `Error :` (with `to_str` and `info` as functions, as tree E): the case compiles and the harness fails it |
| The 10 existing must-not-compile cases of §7 | must-not-compile | Their `.expected` regions and texts still match; update only where a line moved | |
| `tests/e2e/cli.roc` (basic-cli, real platform) | e2e | One `main!` path with `Sql.connect!(..)?`, `conn.run!(..)?` and `Stdout.line!(..)?` and no tag, so the real platform's unions are in a checked program | The revert of `error_merge` breaks its build |
| Goldens | all parts | `tests/expected/*` byte-equal (14 lines of `writes.jsonl` from `to_sql`) | |
| Suite | | `scripts/all_tests.sh` all parts, `scripts/examples.sh`, `scripts/snapshot_check.sh`, `scripts/doc_snippets.py`, `scripts/e2e.sh` on SQLite and PostgreSQL, the PostgreSQL driver tests; on `x-088b758` and `x-ca3c36c` | |

### 8.3 Budget

| Program | Expected effect | Why |
| --- | --- | --- |
| The four budget rows (`scripts/gen_budget.py`) | Small, to be measured (R491) | They call no effectful function (no `connect!` or `run!`), so the 12 other functions do not reach them. They do reach `to_sql` and `Str.inspect` of its error: one `map_err` in `to_sql` (one body for each `out`), and a derived inspect one level deeper. 21 F-13 found the inspect of `Sql.Error` inlined at each of the `show` sites; a deeper inspect may add bytes at each |
| A program with a connection | About zero | `Conn.run!` is generic in `out`, so the tag is compiled once per result type, as for `tx.run!` since R233; the app drops its own `map_err` closures, one per call site, in exchange. Whether `[Db(Sql.Error)]` has the payload's layout (one tag, no discriminant) was not measured; the `Try` already carries a `Sql.Error`, so at most a few bytes per result type |
| Compile time | About zero | The union is one tag over a type the checker already holds; C1 checked in the same time as A1 (1 to 2 s warm) |
| E instead of C (not chosen) | No gain expected; not measured | The layout and the code of a value are the same for a nominal and a structural union of the same tags (the nominal is erased after checking), and `Str.inspect` is the same text (E6), so the binary should not change. The checker unifies a nominal by name but a structural union tag by tag, with `Dialect.ServerError`'s 10 classes inside, at each `?` and match that meets it, in every program: a small checking cost, if any. Warm `roc check` of `merge` took 1.3 to 2.0 s in C, D and E alike; a cold comparison was not run |

Run `scripts/budget_pair.sh pairs` and `bytes` on the four rows against `4e3fd2d`; if a row passes the 0.5 % or the 05 §14.3 limits, apply R491's fallback and measure again.

## 9. Facts

| # | Fact |
| --- | --- |
| F-24.1 | `x ? Db` (a tag as the mapper) compiles on both compilers (A2). The guide writes `? \|e\| Db(e)`; with R488 neither is needed |
| F-24.2 | A returned closed union is open at its call site: `[Db(Sql.Error)]` and `[Db(Sql.Error), ..others]` behave the same (D1), and an old pattern `Err(Server(..))` on such a result is an "unmatchable pattern" warning (C7), while `== Err(RolledBack)` gets nothing (C8) |
| F-24.3 | `roc check` exits 2 on a warning only (C7) |
| F-24.4 | A payload clash in a merged union is reported against the other `?`, with the function's type in the message, not the clashing tag (B3) |
| F-24.5 | `Path.from_str` does not exist in basic-cli 0.28.1; `Path.from_os_str(OsStr.from_str(..))` or a `Path` literal |
| F-24.7 | A structural union as a tag's payload widens to absorb the same tag: `Db([Db(Sql.Error)])` and `Db(Sql.Error)` unify when `Sql.Error` is structural (E5), not when it is nominal (C5) |
| F-24.8 | A nominal type's method whose match binds a name equal to the method (`info = \|s\| match s { Other(info) => info }`) gives a "duplicate definition" warning per binding, not an error (E4) |
| F-24.6 | basic-cli 0.28.1 wraps its nominal `IOErr` in structural tags (`StdoutErr(IOErr)`, `FileErr(IOErr)`, `PathErr(IOErr, Path)`), and has `Timeout` without a payload in `Http.TransportErr` and `NotFound` in `IOErr` |
| F-24.13 | (E24) `steps : Try(List(Sql.Step), [Db(Sql.Error)])` in the record alias `R` of the type module `tests/differential/Case.roc` (`Case :: {}.{ R : {..} }`) makes `roc check tests/differential/main.roc` die with SIGSEGV (fault address 0x10, no stack trace) on `x-088b758`, every time, also with an empty `ROC_CACHE_DIR`. The same field in `tests/writes/SecondCases.roc`'s `R` compiles. Workaround: `R` keeps the bare `Sql.Error`, and its producers write `p.to_sql().map_err(\|Db(e)\| e)` |
| F-24.14 | (E24) A one-tag pattern works as the mapper of `?` too: `Sql.connect!(d) ? \|Db(e)\| Exit(..)` compiles (`examples/shop/server.roc`), as in `map_err` (C10) |
| F-24.15 | (E24) A printer with `Err(e) => Str.inspect(e)` keeps compiling and prints `Db(..)` around the old text: with the printer of `tests/writes/main.roc` put back, the 14 `RENDER ERROR` lines of `tests/expected/writes.jsonl` differ (the revert check of R493). The printers match `Err(Db(e))`. An old arm such as `Err(Unsupported(why))` before `Err(_)` is loud: an "unmatchable pattern" warning, and `roc check` exits 2 (F-24.3); `Err(e) =>` is not |

## 10. Second round: option E2 (structural top, nominal payloads)

The user's review: (1) make nominal only the payloads that need methods (`Dialect.ServerError` for `info`), not the top union; (2) why would anyone wrap `Db` with `Db`; (3) can static dispatch reach a structural union at all? Then six realistic apps under C and E2.

Trees: `.tmp/ep/C` as in §2.1 (`Sql.connect!` and `Conn.run!` tagged, `Sql.Error` nominal). `.tmp/ep/E2`: as C, with `Sql.Error : [..]` structural, `Sql.error_text : Sql.Error -> Str`, `Sql.Error.info` removed, and `Dialect.ServerError := [..].{ is_eq, info }`. Every probe of this section ran on both compilers (`x-088b758`, `x-ca3c36c`) with the same result on both.

### 10.1 The user's three points

| Point | Answer |
| --- | --- |
| (1) Nominal only where methods are needed | Works (§10.3: all six apps compile under E2). `info` sits on `Dialect.ServerError`, the one payload with fields to give: `Err(Db(Server(s))) => s.info().code`, with no `Err(NotServer)` case. No other payload needs a method: `Decode`, `Bind` and `Migration` are records whose fields the user reads (`d.column`, `m.problem`); the rest are a `Str` or a bare tag. `to_str` becomes the function `Sql.error_text(e)`, not a method on each payload: the text of a whole error needs the whole union, and six of the 11 payloads are a `Str` or nothing, with no type to put a method on |
| (2) Why would anyone wrap `Db` with `Db`? | Only code written for 0.0.2 that keeps its `? \|e\| Db(e)` or `.map_err(\|e\| Db(e))` after a `Conn` call. It happens once, at the upgrade. Under E2 the leftover compiles while the error is only passed on or printed (M6: the value prints as `Db(Db(..))`), and is a type error as soon as the code reads it as a `Sql.Error`: `Sql.error_text(e)` on it says "This argument has the type: `[Db(Sql.Error), Server([Unique(_f)])]` But the function needs the first argument to be: `Sql.Error`" (M6c; M6b likewise). Under C it is also an error at the `?` line when a transaction is in the same function (M6). Likelihood: rare, and caught where it matters; the migration note's grep (`\|e\| Db(e)`, 40 sites in this repository) finds every one. E5 (§2.2) is not a reason to keep the top nominal |
| (3) Can static dispatch add methods to structural tags? | No, on both compilers (§10.2). An alias with a method block is a parse error that names the fix ("Use := to define a nominal type with associated items"); `e.to_str()` on a structural value is "missing method" even when a function `to_str` of that type exists; a `where [a.to_str : a -> Str]` clause is not met by a structural type. A method on a nominal payload inside a structural union works (S5), and so does a plain function by pipe (`c \|> text`, S6) |

### 10.2 Static dispatch on structural types

Headerless files under `.tmp/ep/sd/`, `roc check`.

| # | Probe | Result (both compilers) |
| --- | --- | --- |
| S1 | `Color : [Red, Green].{ to_str = .. }` and `c.to_str()` | 2 errors: "Use := to define a nominal type with associated items, or remove the associated item block from this alias", and "missing method [..] `[Green, Red]`" |
| S2 | A top-level `to_str : [Red, Green] -> Str`, then `c.to_str()` | "This to_str method is being called on a value whose type doesn't have that method [..] `[Green, Red]`" |
| S3 | `show : a -> Str where [a.to_str : a -> Str]` called with `[Red, Green]` | "A where clause requires the to_str method here, but the type being used doesn't have that method" |
| S4 | `Color := [Red, Green].{ to_str }` (control) | Compiles |
| S5 | `Info := { code : Str }.{ code }` inside a structural `Error : [Server(Info), Timeout(Str)]`, `Server(i) => i.code()` | Compiles |
| S6 | `c \|> text` with a plain function | Compiles |

### 10.3 Six apps under C and E2

Each is a basic-cli 0.28.1 app with `SqliteCli` and one `users` table with a unique `email` (`.tmp/ep/{C,E2}/probe/u*.roc`); U6 is a no-platform app run with `roc test`. Lines and annotations count the app's code after the shared table definitions, without blank lines and comments.

| # | App | C: lines, annotations | E2: lines, annotations | Both compilers | The only difference |
| --- | --- | --- | --- | --- | --- |
| U1 | CLI: reads a file, inserts, prints; `?` on `Path.read_utf8!`, `Sqlite.open_in_memory!`, `Sql.connect!`, `conn.run!` in a `for`, `Stdout.line!`; `main!` maps any error to text and `Exit(1)` | 28, 2 | 28, 2 | Compile | `Db(d) => d.to_str()` / `Db(d) => Sql.error_text(d)` |
| U2 | Handler: `create!` gives 201, 409 on `Err(Db(Server(Unique(k))))`, 500 otherwise; `show!` gives 200, 404 on `Ok(Err(NotFound))`, 500 | 24, 3 | 24, 3 | Compile | 2 lines, as U1 |
| U3 | Generic over the error row: `logged! : Try(a, [Db(Sql.Error), ..others]) => Try(a, [Db(Sql.Error), ..others])`, used on `conn.run!` and on a helper with `[Db(Sql.Error), Empty]` | 27, 3 | 27, 3 | Compile | 1 line, as U1 |
| U4 | Retry: `transient` matches `Err(Db(Busy(_)))`, `Err(Db(Timeout(_)))`, `Err(Db(Server(Busy(_))))`, `Deadlock`, `LockNotAvailable`; `retry! : U64, ({} => Try(a, [Db(Sql.Error)])) => Try(a, [Db(Sql.Error)])` with a `while` | 25, 3 | 25, 3 | Compile | None |
| U5 | Log line `[code] text` | 22, 2 | 22, 2 | Compile | C: `match e.info() { Ok(i) => i.code, Err(NotServer) => "-" }` and `e.to_str()`; E2: `match e { Server(s) => s.info().code, _ => "-" }` and `Sql.error_text(e)` |
| U6 | Test: `status` gives 409, 404, 500, 200; expects build `Err(Db(Server(Unique({ constraint, info }))))`, `Err(Db(Timeout("slow")))`, `Err(Db(NotFound))`, `Err(Db(RolledBack))` by hand and compare them | 27, 2 | 27, 2 | `roc test`: all 324 pass (the package's expects and the app's 6) | 1 line, as U1 |

Nothing in U1 to U6 was awkward under either form, beyond the text call. Building a `Dialect.ServerError` value by hand under E2 (nominal) needs no qualification (U6), as for `Sql.Error` now.

### 10.4 The typical mistakes

| # | Mistake | C | E2 |
| --- | --- | --- | --- |
| M1 | `Err(Server(Unique(k)))`, the `Db` forgotten | Warning "unmatchable pattern [..] never has the Server tag" (exit 2) | The same |
| M2 | A class typo, `Err(Db(Server(Uniqe(k))))` | Error "These can never match!" with "Hint: Maybe Uniqe should be Unique?", plus a second error on the next arm, "This to_str call is on a value whose type never resolved" | One error "These can never match!", no hint (the class is now in a nominal type) |
| M3 | A top tag typo, `Err(Db(Timout(_)))` | "This pattern is trying to match: `[Err([Db([Timout(_b)])]), Ok(a)]` But the value being matched on has the type: `Try(a, [Db(Sql.Error)])`", no hint | The same, with the value's type spelled out (9 lines of tags), and "Hint: Maybe Timout should be Timeout?" |
| M4 | A payload left out, `Err(Db(Timeout))` | As M3: `[Err([Db([Timeout])]), Ok(a)]` against `Try(a, [Db(Sql.Error)])` | As M3, the union spelled out, no hint |
| M5 | The other form's habit | C with `Sql.error_text(e)`: "sql.Sql.error_text does not exist" | E2 with `e.to_str()`: "This to_str method is being called on a value whose type doesn't have that method", then the 11 tags; nothing points to `Sql.error_text` |
| M6 | 0.0.2 tagging left, `transaction!(..)?` in the same function, the error only passed on | Error at the `?`: "this function's return type is: `Try({}, [App(_e), Db([Db(Sql.Error)]), ..])`" | Compiles |
| M6b | As M6, and the caller reads `Err(Db(e))` as text | The error of M6, and "missing method [..] `[Db(Sql.Error)]`" | "The first argument [..] has the type: `[Bind(..), .., Db(Sql.Error), .., Unsupported(Str)]` But the function needs [..] `Sql.Error`" |
| M6c | 0.0.2 tagging on `conn.run!`, no transaction; `Err(Db(Server(Unique(_))))` and `Err(Db(e))` as text | "missing method [..] `[Db(Sql.Error), Server([Unique(_f)])]`" | "This argument has the type: `[Db(Sql.Error), Server([Unique(_f)])]` [..] needs [..] `Sql.Error`" |
| M7 | `s.info()` on the structural `ServerError` (C) / `e.info()` on the top (E2) | "This info method is being called on a value whose type doesn't have that method", the 10 classes spelled out | The same, the 11 tags spelled out |
| E3 | A helper annotated `Try(a, Sql.Error)` | "It has the type: `Try(List(Str), [Db(Sql.Error)])` But the annotation says [..] `Try(List(Str), Sql.Error)`" (C4) | The same (E3) |

The hints follow one rule (F-24.9): the compiler suggests a tag name only inside a structural union. C hints in the server class and not at the top; E2 the reverse. A user names a top tag (`Timeout`, `Busy`, `NotFound`, `RolledBack`) more often than a class, and the class is usually `Unique` or `ForeignKey`.

### 10.5 Verdict, and the delta from C to E2

| Criterion | C | E2 |
| --- | --- | --- |
| User code (U1 to U6) | Same | Same |
| Text and server fields | `e.to_str()`, `e.info()` (a `Try`) | `Sql.error_text(e)`, `s.info()` on `Server(s)` (no `Try`) |
| Messages for a top-level mistake | Short (`[Db(Sql.Error)]`) | 9 lines of tags, with a spelling hint for a tag name |
| The habit `e.to_str()` | Works | "missing method", no pointer (M5) |
| 0.0.2 leftovers | Error at the `?` or at use | Error at use; silent while only printed |
| The rule "nominal only where a method is needed" | The top is nominal for `to_str` and `info` | Met |
| Cost on top of C | None | The delta below; `Dialect.ServerError` becomes nominal |

Recommendation: C was the narrow recommendation of this round. The two are equal on everything the apps exercise. C keeps `e.to_str()`, which basic-cli's own error type has (`IOErr.to_str`), keeps the messages short, and needs no rename. E2 is acceptable. **E2 was chosen** (R495), on the user's direction; the table below is applied on top of the C package of §8, which is common to both (the 16 functions tagged `[Db(Sql.Error)]`, R488 to R494).

Signatures under E2:

```roc
# src/Sql.roc, inside Sql
Error : [
	Unsupported(Str),
	Server(Dialect.ServerError),
	Decode({ column : Str, expected : Str, found : Str }),
	Bind({ slot : U64, message : Str }),
	Connection(Str),
	Timeout(Str),
	Protocol(Str),
	Busy([InTransaction, Pool]),
	RolledBack,
	Migration({ name : Str, problem : [Changed, OutOfOrder, Text(Str), Edit, ForeignKeyCheck(Str), Unplanned(List(Str))] }),
	NotFound,
]

error_text : Sql.Error -> Str

# src/Dialect.roc, inside Dialect
ServerError := [Unique({ constraint : Str, info : Dialect.ServerInfo }), .., Other(Dialect.ServerInfo)].{
	is_eq : _
	info : Dialect.ServerError -> Dialect.ServerInfo
}
```

The delta from C to E2 (only these rows; everything in §8 stays):

| File | Change |
| --- | --- |
| `src/Sql.roc` | `Error :=` becomes `Error :`; the method block goes (`is_eq` is derived for a structural union, E6); add `Sql.error_text`, and rename the module-level helper `error_text` (it clashes with the new item) to `error_text_of`; remove `Error.info`; `server_info(s)` becomes `s.info()`; the 7 expects that call `e.to_str()` and the 2 that call `e.info()` (one used `.map_ok` on a `match` that gives `Ok` or `Err`, which is not a `Try`: F-24.10) |
| `src/Dialect.roc` | `ServerError :=` with `is_eq : _` and `info`; in `info`, bind the field under another name (`{ info: i, .. }`), because `info` as a pattern name shadows the method (F-24.8) |
| `src/*.roc` (the dialect classifiers) | Nothing: they build `ServerError` tags unqualified, which a nominal type accepts (the whole package checks in tree E2) |
| `adapters/postgres/tests/driver.roc:769` | `e.info().map_err(\|_\| e.to_str())` becomes a `match` on `Server(s)` with `Sql.error_text(e)` |
| `examples/shop/server.roc` | `failed!`, `client_fault`, `unavailable!`: `to_str` and `info` as above |
| `tests/**`, `docs/guide/**`, `README.md` | The 24 files that call `.to_str()` on an error; the 10 lines that name `Sql.Error.info` or `Sql.Error.to_str` (`Dialect.roc`, `Sql.roc`, the driver test, `DialectsCommon.roc`, `import/main.roc`, `Second{Lite,Ms,My,Duck}.roc`); the 4 `e.info()` in the guide; `errors.md`'s table of methods becomes one function and one method of `ServerError` |
| `tests/must-not-compile/server_error_bare_tag.expected` | Re-check: the type in its second message may change now that `ServerError` is nominal |
| §8.2 revert checks | Drop the row "`conn_run_tagged_twice` as the guard of R487" (E2 lets that case compile). Instead `conn_run_tagged_twice.roc` reads the error with `Sql.error_text(e)` (M6b), and its `.expected` holds "needs the first argument to be: `Sql.Error`". Revert check: remove the `Db(..)` tag of `Conn.run!`; the case compiles |
| A new must-not-compile case `error_text_method.roc` | `e.to_str()` on a `Sql.Error` (M5), so that the guide can quote the message and point to `Sql.error_text` |
| 03, 05 §10.1, the 0.0.3 notes (§6) | R496, R497. The notes add two renames: `e.to_str()` to `Sql.error_text(e)`; `e.info()` to `s.info()` in the arm that matched `Server(s)` |
| Budget | No change expected: a nominal and a structural union of the same tags have the same layout, and `Str.inspect` gives the same text (E6, C12). The R491 gate of §8.3 covers it |

### 10.6 Decisions

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| R495 | The user's review: E2 (structural `Sql.Error` in `Db(..)`, nominal `Dialect.ServerError` with `info`) or C? | **E2, chosen on the user's direction** (nominal only the payloads that need methods, a structural top union). The design agent's recommendation was C, narrowly; E2 was found acceptable. §10.5 is the delta on top of C. Supersedes R487's "`Sql.Error` stays a nominal type". Corrects R487's reason: the double tag (E5) is a migration leftover, caught at use under E2 (M6b, M6c), and no reason by itself | Six apps are the same code under both (§10.3). C keeps `e.to_str()` and short messages (M3 to M5) and needs no rename; E2 meets the rule "nominal only where a method is needed" and hints a misspelled top tag (M3) |
| R496 | Under E2: where the text of an error lives | A function, `Sql.error_text : Sql.Error -> Str`; no `to_str` on the payloads | Static dispatch cannot reach a structural union (S1 to S3); the text needs the whole union; six payloads are a `Str` or nothing |
| R497 | Under E2: which payloads become nominal | Only `Dialect.ServerError`, with `is_eq` and `info`. `Decode`, `Bind` and `Migration` stay records | Only the server error has a field that all its cases share (`info`); the records' fields are read directly |

### 10.7 Facts

| # | Fact |
| --- | --- |
| F-24.9 | The compiler's "Maybe X should be Y?" hint for a misspelled tag appears only when the tag's union is structural at that level: C hints `Uniqe` (structural `ServerError`) and not `Timout` (nominal `Sql.Error`); E2 the reverse (M2, M3) |
| F-24.10 | A `match` whose arms give `Ok(..)` and `Err(..)` has a structural type, not `Try`: `.map_ok` on it is "missing method" (`[Err([NotServer]), Ok(Dialect.ServerInfo)]`) |
| F-24.11 | A helper generic over the error row (`Try(a, [Db(Sql.Error), ..others])` in and out) compiles under both forms and takes both `conn.run!`'s result and a helper's wider union (U3) |
| F-24.12 | The machine was loaded during this round: several `roc check` runs waited minutes for a heavy slot; each check took 0 to 2 s once it ran |
| F-24.16 | (E24b) F-24.13 is not resolved by the pin: on `x-ca3c36c`, with `Sql.Error` structural, `steps : Try(List(Sql.Step), [Db(Sql.Error)])` in `Case.R` (the workaround of F-24.13 taken out) still makes `roc check tests/differential/main.roc` and the run die with SIGSEGV, fault address 0x10, no stack trace. The workaround stays |
| F-24.17 | (E24b) Under E2, `server_error_bare_tag` gives the same two errors: with `Dialect.ServerError` nominal, the pattern's side of the report still spells the classes as a structural union (`Server([Busy({ info: Dialect.ServerInfo }), .., Unique({ constraint: Str })])`), against `Sql.Error`, with "Hint: This record is missing the field: info". Its `.expected` is unchanged |
| F-24.18 | (E24b) On the real package and `x-ca3c36c`, M6 holds: `conn.run!(..) ? \|e\| Db(e)` next to `conn.transaction!(..)?` compiles, and `Str.inspect(Db(Db(RolledBack)))` is `"Db(Db(RolledBack))"`. `tx_run_tagged_twice` (a `map_err(\|e\| Db(e))` inside the transaction's body) is still a type error, since the body's type is fixed as `[App(_e), Db(Sql.Error)]`; its `.expected` is unchanged |
