# Survey: roc-reify-surrealdb, for the design of roc-reify-sql-builder

Subject: `Karakatiza666/roc-reify-surrealdb` at commit `879a986` (release 0.0.4). Compiler: the `reify` fork of Roc at `ee91030491d78fa5367d82222cb4c2fe0781c5cb`. Survey date: 2026-11-19.

This document is self-contained. The reader is not expected to open the surrealdb repository.

## How to read this document

Each claim carries its evidence level:

| Tag | Meaning |
| --- | --- |
| **[R]** | I ran it on the pinned compiler (`nightly-reify-2026-11-15-ee91030`) during this survey. Output is pasted verbatim. |
| **[C]** | I read it in the source at the pinned commit. |
| **[D]** | Only the project's docs or analysis notes say so. I did not check it independently. |

Paths without a prefix are relative to the surrealdb repository. `fork:` paths are in `Karakatiza666/roc` at the pinned commit. Code blocks headed by a `path:line` range are copied mechanically from that range, with lines over 190 characters cut at ` …`. The surrealdb repository was not modified.

Probe programs are in `roc-reify-sql-builder/.tmp/probe/` (`pNN_*.roc`, with `.out` files). All share this prelude:

```roc
app [main!] { surreal: "/path/to/roc-reify-surrealdb/src/main.roc" }

import surreal.Surreal

Item : { id : Str, name : Str, price : Dec, stock : I64, note ?: Str }

items : Surreal.Table(Item)
items = Surreal.table("item")
```

## Contents

0. [The twenty facts that should shape the design](#0-the-twenty-facts-that-should-shape-the-design)
1. [The reify mechanism](#1-the-reify-mechanism)
2. [End-user UX](#2-end-user-ux)
3. [Type-level techniques](#3-type-level-techniques)
4. [API idioms](#4-api-idioms)
5. [Package architecture](#5-package-architecture)
6. [Schema and migrations](#6-schema-and-migrations)
7. [Error handling](#7-error-handling)
8. [Compiler gaps, workarounds and failed attempts](#8-compiler-gaps-workarounds-and-failed-attempts)
9. [Prior art inside the fork: the SQL example](#9-prior-art-inside-the-fork-the-sql-example)
10. [Lessons](#10-lessons)
11. [Where docs and code disagree](#11-where-docs-and-code-disagree)
12. [What I could not verify](#12-what-i-could-not-verify)

---

## 0. The twenty facts that should shape the design

1. **A query clause is a plain Roc lambda.** A builder parameter typed `Code(row -> Bool)` makes the compiler hand the library a data description of the lambda. There is no column DSL, no macro and no code generator. **[R]**
2. **Field selection needs no type-level machinery.** `select(|i| { name: i.name })` has the result type of the record the lambda builds. Roc's inference does the narrowing. **[R]**
3. **The fork is not upstream Roc.** The new package needs the same fork, pinned by commit. `Code` does not exist on stock Roc. **[C]**
4. **Two translation regimes exist.** A chain that ends in a `Code.Bound`-based type runs once, at compile time. Any other chain is translated when the program runs. The new design must choose its terminal types with this in mind. **[R]** [§1.6](#16-the-two-translation-regimes)
5. **Captured run-time values become bind slots only inside one unbroken expression chain.** A name, `if`, `match`, record, list or tag between the lambda and the terminal call breaks the chain, and the code does not compile. **[R]** [§1.7](#17-captured-values-the-chain-rule)
6. **Dynamic query building and captures do not mix.** Conditionally adding a filter works only when the lambdas capture nothing, using a parameter record instead. This is the largest UX constraint for a Kysely-like builder. **[R]** [§2.9](#29-dynamic-queries-what-works-and-what-does-not)
7. **A captured run-time value and a run-time argument cannot share a chain.** `.filter(|i| i.stock > n).prepare(params)` is a compile error when `params` is a run-time value. **[R]**
8. **A block-local value is inlined into the query, not bound.** `n = s.count_utf8_bytes() + 1` read in a lambda sends the computation to the database and binds `s`. The same value passed as a function parameter is computed in Roc and bound. **[R]** [§1.8](#18-the-derived-local-trap)
9. **Unsupported clauses are run-time values by default.** `filter(|i| i.name.split_first(",").is_ok())` compiles, and `checked()` returns `Err(Unsupported(..))`. The project asks users to add one `expect` per query. **[R]**
10. **Compile errors at the user's line are possible.** `Code.refuse_at` gives them, but needs a node index that `Code.Tree` does not carry, so the package uses it in only two places. The new design could walk `row.nodes`, or add the index to `Code.Tree` in the fork, and get better errors. **[C]**
11. **Builtins are matched by identity.** `Code.prim(Str.concat)` yields a `PrimId`, so a user's own `Bool.not` is never mistaken for the builtin. This is already an open plugin mechanism: `Extension` tables keyed by id. **[C]**
12. **Roc record fields arrive in name order.** `SELECT` columns are alphabetical, whatever order the user wrote. Decode by name, never by position. **[R]**
13. **Comparisons arrive normalized.** `x >= 10` arrives as `is_lte(10, x)`. A translator must mirror literals back, and must match the normal form rather than the source. **[R]**
14. **Types drive the schema.** `Code.ty_of(proxy)` gives the description of a row type with no lambda, so `DEFINE FIELD` lines (or `CREATE TABLE` columns) come from the Roc record. **[R]**
15. **Clause order can be enforced with distinct nominal types.** `Selected -> Started -> Limited` makes `.limit(2).order_by(..)` a compile error. **[R]**
16. **Parameter records are inferred.** `filter_by(|p, i| i.stock > p.least)` infers `p` from field reads, and `prepare` must supply exactly that record. **[R]**
17. **Results are decoded through a derived `parser_for`.** The user writes no decoder. The cost is a `where [out.Cbor.Readable(errs)]` on every terminal call, tied to one wire format. **[C]**
18. **A SQL translator already exists in the fork.** `fork:examples/reifying/sql` has joins as nested pairs, `?` binding, migrations and an extension package. It passes its tests at the pin. **[R]** [§9](#9-prior-art-inside-the-fork-the-sql-example)
19. **The 7,054-line `Surreal.roc` is an admitted cost.** `README.md` ("The cost") says it is large because it holds the whole public API in one module. Plan the module split early. **[C]**
20. **The project's best testing idea transfers directly.** The same Roc function runs in memory and in the database, and a harness compares both results on a real server. **[C]**

---

## 1. The reify mechanism

### 1.1 What the fork is

| Item | Value | Tag |
| --- | --- | --- |
| Repository, branch | `Karakatiza666/roc`, branch `reify` | [C] |
| Pin | `.roc-version` holds `reify-ee91030491d78fa5367d82222cb4c2fe0781c5cb` | [C] |
| Upstream base | merge base `f25da45234` (upstream `main`, 2026-11-15) | [R] |
| Shape | 6 commits on top of the base. One squashed feature commit (`bde8312ed7`, "Reify: Roc functions reified into Code values that translators read"), two rebase fixes and three commits on ownership of tag and call operands | [R] |
| Size | `git diff --stat` against the base: 1132 files, +156,035 / −4,900, much of it regenerated snapshots | [R] |
| Binary releases | `Karakatiza666/roc-reify-nightlies`, tag `nightly-reify-2026-11-15-ee91030`, for Linux, macOS and Windows. Built by a manually started workflow | [C] |
| Build from source | Zig 0.17.1, `zig build build-release` (`.github/actions/setup-roc`) | [C] |
| Normal-form version | `normal_form_version = 45` (`fork:src/reify/mod.zig`) | [C] |
| Upstream status | "The `reify` branch. Not merged into `main`." (`fork:docs/reifying-overview.md`, section 4) | [D] |
| User docs | `fork:docs/langref/reifying.md` (923 lines), `fork:docs/reifying-overview.md` (290 lines) | [C] |

### 1.2 What the fork adds over stock Roc

| Addition | Surface | What it does |
| --- | --- | --- |
| `Code(f)` | A type, legal only as a parameter of the outermost function of an annotation, or as a template's result | A function standing at this position is described, not called |
| `Code.Graph` and friends | `Graph`, `Row`, `Node`, `Op`, `Val`, `Region`, `End`, `Ty`, `Lit`, `Key`, `Tree` | The description, as plain Roc data |
| Views | `Code(f)`, `Code.Inlined(f)`, `Code.Outlined(f)`, `Code.Lawful(f)` | Chosen by parameter type. They differ in how helpers are represented |
| `Code.Bound(a)` | `Code.bound`, `Code.Bound.of`, `.value()`, `.inputs()` | Compile-time translation with run-time input slots |
| `Code.Binds(code, fmt)` | A parameter wrapper | Lets captured opaque-typed values cross as bytes in a translator-owned format |
| `Code.Value` | `Int`, `U128`, `Frac`, `Dec`, `Bool`, `Str`, `Record`, `Absent`, `Tuple`, `List`, `Tag`, `Wrap`, `Encoded` | The run-time value of one input slot |
| Identities | `Code.prim(f) : PrimId`, `Code.type_id(proxy) : TypeId` | Exact identity of a function or nominal type |
| Type descriptions | `Code.proxy()`, `Code.ty_of(proxy) : Code.Ty` | The description of any type, with no lambda |
| The cut | An item `code_primitives = [Code.prim(f), ..]` on the translator's type | Functions that arrive as named `Prim` nodes instead of having their bodies read |
| Intrinsics | A type-annotated declaration with **no body**, outside a platform | A function only a translator can give meaning to. Calling it from code that runs is a compile error |
| Templates | A function whose result type is `Code(f)` | Called by the compiler, with arguments fixed at compile time |
| Values at a `Code` place | `Code(U64)` and similar | A literal, or one input slot holding the whole value |
| Refusals | `code.refuse_at({ row, node }, reason)` | A compile error at every source line the node came from |
| Tooling | `roc check --intrinsics`, LSP support | Lists the intrinsics a program reaches |

The `Code` type itself:

`fork:src/build/roc/Builtin.roc:23813`

```roc
	Code(_fn) :: { first_slot : U64, graph : Graph, site : U64, version : U32 }.{
```

The data a translator reads:

`fork:src/build/roc/Builtin.roc:24408`

```roc
CodeNode := { op : Code.Op, args : List(Code.Val), ty : Code.Ty, speculatable : Bool }.{
```

`fork:src/build/roc/Builtin.roc:24463`

```roc
CodeRow := { id : U32, params : List(Code.Ty), result : Code.Ty, nodes : List(Code.Node), body : Code.Region, recursive : Bool }.{
```

`fork:src/build/roc/Builtin.roc:24514`

```roc
CodeGraph := { root : U32, rows : List(Code.Row), slots : List(Code.Ty) }.{
```

`fork:src/build/roc/Builtin.roc:24837-24854`

```roc
CodeValue := [
	Int(I128),
	U128(U128),
	Frac(F64),
	Dec(Dec),
	Bool(Bool),
	Str(Str),
	Record(List(Code.Value)),
	Absent,
	Tuple(List(Code.Value)),
	List(List(Code.Value)),
	Tag(Str, List(Code.Value)),
	Wrap(Code.Value),
	Encoded(List(U8)),
].{
	is_eq : _
	to_hash : _
}
```

`fork:src/build/roc/Builtin.roc:24862-24880`

```roc
CodeBound(result) :: { value : result, inputs : List(Code.Value) }.{

	## What the translator returned.
	value : Code.Bound(result) -> result
	value = |Code.Bound.(inner)| inner.value

	## The run-time value of each input slot, in slot order.
	inputs : Code.Bound(_result) -> List(Code.Value)
	inputs = |Code.Bound.(inner)| inner.inputs

	## A translator's result, which the site completes with the values
	## of its input slots. Use it in a call that has no `Code` of its
	## own, such as the last call of a chain whose lambdas earlier calls
	## take: `Q.from(t).filter(|m| m < a).ready()`, where `ready`
	## returns `Code.Bound.of(statement)`. Like [Code.bound], it
	## gives no inputs when the program builds the value at run time.
	of : a -> Code.Bound(a)
	of = |result| Code.Bound.({ value: result, inputs: [] })
}
```

There are 24 ops (`fork:docs/langref/reifying.md:323-334`):

| Group | Ops |
| --- | --- |
| Constants | `Lit` |
| Builtin, intrinsic or cut call | `Prim({ owner, method, id, evidence })` |
| Function calls | `Call`, `Closure`, `Lambda` |
| Building data | `Record`, `Tuple`, `List`, `Tag`, `Wrap` |
| Reading data | `Field`, `Index`, `Payload`, `Item`, `OptField`, `Unwrap` |
| Choosing | `Switch`, `And`, `Or` |
| Looping | `ForRange`, `ForList`, `Loop` |
| Other | `Crash`, `Derived` |

A value reference (`Val`) is `Param(k)`, `Node(i)`, `Out({ node, k })`, `Arg({ owner, k })` or `Input(k)`. `Input(k)` is a captured run-time slot. `graph.to_tree(row.id)` turns one row into nested expressions, and is what this package walks. A value read once is inlined. A value read twice stays a `Def`.

### 1.3 Compile time and run time

| Phase | What happens |
| --- | --- |
| Type checking | The lambda is typed against `Code(f)`, as an ordinary function argument would be. A type error is an ordinary error at the ordinary place |
| Description step | The first step of compile-time evaluation. The compiler walks the checked body and stores a normal-form `Code.Graph` as a constant. Non-reifiable forms are reported here |
| Compile-time evaluation | Top-level constants and `Code.Bound` chains run the translator **as ordinary Roc, inside the compiler**. This happens in `roc check` as well as `roc build` |
| Run time | A bound chain yields its stored result plus fresh `inputs()`. A chain that is not bound runs the translator at run time, reading the embedded description |

A translator is ordinary Roc. It has no special status, and it can be tested with `expect`.

### 1.4 What arrives is a normal form, not your source

Two spellings of one computation give one graph, so renames, reordered bindings and extracted helpers do not change the output (`tests/RefactoredTest.roc` checks this byte for byte). The price is that a translator must match the normal form. From `fork:docs/langref/reifying.md:417-432`:

| You write | The translator receives |
| --- | --- |
| `"Hello, ${name}!"` | One n-ary `Str.concat` |
| `x >= 10` | `Num.I64.is_lte(10, p0)`. There is no `is_gte` |
| `x > 10` | `Num.I64.is_lt(10, p0)` |
| `if x >= 10 "big" else "small"` | A `Switch` on `is_lt(p0, 10)` with the arms swapped (integers only) |
| `a != b` | `Bool.not(Str.is_eq(p0, p1))` |
| `1 + x` | `Num.I64.plus(p0, 1)`. Literals go last in `plus`, `times` and `is_eq` over integers or `Str` |
| `a and b` | An `And` node. The first operand is in `args`, each other operand is a region |
| `a == b` on records with `zip ?: Str` | `And` of field tests and a `Switch` on `OptField("zip")` of each side |
| `t?`, `t ?? 0`, `match t { Ok(v) => .. }` | `Unwrap` of the `Try`, then a `Switch` with arms `Err` and `Ok` |
| `Ok(v + 1)` | A `Tag("Ok")` inside a `Wrap("Builtin.Try")` |

**[R]** The effect shows in the output. Here `i.stock > p.least` became `$least < stock`, while a literal comparison was mirrored back by the translator:

```text
Ok("LET $least = 1;
LET $name = 'a';
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE ($least < stock) AND (name = $name);")
```

Record fields arrive in name order, so columns do too. **[R]** `select(|i| { zeta: i.name, alpha: i.price })` gives:

```text
Ok("SELECT price AS alpha, name AS zeta FROM item")
```

### 1.5 What a function may and may not do

Reifiable: literals, operators, calls (helpers, generic, recursive, other modules), lambdas, templates, `if`, `match`, loops and early `return`. **[D]** (`fork:docs/reifying-overview.md`, section 4)

The general rule is that a function is described when everything it names is fixed by the end of checking. Refused forms, with their report titles (`fork:docs/langref/reifying.md:869-906`):

| Report | Given for |
| --- | --- |
| `cannot reify this expression` | A function read from a list, an intrinsic used as a value, a record literal leaving out a computed default |
| `cannot reify this type` | A value of an opaque type built from its fields |
| `cannot reify a polymorphic function` | A function whose types the site does not fix, such as `\|x\| x` with no context |
| `cannot reify this function` | A name with no body behind it, such as a parameter at the `Code` place |
| `cannot reify a function parameter` | A lambda that calls a function parameter of the enclosing function |
| `reified function captures a value` | A run-time capture with no `Code.Bound` in the chain. The report says what stopped the chain |
| `cannot bind this captured value` | A capture that a bound chain still cannot receive |
| `cannot bind this value` | A value at a `Code` place that a bound chain cannot receive |
| `cannot bind captured value` | The `Code.Binds` format cannot encode the value |
| `cannot compute this value` | A compile-time value at a `Code` place that cannot become a literal |
| `value has no type where it is written` | A value at a `Code.Binds` place whose type is fixed too late |
| `reified function performs an effect` | An effectful function reached from the description |
| `cannot reify a code value` | A function that reads a description, id or `ty_of` result |
| `template needs a constant` | A template argument known only at run time |
| `cannot normalize this function` | The normal form reaches a language bound |
| `code is not allowed here` | `Code` anywhere except the two legal positions |
| `cannot bind inputs in a generic function` | A fragment whose bound chain reads a run-time value outside a lambda |
| `cannot reify in a method selected from a type` | A fragment picked only by type |
| `cannot reify in a local generic function` | A fragment used inside a block-generic function |
| `cannot bind inputs in a method the compiler calls` | A bound translator inside `to_inspect`, `is_eq` or `to_hash` |
| `cannot reify at an open platform requirement` | A `where` on an open row in a platform requirement |
| `exists only in reified code` | Code that runs reaches an intrinsic |
| `translation refused` | The translator called `refuse_at` |

Other structural limits **[D]** (`fork:docs/langref/reifying.md`):

- `Code` cannot be annotated on a value, stored in a record field, or taken by a callback.
- A lambda parameter has no annotation syntax, so a lambda the site cannot type needs a named, annotated function.
- A description holds no source locations. Only `refuse_at` can reach the provenance table.
- Numbers default as usual: `|x| x * 2` is `Dec`. A default that does not fit (`|x| x * 2.U8`) is refused.

### 1.6 The two translation regimes

This distinction is not prominent in the project's docs, and it matters a great deal for the new design.

| | Bound chain | Unbound chain |
| --- | --- | --- |
| Terminal type | `Code.Bound(a)`, or a nominal whose backing reaches it | Anything else |
| Example | `Prepared(out) :: Code.Bound(Try(Ready(out), Error))` called with fixed arguments | The same `prepare`, called with a run-time argument and with no captures |
| Translator runs | Once, while the compiler runs | At each call, at run time |
| Run-time captures in lambdas | Allowed, as slots | Compile error |
| Run-time plain arguments in the chain | Compile error, unless typed `Code(a)` | Allowed |
| Run-time branching over the query | Compile error when a lambda captures. Each branch needs its own whole chain | Allowed |

The package uses one return type, `Prepared(out)`, for both. The compiler decides per call site. Evidence from the source:

`src/Surreal.roc:1822`

```roc
	Prepared(out) :: Code.Bound(Try(Ready(out), Error)).{
```

`src/Surreal.roc:5720-5732`

```roc
prepared_of : Try({ statement : Statement, slots : List(Slot), count : U64, atomic : [No, Whole, Parts(List(U64))], read : List(Outcome) -> Try(out, Error) }, Error) -> Prepared(out)
prepared_of = |built| Prepared.(
	Code.Bound.of(
		match built {
			Ok(b) =>
				match binds_of(b.slots) {
					Ok(clause_binds) => fixed_slots(b.statement, clause_binds).map_ok(|f| { statement: f.statement, slots: f.binds, count: b.count, atomic: b.atomic, read: b.read })
					Err(e) => Err(e)
				}
			Err(e) => Err(e)
		},
	),
)
```

`Code.Bound.of` is what lets a terminal call with no `Code` of its own act as the opt-in. At run time, outside a bound chain, its `inputs()` is empty.

### 1.7 Captured values: the chain rule

The root of a bound translation is the first enclosing call whose result is the opt-in type, walking out from the lambda through calls that take it as an argument or receiver. Builders in between keep plain types. **[C]**

Slots are numbered lambda by lambda, in written order. A builder finds its own offset through `code.first_slot()`:

`src/Surreal.roc:5517-5520`

```roc
## The spelling of a parameter for a clause of `code`: a captured value
## is a mark of its slot in the chain (`Translate.slotted`).
spelled : Code(f), (Str -> Str) -> (Str -> Str)
spelled = |code, param| Translate.slotted(code.first_slot(), param)
```

`src/Translate.roc:301-305`

```roc
	## known: `$`, then `k` between two bytes 1. A quoted text or name never
	## holds byte 1 (`Ql.escape`), so a mark is found by its bytes alone,
	## and a statement that joins two chains numbers the marks again.
	slot_mark : U64 -> Str
	slot_mark = |k| "$${Translate.mark_byte}${k.to_str()}${Translate.mark_byte}"
```

**[R]** One expression works, and each call binds its own value:

`tests/CapturedTest.roc:43-47`

```roc
cheaper_than : Dec -> Surreal.Prepared(List(Medication))
cheaper_than = |limit| Surreal.from(medications).filter(|m| m.unit_price < limit).ready()

expect script(cheaper_than(0.9)) == "LET $_1 = 0.9dec;\nSELECT record::id(id) AS id, name, stock, unit_price FROM medication WHERE unit_price < $_1;"
expect script(cheaper_than(2.0)) == "LET $_1 = 2.0dec;\nSELECT record::id(id) AS id, name, stock, unit_price FROM medication WHERE unit_price < $_1;"
```

**[R]** A name stops the chain (`p08`):

```roc
f = |n| {
	base = Surreal.from(items).filter(|i| i.stock > n)
	base.ready()
}
```

```text
── ✗ reified function captures a value ──────────────── p08_name_stops.roc:12:36
This function reads a value from the scope around it, and a description carries
no scope.
base = Surreal.from(items).filter(|i| i.stock > n)
                                  ^^^^^^^^^^^^^^^
A translator receives the description on its own, without the scope the
function was written in. Pass this value as a parameter instead.
A call whose result is a Code.Bound binds such a value when a chain of calls
carries the lambda to it: each call takes the lambda, or the call before it, as
an argument or as its receiver. Here a name holds the result of the chain, and
a name stops it. If a call that returns a Code.Bound reads the name, write the
chain as one expression, up to that call.
It reads, from around itself: n
```

**[R]** An `if` stops it too (`p09`):

```text
── ✗ reified function captures a value ────────────────── p09_if_stops.roc:11:51
This function reads a value from the scope around it, and a description carries
no scope.
f = |flag, n| (if flag Surreal.from(items).filter(|i| i.stock > n) else Surreal.from(items)).ready()
                                                  ^^^^^^^^^^^^^^^
A translator receives the description on its own, without the scope the
function was written in. Pass this value as a parameter instead.
A call whose result is a Code.Bound binds such a value when a chain of calls
carries the lambda to it: each call takes the lambda, or the call before it, as
an argument or as its receiver. Here an if or a match holds the chain, and a
branch stops it. If a call that returns a Code.Bound reads the value of the
branches, write the whole chain, up to that call, in each branch.
It reads, from around itself: n
```

**[R]** Writing the whole chain in each branch works (`p10`):

```roc
f = |flag, n| if flag Surreal.from(items).filter(|i| i.stock > n).ready() else Surreal.from(items).ready()
```

```text
Ok("LET $_1 = 1;
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE $_1 < stock;")
```

**[R]** A plain run-time argument anywhere in the chain is refused (`p15`, with the table as a parameter):

```text
── ✗ cannot bind this captured value ─────────── p15_plain_runtime_arg.roc:11:35
This function reads a value that exists only when the program runs, and the
site cannot give it to the translator's result as an input slot.
f = |t, n| Surreal.from(t).filter(|i| i.stock > n).ready()
                                  ^^^^^^^^^^^^^^^
The program gives each input slot its value where it calls the translator,
which runs once while the compiler runs. Pass this value as a parameter
instead, or read it where the call can supply it.
The site cannot bind: a translator that receives captured inputs runs while the
compiler runs, and so does each call of its chain, so each argument of those
calls outside a lambda must be fixed then. Read a value known only when the
program runs in a lambda at a `Code` place instead, such as `|_| n`: the value
is then an input slot. So type the parameter as `Code(a)`, or read the value in
a lambda
```

**[R]** So is a run-time `prepare` argument next to a capture (`p41`):

```roc
f = |n, params| Surreal.from(items).filter(|i| i.stock > n).filter_by(|p, i| i.name == p.name).prepare(params)
```

```text
── ✗ cannot bind this captured value ───────── p41_capture_plus_params.roc:12:44
This function reads a value that exists only when the program runs, and the
site cannot give it to the translator's result as an input slot.
f = |n, params| Surreal.from(items).filter(|i| i.stock > n).filter_by(|p, i| i.name == p.name).prepare(params)
                                           ^^^^^^^^^^^^^^^
```

The rest of the report is the same as for `p15`.

**[R]** A parameter typed `Code(U64)` takes a run-time expression as one slot (`p16`, `.limit(size * 2)`):

```text
Ok("LET $_1 = 1;
LET $_2 = 6u64;
SELECT name AS n FROM item WHERE $_1 < stock ORDER BY n LIMIT <int>$_2;")
```

Slot rules **[D]** (`fork:docs/langref/reifying.md:626-628`):

- A slot is a run-time name plus its `Field`, `Index` and `Unwrap` reads, so `order.price` is one slot.
- Reading a record whole is one slot. Its fields are then `Field(Input(k), "f")`.
- A name read in two lambdas is two slots.
- A list or tag union is always read whole.
- An absent optional field arrives as `Code.Value.Absent`.
- Slot types are in `graph.slots()`, so a translator can check them at compile time. The package does this and calls `refuse_at`:

`src/Surreal.roc:5595-5611`

```roc
keyed_slots : Code(f), [Any, Of(Str)], Bool -> List(Slot)
keyed_slots = |code, table, encoded| {
	graph = code.graph()
	graph.slots().map_with_index(
		|ty, k| {
			match Translate.bindable(ty, encoded) {
				Ok({}) => {}
				Err(reason) =>
					match input_node(graph, k.to_u32_wrap()) {
						Ok(at) => code.refuse_at(at, reason)
						Err(_) => {}
					}
			}
			{ at: code.first_slot() + k, ty, table }
		},
	)
}
```

### 1.8 The derived-local trap

A value bound in the enclosing block is described, not captured, if the compiler can trace it. **[R]** This is easy to miss and can change where work happens:

```roc
f = |s| {
	n = s.count_utf8_bytes().to_i64_wrap() + 1
	Surreal.from(items).filter(|i| i.stock > n).ready()
}
```

```text
Ok("LET $_1 = 'abc';
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE (bytes::len(<bytes>$_1) + 1) < stock;")
```

The computation went to the database, and `s` became the bind value. If the value arrives as a function parameter, Roc computes it first (`p30`):

```text
Ok("LET $_1 = 4;
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE $_1 < stock;")
```

If the local came from an effect, the build fails (`p38`, with `v = read!({})` read in a lambda):

```text
── ✗ reified function performs an effect ───────────── p38_effect_local.roc:14:9
This function performs an effect, and a description is read while the compiler
runs, where an effect has nowhere to happen.
read! = |_| 3
        ^^^^^
The reified function reaches it from the site at p38_effect_local.roc:20:40:
a = s.run!(Surreal.from(items).filter(|i| i.stock > n + v).ready())
                                      ^^^^^^^^^^^^^^^^^^^
A translator runs during roc build and produces a value from the description.
Effects belong in the program the translator produces, not in the function it
describes.
The effect is: this function's own type is effectful (`=>`)
```

Design consequence for SQL: a local helper value such as `cutoff = now - 30` can silently become SQL arithmetic, or an `Unsupported` error if SQL has no form. Document this, and consider advising users to pass such values as function arguments.

### 1.9 What the user gets inferred and checked

| Thing | How | Tag |
| --- | --- | --- |
| Lambda parameter type | From the builder's `Code(row -> ..)` signature. The receiver's type must be known when the lambda is checked | [R] |
| Result row type | From the record the projection builds | [R] |
| Parameter record | From the fields the clauses read | [R] |
| Field existence and types in a clause | Ordinary record typing | [R] |
| Optional-field handling | `i.note` on `note ?: Str` is a type error. `.?note` gives a `Try` | [R] |
| Clause order | Distinct nominal types | [R] |
| Whether SQL can express the clause | **Not checked by types.** The translator decides | [R] |
| Patch fields of `set` | **Not checked by types.** The library reports `BadSchema` | [R] |

---

## 2. End-user UX

### 2.1 Schema definition

```roc
Address : { city : Str, line : Str }

Owner : { id : Str, name : Str, phone ?: Str, address : Address }

owners : Surreal.Table(Owner)
owners = Surreal.table("owner")

owner_def : Surreal.Defined
owner_def =
	owners.define()
		.unique(|o| o.name)
		.assert(|o| o.name, |n| n != "")
		.done()

schema_text : Try(Str, Surreal.Error)
schema_text = Surreal.schema([owner_def])
```

(`docs/getting-started.md:88-113`) **[D]** Output, from the same doc:

```surql
DEFINE TABLE OVERWRITE owner SCHEMAFULL;
DEFINE FIELD OVERWRITE address ON owner TYPE object;
DEFINE FIELD OVERWRITE address.city ON owner TYPE string;
DEFINE FIELD OVERWRITE address.line ON owner TYPE string;
DEFINE FIELD OVERWRITE name ON owner TYPE string ASSERT $value != '';
DEFINE FIELD OVERWRITE phone ON owner TYPE option<string>;
DEFINE INDEX OVERWRITE owner_name_unique ON owner FIELDS name UNIQUE;
```

The user does **not** write column names as strings, column types, a separate schema object or a code-generation step. The annotation on `owners` is required, because `Surreal.table` is generic in `row`.

### 2.2 Everything at once

**[R]** `p01_ok.roc`, a complete program:

```roc
Card : { name : Str, price : Dec }

all_items = Surreal.from(items).ready()

cheap : Dec -> Surreal.Prepared(List(Card))
cheap = |limit| Surreal.from(items).filter(|i| i.price < limit).select(|i| { name: i.name, price: i.price }).order_by(|r| r.price, Desc).limit(10).ready()

named = Surreal.from(items).filter_by(|p, i| i.name == p.name and i.stock > p.least).select_value(|i| i.name).prepare({ name: "o'neil; DROP", least: 1.I64 })
made = items.create({ id: "a", name: "A", price: 1.5, stock: 2 })
bump = items.update(|i| i.stock < 5, |i| { ..i, stock: i.stock + 10 }).ready()
gone = items.delete(|i| i.stock == 0).ready()
schema = Surreal.schema([items.define().unique(|i| i.name).check("positive", |i| i.price > 0).done()])
```

Output, in the readable `to_script` form (the session sends values separately, see [§4.6](#46-binding-escaping-and-injection-safety)):

```text
SELECT record::id(id) AS id, name, note, price, stock FROM item;
---
LET $_1 = 2.5dec;
SELECT name AS name, price AS price FROM item WHERE price < $_1 ORDER BY price DESC LIMIT 10;
---
LET $least = 1;
LET $name = 'o\'neil; DROP';
SELECT VALUE name FROM item WHERE (name = $name) AND ($least < stock);
---
LET $_1 = item:⟨a⟩;
LET $_2 = { name: 'A', price: 1.5dec, stock: 2 };
CREATE $_1 CONTENT $_2 RETURN AFTER;
---
UPDATE item SET stock = stock + 10 WHERE stock < 5 RETURN AFTER;
---
DELETE item WHERE stock = 0 RETURN BEFORE;
---
DEFINE TABLE OVERWRITE item SCHEMAFULL;
DEFINE FIELD OVERWRITE name ON item TYPE string;
DEFINE FIELD OVERWRITE note ON item TYPE option<string>;
DEFINE FIELD OVERWRITE price ON item TYPE decimal ASSERT $value > 0.0dec;
DEFINE FIELD OVERWRITE stock ON item TYPE int;
DEFINE INDEX OVERWRITE item_name_unique ON item FIELDS name UNIQUE;
```

### 2.3 Select and filter

| Roc | SurrealQL | Tag |
| --- | --- | --- |
| `Surreal.from(items).ready()` | Every field of the row type, named | [R] |
| `.select(\|i\| { name: i.name })` | `SELECT name AS name` | [R] |
| `.select_value(\|i\| i.name)` | `SELECT VALUE name` | [R] |
| `.filter(a).filter(b)` | `WHERE (a) AND (b)` | [D] |
| `.order_by(\|r\| r.price, Desc)` | `ORDER BY price DESC`. The key reads the **result** row | [R] |
| `.order_by(a, Asc).order_by(b, Desc)` | `ORDER BY a, b DESC` | [D] |
| `.order_by(\|r\| r.id, Asc).start(2).limit(2)` | `ORDER BY id LIMIT 2 START 2`. With no `order_by`, the package adds `ORDER BY id` | [D] |
| `.group_by(k).aggregate(\|key, rows\| ..)` | `GROUP BY`, with `rows.len()` as `count()` and `rows.map(f).sum()` as `math::sum(f)` | [D] |
| `.totals(\|rows\| ..)` | `GROUP ALL`, yielding one row rather than a list | [D] |
| `.query()` after a projection | Continues over the result rows, as a subquery if needed | [D] |
| `items.at(id)` | One record, by key | [R] |
| `.ready_one()` on `at` | `Prepared(Try(row, [NotFound]))` | [R] |

The aggregate idea is worth noting. The per-group function is ordinary list code over `List(row)`, so one function runs on real lists in Roc and as SQL aggregates on the server:

`examples/main.roc:484-485`

```roc
ledger_line : Str, List(Visit) -> Ledger
ledger_line = |vet, rows| { vet, visits: rows.len(), revenue: rows.map(|v| v.fee).sum(), avg_fee: Surreal.Math.mean_dec(rows.map(|v| v.fee)) }
```

### 2.4 Insert

| Call | Statement | Result |
| --- | --- | --- |
| `table.create(row)` | `CREATE` | `Prepared(List(row))` |
| `table.insert(rows)` | `INSERT INTO t [..]` | `Prepared(List(row))` |
| `table.upsert(row)` | `UPSERT` | `Prepared(List(row))` |
| `table.replace(row)` | `UPDATE .. CONTENT` | `Prepared(List(row))` |
| `table.create_new(new)`, `table.insert_new(news)` | Key made by the server. `new` is the row without `id` | `Prepared(List(Created({ id : Str, ..new }, new)))` |
| `table.insert_or_update(rows, \|old, new\| ..)` | `INSERT INTO t [..] ON DUPLICATE KEY UPDATE ..` | `Prepared(List(row))` |

The row type is the input type. A separate "form" type exists only where the user wants to omit fields, for example `medication_forms : Surreal.Table(MedicationForm)` over the same table name (`examples/main.roc`). This is a known ceremony cost.

### 2.5 Update

The patch is a function from the row to the row, and a record update expresses the change. The translator diffs the record against its base and writes only the changed fields:

```roc
renamed = owners.update_at(owners.id("jon"), |o| { ..o, name: "Jon B. Berg" }).ready()
shorter = owners.update_at(owners.id("jon"), |o| { ..o, address: { ..o.address, city: "Rome" } }).ready()
restock = medications.update_by(|p, m| m.stock < p.floor, |p, m| { ..m, stock: m.stock + p.add })
```

(`docs/writes.md:155-170`) **[D]** `p01` confirms the diff: `|i| { ..i, stock: i.stock + 10 }` becomes `SET stock = stock + 10`, with no other field named. **[R]** A patch that branches around the whole row is refused, so branch inside the field: `{ ..o, f: if c x else o.f }`. **[D]** (`README.md`, "Design limits")

`set` takes a partial record instead. Roc has no type for "some fields of this row", so the check moves to translation time. **[R]** (`p17`, `{ nmae: "x" }`):

```text
Err(BadSchema("the row has no field `nmae`, so a patch cannot set it; it has `id`, `name`, `note`, `price`, `stock`"))
```

A captured key and value both work (`p28`):

```text
Ok("LET $_1 = item:⟨a'b⟩;
LET $_2 = 3;
UPDATE $_1 SET stock = $_2 RETURN AFTER;")
```

### 2.6 Delete

```roc
vets.delete_at(vets.id("ruth")).ready()
visits.delete_by(Clinic.too_old).prepare({ cutoff: cutoff })
```

(`examples/main.roc:942`, `:1056`) `p01` shows the statement: `DELETE item WHERE stock = 0 RETURN BEFORE;`, so the result is the deleted rows. **[R]**

### 2.7 Relations and graph traversal

Links are typed fields. Reading through one needs no join and no fetch clause:

```roc
contact_line : Patient -> ContactLine
contact_line = |p| { id: p.id, city: p.owner.get().address.city, vets: p.vaccines.map(|v| v.vet.get().name) }
```

```surql
SELECT owner.address.city AS city, record::id(id) AS id, vaccines.map(|$v1| $v1.vet.name) AS vets FROM patient
```

(`docs/selecting-fields.md:138-154`) **[D]**

Edge tables are typed at both ends:

`examples/main.roc:117-118`

```roc
treats : Surreal.Table(Treats)
treats = Surreal.relation("treats", vets, patients)
```

`src/Surreal.roc:1336-1337`

```roc
	relation : Str, Table(a), Table(b) -> Table({ from : Link(a), to : Link(b), ..r })
	relation = |name, Table.(origin), Table.(to)| Table.({ name: name, kind: Relation({ from: origin.name, to: to.name }) })
```

`src/Surreal.roc:3971`

```roc
	outgoing : Query(p, a), Table({ from : Link(a), ..e }) -> Query(p, (a, List({ from : Link(a), ..e })))
```

`outgoing` turns the row into a pair, which a clause destructures:

```roc
Surreal.from(vets).outgoing(treats).select(|(v, edges)| case_load(v, edges)).ready()
```

Multi-hop paths are list code: `treats.edges_from(v).keep_if(|e| e.primary).map(|e| e.to.get().owner.get().name)` becomes `->treats[WHERE primary]->patient.owner.name`. **[C]** (`src/Surreal.roc:3154-3162`)

A "read row" is a second row type for one table, doubling as a fetch plan. `Linked(r)` replaces `Link(r)`, and `select(|k| k)` reads as deep as the type says:

```roc
KennelRead : { id : Str, label : Str, site : Surreal.Linked(Site), cares_for : Surreal.In(CareRead) }
```

**SQL mapping.** Graph edges and `FETCH` do not transfer. The `.get()` idea could map to implicit joins, and read rows could map to eager loading, but both are design choices rather than direct ports. The fork's SQL example uses explicit joins that build nested pairs ([§9](#9-prior-art-inside-the-fork-the-sql-example)).

### 2.8 Running and decoding

```roc
login : Surreal.Login
login = Root({ ns: "roc", db: "roc_surreal", user: "root", pass: "root" })

transport : Surreal.Transport
transport = Surreal.Transport.websocket_timed(WsClient.connect, WsClient.ops, "ws://127.0.0.1:8000")

run! : I64 => Try(List(Reading), Str)
run! = |least| {
	prepared = readings_above(least).checked().map_err(Str.inspect)?
	session = Surreal.Session.open!(transport, login).map_err(Str.inspect)?
	session.run!(prepared).result.map_err(Str.inspect)
}
```

(`README.md:187-207`, with the `.checked()` of `examples/server.roc:140`, because the README's line does not type-check: see [§11](#11-where-docs-and-code-disagree).) The user does **not** write a decoder, a row mapper, or a type parameter at the call. `Prepared(List(Reading))` carries the result type from the projection to `run!`.

`run!` always returns the session, even on failure, because a `Session` is a value holding a connection and an inbox:

`src/Surreal.roc:2858-2862`

```roc
		run! : Session, Prepared(out) => { session : Session, result : Try(out, Error) }
		run! = |session, prepared| match Session.send!(session, prepared) {
			Ok(sent) => Session.await!(sent.session, sent.ticket, prepared)
			Err(e) => { session, result: Err(e) }
		}
```

### 2.9 Dynamic queries: what works and what does not

All **[R]**.

| Goal | Form | Result |
| --- | --- | --- |
| Optional filter, lambda captures nothing | `q = if flag base.filter(\|i\| i.stock > 0) else base` | Works (`p11`) |
| Optional filter, parameter record | `q = if by_name base.filter_by(\|p, i\| i.name == p.name) else base`, then `q.prepare(s)` | Works (`p12`) |
| Optional filter, lambda captures a run-time value | `(if flag from.filter(\|i\| i.stock > n) else from).ready()` | **Compile error** (`p09`) |
| Whole chain per branch | `if flag chain_a.ready() else chain_b.ready()` | Works (`p10`) |
| Filters from a run-time list, captured | `ns.fold(from, \|q, n\| q.filter(\|i\| i.stock > n))` | **Compile error** (`p13`, `p13b`) |
| `IN` over a run-time list | `.filter(\|i\| names.contains(i.name))` | Works: `WHERE name IN $_1` (`p34b`) |
| Predicate passed as a parameter | `f = \|pred\| from.filter(\|i\| pred(i))` | **Compile error** (`p21`) |
| Predicate from a closure factory | `.filter(over(n))` | **Compile error** (`p20`) |

Working forms, `p11` then `p12`:

```text
Ok("SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE stock > 0;")
Ok("SELECT record::id(id) AS id, name, note, price, stock FROM item;")
```

```text
Ok("LET $least = 1;
LET $name = 'a';
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE ($least < stock) AND (name = $name);")
Ok("LET $least = 1;
LET $name = 'a';
SELECT record::id(id) AS id, name, note, price, stock FROM item WHERE $least < stock;")
```

Note the wart in `p12`: in the second call `$name` is bound although no clause reads it, because every field of the parameter record is sent.

The predicate-as-parameter refusal, `p21`:

```text
── ✗ cannot reify a function parameter ──────────────── p21_pred_param.roc:11:43
This function reads a function that the function around it takes as a
parameter. Each call can pass a different function, so its body is known only
when the program runs.
f = |pred| Surreal.from(items).filter(|i| pred(i)).ready()
                                          ^^^^
The compiler builds one description for this place, before the program runs,
and the description holds the body of each function it calls. Take the function
as a Code(f) parameter instead, and pass it on to the translator. Or make the
function around it a template, which the compiler calls with a fixed function,
or call named functions and choose between them with if.
The parameter is: pred
```

The closure-factory refusal, `p20`:

```text
── ✗ cannot reify this function ─────────────────── p20_helper_capture.roc:13:36
Reifying reads the body a name is bound to, and no body stands behind this name.
f = |n| Surreal.from(items).filter(over(n)).ready()
                                   ^^^^^^^
A name leads to a body when a top-level definition binds it, or when a block
binds it to a lambda. Bind this name to the lambda itself, or name a top-level
function. A function picked or passed in when the program runs can never be
reified: there is no body to read until then.
```

The fold, with an annotated step, `p13b`:

```text
── ✗ reified function captures a value ───────────── p13b_step_capture.roc:11:24
This function reads a value from the scope around it, and a description carries
no scope.
step = |q, n| q.filter(|i| i.stock > n)
                       ^^^^^^^^^^^^^^^
A translator receives the description on its own, without the scope the
function was written in. Pass this value as a parameter instead.
A call whose result is a Code.Bound binds such a value when a chain of calls
carries the lambda to it: each call takes the lambda, or the call before it, as
an argument or as its receiver.
Here the chain ends, and no call in it returns a Code.Bound, or a type built on
it. End the chain with such a call.
The chain ends in a value of type Surreal.Query({}, Item), which is neither.
It reads, from around itself: n
```

**Design consequence.** Kysely users habitually write `if (x) q = q.where(..)`. In this model the idiomatic equivalent is a parameter record plus conditional composition over non-capturing lambdas, and it is translated at run time. A SQL builder should treat this as a first-class, documented pattern, and should decide what it does about unread parameters.

---

## 3. Type-level techniques

### 3.1 Row and result types

The core is that **the builder's type parameters are the row and result types**, and lambdas fix them.

`src/Surreal.roc:3924-3931`

```roc
SurrealQuery(p, row) :: {
	target : Target,
	source : Rows,
	filters : List(Filter),
	watched : List(Watched),
	slots : List(Slot),
	fixed : List(Ql.Value),
}.{
```

`src/Surreal.roc:4074`

```roc
	select : Query(p, row), Code(row -> out) -> Selected(p, out)
```

`src/Surreal.roc:3960`

```roc
	filter_by : Query(p, row), Code((p, row -> Bool)) -> Query(p, row)
```

| Type parameter | Meaning | Fixed by |
| --- | --- | --- |
| `row` in `Table(row)` | Stored row | The annotation on the table binding |
| `p` in `Query(p, row)` | Parameter record | Fields read in `filter_by` lambdas, unified across clauses |
| `out` in `Selected(p, out)` | Result row | The record the projection builds |
| `out` in `Prepared(out)` | Decoded result of the statement | The terminal call: `List(out)`, `Try(out, [NotFound])`, or one row for `totals` |

The row type lives only in phantom positions. `SurrealTable(row) :: { name : Str, kind : TableKind }` holds no `row` value. Earlier versions held an identity lambda to get the row's description, which broke reading a table inside a clause. The fix was `Code.ty_of`:

`src/Surreal.roc:3200-3210`

```roc
	define : Table(row) -> Def(row)
	define = |Table.(t)| {
		kind = match t.kind {
			Normal => Types.Kind.Normal
			Relation(ends) => Types.Kind.Relation(ends)
			View => Types.Kind.View(Err(Unsupported("`${t.name}` is a view: give its query with `define_as`")))
		}
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		Def.({ source: { name: t.name, row_ty: Code.ty_of(proxy), kind }, rules: [], problems: [] })
	}
```

The same trick reads the whole row for `.ready()` with no projection:

`src/Surreal.roc:5285-5290`

```roc
whole_of : Query(p, row) -> Selected(p, row)
whole_of = |query| {
	proxy : Code.Proxy(row)
	proxy = Code.proxy()
	whole_rows(query, Code.ty_of(proxy))
}
```

### 3.2 How field selection narrows types

There is nothing to implement. `select : Query(p, row), Code(row -> out) -> Selected(p, out)` replaces `row` by `out`, and later clauses read `out`. **[R]** A later `filter` that reads a dropped field is an ordinary record error (`docs/selecting-fields.md:87-94` shows `This record does not have a field named email.`).

The translator also reads only what the lambda reads, so unread fields are never fetched.

### 3.3 Invalid queries as compile errors

All verbatim from the pinned compiler. **[R]**

**A misspelled column** (`p02`):

```text
── ✗ type mismatch ────────────────────────────────────── p02_badfield.roc:10:37
This record does not have a field named nope.
q = Surreal.from(items).filter(|i| i.nope > 1).ready()
                                    ^^^^^
This is often due to a typo. The most similar fields are:
    - note
    - name
    - id
So maybe nope should be note?
```

**A wrong result type** (`p18`):

```text
── ✗ type mismatch ──────────────────────────────────── p18_result_type.roc:11:5
This expression is used in an unexpected way.
q = Surreal.from(items).select(|i| { name: i.price }).ready()
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
It has the type:
    Surreal.Prepared(List({ name: Dec }))
But the annotation says it should be:
    Surreal.Prepared(List({ name: Str }))
```

**An optional field read as required** (`p19`):

```text
── ✗ type mismatch ─────────────────────────────────── p19_opt_noguard.roc:10:37
The note field is optional, but it is being accessed as if it is always present.
q = Surreal.from(items).filter(|i| i.note == "x").ready()
                                    ^^^^^
An optional field may be missing from the record. Use .? to access it—that
produces a Try you can match on or default with ??.
```

**A wrong parameter type** (`p07`):

```text
── ✗ type mismatch ────────────────────────────────── p07_wrong_param.roc:10:103
This string literal is being used where a non-string type is needed.
q = Surreal.from(items).filter_by(|p, i| i.stock > p.least).select_value(|i| i.name).prepare({ least: "x" })
                                                                                                      ^^^
The type was determined to be:
    I64
```

**`ready()` on a query that needs parameters** (`p03`). Correct, but the message is harder to read:

```text
── ✗ type mismatch ─────────────────────────────────── p03_ready_params.roc:10:5
The ready method on SurrealQuery has an incompatible type.
q = Surreal.from(items).filter_by(|p, i| i.stock > p.least).ready()
    ^^^^^^^^^^^^
The method ready has the type:
    Surreal.Query({}, { id: Str, name: Str, note ?: Str, price: Dec, stock: I64
    }) -> Surreal.Prepared(List({ id: Str, name: Str, note ?: Str, price: Dec,
    stock: I64 }))
But I need it to have the type:
    Surreal.Query({ least: I64, .. }, Item) -> _ret
Hint: This record is missing the field: least
```

**A clause in the wrong order** (`p05`). The first report is good, but follow-on reports add noise:

```text
── ✗ missing method ────────────────────────────────── p05_limit_order.roc:10:60
This order_by method is being called on a value whose type doesn't have that
method.
q = Surreal.from(items).select(|i| { n: i.name }).limit(2).order_by(|r| r.n, Asc).ready()
                                                           ^^^^^^^^
The value's type, which does not have a method named order_by, is:
    Surreal.Limited(p, { n: Str })
Hint: For this to work, the type would need to have a method named order_by
associated with it in the type's declaration.
```

Three more reports follow (`polymorphic value`, and `missing method` twice), all caused by this one mistake.

**An unannotated fragment** (`p14`). The hint is good once you know the concept:

```text
── ✗ type mismatch ─────────────────────────── p14_unannotated_fragment.roc:11:5
The select method on SurrealQuery has an incompatible type.
s = whole(Surreal.from(items)).ready()
    ^^^^^^^^^^^^^^^^^^^^^^^^^^
The method select has the type:
    Surreal.Query(p, Item), Code(Item -> out) -> Surreal.Selected(p, out)
But I need it to have the type:
    SurrealQuery(p, Item), (a -> a) -> _ret
This use needs that because of this code in the definition it uses:
whole = |q| q.select(|r| r)
            ^^^^^^^^^^^^^^^
Hint: One of these types takes a Code where the other takes a function. A
lambda becomes a Code only where the type of the method it is passed to is
known when the lambda is checked. Here the receiver's type is not known yet, so
the lambda is checked as a plain function, and a where requirement cannot take
a Code either.
Annotate the receiver's type, or call the method on its type directly, such as
SurrealQuery.select(receiver, ..).
```

### 3.4 Clause order through distinct types

`src/Surreal.roc:1621-1625`

```roc
	Started(p, out) :: Selected(p, out).{

		## At most this many of the rows: `START s LIMIT n`.
		limit : Started(p, out), Code(U64) -> Limited(p, out)
		limit = |Started.(Selected.(s)), count| Limited.(Selected.({ ..s, limit: Limit(count_text(count)), slots: s.slots.concat(slots_of(count)) }))
```

`Started` and `Limited` wrap `Selected` and re-expose only the methods that remain legal. `Totals` does the same to forbid `filter`, `order_by` and `limit` on a single row. Each wrapper repeats `to_surql`, `prepare` and `ready`, which is boilerplate the language gives no way to share.

### 3.5 Typed ids and links

`src/Surreal.roc:47-50`

```roc
	Id(row) := { table : Str, key : Str }.{

		## Equal when the table and the key are equal.
		is_eq : Id(row), Id(row) -> Bool
```

`row` is phantom, so an `Id(Customer)` cannot pass for an `Id(Product)`. The `Code.Ty` of an `Id(Customer)` is `Named("Surreal.Id", [customer], Record(..))`, so the translator can read the row type from the type arguments. **[C]**

### 3.6 Open rows for reusable fragments

`examples/clinic/Clinic.roc:33-34`

```roc
	seen_since : { since : Surreal.Datetime, ..p }, { seen : Surreal.Datetime, ..r } -> Bool
	seen_since = |p, v| Clinic.seen_from(v, p.since)
```

`examples/clinic/Clinic.roc:49-50`

```roc
	recent : Surreal.Query({ since : Surreal.Datetime, ..p }, { seen : Surreal.Datetime, ..r }) -> Surreal.Query({ since : Surreal.Datetime, ..p }, { seen : Surreal.Datetime, ..r })
	recent = |q| q.filter_by(Clinic.seen_since)
```

A fragment is described afresh at each use, at the concrete row. Fragments **must** be annotated, because an unannotated receiver makes the lambda a plain function (`p14` above).

### 3.7 Constraints on terminal calls

`src/Surreal.roc:3782`

```roc
	prepare : Selected(p, out), p -> Prepared(List(out)) where [p.encoder_for : Encode.Format -> (p, Encode.State -> Try(Encode.State, [])), out.Cbor.Readable(errs)]
```

Two capabilities are required: `p` must encode through `Encode.Format`, and `out` must decode through CBOR. A SQL builder that is transport-agnostic has to decide how to phrase the decode constraint, since it cannot name one wire format.

---

## 4. API idioms

### 4.1 Naming

| Pattern | Meaning | Examples |
| --- | --- | --- |
| `x` / `x_by` | Without / with a parameter record | `filter`, `filter_by`; `update`, `update_by`; `delete`, `delete_by` |
| `x` / `x_at` | By condition / by key | `update`, `update_at`; `set`, `set_at`; `delete`, `delete_at`; `merge`, `merge_at` |
| `x_at_by` | By key, with parameters | `update_at_by`, `set_at_by` |
| `x_new` | The server makes the key | `create_new`, `insert_new` |
| `x_with` | Takes extensions | `filter_with` |
| `prepare(p)` / `ready()` | Terminal, with / without parameters | Also `prepare_one` / `ready_one`, `live` / `ready_live` |
| `to_surql` | Text with named parameters | On every statement type |
| `name!` | Effectful | `run!`, `send!`, `await!`, `open!`, `migrate!` |
| `Unchecked.*` | Escape hatch, visible at the call | `Unchecked.query!`, `Unchecked.select_star` |
| `snake_case` type members | Roc convention | `Surreal.Time.floor`, `Surreal.Text.is_email` |

### 4.2 Static dispatch and chaining

Every builder is a method on an opaque type, so a query reads as one left-to-right chain. Methods live in the `.{ }` block of the type:

`src/Surreal.roc:3937-3942`

```roc
	filter : Query(p, row), Code(row -> Bool) -> Query(p, row)
	filter = |Query.(q), predicate| {
		base = q.source
		clause = |at, param| within_clause("`filter`", Translate.evaluate(own, predicate.graph(), [pick(base, at)?], spelled(predicate, param)))
		Query.({ ..q, filters: q.filters.append(clause), slots: q.slots.concat(slots_of(predicate)), watched: reached_watches(q.watched, predicate.graph(), [base.reach], narrowed(predicate.graph() …
	}
```

A clause is stored as a **closure over the parameter spelling**, not as text. This lets one clause render as `$name` for the driver and as a literal for a script:

`src/Surreal.roc:1537-1539`

```roc
	## A clause is written when its statement is, because the spelling of a
	## parameter is chosen then: `$name` for a driver, the literal for a script.
	Clause : (Str -> Str) -> Try(Str, Error)
```

### 4.3 Record builders

The package does **not** use Roc's record-builder syntax. Multi-field input is a plain record, and schema building is a method chain ending in `.done()`.

### 4.4 Tag unions

| Use | Example |
| --- | --- |
| Small closed option sets | `order_by(key, Asc)`, `on_delete(table, Cascade)`, `KeepData` / `DropData` |
| Login kinds | `Root({ .. })`, `SignUp(..)`, `SignIn(..)`, `Token(..)` |
| Edits as values | `table.edit(Create(row))`, `table.edit(Delete(row))` |
| Patch absence | `Err(Missing)` in a `set` patch removes an optional field |
| User row unions | `[Treated, Followup({ days : U8 })]`, stored as a text or a `{ kind, .. }` object |

### 4.5 Optional fields and defaults

| Row syntax | Meaning | Schema | Clause |
| --- | --- | --- | --- |
| `phone ?: Str` | May be absent | `option<string>` | `o.?phone ?? "none"` becomes `phone ?? 'none'` |
| `stock : I32 ?? 0` | Has a default. **Needs a nominal row** (`:=`), with `encoder_for : _` and `parser_for : _` | `DEFAULT 0i32` | Reads as a plain value |
| `.default(\|r\| r.f, v)` | Default from the schema builder | `DEFAULT v` | Plain value |
| `.default_by(\|r\| r.id, \|_\| Surreal.Rand.ulid())` | Computed default | `DEFAULT rand::ulid()` | Plain value |

`Code.Ty` reports presence per field as `Required`, `Optional`, `Default(value)` or `DefaultComputed`, so a schema generator can read defaults straight from the type.

### 4.6 Binding, escaping and injection safety

There are three ways a value enters a statement.

| Route | User writes | Text | Value travels |
| --- | --- | --- | --- |
| Parameter record | `filter_by(\|p, i\| i.name == p.name)` + `prepare({ name })` | `$name` | CBOR `vars` of the request |
| Captured value | `filter(\|i\| i.price < limit)` | `$_1` | CBOR `vars` of the request |
| Compile-time constant | `filter(\|i\| i.name == "x")` | Literal, through `Ql.literal` | In the text, escaped |

Since 0.0.4 run-time values never enter the query text, including written rows, keys, patches and search terms (`README.md`, Changes). `DEFINE` statements keep literals. **[D]** The `LET` lines in this survey's output are the **readable form** produced by `to_script`. A session does not send them. **[C]** `Statement` holds both forms:

`src/Surreal.roc:1705`

```roc
	Statement := { surql : Str, vars : List({ name : Str, value : Ql.Value }), inlined : Str, intrinsic : List(Str), fixed : List(Ql.Value) }.{
```

**[R]** Hostile input stays in a value:

```text
LET $name = 'o\'neil; DROP';
SELECT VALUE name FROM item WHERE (name = $name) AND ($least < stock);
```

Identifiers and literals go through one small module:

`src/Ql.roc:467-478`

```roc
	quote : Str -> Str
	quote = |text| "'${Ql.escape(text, Bool.False)}'"

	## A table or field name, bare when SurrealQL reads it as a name and in
	## angle brackets otherwise (`⟨x y⟩`, `⟨select⟩`).
	ident : Str -> Str
	ident = |name|
		if Ql.is_plain(name) and !Ql.keywords.contains(name) {
			name
		} else {
			"⟨${Ql.escape(name, Bool.True)}⟩"
		}
```

`src/Ql.roc:549-576`

```roc
	escape : Str, Bool -> Str
	escape = |text, in_brackets| {
		bytes = text.to_utf8().fold(
			[],
			|out, byte|
				if byte == 92 {
					out.concat([92, 92])
				} else if byte == 39 and !in_brackets {
					out.concat([92, 39])
				} else if byte == 10 {
					out.concat([92, 110])
				} else if byte == 13 {
					out.concat([92, 114])
				} else if byte == 9 {
					out.concat([92, 116])
				} else if byte < 32 {
					# \u{1f}: two hex digits.
					out.concat(Str.to_utf8("\\u{${Ql.hex(byte // 16)}${Ql.hex(byte % 16)}}"))
				} else {
					out.append(byte)
				},
		)
		escaped = match Str.from_utf8(bytes) {
			Ok(s) => s
			Err(_) => crash "escaping whole bytes of valid UTF-8 keeps it valid"
		}
		if (in_brackets) escaped.replace_each("⟩", "\\u{27E9}") else escaped
	}
```

Details worth carrying over:

- **Slot marks are out of band.** A captured slot is written as `$`, then its number between two `\u(1)` bytes, while a statement is being assembled. `Ql.escape` never lets byte 1 through in quoted text, so renumbering when statements are joined cannot be confused by user data. **[C]**
- **Reserved parameter names are refused.** `protected` and `bound_by_server` (`src/Surreal.roc:5807-5816`) reject parameters that would collide with variables the server sets. A SQL analogue is rejecting placeholder collisions per dialect. **[C]**
- **`Unchecked` is the only raw-text path**, and the name appears at each use. **[C]**
- **A stored clause refuses captured values.** A schema `ASSERT` has no parameters. The compiler already rejects a capture in a plain schema chain (`r_schema_capture`, `reified function captures a value`) **[R]**, and `stored_graph` is the library's own guard for chains that do bind. **[C]**

`src/Surreal.roc:5090-5101`

```roc
stored_graph : Code(f), Str -> Code.Graph
stored_graph = |code, context| {
	graph = code.graph()
	if !graph.slots().is_empty() {
		match input_node(graph, 0) {
			Ok(at) => code.refuse_at(at, stored_message(context))
			Err(_) => crash stored_message(context)
		}
	} else {
		graph
	}
}
```

### 4.7 Extending the translator

Lookup is by compiler identity, and the package's own functions use the same table as user extensions:

`src/Translate.roc:122-130`

```roc
	Extension := { prims : List({ prim : Code.PrimId, form : Form }) }

	## An extension of the functions it renders, each by its id.
	extension : { prims : List({ prim : Code.PrimId, render : { args : List(Str), evidence : List(Code.Evidence) } -> Try(Str, Str) }) } -> Extension
	extension = |entries| Extension.({ prims: entries.prims.map(|entry| { prim: entry.prim, form: Render(entry.render) }) })

	## An extension of any forms: the one `Surreal.library` makes.
	forms : List({ prim : Code.PrimId, form : Form }) -> Extension
	forms = |entries| Extension.({ prims: entries })
```

A glue package needs only the public `Surreal.extension` function:

`tests/ExtensionTest.roc:25-34`

```roc
temperature_surreal : Surreal.Extension
temperature_surreal = Surreal.extension(
	{
		prims: [
			{ prim: Code.prim(Temperature.from_celsius), render: only },
			{ prim: Code.prim(Temperature.celsius), render: only },
			{ prim: Code.prim(Temperature.is_gt), render: binary(">") },
		],
	},
)
```

```roc
fever : Temperature -> Surreal.Prepared(List(Reading))
fever = |limit| Surreal.from(readings).filter_with([temperature_surreal], |r| Temperature.from_celsius(r.temp_c) > limit).ready()
```

(`docs/advanced.md:159-160`) **[D]**

**A limit for a dialect plugin system:** `render` receives arguments already rendered to `Str`, and returns `Try(Str, Str)`. It has no access to types, dialect, or a structured AST. A Kysely-like dialect plugin needs more than this signature gives.

### 4.8 Intrinsics and mirror functions

| Kind | Declaration | In a clause | In plain Roc |
| --- | --- | --- | --- |
| Builtin | Roc's own | Mapped by id, only when the server gives the same answer as Roc | Runs |
| Mirror function | Has a Roc body, and is listed in the cut | Mapped by id | Runs the body |
| Intrinsic | Type only, no body | Mapped by id | Compile error `exists only in reified code` |

`src/Surreal.roc:726-732`

```roc
	## The `string::` functions that Roc has no builtin for. A function with no
	## body is an intrinsic: SurrealDB computes it, so it exists only in a clause,
	## and a call in code that runs is a compile error.
	Text :: {}.{

		## `string::is_email`. An intrinsic: SurrealDB computes it.
		is_email : Str -> Bool
```

The rule "a builtin is mapped only when the database gives the same result as Roc" is enforced by tests against a live server. Examples of what it costs: `s.trim()` compiles to a regex replace because `string::trim` keeps U+200E, `d.round()` compiles to a floor/ceil form because `math::round` rounds ties to even, and `count_utf8_bytes` is `bytes::len(<bytes>s)` because `string::len` counts characters (`README.md:1847-1912`). **[D]**

---

## 5. Package architecture

### 5.1 Modules

Line counts are from `wc -l`. **[R]**

| Module | Lines | Role | Public? |
| --- | ---: | --- | --- |
| `src/main.roc` | 1 | `package [Surreal] { cbor, ws }` | Header |
| `src/internal.roc` | 1 | Second header exposing every module, for tests only | Tests |
| `src/Surreal.roc` | 7,054 | The entire public API: builders, schema DSL, session, live queries, Mirror, `Unchecked` | **Yes** |
| `src/Translate.roc` | 3,958 | `Code.Graph` to SurrealQL expressions | Internal |
| `src/Schema.roc` | 1,353 | `DEFINE` statements, link policies | Internal |
| `src/Types.roc` | 915 | `Code.Ty` to SurrealDB types, `BadSchema` checks | Internal |
| `src/Ql.roc` | 719 | Values, quoting, identifiers, shared error type, CBOR printer | Internal |
| `src/Migrate.roc` | 544 | Pure migration planning and file format | Internal |
| `src/Encode.roc` | 412 | `Encode.Format` (row to `Ql.Value`), `Encode.Bind` (bytes for opaque captures) | Internal |
| `src/Diff.roc` | 360 | JSON Patch and text diffs of live queries | Internal |
| `src/Rpc.roc` | 93 | RPC message records | Internal |
| `src/HttpRpc.roc` | 57 | RPC over HTTP, pure | Internal |

`src/main.roc:1`

```roc
package [Surreal] { cbor: "https://github.com/Karakatiza666/roc-cbor/releases/download/0.5.1/38XQEgbABvGrHkqPVDVMsabgXcBHouMQde1vz4cLchxT.tar.zst", ws: "https://github.com/Karakatiza666/roc- …
```

### 5.2 Layers

```text
user lambdas
    │  Code(f) (compiler)
    ▼
Surreal.roc builders ──► Query / Selected / Write values holding closures: (param spelling) -> Try(Str, Error)
    │
    ├── Translate.roc  graph → Binding → text            (pure)
    ├── Types.roc      Code.Ty → type text, checks       (pure)
    ├── Schema.roc     rules → DEFINE text               (pure)
    ├── Migrate.roc    snapshot diff → files             (pure)
    ├── Encode.roc     Roc values → Ql.Value             (pure)
    └── Ql.roc         Ql.Value → literal or CBOR        (pure)
    │
Prepared(out) = statement + slots + reader               (pure value)
    │
Session (Surreal.roc) + Transport                        (effects are injected)
    ▼
platform adapter supplied by the app
```

There is **no separate query AST**. A query is a record of closures that render text on demand, and `Translate.Binding` is the intermediate form inside one clause. The design works for one dialect. **A multi-dialect SQL builder should not copy this**, because a dialect plugin needs a structured representation to rewrite.

`Translate` evaluates a tree against a tagged meaning for each value:

`src/Translate.roc:31-46`

```roc
	Binding := [
		Row({ at : Str, of : [Doc([Of(Str), Unnamed]), Ref(Code.Ty), Obj], edge : Bool }),
		WithEdges(Binding, List(Binding)),
		ListOf({ at : Str, items : Items }),
		Union({ at : Str, variants : List({ name : Str, payloads : List(Code.Ty) }) }),
		Maybe(Str),
		Params,
		Group(Binding),
		Column(Str),
		Moment(Str),
		Expr(Str),
		Infix(Str),
		Fields(List({ name : Str, binding : Binding })),
		Function({ name : Str, row : U32 }),
		Table({ name : Str, edge : Bool, ends : Ends }),
	]
```

The entry point:

`src/Translate.roc:336-343`

```roc
	run : List(Extension), Code.Graph, List(Binding), (Str -> Str), Bool, [Plain, View, Totals, Grouped] -> Try(Binding, Ql.Error)
	run = |extensions, graph, bindings, param, random, view| {
		root = graph.root_row()
		if root.params.len() != bindings.len() {
			return Err(Unsupported("this clause takes ${bindings.len().to_str()} argument(s)"))
		}
		Translate.eval(graph.to_tree(root.id), { graph, params: bindings, row: root.id, nodes: [], param, depth: 0, random, view, self: Outside, extensions })
	}
```

### 5.3 Staying platform-agnostic

The package imports no platform. Effects arrive as values:

`src/Surreal.roc:2449`

```roc
		http : HttpClient, Str -> Transport
```

`src/Surreal.roc:2435`

```roc
		websocket : Ws.Connect(c, e, r), { send! : c, Ws.Message => Try(c, Ws.Error(e)), receive! : c => Try((c, Ws.Message), Ws.Error(e)), .. }, Str -> Transport
```

| Mechanism | Effect |
| --- | --- |
| `HttpClient` is a record holding `post!` | The app writes a closure over its platform's HTTP call |
| `roc-websocket` defines WebSocket types only | Each platform has an adapter package (`roc-basic-cli-websocket`, `roc-basic-webserver-websocket`) |
| Statement building is pure | A script app with no platform can print any query |
| `Prepared.result(bytes)` is pure | Replies can be decoded in tests from recorded fixtures |

The result is a package that runs on basic-cli and basic-webserver unchanged. **[C]** For SQL the analogous seam is a driver record, since Roc has no native Postgres or SQLite client in these platforms.

### 5.4 Testing

| Layer | Tool | Scope |
| --- | --- | --- |
| Unit | `expect` in `tests/*Test.roc`, compiled with `roc test` | Translator rows, schema, queries, decoding, session multiplexing |
| Golden | `roc examples/main.roc \| diff - tests/expected_output.surql` | The whole generated script |
| Refactor safety | `tests/RefactoredTest.roc` must print the golden file byte for byte | Renames, reordered bindings, extracted helpers |
| Must-not-compile | `tests/refusals/run.sh`: each file names the expected line and message | Compile-time refusals |
| Differential | `tests/check.py` runs generated scripts on real SurrealDB and compares results with values Roc computed | Semantics of every mapped builtin |
| Recorded replies | `tests/fixtures/` (229 files), read back in unit tests | The decoder without a server |
| Bundle | `scripts/test_bundle.sh` checks the examples against the published artifact | Distribution |

**[R]** At the pin: `tests/TranslateTest.roc` 741 tests in 2.7 s (0.91 GB RSS), `tests/CapturedTest.roc` 280 in 2.2 s, `tests/ExtensionTest.roc` 270 in 1.6 s. `roc check examples/main.roc` took 5.1 s and 1.59 GB cold, and 0.24 s and 0.33 GB warm.

The differential idea is the project's strongest. A script block looks like this:

`tests/expected_output.surql:108-114`

```sql
-- query: owners_in_city
-- ordered
-- roc: [{ id: 'jon', name: 'Jon Berg', phone: 'none' }, { id: 'mara', name: 'Mara Ito', phone: '555-0142' }]
-- vars: a16463697479644f736c6f
SELECT record::id(id) AS id, name AS name, phone ?? 'none' AS phone FROM owner WHERE address.city = $city ORDER BY id;
-- script
LET $city = 'Oslo';
```

The `-- roc:` line is the value Roc computed by calling the **same functions** on in-memory rows. `check.py` asks the database to evaluate the literal too, so both sides are compared by one serialiser. **[C]**

A translator test uses a local helper to reify a lambda:

`tests/TranslateTest.roc:19-20`

```roc
	describe1 : List(row), Code(row -> out) -> Code.Graph
	describe1 = |_, code| code.graph()
```

### 5.5 Distribution

| Step | Mechanism |
| --- | --- |
| Bundle | `roc bundle src/main.roc --output-dir dist` gives `dist/<content-hash>.tar.zst` |
| Publish | On a `X.Y.Z` tag, `.github/workflows/release.yml` tests, bundles, runs `roc docs`, and creates a GitHub Release with the bundle and `package-docs.tar.gz` |
| Verify | A follow-up job checks the examples against the published URL |
| Consume | `surreal: "https://github.com/.../releases/download/0.0.4/<hash>.tar.zst"` |
| Compiler | CI builds the fork at `.roc-version`, cached by commit (`.github/actions/setup-roc`) |
| Public surface | `package [Surreal]`. `import surreal.Ql` fails as "package module is private" **[D]** |

---

## 6. Schema and migrations

### 6.1 Declaring

```text
t.define() → clause → clause → done() → Defined
Surreal.schema(List(Defined)) → Try(Str, Error)
```

| Clause | Purpose |
| --- | --- |
| `check(name, f)`, `assert(path, f)`, `assert_each(path, f)` | Constraints as Roc predicates |
| `unique(f)`, `index(f)` | A path, or a record of paths for a composite index |
| `default`, `default_by`, `computed`, `readonly`, `created_now`, `comment` | Field behaviour |
| `on_delete(table, policy)`, `on_delete_at(path, policy)` | `Reject`, `Cascade`, `Unset`, `Ignore` |
| `permit`, `permit_field`, `deny_field` | Row and field permissions |
| `changefeed`, `text_index`, `vector_index` | SurrealDB features |

A constraint is one Roc function used in three places: the database, application code, and `expect`.

`done()` never fails. Problems are collected and reported by `Surreal.schema`, which also checks the whole list: dangling links, duplicate table names, ambiguous row types, required-link cycles and duplicate generated names. **[D]** (`docs/schema.md:87-95`)

**A limit:** two tables with an equal row type are refused when a link targets them, because a link carries the row type rather than the table. The fix is to make one row nominal. A SQL builder with foreign keys will meet the same problem.

### 6.2 Evolving

The Roc schema is the source of truth. The flow **[D]** (`docs/schema.md:401-524`):

| Stage | Action |
| --- | --- |
| Dev | Change the schema, then run the tool: `Surreal.plan(snapshot, schema).to_file("0002_x", KeepData)` writes a reviewed `.surql` file and a new snapshot |
| CI | `expect Surreal.check(snapshot, schema).is_ok()` fails when the schema has changes that no file has |
| Deploy | `session.migrate!(migrations)` at app start |

`examples/migrate.roc:47-48`

```roc
migrations : Try(List(Surreal.Migration), Surreal.Error)
migrations = [("0001_init", m0001_init), ("0002_bin_size", m0002_bin_size)].map_try(|(name, text)| Surreal.migration(name, text))
```

| Concept | Implementation |
| --- | --- |
| Files embedded at compile time | `import "db/migrations/0002_x.surql" as m : Str` |
| Snapshot | The text of `Surreal.schema`, committed as `db/schema.surql` |
| History table | `_reify_migration`, with checksums and the progress of each file through its sections |
| Header | `-- reify-surrealdb migration <name> target V4 from <sha256> [replaces ..]` |
| Sections | Split by `-- reify: commit`. Each runs as one transaction |
| Human input | `-- reify: edit` marks a value the plan cannot pick. A file with one is refused |
| Warnings | `TypeChanged`, `MaybeRenamed`, `UniqueAdded`, `AssertAdded`, `NoDefault`, `Rewritten`, `ViewRebuilt`, `Dropped` |
| Safety | A changed file is `Changed`. A gap is `OutOfOrder`. Concurrent runners are handled by unique history records |
| Squash | `replaces` lets one file stand for many |
| Direction | Forward only. No down migrations |
| Renames | Not detected: a drop plus an add, with a `MaybeRenamed` warning |
| Live drift | Not detected: a plan compares with the committed snapshot, never with the live database |

`analysis/migrations-design.md` holds a survey of 19 migration tools, including Kysely, Prisma, Drizzle, Atlas, sqlx and Flyway, which the new project can reuse. **[C]** Its central design (committed snapshot, reviewed files, checksummed history, one path for setup and updates) is database-neutral. Pure planning in `Migrate.roc` makes the logic testable with no server.

---

## 7. Error handling

### 7.1 One error type, three phases

`src/Ql.roc:28`

```roc
	Error := [Unsupported(Str), BadSchema(Str), Decode({ path : Str, message : Str }), Wire(Str), Server(ServerError), Aborted({ at : U64, error : ServerError }), Transport(Str), WebSocket([Clo …
```

`Surreal.Error` is an alias of this nominal tag union. The phase each tag belongs to (`docs/errors.md`):

```text
build         Unsupported(Str)  BadSchema(Str)                    no server needed
open!         Server(Denied)  Transport  WebSocket                the login
run! await!   Server  Aborted  Decode  Wire  Transport  WebSocket
migrations    Migration({ name, problem })
```

### 7.2 Compile time

Three sources, in order of quality:

1. **The Roc type checker** gives ordinary errors at the user's line ([§3.3](#33-invalid-queries-as-compile-errors)).
2. **The reifier** gives reports that explain the chain rule ([§1.7](#17-captured-values-the-chain-rule)). These are unusually good.
3. **`Code.refuse_at`**, which the package calls only for a captured value with no database form. **[R]**

```text
── ✗ translation refused ───────────────────────────── r_captured_link.roc:28:15
A translator refused code that this expression built.
.filter(|p| p.vet == vet)
            ^^^^^^^^^^^^
The refused expression is at
../../../roc-reify-surrealdb/src/Surreal.roc:100:28, outside this module.
The translated code reached it through these calls:
    p.vet == vet (r_captured_link.roc:28:15)
The translator gave this reason:
    a captured `Link` has no SurrealQL value; capture its `id()`
```

### 7.3 Translation time: `Unsupported`

Clauses that cannot be translated are values, in both regimes. **[R]** (`p36`, the second line being a bound chain that ran at compile time):

```text
Err(Unsupported("in `filter`: `Str.split_first` has no SurrealQL form"))
Err(Unsupported("in `filter`: `Str.split_first` has no SurrealQL form"))
```

The project's recommended defence:

```roc
expect prepared.checked().is_ok()
```

(`docs/queries.md:462`)

`within_clause` prefixes each message with the clause's name, since no source location is available:

`src/Surreal.roc:5873-5880`

```roc
## An error of the translator in the clause `clause`, which names it:
## a refusal carries no source line (see README, "Errors"), so the
## message says where it is.
within_clause : Str, Try(a, Error) -> Try(a, Error)
within_clause = |clause, translated| match translated {
	Err(Unsupported(why)) => Err(Unsupported("in ${clause}: ${why}"))
	other => other
}
```

**Why not a compile error?** `README.md` ("Design limits") gives the reasons: `refuse_at` takes a node index that `Code.Tree` does not carry, and it crashes when the translator runs at program run time. It adds that an `expect` cannot test a refusal that stops the compile, so refusing would need an extra entry point such as `to_surql_or_stop`.

**For the new design:** a bound chain runs in the compiler, so refusing there would give a real compile error at the user's source line. Walking `row.nodes` rather than `to_tree` makes the index available. The README warns of the cost: a library copy of the tree builder would repeat the compiler's normal-form logic, and the small fix is a compiler change that puts an index on each `Code.Tree` node. The fork is under the same owner, so that change is a real option. A sensible rule is to refuse at compile time when in a compile-time root, and return an `Err` otherwise. There is no public API that tells a translator which regime it is in, so this needs a separate entry point or a design decision. **[C]**

### 7.4 Run time

`Prepared` carries its own failure, so combinators stay total:

`src/Surreal.roc:1828-1832`

```roc
		checked : Prepared(out) -> Try(Prepared(out), Error)
		checked = |prepared| {
			_ = resolved(ready_of(prepared)?)?
			Ok(prepared)
		}
```

`ServerError` parses the database's error into matchable fields:

```roc
note = match session.run!(owners.create(owner)).result {
	Ok(rows) => "stored ${rows.len().to_str()} row"
	Err(Server(Unique({ table: "owner", fields: ["email"], .. }))) => "the email is taken"
	Err(Server(Assert({ field: "age", .. }))) => "the age is not allowed"
	Err(Server(error)) => error.message()
	Err(Transport(_)) | Err(WebSocket(_)) => "the connection is gone: open a new session"
	Err(Aborted({ at, error })) => "part ${at.to_str()} failed: ${error.message()}"
	Err(other) => Str.inspect(other)
}
```

(`docs/errors.md:149-159`) **[D]** Patterns reach into constraint details, and `Aborted.at` names the failed statement of a transaction. `session.knowing(defs)` gives the session the schema, so an index violation can name the table and fields. Postgres (`SQLSTATE`, constraint name) and SQLite (extended result codes) can support a similar design.

`Decode({ path, message })` names the field that did not fit the Roc type.

### 7.5 Design history: `Try` inside or outside `Prepared`

`analysis/gap1-r5-try-ux.md` compared `Try(Prepared(out), Error)` with `Prepared(out) :: Code.Bound(Try(Ready(out), Error))`. **Try inside won**, for these reasons: **[D]**

- About 98% of uses did not want the outer `Try`.
- Combinators `then`, `begin`/`commit` and `transaction` take `Prepared`, and with `Try` outside users wrote nine bridging helpers.
- A list of queries is `List(Prepared(a))`, not `List(Try(Prepared(a), Error))`.
- The compiler's opt-in needs the nominal to be the call's **whole** result type, so `Try(Prepared)` cannot receive inputs.

---

## 8. Compiler gaps, workarounds and failed attempts

Status is at the pinned compiler `ee91030`. "Upstream" states were read with `gh issue view` during this survey.

### 8.1 Open limitations at the pin

| # | Gap | Status | Workaround | Evidence |
| --- | --- | --- | --- | --- |
| G1 | A name, `if`, `match`, record, list or tag stops a capture chain | **Open, by design of the feature** | Write one expression, or one chain per branch | **[R]** `p08`, `p09`, `p10` |
| G2 | Run-time plain arguments cannot join a capturing chain | **Open, by design** | Type the parameter `Code(a)`, or read it in a lambda | **[R]** `p15`, `p41` |
| G3 | Run-time composition of capturing lambdas (fold, helper returning a query) is impossible | **Open** | Parameter records and non-capturing lambdas | **[R]** `p13b` |
| G4 | A function parameter cannot be called in a clause | **Open, by design** | Take `Code(f)` and pass it on, or use named functions | **[R]** `p21` |
| G5 | A closure factory cannot be a clause (`.filter(over(n))`) | **Open** | Inline lambda | **[R]** `p20` |
| G6 | A block-local value is described, not captured | **Open, by design** | Pass the value as a function argument | **[R]** `p29`, `p30`, `p38` |
| G7 | A value matched out of an effect's result cannot be captured in the effectful body | **Open** | Move the chain to a pure function taking the value | **[R]** `p32` |
| G8 | `items.at(key).ready_one()` written in an effectful body: "cannot bind this value", as the call's type holds a free variable | **Open** | A named, annotated pure function (`item_at`) | **[R]** `p31`, `p37` |
| G9 | A lambda's receiver type must be known when it is checked. Otherwise the lambda is a plain function and `Code` does not match | **Open, by design** (Y1b) | Annotate fragments with open rows | **[R]** `p13`, `p14` |
| G10 | `Code.Tree` has no node index, so `refuse_at` needs a walk over `row.nodes` | **Open** | `Err(Unsupported)` values, or walk `nodes` | **[C]** |
| G11 | `Code.Ty.Named` has no type id, so nominal types are recognized by **name string** | **Open** | `Types.nominal` centralizes the comparison. A user type named `Surreal.Link` would be mistaken for the real one | **[C]** `src/Types.roc:47-59` |
| G12 | A record update keeps the type of its base, so `{ ..row, f: x }` cannot change a field's type | **Open, language** | Write the row in full | **[D]** `README.md`, "A record update keeps the type of its base" |
| G13 | No type for "a record with some of this row's fields" | **Open, language** | `set` accepts any record and checks at translation time | **[R]** `p17` |
| G14 | `{ x }` parses as a block | **Open, grammar** | `{ x: x }`, or `{ x, }` | **[R]** `p40` |
| G15 | `in` is a keyword, so a field cannot be named `in` | **Open, language** | Edge rows name their ends `from` and `to` | **[D]** |
| G16 | `??` defaults need a nominal row. An alias cannot have one | **Open, language** | `:=` with `encoder_for : _`, `parser_for : _` | **[D]** |
| G17 | No derived `parser_for` for `{ row : out }` with `out` a type variable | **Open** | Read the row as a `Cbor.Value`, then read it again as `out`, so each row is decoded twice | **[D]** `README.md`, "Design limits" |
| G18 | A method called through a type alias before its definition does not get its annotation | **Open upstream** (roc-lang/roc#13104) | Method syntax, or the private type name. See `src/Surreal.roc:1347`, `:3250` | **[C]** + `gh` |
| G19 | False "unmatchable pattern" warning when a tag enters a row through a `where` clause | **Open upstream** (roc-lang/roc#13105) | An annotation at the match, `src/Surreal.roc:6008` | **[C]** + `gh` |
| G20 | `code_primitives` cannot name a constant from another module | **Open** | Repeat the list (`tests/TranslateTest.roc`), or define it in the same module | **[C]** |
| G21 | `Code` cannot be stored in a record field or taken by a callback | **Open, by design** | Keep closures over the `Code` inside the opaque builder | **[D]** |
| G22 | A captured value with an opaque type needs `Code.Binds` and a format. `filter_with` then cannot capture `Id` or `Datetime`, whose encoders write rows | **Open** | Capture those with plain `filter` | **[D]** |

### 8.2 Fixed compiler bugs (do not re-solve these)

The hashes are the ones `analysis/compiler-gaps.md` records. Apart from `bde8312ed7`, they predate the squash and are **not ancestors of the pin** **[R]**, so they cannot be looked up in the fork's history. Their content is inside `bde8312ed7`.

| Gap | Fixed in | Note | Evidence at the pin |
| --- | --- | --- | --- |
| Captures bound only at the call that takes the lambda ("gap 1") | `bde8312ed7` (R1–R12) | The largest design change. Chain roots, value slots and nominal opt-ins came from this library's needs | **[R]** `p01` |
| Phantom function types forbidden in a bound result | Same | | **[R]** `Prepared` holds `read` |
| A record literal from a bound lambda kept an open type | Same | | **[R]** `p28` |
| Generic `Code(a)` with a run-time value crashed the compiler | `e848b71fad`, `68a3fc8dfd` | | **[R]** repro passes |
| A literal key in place was "cannot bind this value" | `e848b71fad`, `34e49ded42` | | **[R]** repro passes |
| A key from a method of an opaque type: "cannot compute this value" | `e848b71fad` | | **[R]** repro passes |
| Derived `==` on a union of four or more variants crashed the reifier | `e3d46ce14f` | | **[R]** repro passes |
| A record with two different `Linked(X)` fields crashed derived decoding | `4ee22e3e48` | | **[R]** `p23` |
| "A transplanted compile-time root differs from its evaluation" (cache) | `1c5ff3af3d` | | [D] |
| `--opt=speed`: uppercasing a string slice mutated the original | `a58a97f64c` | | [D] |
| Monotype crash on a fold with a nested closure | `4cdaae9e6b` (upstream #12936) | | [D] |
| `NativeProcCompiler` `putNoClobber` panic | `ede4a2e442` (upstream #12927) | | [D] |
| Compiler panic on `_ = wrote.result.map_err(..)?` | roc-lang/roc#13115, **closed upstream** | `examples/watch.roc:625` still has the workaround comment, which is stale | **[R]** `p39` |

### 8.3 Attempts that failed or were dropped

| Attempt | Outcome | Lesson |
| --- | --- | --- |
| A second API for captures: `select_where`, `select_where_with`, `bind_captured`, `Surreal.bind(..)` | Removed once chain roots existed (`analysis/compiler-gaps.md:79`, `:106`). The comparison reports had flagged it as a main weakness (`analysis/compare_surql.md:198`) | Captures belong in the ordinary builders. The fork's SQL example still uses this older shape ([§9](#9-prior-art-inside-the-fork-the-sql-example)) |
| `Surreal.table("vet", \|v\| v)`, an identity lambda to get the row type | Removed. A description cannot contain a `Code` value, so clauses could not read the table | Use `Code.ty_of(proxy)`, and keep `Code` out of table values |
| A phantom `List(row)` inside `Id(row)` | Removed. An optional field in the row type made the id uncapturable | Use a true phantom parameter |
| `Try(Prepared(out), Error)` | Replaced by `Try` inside | [§7.5](#75-design-history-try-inside-or-outside-prepared) |
| `LET` statements in the query text | Replaced by CBOR `vars` in 0.0.4 | Send values out of band from the start |
| `Surreal.migration(old, new)`, a one-step diff | Replaced by reviewed files, snapshot and history | |
| Filtering `rows()` after reading the whole table | Each conjunct of `keep_if`, `count_if`, `any` and `find_first` now goes into the subquery's `WHERE` (`analysis/live-narrowing.md:83`) | Measure the generated query shape on a real server |
| 3.x and 4.x support together (`target V3`/`V4`) | Dropped in 0.0.4 | Supporting two server generations cost more than it gave |

### 8.4 Requirements the library placed on the compiler

The R-list in `analysis/compiler-gaps.md` is a useful record of what a query builder needs from the fork. All are implemented at the pin except where noted. **[D]**

| Req | Meaning |
| --- | --- |
| R1 | A chain root is found by walking out from the lambda |
| R2 | One root binds many lambdas, with `first_slot` and global slot order |
| R3 | A name read in two lambdas may be two slots |
| R4 | A root result may hold a function fixed at compile time (such as the row reader) |
| R5 | The opt-in may be hidden in a nominal type |
| R6 | Record types are closed at the root |
| R7 | A generic function gets one root per instantiation |
| R8 | A refusal inside a root stops the build. **The compiler supports this, but the library chose to keep `Err` values** |
| R9 | A run-time plain argument is refused with advice |
| R10 | A root that depends on a run-time branch is refused |
| R11 | One body gives one translation |
| R12 | `Code(a)` takes a value: a literal, or one slot |

---

## 9. Prior art inside the fork: the SQL example

`fork:examples/reifying/sql/` is a working SQL translator of about 1,400 lines (`Sql.roc`), targeting SQLite. **[R]** At the pin its tests pass: `main.roc` 49, `extensions.roc` 17, `refactored.roc` 11. It is older in style than the surrealdb package, but it solves SQL-specific problems the surrealdb package never faced.

### 9.1 Joins as nested pairs

`fork:examples/reifying/sql/Sql.roc:218-242`

```roc
		join : Query(p, a), Table(b), Code((a, b -> Bool)) -> Query(p, (a, b))
		join = |Query.(q), Table.(t), condition| {
			alias =
				if q.aliases.contains(t.name) {
					"${t.name}_${(q.aliases.len() + 1).to_str()}"
				} else {
					t.name
				}
			left = q.source
			right = Source.Leaf(alias)
			target = if (alias == t.name) t.name else "${t.name} AS ${alias}"
			join_clause = |param| {
				cond = Sql.render(condition, [Binding.Row(left), Binding.Row(right)], param)?
				Ok("JOIN ${target} ON ${cond}")
			}
			Query.(
				{
					source: Source.Pair(left, right),
					aliases: q.aliases.append(alias),
					from: q.from,
					joins: q.joins.append(join_clause),
					filters: q.filters,
				},
			)
		}
```

Usage. Each join nests the row one level deeper, and clauses destructure the pair:

`fork:examples/reifying/sql/main.roc:205-215`

```roc
Purchase : ((Customer, Order), Product)

purchases =
	Sql.from(customers)
		.join(orders, |c, o| o.customer_id == c.id)
		.join(products, |(_, o), p| o.product_id == p.id)

## One line of the report. It calls `line_total`, so the database computes
## the same total the application does, from one definition.
report_line : Purchase -> { customer : Str, product : Str, quantity : I64, total : Dec }
report_line = |((c, o), p)| { customer: c.name, product: p.title, quantity: o.quantity, total: line_total(o, p) }
```

A table joined twice gets a generated alias (`${t.name}_${n}`). The type of the result is a tuple shape, so a three-way join reads `((c, o), p)`.

### 9.2 Placeholders and captured values

`fork:examples/reifying/sql/Sql.roc:436-440`

```roc
	placeholder : Str -> Str
	placeholder = |name| if (name.starts_with("?")) name else ":${name}"

	input_name : U64 -> Str
	input_name = |k| "?${(k + 1).to_str()}"
```

`fork:examples/reifying/sql/Sql.roc:418-432`

```roc
	bind_captured : Code.Bound(Try(Str, Error)) -> Try(Statement, Error)
	bind_captured = |bound| {
		sql = bound.value()?
		# A captured record fills one placeholder per field, as `Input` spells them.
		cols = bound.inputs().join_map(
			|input| match input {
				Record(fields) => fields
				_ => [input]
			},
		)
		values = cols.map_with_index(|input, k| (k, input)).map_try(|(k, input)| Ok({ name: Sql.input_name(k), value: Sql.captured_value(input)? }))?
		# The last placeholder first, so `?1` never matches the start of `?10`.
		inlined = values.fold_rev(sql, |v, text| text.replace_each(v.name, v.value.to_sql()))
		Ok(Statement.({ sql: sql, inlined: inlined, params: values }))
	}
```

Note the two placeholder styles (`:name` for parameter records, `?1` for captures), and that a captured record fills **one placeholder per field**, whereas the SurrealDB package binds the record as one value. Postgres `$1` numbering needs its own spelling.

Its `select_where` returns `Code.Bound` directly, so it predates chain roots. Do not copy that shape. Use the `Prepared`-style terminal of the surrealdb package.

### 9.3 Migrations as Roc values

`fork:examples/reifying/sql/main.roc:66-96`

```roc
migrations : List(Sql.Migration)
migrations = [
	Sql.migration(
		"001_catalog",
		[
			products.create(|p| { id: p.id, title: p.title, price: p.price })
				.primary_key(|p| p.id)
				.numeric(|p| p.price, 10, 2)
				.check(|p| p.price > 0)
				.done(),
		],
	),
	Sql.migration(
		"002_customers_and_orders",
		[
			customers.create(|c| { id: c.id, name: c.name, country: c.country })
				.primary_key(|c| c.id)
				.varchar(|c| c.country, 2)
				.done(),
			orders.create(|o| { id: o.id, customer_id: o.customer_id, product_id: o.product_id, quantity: o.quantity, discount: o.discount })
				.primary_key(|o| o.id)
				.references(|o| o.customer_id, customers)
				.references(|o| o.product_id, products)
				.numeric(|o| o.discount, 3, 2)
				.check(|o| o.quantity > 0 and o.discount >= 0 and o.discount < 1)
				.done(),
		],
	),
	Sql.migration("003_customer_email", [customers.add_columns(|c| { email: c.?email }).done()]),
	Sql.migration("004_events", [events.create_with([TimeSql.extension], |e| { id: e.id, title: e.title, at: e.at }).primary_key(|e| e.id).done()]),
]
```

Each step lists its columns as a record, so a migration keeps its meaning after the row type gains a field. `Sql.schema_gaps(migrations)` reports fields that no migration creates:

`fork:examples/reifying/sql/main.roc:99-102`

```roc
expect Sql.schema_gaps(migrations) == []

# Without the third migration, the schema is missing a column the code reads.
expect Sql.schema_gaps(migrations.take_first(2)) == ["customers.email is never created"]
```

This differs from the surrealdb snapshot model, and is simpler. The two are real alternatives for the new package.

### 9.4 SQL-specific semantics it already handles

| Roc | SQL | Why it matters |
| --- | --- | --- |
| `c.?email ?? "(none)"` | `COALESCE(customers.email, '(none)')` | Optional maps to nullable |
| `email ?: Str` | Nullable column, no `NOT NULL` | |
| `==` on a row with an optional field | `customers.email IS ?2` | Presence switch recognized, using SQLite's null-safe `IS` |
| `rows.len()`, `rows.map(f).sum()` | `COUNT(*)`, `SUM(..)` | |
| `count_utf8_bytes` | **Refused**: SQL `length` counts characters | Refuse when semantics differ |
| `//` on `Dec` | **Refused**: no portable truncating division | |
| A recursive helper | **Refused** | |
| Comparison with a literal first | Mirrored back to `orders.quantity >= 10` | Normal-form cleanup (`Sql.roc`) |

### 9.5 Extensions

The SQL example's `Extension` adds **column types** to `prims`, which the surrealdb one lacks:

`fork:examples/reifying/sql/Sql.roc:42-45`

```roc
	Extension := {
		prims : List(Entry),
		types : List({ type : Code.TypeId, column : Str }),
	}
```

The glue package `time_sql` shows the third-party pattern: `time` knows nothing of SQL, `sql` knows nothing of `time`, and a small package connects them through ids:

`fork:examples/reifying/sql/time_sql/TimeSql.roc:18-26`

```roc
	extension : Sql.Extension
	extension = Sql.extension({
		prims: [
			{ prim: Code.prim(Time.is_lt), render: TimeSql.binary("<") },
			{ prim: Code.prim(Time.is_gt), render: TimeSql.binary(">") },
			{ prim: Code.prim(Time.is_eq), render: TimeSql.binary("=") },
		],
		types: [{ type: Code.type_id(TimeSql.time_proxy), column: "BLOB" }],
	})
```

---

## 10. Lessons

### 10.1 Carry over

| Idea | Why |
| --- | --- |
| Lambdas over plain records as the only query language | Best-in-class UX: no strings, no column objects, full inference |
| One function for the database, the application and the tests | The defining advantage over Kysely |
| `Prepared(out)` as an opaque nominal over `Code.Bound(Try(Ready(out), Error))` | Hides the mechanism, keeps combinators total, gets compile-time translation |
| `x` / `x_by` / `x_at` naming, `prepare` / `ready` terminals | Small, predictable surface |
| Clause order through wrapper types | Cheap and gives good errors |
| Lookup by `Code.prim` id, with the library's own functions in the same table | Plugin-ready, and immune to name collisions |
| Cut lists and intrinsics for database-only functions | `Text.is_email` style functions with a compile-time guard |
| Refusing builtins whose semantics differ, with a reason | Never generate a subtly wrong query |
| Values sent out of band, with slot marks in the text | Injection safety by construction |
| `Unchecked` namespace for raw text | Escape hatch that shows in review |
| Platform-agnostic core, with effects injected as records | Works on any platform, and pure parts are testable |
| Differential tests against a real server, with golden files and refactor checks | Finds real semantic mismatches |
| Must-not-compile tests with expected line and message | Locks in compile-time UX |
| Snapshot + reviewed files + checksummed history | Solid and well researched |
| `Code.ty_of(proxy)` for schema from types | No identity lambdas |
| Second internal package header (`internal.roc`) for tests | Keeps the public surface to one module |

### 10.2 SurrealDB-specific: do not transfer

| Feature | SQL replacement to consider |
| --- | --- |
| Record ids `table:⟨key⟩`, `Id(row)` as table+key | Typed primary keys, possibly composite |
| `Link.get()` traversal without joins | Explicit joins, or a deliberate implicit-join feature |
| Edge tables, `outgoing`, `incoming`, graph paths | Join tables and joins |
| `SELECT VALUE`, `FETCH`, `$parent`, closures `\|$v1\|` | Scalar subqueries, `JOIN`, correlated subqueries |
| Nested objects and `address.city` paths | Flat columns, or JSON operators per dialect |
| Tag unions stored as objects with `kind` | Needs a design: check constraints, JSON, or refusal |
| `LIVE SELECT`, Mirror, DIFF patches | None |
| `DEFINE EVENT`, `ASSERT`, `REFERENCE` | `CHECK`, triggers, `FOREIGN KEY` |
| Record users, `$auth`, permissions | Postgres row-level security, as an optional extension |
| CBOR RPC, WebSocket transport | Driver records |
| Time series keys, geometry, HNSW, full text | Dialect plugins (`tsvector`, `pgvector`) |
| `HAVING` as a subquery | Real `HAVING` |
| Sized number types | Per-dialect mapping, with SQLite's type affinity |
| `RETURN AFTER` / `BEFORE` | `RETURNING`, per dialect. Postgres has it. SQLite has had it since 3.35 |

### 10.3 Regrets and warts

| Wart | Evidence | Suggestion |
| --- | --- | --- |
| One 7,054-line module | "`Surreal` is the largest module" (`README.md`, "The cost") | Split into modules from the start. Check first how much of the public API can live outside one type |
| No query AST | Queries are closures over text | Use a structured AST, which dialect plugins need |
| Compile-time refusal is unused for ordinary clauses | `expect q.to_surql().is_ok()` per query | Walk `row.nodes` and refuse at the user's line |
| `render : args as Str -> Str` | Extensions cannot see types or structure | Give plugins typed, structured nodes |
| Long, repeated constraints in signatures | Every terminal repeats `p.encoder_for : Encode.Format -> ..` | Define where-aliases early (`Encode.Writable` exists but is not used on the public signatures) |
| Wrapper types repeat methods | `Started`, `Limited`, `Totals` | Keep the number of states small |
| Nominals matched by name string | `Types.nominal` | Prefer opaque types with `Code.type_id`, which do have ids |
| Double decoding of rows | G17 | Check whether it is still needed. Design the decoder around this |
| Per-table ceremony | Type, handle, `define()..done()`, and derives for nominal rows | Offer a one-liner for plain tables |
| Unread parameters are still bound | `p12` | Bind only what the rendered clauses read |
| `.ready()` versus `.prepare({})`, and `prepare_one` / `ready_one` | Doubling for each terminal | Consider one terminal shape |
| The `set` patch is unchecked at compile time | `p17` | Prefer `update`-style `{ ..row, f: x }` as the main path |
| Docs drift | [§11](#11-where-docs-and-code-disagree) | Test doc snippets |
| Poor messages for some type errors | `p03`, and the follow-on noise of `p05` | Keep signatures simple, and test messages with the must-not-compile harness |

---

## 11. Where docs and code disagree

| # | Docs say | Code or compiler does | Evidence |
| --- | --- | --- | --- |
| 1 | `docs/queries.md:133` and `analysis/compiler-gaps.md:131`: a chain in an effectful body "cannot read a value of that body", reporting `reified function captures a value` | **Overstated.** A chain in `go!` reading the function's parameter compiles and runs (`p39`), as does `main!` reading `args` (`p22`). Failures are narrower, with other messages: a value matched from an effect result (`p32`, `cannot bind this captured value`), `at(key).ready_one()` (`p31`, `cannot bind this value`), and a local produced by an effect (`p38`, `performs an effect`) | **[R]** |
| 2 | `docs/queries.md:133`, `README.md:2569`: `shift_at` is at `examples/client.roc:450` | It is at line 531 | **[C]** |
| 3 | `README.md:205`, `:267`, `docs/sessions.md:325`: `readings_above(least).map_err(Str.inspect)?` | `readings_above` returns a `Prepared`, which has no `map_err`. `examples/server.roc:140` uses `.checked().map_err(..)` | **[C]** |
| 4 | `README.md` "Design limits": a read row with two different `Linked` fields crashes the compiler | Fixed: compiles and translates at the pin. `analysis/compiler-gaps.md` row 8 says fixed | **[R]** `p23` |
| 5 | `analysis/repro/two_linked_readable.roc` is the repro for that bug | It now fails for an unrelated reason: it pins an old roc-cbor that does not match the compiler | **[R]** |
| 6 | `analysis/compiler-gaps.md:40`: the library "binds them as `LET $_1`" | Since 0.0.4 values go in CBOR `vars`. `LET` is only the `to_script` form | **[C]** |
| 7 | `examples/watch.roc:625`: a compiler panic forces a `match` | roc-lang/roc#13115 is closed, and the `_ = ..?` form compiles and runs at the pin | **[R]** `p39` |
| 8 | `fork:docs/reifying-overview.md`: `Code.version` "is 23 today", and Builtin line numbers | `normal_form_version` is 45, and the line numbers are stale | **[C]** |
| 9 | `analysis/compiler-gaps.md:130`: `Opq.({ name })` "may be the grammar" | Confirmed: the compiler's own hint says `{ name, }` is the record form, and that form passes | **[R]** `p40` |
| 10 | `docs/writes.md:398`: "`README` says a nominal row is refused by `create_new`", noting a local compiler build accepts it | Unresolved, and no test covers it | [D] |
| 11 | `.tmp/vars-binding-design.md` planned the `vars` change for version 0.0.5 | It shipped in 0.0.4 | **[C]** |

---

## 12. What I could not verify

| Item | Why |
| --- | --- |
| Any behaviour against a live SurrealDB server | I ran no database. Claims about server results come from the project's docs and tests |
| The full test suite (`scripts/all_tests.sh`, `tests/check.py`) | Not run. I ran three test files, and `.tmp/final-run/summary.txt` in the repository records an earlier passing run |
| Run-time cost of translation in unbound chains | Not measured. Whether a repeated dynamic query re-translates every call is inferred from the mechanism and `README.md` |
| Windows and macOS behaviour | Linux x86_64 only |
| Whether G18 and G19 still reproduce at the pin | I confirmed the workarounds exist and that the upstream issues are open. I did not write reproductions |
| Fixes marked [D] in §8.2 | Taken from `analysis/compiler-gaps.md` |
| The internals of live queries, `Mirror`, access control and search | Read only at survey depth, since they do not transfer to SQL |
