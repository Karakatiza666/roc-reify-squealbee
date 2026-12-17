# Design: roc-reify-squealbee

Status: consolidated design, the single source of truth. Date: 2026-11-19; revised to the built state of Phase 11 part A, first half (18), on 2026-11-25.
Compiler: the `reify` fork of Roc, release `nightly-reify-2026-11-15-ee91030` (fork commit `ee91030491d78fa5367d82222cb4c2fe0781c5cb`), in `.tmp/compiler/`.
Engines: PostgreSQL 15.18 (private server under `.tmp/`), SQLite 3.46.1 and the real SQLite 3.37.2 library.

This document replaces [`01-design-draft.md`](01-design-draft.md) and [`02-detail-pass.md`](02-detail-pass.md) as the design. They stay as evidence and are cited by section. The user's decisions in [`03-decisions.md`](03-decisions.md) and the binding recommendation of [`04-build-time.md`](04-build-time.md) §6 are applied throughout. Where this document differs from 01 or 02, this document wins, and §17 lists every such difference that was an inconsistency.

## How to read this document

### Evidence labels

| Label | Meaning |
| --- | --- |
| **[verified: path]** | A probe written for this document compiled and ran on the pinned fork. Paths are relative to `.tmp/proto-v2/`. Raw outputs are in the same directory (`out_*.txt`, `bt/results.txt`, `bt/logs/`) |
| **[source: file:line]** | Read in source at the pin. Fork paths are relative to a local checkout of `Karakatiza666/roc`, roc-reify-surrealdb paths to a local checkout of `roc-reify-surrealdb` |
| **[01 §n]**, **[02 §n]**, **[04 §n]** | Carried from an earlier document, which names its own probe. Not rerun here unless a [verified] label is also given |
| **[unverified]** | Nothing tested it. It is a proposal or comes from documentation or memory |

### Roc snippet labels

Every Roc block carries one of these lines directly above it:

| Label | Meaning |
| --- | --- |
| *Checked: `path`* | Copied from a file under `.tmp/proto-v2/` that compiled and ran on the pinned fork. The prototype is about 1,500 lines (`Sb.roc` and friends) and uses the prototype names `Sb`, `Fx`, `Dl`. It is not package source |
| *Checked in 02: `path`* | Compiled in 02's probes under `.tmp/proto-detail/` |
| *Illustrative* | Not compiled. It shows the proposed package surface (`Sql`, `Postgres`, `Sqlite`), whose names differ from the prototype's |

The prototype's names map to the package's names like this: `Sb.Q` is `Sql.Query`, `Sb.from_t` is `Sql.from`, `Sb.On(d, c)` is `Sql.Db(d, c)`, `Sb.Cfg` is `Sql.Config`, `Sb.Dyn` is `Sql.Dynamic`, `Sb.Plugin` is `Dialect.Plugin`.

---

## 1. Summary

### 1.1 What the package is

A Roc package for the `reify` fork that gives PostgreSQL (15+) and SQLite (3.37+) users a strongly typed query builder. Queries are plain Roc lambdas over plain records. A translator turns each lambda into an AST at compile time, and the statement is rendered to SQL text **at compile time** for the one dialect its type names. Run-time values are bound parameters. Dialects and plugins are open: a third party adds a dialect, a function, an operator, a type, a table-valued source, DDL or an AST transform without changing the core.

### 1.2 Decisions at a glance

| # | Decision | Section | Changed from |
| --- | --- | --- | --- |
| D1 | A clause is a plain Roc lambda over a plain record | §3 | 01, kept |
| D2 | Dynamic queries compose `Clause` and `Order` values at run time | §3.8, §4.7 | 01, kept |
| D3 | No parameter records. Captures are the only way a run-time value enters a clause | §3 | 01, kept |
| D4 | **The `db` type is `Sql.Db(dialect, caps)`: a nominal dialect type, which carries the dialect and its plugins through a static method, and an open capability record** | §4.1 | **New.** Replaces 01's bare capability record and 02's `Db(db)` value (B1) |
| D5 | Dialect-only expressions take a witness argument | §4.5 | 01, kept |
| D6 | **`Prepared` holds finished SQL text, a slot plan and the decoder, behind `Box`.** The AST is a compile-time structure | §4.6, §5 | **Changed** by 04 §6. 01 rendered at run time |
| D7 | `Table(db, row)` is a name-only handle. Its properties live in a separate `TableDef`. The insert of a row with a generated key `id` takes the row less `id` (`Sql.insert_new`); other insert types are targets, `Sql.Into(db, row, new)` | §4.2 | 02 B1, kept; **changed** in 0.0.4: one row type per table (25, 03 R501 to R510) |
| D8 | `?:` means nullable. Equality keeps Roc's meaning and is lowered by polarity | §5.4 | 02 M1 with 03 U7 |
| D9 | An untranslatable clause is a compile error through `refuse_at`. Fork change F1 removes the remaining run-time crash | §10 | 01, kept; F1 proposed per 03 U4 |
| D10 | Rows decode through the derived `parser_for` of `Try(a, [Null])`-aware row format | §4.4 | 02 B2, kept |
| D11 | The transport is a record of effectful functions supplied by the app | §11 | 01, kept, with `Reply.tag` (02 M6) |
| D12 | Plugins are merged in a top-level `Sql.Config` constant, so a conflict stops the build | §7.6 | 02 B1 moved them into a `Db` value; now they live in the config the dialect type returns |
| D13 | **Plugin transforms and node renderers run inside the compile-time translator. A transform may ask for named run-time values ("extras"), which become slots appended to the plan** | §7.3, §7.4 | **New.** 03 U6 allowed it; this document specifies and probes it |
| D14 | **After `ready()` only sequencing is allowed** (`then`, `all`, `atomic`, transactions). Everything that changes a statement's shape (CTE, subquery, `UNION`, a `COUNT(*)` total) is built before `ready()` | §6 | **New** |
| D15 | **Dynamic statements are rendered at run time from the AST, through the same pipeline.** Each step only appends; the base and each clause stay behind `Box`; the value holds no functions; `order` takes no run-time argument outside its lambda | §4.7, §14 | **New**, from the build-time probe of §14 |
| D16 | Migrations work as in roc-reify-surrealdb: a committed snapshot, reviewed files with sections, a checksummed history table, forward only | §9 | 03 U5 replaces 02 Feature 7 |
| D17 | A transaction body receives a distinct `Tx(db)` | §3.9 | 03 U8 |

### 1.3 New results in this document

| Gap | Result | Evidence |
| --- | --- | --- |
| 1. One dialect per statement | `ready()` renders only for the dialect that the `db` type names. A third-party dialect (`Duck`) in its own module needed no change to the core. A query written once and generic over the dialect is **translated and rendered at compile time once per dialect it is used at**, and a refusal inside it is a compile error at the use | [verified: g1_dialects.roc, g1_refuse_generic.roc] |
| 1. The alternatives | A generic function that takes the dialect as a **value** (`Db` parameter) with a capture is refused (`cannot bind this captured value`). A closure factory is refused the same way, and `roc run` of that refused program then segfaults the compiler. A query fragment that captures a parameter is refused | [verified: g1_db_param_capture.roc, g1_factory.roc, g1_fragment_capture.roc] |
| 2. Dynamic build time | 400 dynamic queries build in **91 s** with `--opt=speed` (7 s with `--opt=dev`), within the 150 s limit, after two causes were found and removed: 02's forms (a run-time argument outside the lambda, a shared top-level base) compiled the translator into the program (798,000 IR instructions at 8 queries, against 20,000 for 12 static ones); and a function held inside the dynamic value made `MemCpyOptPass` superlinear (281 s at 400). Boxing alone did not help (183 to 221 s at 100). The remaining fixed cost is the run-time renderer and null lowering, about 20 s per optimised build | [verified: bt/] |
| 4. Transforms with run-time values | A tenancy transform runs in the compile-time translator, adds `tenant_id = $n`, and the slot plan records `Extra("tenant")`. A subquery of a listed table gets its own test. A missing value is a bind error. A crashing transform stops the build | [verified: g4_tenant.roc, g4_transform_crash.roc] |
| 6. Nullable equality | Polarity lowering agrees with plain-Roc evaluation in all 69 checks: 23 cases (filters, negations, `if`, nested `and`/`or`, captured required and nullable values, output columns) on PostgreSQL 15.18, SQLite 3.46.1 and the real SQLite 3.37.2 library. Plain `=` is emitted only in positive filters with a required side. A mutant with `=` everywhere fails 52 of 69 checks | [verified: g6_nulls.roc, g6_exec.py] |
| 8. Build-time budget | Static: 400 queries in **8.2 s**, 0.83 GB. Dynamic: 91 s, 1.7 GB. Limits set at 30 s and 150 s (§14.3). Upstream regression roc-lang/roc#13234 makes the remaining `MemCpyOptPass` cost the thing to watch when the fork moves | [verified: bt/results.txt] |

---

## 2. Goals and non-goals

### 2.1 Goals

1. **SQL users get what roc-reify-surrealdb users get**: queries written as Roc lambdas, inferred result types, no strings, no code generator, no hand-written decoders.
2. **Strict per-dialect typing.** A feature the database lacks is a compile error.
3. **Open extension.** A third party adds a dialect, function, operator, type, source, DDL or AST transform without changing this package.
4. **Conditional query building that feels natural**, as Kysely users expect.
5. **Injection safety by construction.** A run-time value is always a bound parameter.
6. **Platform independence.** The core imports no platform.
7. **Release builds that stay fast** for applications with hundreds of queries (§14).
8. **Same answer as Roc.** A reified lambda gives the result the same lambda gives when run as plain Roc, or it is refused (03 U7).

### 2.2 Non-goals

| Non-goal | Reason |
| --- | --- |
| Dialects other than PostgreSQL, SQLite, MySQL, SQL Server and DuckDB in this package | §7 shows a third-party dialect needs no core change. MySQL 8.4, SQL Server 2022 and DuckDB 2.0.1 were added by the user's decision of 2026-11-25: [`19-new-dialects-design.md`](19-new-dialects-design.md), Phase 12 |
| An ORM (identity map, lazy loading, change tracking) | This is a query builder |
| Hiding dialect differences | A portable subset exists, but the types expose the differences |
| Running on stock Roc | `Code` exists only in the fork |
| Every SQL statement in the typed API | `Sql.Unchecked` is the escape hatch |
| SQLite older than 3.37, PostgreSQL older than 15 | 03 U1, U2. Newer features are capabilities |
| Statements whose text depends on the server version at run time | Text is fixed at build time (§7.5) |
| Down migrations | Forward only, as roc-reify-surrealdb (§9) |

### 2.3 What developer experience means, measurably

| Property | Test |
| --- | --- |
| No second language | A clause contains no column strings |
| Errors at your line | Each row of the error catalogue (§10) has a must-not-compile test |
| One way to do each thing | No `x` / `x_by` doubling |
| Honest SQL | `prepared.to_sql()` for every statement, and SQL a reader recognises |
| Nothing subtly wrong | A builtin maps to SQL only when a differential test on both engines gives Roc's answer (§13) |
| Fast release builds | The Phase 0 budget test (§14) |

---


## 3. The user-facing API, end to end

The examples use one application, a blog, on PostgreSQL with the pgvector plugin. Section 3.11 shows the same queries generic over the dialect, so they also run on SQLite. All blocks in §3 are *Illustrative* unless a block says otherwise: they show the package surface, which does not exist yet. The mechanisms behind each are verified as cited.

### 3.1 Setup: the dialect, the tables, the schema

*Illustrative*

```roc
import sql.Sql
import sql.Postgres
import pgvector.Pgvector

## The application's database type. The nominal type names the dialect and its plugins through
## `sql_config`; the record names the capabilities. A plugin conflict stops the build in `app_config`.
App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([Pgvector.plugin])

Pg : Sql.Db(App, Postgres.Caps({ pgvector : {} }))

## Row types are the schema: one per table (25, 03 R501). `?:` is a nullable column.
User : { id : I64, email : Str, name : Str, bio ?: Str, active : Bool, created_at : Sql.Timestamp }

Post : { id : I64, author : I64, title : Str, score : I64, embedding : Pgvector.Vector, deleted_at ?: Sql.Timestamp }

## A handle holds only a name, so a clause can read it (02 B1).
users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## Inserts of users: the database makes `id` and `created_at` (03 R505).
user_new = users.without(|{ id: _, created_at: _, ..r }| r)

## The definitions may hold lambdas. DDL, the migration plan and the checks read them. Queries never do.
users_def : Sql.Defined(Pg)
users_def =
	users.define()
		.identity(|u| u.id)
		.unique(|u| u.email)
		.default(|u| u.active, Bool.True)
		.default_now(|u| u.created_at)                  ## the database clock, in UTC (03 R262)
		.check("name_not_empty", |u| u.name != "")
		.insert_type(user_new)                          ## rules 1 to 4 of §4.2 (03 R507)
		.done()

posts_def : Sql.Defined(Pg)
posts_def =
	posts.define()
		.identity(|p| p.id)
		.references(|p| p.author, users, |u| u.id, Cascade)
		.index(|p| { author: p.author, score: p.score })
		.done()

schema : List(Sql.Defined(Pg))
schema = [users_def, posts_def]
```

A plugin whose transforms read table shapes (soft delete, tenancy, FTS5) gets them from the config: `app_config = Postgres.config_with([SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])` (§7.3, 03 R61). A plugin's setup DDL is a constant: `pg_setup : Sql.Prepared(Pg, {})` with `pg_setup = Sql.setup({})` (§7.3, 03 R62).

An application without plugins writes one line instead of `App` and `app_config`: `Pg : Postgres.Db({})`, where `Postgres.Db(extra)` is `Sql.Db(Postgres.Plain, Postgres.Caps(extra))` and `Postgres.Plain` returns `Postgres.config([])`.

What is verified about this shape:
- A nominal type with a `config` method, read through a `where` requirement inside `from`, gives the translator the dialect and plugins at compile time **[verified: g1_dialects.roc, Dl.roc]**.
- A name-only handle can be read inside a clause, and a definition that holds lambdas works as a separate constant **[02 §2.1, s1_schema.roc]**.
- `.default` takes a plain value **[02 §4.1 Q1]**. `.default_now` takes a `Sql.Timestamp` column and writes the dialect's UTC clock (03 R262 to R265) **[built: 22 §10]**.
- `define()..done()` and the list of definitions follow roc-reify-surrealdb **[source: roc-reify-surrealdb/docs/schema.md, "Migrations"]**. The checks of each definition (the row against the insert type of each `insert_type` target, generated columns) run when the list is evaluated **[02 §2.1, s3_bad_new.roc; built: 25 §12]**.

### 3.2 Select, filter, join

*Illustrative*

```roc
Card : { name : Str, email : Str }

## Prepared(Pg, List(Card)). `domain` and `size` are captured: they become bound parameters.
active_cards : Str, U64 -> Sql.Prepared(Pg, List(Card))
active_cards = |domain, size|
	Sql.from(users)
		.filter(|u| u.active and u.email.ends_with(domain))
		.select(|u| { name: u.name, email: u.email })
		.order_by(|c| c.name, Asc)
		.limit(size)
		.ready()

## Joins are nested pairs. A left-joined side is Try(b, [Null]).
Titled : { name : Str, title : Try(Str, [Null]) }

with_titles : I64 -> Sql.Prepared(Pg, List(Titled))
with_titles = |min|
	Sql.from(users)
		.left_join(posts, |u, p| p.author == u.id and p.score > min)
		.select(|(u, p)| { name: u.name, title: p.map_ok(|x| x.title) })
		.ready()
```

The rendered PostgreSQL text of a query like `with_titles`, produced at compile time by the prototype **[verified: g12.roc, output in out_g12.txt]**:

```sql
SELECT "t1"."name" AS "name", "t2"."title" AS "title" FROM "users" AS "t1"
LEFT JOIN "posts" AS "t2" ON (("t2"."author" = "t1"."id") AND (($1::BIGINT + 4) < "t2"."score"))
```

Joins, self-joins, chains and the nullable rules are as in **[02 Feature 1]**: `right_join` and `full_join` need the `right_join : {}` capability on SQLite (3.39+), `USING` has no builder, `LATERAL` is a PostgreSQL capability.

One row: `.ready_one()` on `Query`, `Selected`, `Compound`, `Locked` and `Dynamic` gives `Prepared(db, Try(row, [NotFound]))`, the first row with `LIMIT 1` unless the chain has a `limit` (03 R230); a second row is not an error. `.ready_value()` after `totals` gives the one row with no list and no `Try`, checked at build (03 R232). Both are a read function of their own, so a chain whose lambda captures works, where `.ready().map(..)` there is refused **[built: 22 §7]**.

### 3.3 Aggregates

*Illustrative*

```roc
## Prepared(Pg, List({ author : I64, n : U64, total : I64, best : Try(I64, [Null]) }))
by_author : I64 -> Sql.Prepared(Pg, List({ author : I64, n : U64, total : I64, best : Try(I64, [Null]) }))
by_author = |line|
	Sql.from(posts)
		.group_by(|p| p.author)
		.aggregate(|a, rows| {
			author: a,
			n: rows.len(),
			total: rows.map(|r| r.score).sum(),
			best: Sql.max_of(rows.keep_if(|r| r.score > line).map(|r| r.score)),
		})
		.having(|r| r.n > 2)
		.ready()
```

`SUM` is wrapped in `COALESCE(CAST(.. AS BIGINT), 0)` because Roc's sum of an empty list is 0. `MAX`, `MIN` and `AVG` return `Try(a, [Null])`. `keep_if` inside an aggregate is `FILTER (WHERE ..)`. **[02 Feature 2, f2_aggs.roc, 8 of 8 cases match on both engines]**

### 3.4 Window functions

*Illustrative*

```roc
ranked : {} -> Sql.Prepared(Pg, List({ title : Str, rank : I64, prev : Try(I64, [Null]) }))
ranked = |{}|
	Sql.from(posts)
		.select_w(|w, p| {
			by_score = Sql.over(w).partition(p.author).order_desc(p.score)
			{ title: p.title, rank: Sql.rank(w, by_score), prev: Sql.lag(w, by_score, p.score) }
		})
		.ready()
```

Only `select_w` supplies the `Win` witness, so a window call in a filter is a compile error. Frames are `rows_between`, `range_between`, `groups_between` and `exclude_ties`. **[02 Feature 3, f3_windows.roc]**

### 3.5 Subqueries and CTEs

*Illustrative*

```roc
## Correlated EXISTS: `table.rows()` inside a lambda is a subquery.
authors : I64 -> Sql.Prepared(Pg, List({ name : Str }))
authors = |min|
	Sql.from(users)
		.filter(|u| posts.rows().any(|p| p.author == u.id and p.score > min))
		.select(|u| { name: u.name })
		.ready()

## A CTE is a declared handle: the handle gives it its row type (02 B3).
Big : { author : I64, total : I64 }

big : Sql.Table(Pg, Big, Big)
big = Sql.table("big")

big_authors : I64 -> Sql.Prepared(Pg, List({ name : Str, total : I64 }))
big_authors = |min|
	Sql.with_cte(big, Sql.from(posts).group_by(|p| p.author).aggregate(|a, rows| { author: a, total: rows.map(|r| r.score).sum() }))
		.from(big)
		.join(users, |b, u| u.id == b.author)
		.filter(|(b, _)| b.total > min)
		.select(|(b, u)| { name: u.name, total: b.total })
		.ready()
```

`IN` from a nested chain is `.where_in(|u| u.id, Sql.from(posts).filter(..).select(|p| p.author))`, a derived table is `Sql.from_query(q)`, and a recursive CTE is `Sql.with_recursive(handle, seed, step)`. **[02 Feature 4, f4_sub.roc, 9 of 9 cases match]** The CTE form ran in this document's prototype too **[verified: g12.roc, q5]**.

Related rows as a list: a list-valued output `t.rows(s).keep_if(..).sort_by(..).map(f)` in `select_with` or `select_w` is a correlated subquery that gives one JSON array per row, decoded into `List(record)`; no row gives `[]` (03 R250). The elements are numbers up to `U64`, `F32`, `F64`, `Bool`, `Str`, payload-less tags, their nullable forms, and records and tuples of them; `Dec`, bytes, the opaque column types and a list in a list are refused (R251). `sort_by` gives the order (R252); SQLite needs `json1` (R253). `Sql.group_children` puts the rows of two statements together in Roc (R254) **[built: 22 §9]**. It reads eagerly in one statement: no lazy loading (§2.2).

### 3.6 Set operations

*Illustrative*

```roc
labels : {} -> Sql.Prepared(Pg, List({ label : Str, n : I64 }))
labels = |{}|
	Sql.from(users).select(|u| { label: u.name, n: u.id })
		.union_all(Sql.from(posts).select(|p| { label: p.title, n: p.score }))
		.order_by(|r| r.n, Desc)
		.limit(5)
		.ready()
```

Both arms have the same record type, so columns line up by name and type **[02 Feature 5]**. The result is in the `Compound` state, which offers further set operators, `order_by`, `limit` and `ready` only (§4.3).

### 3.7 Writes

*Illustrative*

```roc
## Prepared(Pg, Sql.Written), where Written is { affected : U64 }. The target
## `user_new` (§3.1) leaves `id` and `created_at` to the database.
add_user : { email : Str, name : Str, bio ?: Str, active : Bool } -> Sql.Prepared(Pg, Sql.Written)
add_user = |form| user_new.insert(form).ready()

## A row whose only generated column is its key `id`: the row less `id`.
add_post : I64, Str, Pgvector.Vector -> Sql.Prepared(Pg, I64)
add_post = |author, title, v| Sql.insert_new(posts, { author, title, score: 0, embedding: v }).returning_one(|p| p.id).ready()

## Upsert with RETURNING. `new` is the row the insert proposed (`excluded`).
upsert : { email : Str, name : Str, bio ?: Str, active : Bool } -> Sql.Prepared(Pg, List({ id : I64 }))
upsert = |form|
	user_new.insert(form)
		.on_conflict(|u| u.email, |old, new| { ..old, name: new.name })
		.returning(|u| { id: u.id })
		.ready()

## A patch is `row -> row`; only changed fields are written.
rename : I64, Str -> Sql.Prepared(Pg, Sql.Written)
rename = |id, name| Sql.update(users, |u| u.id == id, |u| { ..u, name: name }).ready()

remove : I64 -> Sql.Prepared(Pg, List({ id : I64 }))
remove = |id| Sql.delete(users, |u| u.id == id).returning(|u| { id: u.id }).ready()
```

Built in Phase 5 **[run: 12]**. `Sql.insert`, `insert_many` and `insert_from` take the whole row (a table with no generated key, a composite key); `Sql.insert_new` the row less `id`; a target of `without` or `into` (§4.2) has `insert`, `insert_many` and `insert_from` with its own insert type (25, 03 R502 to R506). Also: `Sql.insert_many(table, rows)`, `Sql.insert_from(table, query)` (the query's result is the row type), `Sql.update_from(table, other, |row, o| test, |row, o| patch)` (`UPDATE .. FROM`), `Sql.delete_using(table, other, |row, o| test)` (`DELETE .. WHERE EXISTS`, which both engines run), and `on_conflict_ignore(key)` (`DO NOTHING`). A patch writes only the fields whose value is not the column itself; a missing `?:` field of the patch's result is written `NULL`; a patch that changes nothing is refused at the build. `returning` needs the capability `returning` (a type error otherwise). `returning_one(f)` on an insert of one row (or an upsert) gives `Prepared(db, out)` through `Sql.ReturningOne`; an insert that can write other than one row is refused (03 R231). `Sql.update_with(t, |s, u| test, |s, u| patch)` gives both lambdas the `Sql.Scope`, so a patch can write `Sql.now(s)` (03 R261) **[built: 22 §7, §10]**.

A captured value, or a captured row, may hold the package's column types (`Sql.Date`, `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid`, `Sql.JsonOf`). These types are opaque, so the clause and write positions are `Code.Binds(Code(..), Bind.Format)`: the compiler encodes such a value with its own `encoder_for` in the package's internal format, and it binds as its text with the column's SQL type (`$1::DATE` on PostgreSQL). `Code.Binds(code, fmt)` is an alias of `code`, so call sites are plain lambdas. The date and time types also compare with `<`, `>`, `<=` and `>=` in a lambda **[run: 12 F-5.9]**.

Rows the program has only when it runs (a captured record, a list of them) are rendered at compile time into a data-only template, and the run fills it: on SQLite, one statement per run of consecutive rows of one shape (SQLite has no `DEFAULT` in `VALUES`), absent columns left out; on PostgreSQL, one statement with `DEFAULT`. Each statement holds as many rows as `max_params` allows. RETURNING rows come back in input order. A `Prepared` that becomes more than one statement this way runs in one transaction **[run: 12 F-5.2, F-5.4, F-5.5]**.

### 3.8 Dynamic queries

*Illustrative*

```roc
## A clause is a value: its own compile-time translation, holding its own captured values.
named : Str -> Sql.Clause(Pg, User)
named = |text| users.clause_with(|db, u| Postgres.ilike(db, u.name, text))

in_domain : Str -> Sql.Clause(Pg, User)
in_domain = |domain| users.clause(|u| u.email.ends_with(domain))

Search : { name : Try(Str, [None]), domains : List(Str), newest_first : Bool, page : U64 }

search : Search -> Sql.Dynamic(Pg, User)
search = |form| {
	base = users.dynamic().filter(users.clause(|u| u.active))
	with_name = match form.name {
		Ok(text) => base.filter(named(text))
		Err(_) => base
	}
	with_domains = if form.domains.is_empty() with_name else with_name.filter(Sql.Clause.any_of(form.domains.map(in_domain)))
	## The sort key is a bound value; the direction is a run-time argument of the dynamic statement (§4.7).
	ordered = if form.newest_first with_domains.order(users.order(|u| u.created_at), Desc) else with_domains.order(users.order(|u| u.name), Asc)
	ordered.limit(50).offset(form.page * 50)
}
```

A `Dynamic` runs the same pipeline as `ready()`, but at run time: `conn.run_dynamic!(search(form))`. The mechanism ran end to end, with the joined form and a fold over clause values **[verified: dyn8.roc, bt/v4/dyn_8.roc, bt/v6/dyni_8.roc, same output; 02 Feature 9, f9_dynamic.roc]**. The rule from 01 §3.2 stays: a clause that captures a name bound by a `match` pattern must be written in a helper function, which is why `search` calls `named(text)` **[01 §3.2, i_c_inline_match_bound.roc]**. Fork change F3 would remove the rule.

### 3.9 Running, sequencing and transactions

*Illustrative*

```roc
## A connection is typed by its database, so a statement of another dialect does not compile.
## Every function that can fail with a `Sql.Error` gives it tagged `Db` (03 R488), as `tx.run!` does.
show_cards! : Sql.Conn(Pg), Str => Try(List(Card), [Db(Sql.Error)])
show_cards! = |conn, domain| conn.run!(active_cards(domain, 20))

## Two reads, each with its own result: one flight on a driver with `run_all!` (03 R286).
both! : Sql.Conn(Pg), Str => Try((List(Card), List(Titled)), [Db(Sql.Error)])
both! = |conn, domain| conn.run!(active_cards(domain, 20).then(with_titles(5)))

## All or nothing, with no application logic in between: one flight (one implicit
## transaction) on a driver with `run_all!`, else BEGIN, the steps, COMMIT.
publish! : Sql.Conn(Pg), NewPost, I64 => Try(Sql.Written, [Db(Sql.Error)])
publish! = |conn, post, user| conn.run!(Sql.all([add_post(post), touch_user(user)]).atomic().map(|_| { affected: 2 }))

## Logic between statements: a transaction body receives a Tx, a different type from Conn (03 U8).
## `TxOptions` has defaults: `{}` is 3 retries, the server's isolation level, `BEGIN IMMEDIATE` on SQLite.
## `tx.run!` gives its error tagged `Db` (03 R233), so `?` needs no `map_err` in the body.
transfer! : Sql.Conn(Pg), I64, I64, I64 => Try({}, [Db(Sql.Error), App([Insufficient]), TooManyRetries(Sql.Error)])
transfer! = |conn, from, to, amount|
	conn.transaction!(
		{ isolation: Serializable },
		|tx| {
			balance = tx.run!(balance_of(from))?
			if balance < amount {
				Err(App(Insufficient))
			} else {
				_ = tx.run!(move_money(from, to, amount))?
				Ok({})
			}
		},
	)
```

Built in Phase 7: the scripted-driver transcript, and real-engine retry and rollback on SQLite (both platforms and pipe mode) and on PostgreSQL 15 through a test transport **[run: 14 §1, F-7.6]**. A `COMMIT` that the server answers with `ROLLBACK` is `Db(RolledBack)`, the same tag as for `atomic()` (03 R43; built in Phase 8, 15 §1). What a distinct `Tx` type does and does not catch is in §6.3. History: in 0.0.1, `Conn.run!` and the other functions of a `Conn` returned a bare `Sql.Error`, and `main!` tagged each call with `.map_err(|e| Db(e))` (a tag is not a function: not `.map_err(Db)`, 14 F-7.10). Since 0.0.2 they return `[Db(Sql.Error)]`, so `?` merges them with the platform's errors in `main!` with no `map_err` (03 R488, 24).

**Round trips of a sequence** (Phase 15, 03 R285 to R288, R321, R322, R326). Until Phase 15 this section said that `then` is "one round trip"; that was false (23 F-15.0c): the runner sent one request per step. A driver with the optional `run_all!` (the PostgreSQL drivers) now sends several statements in one write with one Sync, a flight. What the runner sends depends on the steps:

| Sequence | Driver with `run_all!` | Driver without it |
| --- | --- | --- |
| Two or more reads (`then`, `all`, `ready_paged()`) | One flight, one snapshot | One request per step |
| A sequence with a write, not `atomic()` | Step by step: a failed step leaves the earlier writes done | Step by step, the same meaning |
| `atomic()` on a `Conn` | One flight, one implicit transaction | `BEGIN`, the steps, `COMMIT` |
| `atomic()` inside a body (`tx.run!`) | One flight: `SAVEPOINT`, the steps, `RELEASE` | The same statements, one request each |

A single statement is never a flight (R326). On PostgreSQL the busy guard adds one Sync probe before each unpinned statement or flight, so a flight on a `Conn` is 2 round trips (R288). A script step (`Sql.Unchecked.script`, R289) is not in a flight.

### 3.10 A page with its total

*Illustrative*

```roc
## Two statements rendered at compile time from one chain: the page, and COUNT(*) over the same query.
Page(a) : { rows : List(a), total : U64 }

page_of_cards : Str, U64 -> Sql.Prepared(Pg, Page(Card))
page_of_cards = |domain, page|
	Sql.from(users)
		.filter(|u| u.email.ends_with(domain))
		.select(|u| { name: u.name, email: u.email })
		.order_by(|c| c.name, Asc)
		.limit(20)
		.offset(page * 20)
		.ready_paged()
```

The second step renders `SELECT COUNT(*) FROM (<the query without ORDER BY, LIMIT and OFFSET>) AS "t1"`. Both steps share one input list. `Dynamic` has the same `ready_paged()`. **[unverified: not built; the parts it uses, rendering two statements in `ready` and a derived table, are verified in g12.roc q5 and 02 Feature 4]**

### 3.11 One query for every dialect

A query can be generic over the dialect. Each use at a concrete dialect translates and renders it at compile time for that dialect.

*Checked: `g1_dialects.roc`*

```roc
## One generic query, with a captured value.
rich : I64 -> Sb.Prepared(Sb.On(d, c), List({ name : Str })) where [d.config : {} -> Sb.Cfg]
rich = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n and u.dept != "x").select(|u| { name: u.name }).ready()

rich_pg : I64 -> Sb.Prepared(PgT, List({ name : Str }))
rich_pg = |n| rich(n)

rich_lite : I64 -> Sb.Prepared(LiteT, List({ name : Str }))
rich_lite = |n| rich(n)

rich_duck : I64 -> Sb.Prepared(DuckT, List({ name : Str }))
rich_duck = rich
```

Output, one line of SQL per dialect, all produced at compile time **[verified: g1_dialects.roc, out_g1.txt]**:

```text
#rich_pg
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE (($1::BIGINT < "t1"."salary") AND (NOT ("t1"."dept" = 'x')))
#rich_lite
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE ((?1 < "t1"."salary") AND (NOT ("t1"."dept" = 'x')))
#rich_duck
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE (($1 < "t1"."salary") AND (NOT ("t1"."dept" = 'x')))
```

In the package, the requirement has a name: `where [d.Sql.Dialect]`, defined as `d.Dialect : where [d.sql_config : {} -> Sql.Config]`. The prototype's row reader already uses a named requirement of this form (`output.Rd2.Readable`, `.tmp/proto-v2/Rd2.roc:84`). The table handle of a generic query is a generic function (`users_g : {} -> Sql.Table(db, User)`), because a generic top-level constant is refused **[01 §2.4, e_b_portable_generic_constant.roc]**.

A helper generic over the row type names the row-decoding interface as `where [row.Sql.Readable]` (03 R15), defined as `row.Readable : where [row.Decode.Readable]`; `Decode` stays internal. Every `ready` that decodes rows requires it **[run: tests/must-compile/readable_generic.roc]**:

```roc
everything : Sql.Table(Sql.Db(d, c), row) -> Sql.Prepared(Sql.Db(d, c), List(row)) where [d.Sql.Dialect, row.Sql.Readable]
everything = |tbl| Sql.from(tbl).ready()
```

### 3.12 Migrations

*Built (15; the tool: `MigrateCli`, 03 R274 to R279)*

```roc
## One folder per dialect (03 Q8): db/postgres/ and db/sqlite/, each with its snapshot and its files.
import "db/sqlite/schema.sql" as lite_snapshot : Str
import "db/sqlite/migrations/0001_init.sql" as lite_0001_init : Str
import "db/sqlite/migrations/0002_tags.sql" as lite_0002_tags : Str

lite_migrations : Try(List(Sql.Migration), [Db(Sql.Error)])
lite_migrations = [("0001_init", lite_0001_init), ("0002_tags", lite_0002_tags)].map_try(|(name, text)| Sql.migration(name, text))

## CI fails when the schema has a change that no file has (03 Q4). One check per dialect.
expect Sql.check(lite_snapshot, lite_schema).is_ok()

## At start, on a `Conn` (a `Tx` has no `migrate!`):
start! = |conn| {
	done = conn.migrate!(lite_migrations?)?          ## Sql.Applied: { ran, adopted, ahead }
	drift = conn.verify!(lite_schema)?               ## List(Sql.Drift); [] means the database is the schema
	Ok((done.ran, drift))
}
```

An app's `migrate.roc` calls the tool of the basic-cli package, `MigrateCli.main!(args, { folder, module_file, schema, snapshot, files, connect! })` (03 R275): 31 to 39 lines of code in the examples, where it was a copy of 213 to 227 lines. The tool writes `Migrations.roc` (`module_file`), which imports the snapshot and each file and lists them, since Roc reads no folder at build time (03 R274). Its commands:

| Command | What it does |
| --- | --- |
| `plan NAME` | `Sql.plan(snapshot, schema)`, then `to_file(name, KeepData)` and `snapshot(KeepData)`; writes the file, the snapshot and the module, and prints the warnings. A NAME with no leading digits gets the next number, padded to 4 (`plan add_tags` writes `0003_add_tags`); a NAME that sorts before the last file is refused (R276) |
| `plan NAME --drop` | The same with `DropData` |
| `plan NAME --rename posts.title=headline` | `plan.renaming("posts", "title", "headline")` before the file is written (§9.3) |
| `plan NAME --rename-table posts=articles` | `plan.renaming_table("posts", "articles")` (R46). Each `--rename-table` applies before each `--rename`, and a `--rename` names the table by its new name (R71) |
| `check` | `Sql.check`; exit 1 with the missing statements, or when the module does not list exactly the folder's files (R278) |
| `files` | Writes the module again from the folder's files (R278) |
| `squash NAME` | One file planned from an empty database with `Plan.replacing`, in place of all of them; refused while `check` fails or `pending_drops` is not empty (R277) |
| `up ARGS..` | `connect!(ARGS)`, `conn.migrate!` then `conn.verify!` on one connection: the deploy step (§9.4). `Sql.kept_drift(drift, pending_drops)` splits the drift (R76, R87, R222): each `ExtraColumn` or `ExtraTable` that the snapshot lists as kept prints as kept; `NotCompared` prints; any other drift prints and exits 1 **[built: 17 §7, 22 §11]** |
| `verify ARGS..` | Connects and compares, and applies nothing (R279) |

The options are strict (R78): `--drop`, `--rename` and `--rename-table` may repeat in any order; each `--rename` and `--rename-table` takes one value; an unknown word or a missing value prints the usage and exits 1. A new app starts from an empty `db/schema.sql` and a module with `files = []`, then `plan init` (R279). The example above, with a folder per dialect, is `tests/snapshot/` (03 R194); an app has one dialect and one `db/`.

§9 specifies the files, the runner and the SQLite rebuild.

### 3.13 Reference

| Operation | User writes | State reached | SQL |
| --- | --- | --- | --- |
| All rows | `Sql.from(t).ready()` | `Prepared(db, List(row))` | Every column named, never `*` |
| Filter | `.filter(\|u\| ..)` | `Query(db, row)` | `WHERE`, or `HAVING` after `aggregate` |
| Dialect filter | `.filter_with(\|db, u\| Postgres.ilike(db, u.name, p))` | `Query(db, row)` | `ILIKE` |
| Projection | `.select(\|u\| { .. })`, `.select_with`, `.select_w` | `Selected(db, out)` | Outputs named by field path |
| Join | `.join`, `.left_join`, `.right_join`, `.full_join`, `.cross_join` | `Query(db, (a, b))` | Nested pairs |
| Group | `.group_by(\|u\| key)` then `.aggregate(\|k, rows\| ..)` | `Grouped`, then `Selected` | `GROUP BY` |
| Totals | `.totals(\|rows\| ..)` | `Selected(db, out)` | One row, no `GROUP BY` |
| Set operations | `.union`, `.union_all`, `.intersect`, `.except` (+ `_all` with a capability) | `Compound(db, out)` | Nested compounds wrapped |
| Order, page | `.order_by(\|r\| key, Asc)`, `.limit(n)`, `.offset(n)` | same state | `LIMIT` and `OFFSET` are slots when run-time |
| Lock | `.for_update()`, `.for_share()`, then `.skip_locked()` or `.nowait()` | `Locked(db, row)` | Needs `row_locks : {}` |
| Terminal | `.ready()`, `.ready_one()` (`Try(row, [NotFound])`, 03 R230), `.ready_value()` after `totals` (R232), `.ready_paged()` | `Prepared(db, out)` | `ready_one` adds `LIMIT 1` |
| Insert | `Sql.insert(t, new)`, `Sql.insert_many`, `Sql.insert_from(t, query)` | `Insert(db, row)` | |
| Upsert | `.on_conflict(\|u\| key, \|old, new\| ..)`, `.on_conflict_ignore(\|u\| key)` | `Insert(db, row)` | |
| Update | `Sql.update(t, \|u\| cond, \|u\| { ..u, f: x })`, `Sql.update_with` (the `Scope` in both lambdas, R261), `Sql.update_from` | `Update(db, row)` | Only changed fields |
| Delete | `Sql.delete(t, \|u\| cond)` | `Delete(db, row)` | Joined deletes render `EXISTS` |
| Returning | `.returning(\|u\| { .. })`; `.returning_one(\|u\| ..)` on an insert of one row (R231) | `Returning(db, out)`, `ReturningOne(db, out)` | Unqualified columns |
| Nested list | `t.rows(s).keep_if(..).sort_by(..).map(..)` as an output of `select_with` (R250 to R253); `Sql.group_children` (R254) | `Selected(db, out)` | A correlated JSON-array subquery |
| Clock | `Sql.now(s)` in a lambda with a `Scope` (R260), `Postgres.now_tz(s)`, `.default_now(\|r\| r.at)` (R262) | | The dialect's UTC clock (R263, R264) |
| Dynamic | `t.clause`, `t.clause_with`, `t.order`, `t.dynamic()`, `q.clause`, `q.order`, `q.dynamic()`, `Clause.any_of`, `all_of`, `negated` | `Dynamic(db, row)` | Rendered at run time |
| Sequencing | `a.then(b)`, `Sql.all(list)`, `p.atomic()` | `Prepared(db, out)` | Steps of one request |
| Inspect | `p.to_sql()`, `p.checked()` (R268) | | |
| Unique errors | `Sql.unique_columns(schema, err)` (R270 to R273) | `Try({ table, columns }, [NotUnique, Unnamed, NotInSchema(Str)])` | |
| Migration tool | `MigrateCli.main!(args, tool)` (R274 to R279) | | basic-cli |
| Migrations | `Sql.plan(snapshot, schema)`, `Plan.renaming`, `Plan.to_file`, `Plan.snapshot`, `Sql.check`, `Sql.migration`, `conn.migrate!`, `conn.verify!` | `Plan`, `Migration`, `Applied`, `List(Drift)` | §9 |
| Plugins | `Postgres.config_with(plugins, shapes)`, `Sql.shape(t)`, `Sql.setup({})`, `Prepared.params_with(extras)`, a plugin's own functions (`Tenancy.scoped(conn, id)`) | `Sql.Config`, `Prepared(db, {})` | §7 |
| Escape hatch | `Sql.Unchecked.query("..${Int(n)}..")`, `Sql.Unchecked.execute("..")`, `Sql.Unchecked.pieces([Text(..), Value(..)])` (03 R240 to R244). `Sql.Unchecked.expr` is not built (R245, §15 Later) | `Prepared(db, List(row))`, `Prepared(db, Written)` | Visible in review; values bound, never pasted |

---


## 4. Type-level design

### 4.1 The database type: `Sql.Db(dialect, caps)`

*Illustrative*

```roc
## A phantom: no value of it exists.
Db(dialect, caps) :: {}

## What a dialect type must provide.
dialect.Dialect : where [dialect.sql_config : {} -> Sql.Config]

## Everything the translator and the renderer need, fixed at compile time.
Config :: { spec : Dialect.Spec, plugins : List(Dialect.Plugin), capabilities : List(Str), tables : List(Dialect.TableShape) }
```

**Decision.** The `db` parameter of every builder type is `Sql.Db(d, c)`:
- `d` is a nominal type with a static method `sql_config`. The core never names a dialect: it calls `D.sql_config({})` through a `where` requirement wherever it needs the dialect's renderer or the plugins. `Postgres.Plain`, `Sqlite.Plain` and an application's own `App` type are all such types.
- `c` is the open capability record of 01 D4, such as `{ postgres : {}, returning : {}, row_locks : {}, pgvector : {} }`. Statement-level gates stay row-polymorphic: `for_update : Query(Sql.Db(d, { row_locks : {}, ..c }), row) -> Locked(Sql.Db(d, { row_locks : {}, ..c }), row)`.

**Why.**
1. **Rendering for one dialect only, with no list of dialects in the core.** 04 §6 moved rendering into `ready()`, but its prototype rendered both of its two dialects (`Box({ pg, lite, read })`), which a third-party dialect cannot join. With the dialect reached through the type, `ready()` renders once, for that dialect. A third-party dialect in its own module needed no core change **[verified: g1_dialects.roc, Duck.roc, Dl.roc]**.
2. **Dialect-generic queries work, and still run at compile time.** A generic function whose bound chain names the dialect type variable is translated once per use that fixes the variable, as the fork documents for query fragments **[source: docs/langref/reifying.md:195-202]**. The probe confirms it for this design: one function, three dialects, three renderings, each with its own slot **[verified: g1_dialects.roc]**. A refusal inside the generic function is a compile error at the line in the function, reported once a use fixes the type **[verified: g1_refuse_generic.roc]**. A generic function that no use fixes is never translated, so an error in it is not reported **[verified: g1_generic_unused.roc]**. The package's own `expect`s must therefore use every generic query they ship.
3. **No `Db` value to thread through.** Statements start from the table: `Sql.from(users)`.

**What the probe ruled out** (the alternative is 02's B1, where a `Db(db)` value held the plugins and could hold the dialect):

| Form | Result | Probe |
| --- | --- | --- |
| The dialect inside a `Db` value that is a top-level constant, chain starting at `db.from(t)` | Works, renders one dialect | [verified: g1_dialects.roc, `a_pg`, `a_lite`, `a_duck`] |
| A generic function taking the `Db` value and the table as parameters, with a capture | **Refused**: `cannot bind this captured value`. A plain run-time argument cannot join a capturing chain | [verified: g1_db_param_capture.roc] |
| The same with no capture | Compiles. Called with constants, the chain still ran at compile time: a refusal in it was a compile error | [verified: g1_db_param_nocapture.roc, g1_db_param_nocapture_refuse.roc] |
| A closure factory over the `Db` value, specialised in a top-level constant | **Refused** the same way. `roc run` of this refused program then **segfaults the compiler** in monotype lowering (`roc check` reports the error correctly) | [verified: g1_factory.roc, out_factory.txt] |
| A query fragment `\|q, n\| q.filter(\|u\| u.salary > n)` used in the app's chain | **Refused**: `reified function captures a value` | [verified: g1_fragment_capture.roc] |

So with a `Db` value, a query that captures a run-time value could not be shared across dialects. With the dialect in the type, it can. **Rejected:** the `Db` value (02 B1), for that reason; a dialect registry in the core keyed by a capability name, because a third party would have to change it; rendering every dialect a program links, because a new dialect then changes every statement's payload.

`Config` is built by `Sql.config_with(spec, plugins, shapes)` (or `Sql.config(spec, plugins)`, with no shapes), in a top-level constant, where the conflicts of §7.6 stop the build. `capabilities` is the dialect's and the plugins' capability names; `tables` is the shapes that transforms read (§7.3) **[run: 16 §2.1]**. The translator's functions are `spec.functions` (the dialect's own, §7.1), then each plugin's `functions` (`Sql.env_for`, at compile time) **[built: 17 F-10b.1]**.

**The capability lie and the missing shape** (03 R61, R67, R103, R104) **[built: 18 F-11.5]**. `Sql.Table.define` reads the capability record of the `db` type (`Code.ty_of` of a proxy of `c`) and the config, and adds each problem to the draft; `done()` crashes with them, so a schema list in a top-level constant stops the build (`schema refused: the table `x`: ..`). The rules are in `Sql.config_problems : Sql.Config, Str, List(Str) -> List(Str)` (the config, the table name, the capability names of the type), public next to `Sql.conflicts` (03 R106):

| Check | Rule | Message |
| --- | --- | --- |
| Capability lie (R67) | Each field of the capability record is in `config.capabilities()` (the dialect's and the plugins') | ``the database type names the capability `tenancy`, but its config has no plugin `tenancy`: add the plugin to the config, or take `tenancy` out of the type`` |
| Missing shape (R61) | When a plugin of the config has transforms, the table has a shape in `config.tables()`. This applies to every plugin with transforms, camelCase too (R103) | ``the config has plugins with transforms (audit) but no shape of this table, so they would not see it: add `Sql.shape(..)` of it to the shapes of `config_with` `` |

| Item | Result |
| --- | --- |
| Where it runs | Once per table where the schema list is evaluated. Not in the translator of `Sql.from`: R67's fallback is closed (R104) |
| Cost | None measured: `roc check tests/schema/main.roc` 3.74 s with the check, 3.73 s without (18 §4). Static and dynamic query paths do not change |
| Gap | A program with queries and no schema list is not checked. The docs say to keep the schema list in a module that the query program and the CI snapshot test import (R104) |
| Tests | Must-not-compile `capability_lie.roc`, `missing_shape.roc`, `external/.../tenancy_absent.roc`, each with a control; mutant (no problem) compiles all three **[run: 18 F-11.5]** |

Before Phase 11 a transforms-only plugin capability with no plugin in the config compiled and ran with no transforms **[run: 16 F-9.9]**; a plugin function is still refused at the call (`has no SQL form`).

### 4.2 Tables: handle and definition

| Value | Type | Holds | Read by |
| --- | --- | --- | --- |
| Handle | `Sql.Table(db, row)` | The table's name only | Clauses (`posts.rows()`), builders |
| Insert target | `Sql.Into(db, row, new)` from `handle.without(remover)` or `handle.into()` | The table's name only | `insert`, `insert_many`, `insert_from` with the insert type `new` |
| Definition | `Sql.Defined(db)` from `handle.define()..done()` | Lambdas: keys, defaults, checks, references, indexes; the plugin column types | DDL, the migration plan, the checks |

`row` is the record a `SELECT` yields and the record `Sql.insert` takes (0.0.4, 25, 03 R501). `Sql.insert_new` takes the row less `id`: its signature `Sql.Table(D, { id : k, ..new })` lets the compiler infer `new` (rule B, roc-lang/roc#13680), and a table with no `id` is a type error at the call. Another insert type is a target: `handle.without(|{ order_id: _, ..r }| r)` (the row less the fields the remover takes out: a key with another name, a column that the database always fills) or `handle.into()` with the insert type in its annotation (`?:` on a column with a default that an insert leaves out only sometimes) (03 R505, R506). `Def.insert_type(target)` gives a target's insert type to `done()`, which checks it against `row` (03 R507); `into()` checks the first rule itself, so a top-level target with a wrong field stops the build **[built: 25 §12]**:

| Rule | Failure |
| --- | --- |
| Each field of `new` exists in `row` with the same type | Compile-time crash naming the field (in `into()` and at `done()`) |
| A required field of `new` is not `identity` or generated | Same |
| A field of `row` absent from `new` is nullable, or `identity`, `default` or generated | Same |
| A field that is `?:` in `new` is nullable in `row` or has a default | Same |
| Each column type has a form on this dialect (§8) | Same |

The check runs where the list of definitions is evaluated, a top-level constant, so a crash is a compile error. A table handle that is never listed is not checked: Roc has no registry of top-level values **[02 §2.1]**. The migration check (§9.2) has the same blind spot.

**Column names that are Roc keywords** (`in`, `with`) use `.column(|u| u.kind, "type")` in the definition. The translator reads the definition's renames only through the handle's name, so a renamed column needs the rename in the `Config`: `Sql.schema` returns the renames, and `app_config` includes them **[unverified]**. The camelCase transform (§7.8) is the bulk form.

### 4.3 Statement states

Clause order and legal shapes are enforced by distinct nominal types **[02 §2.3, surface2/, 15 wrong programs fail and the control passes]**.

| State | Reached by | Offers |
| --- | --- | --- |
| `Query(db, row)` | `Sql.from`, `.join*`, `.filter` | Everything |
| `Grouped(db, row, k)` | `.group_by` | `.aggregate` only |
| `Selected(db, out)` | `.select*`, `.aggregate`, `.totals` | `.filter` (as `HAVING` after an aggregate), `.order_by`, `.limit`, `.offset`, set operators, terminals. No joins, no locks |
| `Compound(db, out)` | set operators | More set operators, `.order_by` over output names, `.limit`, `.offset`, terminals |
| `Locked(db, row)` | `.for_update`, `.for_share` | Wait policy, terminals |
| `Insert`, `Update`, `Delete`, `Returning` | the write builders | Their own clauses, terminals |

02 found that the stub's `Compound` lacked set operators (`neg_h`); they are in the table above.

### 4.4 Nullable values: exactly `Try(a, [Null])`

The compiler derives a parser only for a `Try` whose error is the unit tag `Null` **[02 §2.2, source: src/postcheck/boxy/codec.zig:519]**. So:
- An outer-joined side is `Try(b, [Null])`.
- `Sql.null(u.?bio)` turns a nullable read into an output value. `Sql.max_of`, `min_of`, `avg_of` replace `List.max` and friends.
- A whole outer-joined row decodes with a `__present` marker column: `CASE WHEN t2.<a required column> IS NOT NULL THEN 1 END`. A table with no required column cannot be outer-joined whole, which the translator refuses **[unverified: not built]**.
- `Try(Try(a, [Null]), [Null])` is refused **[02 §2.2; the refusal is not built]**.
- A captured `Try(a, [Null])` is a nullable slot: `Err(Null)` binds SQL `NULL`. The prototype now treats it so **[verified: g6_nulls.roc, cases `cap_opt_*`]**.

### 4.5 Witnesses and the three levels of gating

| Level | Example | Mechanism | Error |
| --- | --- | --- | --- |
| Statement | `.for_update()`, `.returning(..)`, `.right_join` | The method requires `{ row_locks : {}, ..c }` in the `db` type | Type error **[01 §5.2, n01, n14]** |
| Expression | `Postgres.ilike`, `Pgvector.cosine_distance` | The function's first parameter is `Sql.Scope(Sql.Db(d, { pgvector : {}, ..c }))`, supplied by `filter_with`, `select_with`, `clause_with` | Type error at the argument, with `Hint: This record is missing the field: pgvector` **[01 §5.2, n04, e_f]** |
| Statement to connection | Running a PostgreSQL statement on SQLite | `run! : Conn(db), Prepared(db, out)` | Type error **[01 §5.2, n11]** |

Window functions take a second witness, `Win(row)`, which only `select_w` supplies **[02 Feature 3]**. A capability error from a method gate says only that the method `has an incompatible type`, without a hint; the docs list the common messages **[02 Feature 11]**.

### 4.6 `Prepared`: finished text, a slot plan and the decoder, behind `Box`

*Illustrative*

```roc
## Where one placeholder's value comes from.
Slot : { from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }

## One statement: its finished text for the one dialect, and its placeholders in order.
Step : { sql : Str, plan : List(Slot) }

Payload(out) : { steps : List(Step), pre : List(Code.Value), read : List(Dialect.Reply) -> Try(out, Sql.Error) }

Prepared(db, out) :: Code.Bound(Box(Try(Payload(out), Sql.Error)))
```

The prototype's version, which ran **[verified: Sb.roc, Prepared]**:

*Checked: `Sb.roc`*

```roc
	Prepared(db, out) :: Code.Bound(Box({ sql : Try(Str, Str), plan : List(Sb.Src), read : List(List(Rd2.Col)) -> Try(out, [Bad(Str)]) })).{
```

| Field | Meaning |
| --- | --- |
| `steps` | One or more statements, each finished SQL text for the dialect the `db` type names. Several steps come from `ready_paged()`, from a multi-shape insert, and from sequencing (§6) |
| `plan` | For each placeholder of a step, in order: a captured input of the bound chain (`Input(k)`), an input that sequencing fixed earlier (`Pre(k)`), or a value a transform asked for (`Extra(name)`), and its SQL type |
| `pre` | Inputs bound before this `Prepared` was built: empty for a compile-time `Prepared`, filled by `then` and `all` (§6) |
| `read` | The decoder, fixed at compile time |
| `Try(.., Sql.Error)` inside | A translation or rendering error is a value, so combinators stay total. As roc-reify-surrealdb learned, the `Try` belongs inside **[00 §7.5]** |

**Why `Box`, and why text.** 04 measured that a `Code.Bound` payload holding an AST, or an unboxed record, makes optimised builds grow as n^2.3 or worse, through SpecConstr expanding the constant and LLVM's `MemCpyOptPass` on the giant `main`; text behind `Box` stays close to linear (6.3 s at 400 queries) **[04 §0, §5]**. This document's prototype changes the payload to one dialect's text plus a plan, still behind `Box`; its 400-query static build is in §14.

**Placeholders are numbered densely by first use.** The renderer writes each slot as an out-of-band mark (byte 1, the source, byte 1), and a final pass replaces the marks with the dialect's placeholders in order of first appearance and builds the plan **[verified: Sb.roc, `finish_marks`]**. So one capture read twice is one placeholder, an unused capture is not sent, and a transform's extra comes after the captures that precede it in the text. Outputs like `($1::BIGINT < "t1"."salary") OR (("t1"."salary" = $1::BIGINT) AND ..)` show the reuse **[verified: dyn8.roc, q3]**. In the package the renderer works on a typed `Pieces` value rather than text with marks (§7.2), and the marks remain an internal detail of the final pass. A compile-time literal or identifier containing byte 1 is refused, as roc-reify-surrealdb's `Ql.escape` does **[source: roc-reify-surrealdb/src/Ql.roc:549-576]**.

**One function per call path.** The method a call site uses (`run!`, `to_sql`, `params`) is one body of more than 32 LIR statements, so the LLVM backend does not copy it into every call site **[04 §11.2, source: backend/llvm/MonoLlvmCodeGen.zig:3997-4012, 4111]**.

### 4.7 `Clause`, `Order` and `Dynamic`

*Checked: `bt/v6/Sb.roc`*

```roc
	Clause(db, row) :: Code.Bound(Box(Try(Ast.Expr, Str))).{
```

*Checked: `bt/v6/Sb.roc`*

```roc
	DynBody : { base : Box({ body : Try(Ast.Stmt, Str) }), filters : List({ value : Box(Try(Ast.Expr, Str)), inputs : List(Code.Value) }), orders : List({ value : Box(Try({ key : Ast.Expr, desc : Bool }, Str)), inputs : List(Code.Value), desc : Bool }) }

	Dyn(db, row) :: Code.Bound(Box(Sb.DynBody)).{
		filter : Dyn(db, row), Sb.Clause(db, row) -> Dyn(db, row)
		order : Dyn(db, row), Sb.Order(db, row), [Asc, Desc] -> Dyn(db, row)
		rendered : Dyn(db, row) -> { sql : Try(Str, Str), plan : List(Sb.Src), inputs : List(Code.Value) }
	}

	## On a query: a sort key as a value. No plain run-time argument (§4.8, §14.2).
	order : Q(db, row), Code.Binds(Code(row -> k), Bf) -> Sb.Order(db, row)
```

(Signatures only; the bodies are in the file.)

**Decisions** (gap 2):
- A `Clause` or `Order` is its own bound root: one compile-time translation, carrying its own inputs. Its AST fragment is behind `Box`.
- A `Dynamic` is itself bound: `t.dynamic()` is evaluated at compile time, so its base AST is a constant. It holds the base (behind `Box`) and lists of clause and order values, and **no functions**: the config, which holds plugin functions, is not stored in the value but read from the dialect type when rendering (§14.2 shows that storing it tripled the build time).
- `Order` takes only the key lambda; the run-time direction is an argument of `Dynamic.order`. `filter`, `order`, `limit` and `offset` only append. Slot shifting, the conjunction, the plugin transforms, null lowering and rendering all happen at run time in one function, `rendered`, the same pipeline `ready()` runs at compile time.
- Rendering a dynamic statement costs 15 to 404 µs per call for realistic to very large statements **[02 §4.3]**, which is negligible next to a round trip. No statement cache.

The measurements that led here are in §14.2: with these choices 400 dynamic queries build in 91 s with `--opt=speed`, against 281 s when the value held the config and longer than 300 s (stopped) for 02's form with a top-level shared base.

### 4.8 The two regimes, and where refusals happen

A chain ending in `Prepared`, `Clause` or `Order` is bound: its translator runs once, at compile time, and a run-time capture becomes a slot. A chain the compiler can evaluate with constant arguments also runs at compile time **[verified: g1_db_param_nocapture_refuse.roc; 01 §13.4]**. Any other chain is translated at run time, where `refuse_at` crashes **[01 §7.3, f_a, f_b]**. The API steers away from that case (`Dynamic` takes values, not lambdas), and fork change F1 removes it (§16).

---


## 5. The AST and the layering

### 5.1 Layers and where each runs

```text
user lambda (Code(f))                                            COMPILE TIME, inside the bound chain
   │
Translate     Code.Graph + plugin functions → Ast.Expr, or refuse_at
Builders      Query / Insert / ... → Ast.Stmt  (aliases unique across nesting)
   │  ready()
Transforms    each plugin's Ast.Stmt -> Ast.Stmt, in plugin order
Null lowering MaybeEq → = or the null-safe form, by polarity (§5.4)
Render        Dialect.Spec + plugin node renderers → Pieces
Finish        Pieces → SQL text with dense placeholders + slot plan
   ▼
Prepared(db, out) = Code.Bound(Box(Try({ steps, pre, read }, Error)))
   ─────────────────────────────────────────────────────────────────────────────
   │  conn.run!                                                    RUN TIME
Bind          plan + inputs + pre + extras → List(Param)
Driver        Request → Reply                                       (effects, injected)
Row transforms each plugin's Row -> Row (rare)
Decode        Reply rows → out, through the derived parser_for

Dynamic(db, row): the same Transforms → Null lowering → Render → Finish, at run time, in one function.
```

The rendering half is one function, `finished` in the prototype, called by `ready()` at compile time and by `Dynamic.rendered` at run time **[verified: Sb.roc, `finished`; g12.roc and dyn8.roc use it in both regimes]**.

### 5.2 The AST

The AST is plain data with no functions, so it can be compared, printed, walked by transforms and stored as a compile-time constant. A plugin's own syntax is an `Ext` node whose children stay in `args`, so a generic walk still reaches them.

*Checked: `Ast.roc`* (the expression type; `Stmt`, `Select`, `Source`, `Insert`, `Update`, `Delete`, `Cte`, `Ordering`, `WindowSpec`, `Frame`, `Bound`, `Literal`, `SqlType` are in the same file)

```roc
	Expr := [
		Column({ source : Str, name : Str }),
		RowRef({ alias : Str, table : Str }),
		Slot({ at : U64, ty : Ast.SqlType }),
		Extra({ name : Str, ty : Ast.SqlType }),
		Literal(Ast.Literal),
		Not(Ast.Expr),
		And(List(Ast.Expr)),
		Or(List(Ast.Expr)),
		Compare({ op : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame, MaybeEq], left : Ast.Expr, right : Ast.Expr }),
		Arith({ op : [Add, Sub, Mul, Div, Rem], left : Ast.Expr, right : Ast.Expr }),
		IsNull(Ast.Expr),
		Coalesce(List(Ast.Expr)),
		Case({ arms : List({ test : Ast.Expr, value : Ast.Expr }), otherwise : Try(Ast.Expr, [None]) }),
		Call({ name : Str, args : List(Ast.Expr), distinct : Bool }),
		Aggregate({ name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) }),
		Window({ call : Ast.Expr, over : Ast.WindowSpec }),
		Cast({ value : Ast.Expr, to : Ast.SqlType }),
		InList({ value : Ast.Expr, items : List(Ast.Expr) }),
		InSlot({ value : Ast.Expr, at : U64, item : Ast.SqlType }),
		InQuery({ value : Ast.Expr, body : Ast.Stmt }),
		Exists(Ast.Stmt),
		Scalar(Ast.Stmt),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}
```

Additions over the checked file, all **[unverified: not in the prototype]** and all required by 02 B4 and M3:

| Node | For |
| --- | --- |
| `Expr.Keyword([CurrentTimestamp, CurrentDate, CurrentTime])` | Niladic SQL forms, which `Call` cannot print (02 Feature 12, gap 5) |
| `Source.Ext({ node : Ast.ExtNode, alias : Str, row : Code.Ty })` | Table-valued functions: `json_each(..)`, FTS5's `docs(?)`. Rendered; `Sql.from_fn(..)` that reaches it is Later (03 R66) |
| `Stmt.Ddl(Ast.Ddl)` with `Ddl.Ext(Ast.ExtNode)` | `CREATE EXTENSION`, `CREATE VIRTUAL TABLE`, operator classes |
| `Cte.materialized : [Default, Materialized, NotMaterialized]` | `with_cte_materialized`, capability `cte_hints` |
| `Select.locks : List({ strength : [Update, NoKeyUpdate, Share, KeyShare], of : List(Str), wait : [Wait, NoWait, SkipLocked] })` | Row locks, in place of `List(Ast.ExtNode)` |
| `Insert.rows : [Values(List(List(Cell))), Query(Ast.Stmt), DefaultValues]` | Already in the checked file |

Two node kinds that 02 placed in the AST are now types of the pipeline instead: `Expr.Extra` (a transform's named run-time value, §7.4) and `Compare.MaybeEq` (equality that is lowered by polarity, §5.4).

### 5.3 Slots

- **Static chains.** A captured value is `Slot({ at: code.first_slot() + k, ty })`. Its SQL type comes from `graph.slots()` at compile time **[00 §1.7]**.
- **Dynamic statements.** Each clause's slots start at 0. `rendered` shifts each clause by the number of inputs collected before it, a pure tree walk **[verified: bt/v3/Sb.roc, `rendered`]**.
- **The plan.** Rendering writes marks; finishing numbers placeholders densely and records the plan (§4.6). Binding reads the plan **[verified: Sb.roc, `bind_plan`]**.
- **Lists.** `xs.contains(c)` binds one list slot: `= ANY($1::T[])` on PostgreSQL and `IN (SELECT value FROM json_each(?1))` on SQLite, never `IN ()` **[02 Feature 4]**.

### 5.4 Nullable equality by polarity (gap 6)

**Rule** (03 U7). `==` keeps Roc's meaning: two absent values are equal, and an absent value is not equal to a present one. The SQL must give the same rows, or the same output values, as the lambda run as plain Roc on the same data. Plain `=` is used wherever it is provably equivalent, because PostgreSQL uses an index or a hash join for `=` and not for `IS NOT DISTINCT FROM` **[02 §2.5, facts/f_joins_aggs.out]**.

**The translator** emits:

| Operands | Op |
| --- | --- |
| Both required | `Eq` |
| One nullable (`u.?bio`, an outer-joined value, a captured `Try(a, [Null])`, `MAX` over a group), one required or `Ok(required)` | `MaybeEq` |
| Both nullable | `Same` (the null-safe form) |

`Ok(x)` with `x` required is a known-present value, not a nullable one: `r.?a == Ok(r.c)` is one-sided **[verified: Sb.roc, Ev variant `K`]**.

**The lowering pass** (`pol_stmt` and `pol_expr` in the prototype) walks each statement after the transforms, with a polarity per position:

| Position | Polarity | Why |
| --- | --- | --- |
| `WHERE`, `HAVING`, `ON`, `FILTER (WHERE ..)`, a `CASE WHEN` test, the `WHERE` of a subquery | **Pos** | The context keeps a row only when the test is `TRUE`, so `NULL` may stand for Roc's `false` |
| Under one `NOT` | **Neg** | `NOT NULL` is `NULL`, which would drop a row Roc keeps |
| An output column, an `ORDER BY` or `GROUP BY` key, a function or operator argument, a `CASE` result | **Exact** | A value: `NULL` must never appear where Roc has `false` |

`NOT` swaps Pos and Neg; `AND` and `OR` pass their polarity to each operand. Then `MaybeEq` becomes `Eq` in Pos, and `Same` in Neg and Exact. `Same` renders as `IS NOT DISTINCT FROM` on PostgreSQL and `IS` on SQLite, which lacks the long form at 3.37.2 **[02 §2.5, facts/sqlite_versions.out]**.

Why `AND` and `OR` may pass polarity through: in Pos, each operand is `TRUE` exactly when Roc's operand is `true`, and otherwise `FALSE` or `NULL`; so `a AND b` and `a OR b` are `TRUE` exactly when Roc's result is `true`. In Neg, each operand is `FALSE` exactly when Roc's operand is `false`; the same argument holds for `FALSE`. A `CASE WHEN` test treats `NULL` as not taken, which is Pos.

**Differential test on real engines.** Twenty-three cases, each one Roc function evaluated in plain Roc on 18 rows (`a`, `b` each absent, 1 or 2; `c` 1 or 2), and the same function as a filter or output column rendered by the prototype for PostgreSQL and SQLite. All 69 checks agree with plain Roc: 23 cases on PostgreSQL 15.18 and on SQLite 3.46.1 and 3.37.2 (the real 3.37.2 library, loaded through ctypes) **[verified: g6_nulls.roc, g6_exec.py, out_g6.txt]**. A mutant run that replaces every null-safe form by `=` disagrees in 52 of the 69 checks (35 of the 46 case and dialect pairs), so the cases do tell the forms apart **[verified: out_g6_mutant.txt]**. The PostgreSQL text, with the table alias removed (SQLite renders `IS` for `IS NOT DISTINCT FROM`, and `?1` for `$1::BIGINT`):

| Case | Roc | PostgreSQL |
| --- | --- | --- |
| `c01` | `r.?a == Ok(r.c)` | `WHERE (a = c)` |
| `c02` | `!(r.?a == Ok(r.c))` | `WHERE (NOT (a IS NOT DISTINCT FROM c))` |
| `c03` | `r.?a != Ok(r.c)` | `WHERE (NOT (a IS NOT DISTINCT FROM c))` |
| `c04` | `r.?a == r.?b` | `WHERE (a IS NOT DISTINCT FROM b)` |
| `c05` | `!(r.?a == r.?b)` | `WHERE (NOT (a IS NOT DISTINCT FROM b))` |
| `c06` | `r.?a != r.?b` | `WHERE (NOT (a IS NOT DISTINCT FROM b))` |
| `c07` | `!(!(r.?a == Ok(r.c)))` | `WHERE (a = c)` |
| `c08` | `r.?a == Ok(r.c) or !(r.?b == Ok(r.c))` | `WHERE ((a = c) OR (NOT (b IS NOT DISTINCT FROM c)))` |
| `c09` | `!(r.?a == Ok(r.c) and r.?b == Ok(r.c))` | `WHERE ((NOT (a IS NOT DISTINCT FROM c)) OR (NOT (b IS NOT DISTINCT FROM c)))` |
| `c10` | `!(r.?a == Ok(r.c) or r.c == 2)` | `WHERE ((NOT (a IS NOT DISTINCT FROM c)) AND (NOT (c = 2)))` |
| `c11` | `if r.?a == Ok(r.c) Bool.False else Bool.True` | `WHERE (NOT (a IS NOT DISTINCT FROM c))` |
| `c12` | `r.?a == Ok(1)` | `WHERE (a = 1)` |
| `c13` | `!(r.?a == Ok(1))` | `WHERE (NOT (a IS NOT DISTINCT FROM 1))` |
| `c14` | `r.?a == Ok(r.c) and r.?b != Ok(r.c)` | `WHERE ((a = c) AND (NOT (b IS NOT DISTINCT FROM c)))` |
| `cap_eq` | `r.?a == Ok(n)` | `WHERE (a = $1::BIGINT)` |
| `cap_ne` | `r.?a != Ok(n)` | `WHERE (NOT (a IS NOT DISTINCT FROM $1::BIGINT))` |
| `cap_opt_eq_null`, `cap_opt_eq_one` | `Sql.null(r.?a) == m`, with `m` = `Err(Null)` or `Ok(1)` | `WHERE (a IS NOT DISTINCT FROM $1::BIGINT)` |
| `cap_opt_ne_null`, `cap_opt_ne_one` | `Sql.null(r.?a) != m`, same two values | `WHERE (NOT (a IS NOT DISTINCT FROM $1::BIGINT))` |
| `v1` | output column `r.?a == Ok(r.c)` | `(a IS NOT DISTINCT FROM c) AS v` |
| `v2` | output column `r.?a == r.?b` | `(a IS NOT DISTINCT FROM b) AS v` |
| `v3` | output column `!(r.?a == Ok(r.c))` | `(NOT (a IS NOT DISTINCT FROM c)) AS v` |

Two probe findings shaped the API: a filter at a `Code` place must name a function or a lambda, not a parameter of a generic helper (`fq = \|f\| ...filter(f)` is refused with `cannot reify this function`), so the harness has one query per case; and a captured nullable value is compared with `Sql.null(r.?a)` (prototype `Sb.null`), because `r.?a` alone has the type `Try(I64, [MissingField])` and does not unify with `Try(I64, [Null])` **[verified: out_g6_build.txt of the first attempt, fixed in g6_nulls.roc]**.

Reading the table: plain `=` appears only in Pos where one side is required (`c01`, `c07`, `c12`, `cap_eq`, the first operand of `c08` and `c14`); every negated or value-context comparison is null-safe; `if .. Bool.False else Bool.True` is recognised as a negation (`c11`). A captured `Try(I64, [Null])` is a nullable slot, so it gets the null-safe form even in Pos (`cap_opt_eq_*`), which is what Roc means when both sides may be `Err(Null)`.


### 5.5 Rendering rules

These rules are required by engine behaviour that 02 tested; they become renderer unit tests in Phase 1.

| Rule | Why | Evidence |
| --- | --- | --- |
| Wrap every nested compound in a derived table | `A UNION B INTERSECT C` differs between the engines | 02 Feature 5 |
| Wrap an arm that has its own `ORDER BY` or `LIMIT` in `SELECT * FROM (..)` | A parenthesised arm is a SQLite syntax error | 02 Feature 5 |
| `ORDER BY` on a compound uses output names only | Expressions fail on one or both engines | 02 Feature 5 |
| `RETURNING` renders unqualified columns | SQLite rejects the alias there | 02 Feature 6 |
| `INSERT .. SELECT .. ON CONFLICT` emits `WHERE TRUE` | SQLite parses `ON` as a join otherwise | 02 Feature 6 |
| A joined delete renders `DELETE .. WHERE EXISTS` on both | `DELETE USING` is PostgreSQL only | 02 Feature 6 |
| `DO UPDATE` always names a conflict target | PostgreSQL requires it | 02 Feature 6 |
| Absent `?:` fields: `DEFAULT` on PostgreSQL; on SQLite omit the column and render one step per row shape | SQLite has no `DEFAULT` in `VALUES` | 02 Feature 6 |
| A SQLite identity column is exactly `INTEGER PRIMARY KEY`; PostgreSQL uses `GENERATED BY DEFAULT AS IDENTITY` | `BIGINT PRIMARY KEY` is not a rowid alias | 02 Feature 6 |
| An integer literal in an output position is typed: `CAST(0 AS BIGINT)` | A recursive CTE fixes its column type from the seed | 02 §2.6 |
| `SUM` is `COALESCE(CAST(SUM(x) AS BIGINT), 0)`; `AVG` is cast to `DOUBLE PRECISION` | Engine result types differ, and Roc's empty sum is 0 | 02 Feature 2 |
| `And` and `Or` stay flat lists | A left-nested `And` of 200 filters overflowed the stack | 02 §4.3 |
| `NOT IN` over a possibly-null set renders `NOT EXISTS` | `NOT IN (1, NULL)` is empty | 02 Feature 4 |
| `offset` without `limit` renders `LIMIT -1` on SQLite | `OFFSET` alone is a SQLite syntax error | 02 Feature 9 |
| A run-time limit is checked against `I64` max before binding | Both engines fail above it | 02 Feature 9 |
| `ORDER BY` a bound parameter is never generated | It sorts by a constant | 02 Feature 9 |
| An alias longer than 63 bytes is refused | PostgreSQL truncates it, and paths can collide | 02 Feature 1 |
| A PostgreSQL slot carries its type: `$1::BIGINT` | PostgreSQL cannot infer every parameter type | 02, prototype |
| `jsonb_exists(a, b)` instead of the `?` operator | `?` clashes with placeholders | 02 Feature 10 |

### 5.6 Aliases

Each chain numbers its sources `t1`, `t2`, … and its correlated subqueries `s1`, `s2`, …; a nested chain's aliases must be renumbered with a depth prefix when it is composed, or a correlated reference binds to the wrong table **[02 §2.4; the renumbering walk is not built]**. The walk is the same kind of pure tree walk as the slot shift, and it runs in the builder that nests the statement (`where_in`, `from_query`, `with_cte`), before `ready()`. Because composition after `ready()` is only sequencing (§6), no alias renumbering ever happens on finished text.

---


## 6. Composition after `ready()` (gap 3)

### 6.1 The rule

**Everything that changes the shape of one statement happens before `ready()`, on the AST, at compile time. After `ready()`, statements are only sequenced.**

| Operation | Where | How |
| --- | --- | --- |
| Subquery (`EXISTS`, scalar, `IN`) | Before | `table.rows()` in a lambda, or a nested chain as an argument (`where_in`) |
| A query as a CTE | Before | `Sql.with_cte(handle, query)`, `Sql.with_recursive` |
| A query as a derived table | Before | `Sql.from_query(query)` |
| `UNION`, `INTERSECT`, `EXCEPT` | Before | The set operators of `Query`, `Selected` and `Compound` |
| A page and its total | Before | `.ready_paged()`: two steps rendered at compile time from one chain (§3.10) |
| Two statements, separate results (one flight when both are reads, §3.9) | After | `a.then(b) : Prepared(db, (Try(a, Error), Try(b, Error)))` |
| A list of statements with one result type | After | `Sql.all(list) : Prepared(db, List(out))` |
| All or nothing, no logic between | After | `p.atomic()`: one flight on a driver with `run_all!`, else `BEGIN`, the steps, `COMMIT` on one pinned connection (§3.9) |
| Logic between statements | After | `conn.transaction!(options, \|tx\| ..)` with `Tx(db)` (§6.3) |
| A finished statement used inside another (as a CTE, subquery or set arm) | **Not allowed** | Build the outer statement from the query before `ready()` |

### 6.2 Why not compose finished statements

Two mechanisms were considered for using a `Prepared` inside another statement:

| Alternative | Why rejected |
| --- | --- |
| **Text splicing with out-of-band slot marks** (roc-reify-surrealdb, 00 §4.6) | SurrealQL needs no alias discipline; SQL does. Splicing finished text cannot renumber the inner statement's aliases (02 §2.4: a correlated reference would bind to the wrong table), cannot apply the wrapping rules of §5.5 (a compound arm with `ORDER BY` must be wrapped, nested compounds must be wrapped), cannot check that two `UNION` arms have the same columns (the type does, but the column order of finished text is fixed by the renderer and must match), and the outer statement would be built at run time, so its text would no longer be rendered at compile time. Marks are still used, but only inside one rendering, where they are an internal step (§4.6) |
| **A boxed AST in `Prepared`** (04 variant B) | Acceptable to about 400 queries, but 95 s at 800 and a binary four times larger **[04 §5]**. It would also make every `Prepared` carry an AST that 99% of them never use |

Building the outer statement from the inner *query* needs nothing new: a nested chain as an argument keeps its captures with the right slot numbers **[02 Feature 4, x2_nested_chain.roc]**, and the same chain can be written once and reused through a generic function (§3.11).

**Sequencing** (`then`, `all`) is cheap and safe: each step keeps its own text, and its plan's `Input(k)` entries are rewritten to `Pre(offset + k)` while the steps' inputs are appended to `pre`. This is roc-reify-surrealdb's `then`, which builds a `Prepared` at run time with `Code.Bound.of` and carries the inputs inside the payload **[source: roc-reify-surrealdb/src/Surreal.roc:1872-1873]**. A `Prepared` built at run time has empty `inputs()` **[source: fork src/build/roc/Builtin.roc:24862-24880, the doc comment of `Code.Bound.of`]**, which is why the payload has `pre`. **[unverified: not built in this prototype]**

### 6.3 Transactions and the `Tx` type (03 U8)

*Illustrative*

```roc
## A nominal record: field defaults (`??`) need `:=`. A record literal converts at the call.
TxOptions := {
	retries : U64 ?? 3,
	isolation : [Default, ReadCommitted, RepeatableRead, Serializable] ?? Default,
	sqlite_mode : [Deferred, Immediate, Exclusive] ?? Immediate,
	read_only : Bool ?? Bool.False,
}

Conn.transaction! : Conn(db), TxOptions, (Tx(db) => Try(a, [Db(Error), App(e)])) => Try(a, [Db(Error), App(e), TooManyRetries(Error)])
Tx.run! : Tx(db), Prepared(db, out) => Try(out, [Db(Error)])   ## tagged, as the body returns it (03 R233)
Conn.run! : Conn(db), Prepared(db, out) => Try(out, [Db(Error)]) ## the same tag outside a body (03 R488)
Tx.savepoint! : Tx(db), (Tx(db) => Try(a, [Db(Error), App(e)])) => Try(a, [Db(Error), App(e)])
Tx.attempt : Tx(db) -> U64                       ## 1, then 2 after the first retry, ..
Tx.with_extra : Tx(db), Str, Dialect.Param -> Tx(db)
```

Behaviour **[run: 14 §1; 02 Feature 8]**:
- `BEGIN` carries the options; `SET TRANSACTION` is never sent. SQLite ignores the isolation option and defaults to `BEGIN IMMEDIATE`, because in WAL mode a deferred read-then-write fails at once with `SQLITE_BUSY_SNAPSHOT` (517). `read_only` is `READ ONLY` on PostgreSQL, and `BEGIN DEFERRED` with `PRAGMA query_only` on SQLite (14 F-7.3).
- Serialisation failures (`40001`), deadlocks (`40P01`), `SQLITE_BUSY` and `SQLITE_BUSY_SNAPSHOT`, at `BEGIN`, in the body or at `COMMIT`, roll back and run the whole body again, at most `retries` more times (14 F-7.4). When the driver has `sleep!` (§11, 03 R44), the runner waits `backoff_ms(n)` before attempt n + 1: 10 ms, doubled per attempt, at most 1,000 ms, no jitter in the core (03 R81) **[built: 17 F-10.4]**. A driver with no `sleep!` retries at once. A retryable failure of the last attempt is `TooManyRetries(last)`, also when `retries` is 0. The docs say a body must do database work only; `tx.attempt()` shows a rerun.
- A `COMMIT` answered with the tag `ROLLBACK` is `Err(Db(RolledBack))` (03 R43); this is why `Reply.tag` exists (§11). It is not retried.
- Any error ends the body, because PostgreSQL aborts the transaction on a failed statement while SQLite does not (14 F-7.9). `savepoint!` recovers on both. Savepoints have no user name: level d is `sp_d`.
- `atomic()` and a split write (§11) inside a transaction run in a savepoint, not with a second `BEGIN`, so they stay all or nothing when the body goes on (14 F-7.5).

**What the distinct type catches, and what it cannot.** It makes these compile errors: starting a nested `transaction!` on a `Tx` (only `savepoint!` exists there); calling `migrate!` inside a transaction; passing a `Conn` to a function that declares it needs a `Tx`, and the reverse. It cannot stop the body's closure from capturing the outer `conn` and calling `conn.run!`: Roc has no linear types, and both values are in scope. 02's verdict that `Tx` makes "using the outer connection" a compile error was wrong (§17). The runner cannot see the gap: a `Conn` is an immutable value, and Roc has no mutable cell (14 F-7.1). So the guard is a driver contract: a driver that knows its connection is pinned by an open transaction refuses a statement that does not come through the `Pinned`, with `DriverError.InTransaction`, and the runner returns `Err(Busy(InTransaction))`, not retried **[run: pipe mode and the PostgreSQL driver, 17 F-10.3]**. The PostgreSQL driver (§11) knows the state from `ReadyForQuery`: an unpinned statement first sends a Sync alone and refuses a status other than idle, one extra round trip per unpinned statement or flight (§3.9, 03 R288); a pinned statement sends no probe (03 R80). Until basic-cli and basic-webserver expose the state, their drivers cannot refuse: on basic-cli the statement runs inside the transaction, on basic-webserver it runs outside it on another pooled connection (a write waits for the lock and fails `Busy`) (03 R33). The docs tell users not to capture the outer `Conn`.

---

## 7. Dialect and plugin interfaces

### 7.1 The dialect

*Illustrative*

```roc
## Kysely's QueryCompiler as a record of functions with open recursion: an override receives the finished renderer.
Compiler :: {
	stmt : Compiler, Ast.Stmt -> Try(Pieces, RenderError),
	expr : Compiler, Ast.Expr -> Try(Pieces, RenderError),
	source : Compiler, Ast.Source -> Try(Pieces, RenderError),
	sql_type : Compiler, Ast.SqlType -> Try(Pieces, RenderError),
	ddl : Compiler, Ast.Ddl -> Try(Pieces, RenderError),
}

## Facts the runner needs at run time.
Adapter : {
	begin_atomic : Str,                      ## `atomic()`'s `BEGIN` (`BEGIN IMMEDIATE` on SQLite)
	begin : Dialect.TxMode -> Dialect.TxStart,
	list_param : [JsonArray, ArrayLiteral],  ## a list bound as one parameter
	default_in_values : Bool,
	transactional_ddl : Bool,
	max_params : U64,
	## Migrations (§9, 03 R54): the rebuild's pragma, the lock of a section,
	## how a plan changes a table, and the catalog `verify!` reads.
	fk_pragma_outside_tx : Bool,
	migration_lock : [AdvisoryXactLock(I64), BeginImmediate],
	alter : [InPlace, Rebuild],
	catalog : [PgCatalog, SqliteSchema],
}

## `transaction!`'s mode, and its statements: `begin` goes to `Connection.begin!`,
## `enter` runs on the pinned connection after it, `leave` before `COMMIT` or `ROLLBACK` (14 F-7.3).
TxMode : { isolation : [Default, ReadCommitted, RepeatableRead, Serializable], sqlite_mode : [Deferred, Immediate, Exclusive], read_only : Bool }
TxStart : { begin : Str, enter : List(Str), leave : List(Str) }

Spec : {
	name : Str,
	quote_ident : Str -> Try(Str, RenderError),
	placeholder : U64 -> Str,
	typed_placeholder : Bool,
	literal : Ast.Literal -> Try(Pieces, RenderError),
	null_safe_eq : { same : Str, not_same : Str },
	compiler : Compiler,
	adapter : Adapter,
	classify : Dialect.ServerFailure -> Dialect.ServerError,
	introspection : List({ name : Str, sql : Str }),
	on_connect : List(Str),
	## Optional (03 R94): the dialect's own functions, lowered as a plugin's are.
	functions ?: List(Dialect.Function),
}
```

Phase 12 changes these records for three new dialects (MySQL, SQL Server, DuckDB): the migration facts move from `Adapter` into a new required `Spec.migrations : Dialect.Migrations` with a lock record and a catalog reader in place of the closed tags; `Adapter.begin` returns `Try`; optional `Adapter.savepoints`, `Adapter.returning_in_order` and `Spec.positional_placeholders`; the plan writes `Ast.Ddl` nodes that each compiler spells; new capabilities `on_conflict` and `savepoints`. The design and the toy's migration are in [`19-new-dialects-design.md`](19-new-dialects-design.md) §3 (03 R110 to R113). The records above are the built state before Phase 12.

`Spec.functions` is for a function on a type that the dialect module defines, which `Sql.column_type_prims` cannot name because the dialect imports `Sql`. `Postgres.spec.functions` lowers the five comparisons of `Postgres.Timestamptz` (§8.3). `Sqlite.spec` and the toy dialect have none and do not change **[built: 17 F-10b.1]**.

`Postgres.spec` and `Sqlite.spec` are public values built from the same parts, so a near relative (libSQL, CockroachDB) overrides fields: `{ ..Sqlite.spec, name: "libsql", compiler: Libsql.compiler }`. A new dialect is a module with a `Spec`, a `Caps` alias, a nominal type whose `sql_config` returns a `Config` from that spec, and a driver. The core has no list of dialects **[verified for the shape: Duck.roc, Dl.roc]**. A dialect outside the package fills every `Spec` and `Adapter` field: the toy dialect of §7.8 **[run: 16 F-9.8]**. Nested `Caps` aliases type-check **[02 §4.1 V13]**.

`Adapter.migration_lock` gives the runner both of its PostgreSQL locks: `pg_advisory_xact_lock(k)` inside a section's transaction, and the session lock `pg_try_advisory_lock(k)` that it polls before each transaction (§9.4, 03 R82). The driver record of §11 has one optional field for the runner: `sleep! ?: U64 => {}` (03 R44, R86). It waits about the given milliseconds, and a driver may add jitter (03 R81). `transaction!` uses it between attempts (§6.3) and the migration runner between lock tries (§9.4); a driver without it compiles unchanged, and the core uses a no-op **[built: 17 F-10.4]**. A PostgreSQL driver must give `sleep!`, else the runner polls the lock with no wait (03 R82).

### 7.2 Pieces instead of text

*Illustrative*

```roc
## Rendered SQL before placeholders are numbered. Opaque: a renderer can add text and
## combine pieces, but only the core turns a Slot or Extra node into a placeholder.
Pieces :: List([Text(Str), Placeholder({ from : [Input(U64), Extra(Str)], ty : Ast.SqlType })]).{
	text : Str -> Pieces
	concat : List(Pieces) -> Pieces
	join : List(Pieces), Str -> Pieces
}
```

A plugin's node renderer receives its arguments as `Pieces` and returns `Pieces`. It can neither invent a placeholder nor see a value. The prototype uses text with byte-1 marks for the same purpose **[verified: Sb.roc]**; the opaque type is the package's form of it, and 02 already asked for structured pieces instead of rendered strings (02 Feature 12). Built as `Dialect.Pieces` (`src/Dialect.roc`); plugin nodes render through it **[run: 16 §2.2]**.

### 7.3 The plugin record

*Built (16; `src/Dialect.roc`)*

```roc
Plugin : {
	name : Str,
	## The capability field the plugin adds to the database type, such as `pgvector`.
	capability : Str,
	## The functions the translator lowers to AST nodes, by identity.
	functions : List(Dialect.Function),
	## The run-time values the plugin's transforms may ask for, by name and type (§7.5).
	extras : List({ name : Str, ty : Ast.SqlType }),
	## How the plugin's own `Ext` nodes are spelled, and on which dialects.
	nodes : List(Dialect.Node),
	## Statement transforms, in list order, run before null lowering and rendering.
	transforms : List((Dialect.TransformContext, Ast.Stmt -> Ast.Stmt)),
	## The plugin's opaque column types, read by `define()..done()` and the translator.
	types : List(Dialect.ColumnType),
	## Statements a database needs before the plugin's tables (`Ddl.Ext`), rendered by `Sql.setup`.
	ddl : List(Ast.Ddl),
	## Statements a connection runs when it opens, after the dialect's.
	on_connect : List(Str),
	## Rare: rewrites each result row before decoding, at run time.
	transform_row : List(Dialect.RowTransform),
}

Function : { prim : Code.PrimId, name : Str, lower : Dialect.Lowering -> Try(Ast.Expr, Str) }
Lowering : { args : List(Ast.Expr), nullable : List(Bool), result : Code.Ty }
Node : { name : Str, dialects : List(Str), render : Dialect.Renderer, Ast.ExtNode, List(Dialect.Pieces) -> Try(Dialect.Pieces, Dialect.RenderError) }
ColumnType : { type : Code.TypeId, name : Str, sql_type : Ast.SqlType }
TransformContext : { dialect : Str, tables : List(Dialect.TableShape) }
TableShape : { name : Str, columns : List(Str), nullable : List(Str) }
RowTransform :: { apply : Dialect.Row -> Dialect.Row }   ## `Dialect.RowTransform.from(f)` (03 R63)
```

A plugin starts from `Dialect.plugin(name, capability)`, which sets every list empty, and sets the fields it needs: `{ ..Dialect.plugin("tenancy", "tenancy"), extras: [..], transforms: [..] }`.

| Item | Rule | Decision |
| --- | --- | --- |
| A plugin function | A function with no body in the plugin's module, typed with its witness: `cosine_distance : Sql.Scope(Sql.Db(d, { pgvector : {}, postgres : {}, ..c })), Pgvector.Vector, Pgvector.Vector -> F64`. The record names it by `Code.prim(Pgvector.cosine_distance)`; `name` is the text of a conflict message **[run: 16 F-9.2]** | 03 R57 |
| `Lowering` | The call's arguments as `Ast.Expr` (a whole row as `RowRef`; the `Scope` witness left out), whether each may be absent, and the result's `Code.Ty` (`Try(a, [Null])` is nullable). A field is added when a plugin needs it | 03 R58 |
| A plugin type | `types[]` gives the column type (`sql_type`, such as `Named("vector")`, used in DDL and in a typed placeholder `$1::vector`). The value binds through the type's own `encoder_for : Sql.BindFormat -> ..` with `Sql.bind_text` (or `Sql.bind_refused`), and reads through its `parser_for`, as every opaque type since Phase 5. There is no `to_param` **[run: 16 F-9.3]** | 03 R59 |
| The walkers | Module functions, not a context field: `Ast.map_selects` (every `SELECT`) and `Ast.map_stmts` (every statement, writes too, inner first). Both visit CTE bodies, subqueries, `INSERT .. SELECT` and `UPDATE .. FROM`, and give the CTE names in scope, so a transform does not touch a CTE named like a table **[run: 16 §1, package expects]** | 03 R60 |
| Table shapes | `Sql.shape(handle)` gives `{ name, columns, nullable }` from the handle's row type. The application lists them in its config constant: `Postgres.config_with([SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])`. Not from the schema list: the schema list reads the config, so that is a cycle **[run: 16 F-9.4]**. Columns are in field-name order (16 F-9.7) | 03 R61 |
| A missing shape | When the config has a plugin with transforms (any, camelCase too), a table of the schema list with no shape in `Config.tables` is a compile-time crash in `define()` that names the table (§4.1) **[built: 18 F-11.5]** | 03 R61, R103 |
| Plugin DDL | `Sql.setup({})`, a `Prepared(db, {})` of one atomic statement, written as a top-level constant. Not in the schema text, the snapshot or the plan. A migration holds the same statements by hand, at the top of the file that adds the plugin **[run: 16 F-9.5]** | 03 R62 |
| `transform_row` | A list of the nominal `Dialect.RowTransform`, also after the compiler fix of F9 (§16) | 03 R63 |
| Extras with no connection | `Prepared.params_with(extras)`, next to `params()`; a plugin gives the typed list (`Tenancy.extras(7)`) | 03 R65 |

B4's additions, and where each is now:

| B4 item | Here | Status |
| --- | --- | --- |
| `Expr.RowRef` | A whole-row argument carries alias and table, as FTS5 needs: `t1.docs MATCH ?` | Built **[run: 16 §2.2, FTS5 on SQLite]** |
| `Source.Ext` | §5.2; rendered, but no builder reaches it. `Sql.from_fn` is Later (03 R66) | Rendered, not reachable |
| `Ddl.Ext` | `Plugin.ddl`, through `Sql.setup` | Built **[run: 16 F-9.5]** |
| `Expr.Keyword` | §5.2; `Sql.now` and soft delete's clock, each dialect's UTC form (03 R263, R264; 22 F-14i.6) | Built **[run: 16 F-9.6, 22 §10]** |
| Connection hooks | `Plugin.on_connect` after `Spec.on_connect`, sent by `Sql.connect!` | Built **[run: 16, `external/tests/runner.roc`]** |
| Plugin column types in DDL | `types[].sql_type`, read by `define()..done()` | Built **[run: 16 §2.2, golden]** |
| `PluginNode.dialects` | `nodes[].dialects`; an `Ext` node on another dialect is `NoForm` | Built **[run: 16 §1.2, `pgvector_node_on_sqlite`]** |
| The AST walker | `Ast.map_selects`, `Ast.map_stmts` | Built |
| Schema knowledge in transforms | `TransformContext.tables`, from `Sql.shape` | Built |

### 7.4 What runs where, under compile-time rendering

| Hook | Static statements | Dynamic statements | Evidence |
| --- | --- | --- | --- |
| `functions[].lower` | Translator, compile time | Translator of each `Clause`, compile time | **[run: 16 §2.1]** |
| `types` | Translator and `define()..done()`, compile time; the value's `encoder_for` at run time | Same | **[run: 16 F-9.3]** |
| `transforms` | Inside `ready()`, compile time | Inside the `Dynamic`'s `ready()`, run time | **[run: 16 §2.2, both engines]** |
| `nodes[].render` | Inside `ready()`, compile time | Same, run time | **[run: 16 §2.2]** |
| Null lowering | Inside `ready()` | Same, run time | **[verified: g6]** |
| `ddl` | `Sql.setup({})` in a top-level constant, compile time | Same | **[run: 16 F-9.5]** |
| `extras` | Bind, run time (`Conn.with_extra`, `Prepared.params_with`) | Same | **[run: 16, `tenant_missing`]** |
| `on_connect` | `Sql.connect!`, run time, after the dialect's | Same | **[run: 16, `external/tests/runner.roc`]** |
| `transform_row` | `run!` and `tx.run!`, before decoding, run time | Same | **[run: 16, `external/tests/runner.roc`]** |

**When a transform runs at compile time, a crash in it stops the build**, with the transform's message (`compile time crash`: `the broken transform ran`) **[run: 16 §1.2, `transform_crash`]**. A query that no use instantiates is not translated, so its transforms do not run (g1_generic_unused.roc). A transform gets table shapes only from the config: `Render.finished` and `Render.template` pass `Config.tables`; the schema's own DDL is rendered with no shapes **[run: 16 F-9.4]**.

### 7.5 Run-time values from transforms: extras (03 U6)

A transform may need a value that exists only at run time, such as the current tenant. It cannot see the value: it runs at compile time. It writes an `Extra({ name, ty })` node where the value belongs, and the plugin declares the name in `extras`. Finishing turns the node into a placeholder whose plan entry is `Extra(name)` **[verified: g4_tenant.roc; run: 16 §2.2]**. The built tenancy transform picks its tables from the shapes (`external/src/Tenancy.roc`):

*Built (16; `external/src/Tenancy.roc`)*

```roc
plugin : Str -> Dialect.Plugin
plugin = |column| {
	..Dialect.plugin("tenancy", "tenancy"),
	extras: [{ name: "tenant", ty: BigInt }],
	transforms: [|cx, s| Tenancy.rewrite(s, cx.tables.keep_if(|t| t.columns.contains(column)).map(|t| t.name), column)],
}

## The connection for one tenant: the typed form of `with_extra`.
scoped : Sql.Conn(db), I64 -> Sql.Conn(db)
scoped = |conn, tenant| conn.with_extra("tenant", Int(tenant))
```

Output of the prototype, rendered at compile time, then bound with `tenant = 7` **[verified: g4_tenant.roc, out_g4.txt]**:

```text
#rich_pg
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE (($1::BIGINT < "t1"."salary") AND ("t1"."tenant_id" = $2::BIGINT))
PARAMS	[1,7]
#rich_lite
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE ((?1 < "t1"."salary") AND ("t1"."tenant_id" = ?2))
PARAMS	[1,7]
#sub_pg
SQL	SELECT "t1"."title" AS "title" FROM "posts" AS "t1" WHERE (($1::BIGINT < "t1"."score") AND ("t1"."author" IN (SELECT "t1"."id" AS "value" FROM "users" AS "t1" WHERE ((($2::BIGINT + 1) < "t1"."salary") AND ("t1"."tenant_id" = $3::BIGINT)))))
PARAMS	[1,1,7]
#rich_pg_no_tenant
SQL	SELECT "t1"."name" AS "name" FROM "users" AS "t1" WHERE (($1::BIGINT < "t1"."salary") AND ("t1"."tenant_id" = $2::BIGINT))
PARAMS	BIND-ERROR: the value `tenant` that a transform asked for was not supplied
```

**Supplying the value.** The connection holds the extras: `Sql.Conn.with_extra(conn, "tenant", Int(7))`, and the plugin wraps it in a typed function, `Tenancy.scoped(conn, tenant_id)`, so application code never spells the name. With no connection, `Prepared.params_with(Tenancy.extras(7))` gives the bound values. Binding fails with a `Bind` error naming the value when a statement needs an extra the connection lacks, before any statement is sent **[run: 16, `tenant_missing` and `external/tests/runner.roc`]**. The extras are values on the connection, not a global, so two requests with two tenants use two connection values.

**What tenancy rewrites** **[run: 16 F-9.6]**: reads at any depth (in the `ON` of an outer join), `UPDATE` and `DELETE` in `WHERE`, and `INSERT .. VALUES` gets the column. `INSERT .. SELECT` filters the `SELECT` and gets the column: `Tenancy.with_output` appends the tenant (`Extra`) as one more output of the query, in each branch of a set operation **[built: 18 F-11.6]**.

**Why named values and not positions.** An extra is placed by the transform anywhere in the statement, and dense numbering puts its placeholder where it first appears, so the plan, not a position convention, says which value goes where. 02 U6's "transform inputs appended after the statement's slots" holds for the *inputs list*; the placeholders themselves follow the text.

### 7.6 Conflicts

Plugins are merged by `Sql.config_with` (and `Sql.config`, `Postgres.config`, `Postgres.config_with`, `Sqlite.config`, `Sqlite.config_with`), called in a top-level constant (`app_config` in §3.1), so a conflict is a compile-time crash with one sentence per conflict **[run: 16 §1.2]**:

| Conflict | Policy | Message (16 §1.2) |
| --- | --- | --- |
| The same plugin twice | Error | `the plugin a is listed twice` |
| Two plugins lower one function (`PrimId`) | Error | `the plugins pgvector and pgvector_copy both lower the function Pgvector.cosine_distance` |
| A plugin lowers a function the package translates | Error | `the plugin negate lowers Bool.not, which the package already translates` |
| A plugin maps a type the package or the dialect maps (`TypeId`), or two plugins map one type | Error | |
| One plugin lists one `Ext` node twice for one dialect | Error | `the plugin twice renders the node x twice on postgres` |
| Two plugins render one `Ext` node | Impossible: a node is keyed by its owner (`ExtNode.plugin`) (03 R64) | |
| Two plugins declare one capability or one extra name; a plugin declares a capability the dialect has | Error | `the plugins a and b both declare the capability vec` |
| Transforms | Never conflict. They run in list order, and the docs say so | |
| A plugin overriding a core function | Not allowed (the third row). A dialect's `Spec` is the place for that | |

Refusals at the call, not in the config **[run: 16 §1.2]**:

| Case | Where the build stops |
| --- | --- |
| The `db` type lacks the plugin's capability, or the dialect's (`pgvector` on SQLite) | The scope argument of the call: a type mismatch, `This record is missing the field: pgvector` |
| The `db` type has the capability, the config has no plugin that lowers the function | The call: `` `Pgvector.cosine_distance` has no SQL form `` |
| The lowering returns `Err` | The call, with the plugin's message |

**The capability lie** (§4.1): a `db` type that names the capability of a plugin while the config lacks the plugin stops the build in `define()`, with the message of §4.1 (03 R67, R104) **[built: 18 F-11.5]**.

### 7.7 What plugins can no longer do

Rendering at compile time takes these away. Each was possible in 01's run-time design.

| No longer possible | Why | Instead |
| --- | --- | --- |
| Choose the SQL text from facts known only at run time: the server version, a session setting, the current schema | The text is fixed when the program is built | A capability in the `db` type (a different `Db` type per server generation), or `on_connect` settings |
| Read a run-time value in a transform | The transform runs in the compiler | Ask for it by name as an extra (§7.5) |
| Change a statement per connection | Same | Same |
| Run slow or non-terminating code in a transform | It runs inside every build, for every statement | Keep transforms to tree walks; the budget test (§14) catches regressions |
| Crash in a transform for some statements | A crash stops the build | Return the statement unchanged and let a refusal in a builder name the problem |
| Render a node for a dialect the plugin does not list | `nodes[].dialects` | Declare the dialect |
| Add objects to the migration plan or the snapshot | The plan compares tables only; the snapshot parser refuses unknown lines (16 F-9.5) | `Plugin.ddl` through `Sql.setup`, and the same statements by hand in a migration file (03 R62) |
| Read a table-valued function as a source | No builder reaches `Source.Ext` | Read the plugin's table as a table (FTS5); `Sql.from_fn` is Later (03 R66) |

What plugins keep: everything in 02 Feature 12, which proved four third-party plugins against the public surface (pgvector, FTS5, soft delete, camelCase), plus extras. Phase 9 built all five in a package outside the core (§7.8).

### 7.8 The worked plugins and the toy dialect

All are in `external/src/`, a separate Roc package that imports this package by path, through `src/main.roc` only, with its own test script, engine script and CI job (03 R68). At release its CI imports the published bundle instead (Phase 11).

| Plugin | What it uses | Tested (16 §2.2) |
| --- | --- | --- |
| pgvector | `functions` (three distances), `types` (`Pgvector.Vector`, `$1::vector`, its own `encoder_for` and `parser_for`), `nodes` (`<=>`, `<->`, `<#>`, `CREATE EXTENSION`), `ddl`, the witness `Scope(Db(d, { pgvector : {}, postgres : {}, ..c }))` | Golden SQL and bound values; on the engine, target `postgres+pgvector` (PostgreSQL 15 with the extension, image `pgvector/pgvector:pg15`): k-nearest order by `<=>` and a captured vector inserted and read back, locally (`external/scripts/pgvector_local.sh`) and in the `external` CI job (03 R69) **[run: 18 F-11.7]** |
| FTS5 | `functions` with a whole-row argument (`RowRef`), `nodes`, `ddl` (`CREATE VIRTUAL TABLE` from table shapes). The virtual table is read as a table | SQLite 3.37.2 and 3.46.1: match, rank order (`bm25`), `highlight` |
| Soft delete | `transforms` with `Ast.map_stmts` and the table shapes, `Expr.Keyword(CurrentTimestamp)`; a `DELETE` becomes an `UPDATE` | Both engines: a read, a left join (test in `ON`), an `EXISTS` subquery, `DELETE`, an `UPDATE` that skips deleted rows |
| Tenancy | `transforms`, `extras`, `Tenancy.scoped(conn, id)`, `Tenancy.extras(id)` | Both engines: read, insert, delete, `INSERT .. SELECT` (`tenant_insert_from`, 18 F-11.6); a missing tenant (golden) |
| camelCase | `transforms` over reads, writes, upserts and the package's DDL; the output alias keeps the field name | Both engines: read with a captured value, upsert with `RETURNING` |
| `Pushdown` | A helper for transforms: a test in `WHERE`, or in the `ON` of an outer join | Through soft delete and tenancy |

The toy dialect (`external/src/Toy.roc`) writes every field of `Spec` and `Adapter` (`alter: Rebuild`, `catalog: SqliteSchema`, `migration_lock: BeginImmediate`, `max_params: 999`, placeholder `:p1`) and reuses `Sqlite.compiler` and `Sqlite.literal` (03 R70). Its SQL runs on SQLite, and `Sql.plan` writes its two migration files with the dialect name `toy` in the header, through the `Adapter` only (03 R54) **[run: 16 F-9.8]**.

---


## 8. Type mapping

### 8.1 Principles

1. The mapping is decided per dialect from `Code.ty_of` of the row type **[00 §3.1]**.
2. A Roc type with no faithful form on a dialect is refused, naming the alternative.
3. New SQLite tables are `STRICT` **[01 §6.1]**, allowed from 3.37 **[02 Feature 11]**.
4. Each connection sets `TimeZone = 'UTC'` on PostgreSQL before its plugins' `on_connect` statements **[02 Feature 10]**.

### 8.2 Scalars

| Roc | PostgreSQL | SQLite (`STRICT`) | Notes |
| --- | --- | --- | --- |
| `Bool` | `BOOLEAN` | `INTEGER CHECK (x IN (0, 1))` | `STRICT` rejects `BOOLEAN` |
| `I8`, `I16`, `U8` | `SMALLINT` + range `CHECK` where narrower | `INTEGER` + range `CHECK` | |
| `I32`, `U16` | `INTEGER` (+ `CHECK` for `U16`) | `INTEGER` + `CHECK` | |
| `I64`, `U32` | `BIGINT` (+ `CHECK` for `U32`) | `INTEGER` (+ `CHECK`) | |
| `U64`, `I128`, `U128` | **Refused** | **Refused** | Do not fit 64 bits. Use `I64` or `Sql.Numeric`. A run-time `U64` limit is checked before binding (§5.5) |
| `F32`, `F64` | `REAL`, `DOUBLE PRECISION` | `REAL` | SQLite stores NaN as `NULL`, so binding NaN is an error |
| `Dec` | `NUMERIC(39, 18)` | **Refused by default**: choose `Sqlite.DecText`, `Sqlite.DecScaled(n)` or `Sqlite.DecReal` | PostgreSQL `NaN` and `Infinity` are decode errors |
| `Str` | `TEXT` | `TEXT` | PostgreSQL rejects NUL in text, at run time |
| `List(U8)` | `BYTEA` | `BLOB` | `\|\|` on blobs gives text on SQLite, so byte concatenation is unmapped |

Sources: **[01 §6.2, §6.4; 02 Feature 10]**.

### 8.3 Dates, UUID, JSON, arrays, unions

| Roc | PostgreSQL | SQLite | Notes |
| --- | --- | --- | --- |
| `Sql.Date` | `DATE` | `TEXT` `YYYY-MM-DD` | |
| `Sql.Time` | `TIME` | `TEXT` | |
| `Sql.Timestamp` | `TIMESTAMP` | `TEXT`, one fixed-width form `YYYY-MM-DDTHH:MM:SS.ffffffZ` | Microseconds. Text with `T` and with a space sort wrongly against each other; offsets are refused on SQLite. `infinity` and BC dates are decode errors |
| `Postgres.Timestamptz` | `TIMESTAMPTZ` | Not available | `{ micros : I64, offset_minutes : I16 }`: the instant in UTC and the offset it was written with. `from_str` needs an offset (03 R100). Bound as `to_str` text with `$1::TIMESTAMPTZ` (03 R88); read from PostgreSQL's text, with offset 0 (the session is in UTC). `==`, `<`, `<=`, `>`, `>=` compare the instant, in Roc and in SQL (03 R95), through `Postgres.spec.functions` (§7.1) **[built: 17 F-10b.1]**. In writes and schema: golden DDL `TIMESTAMPTZ`, nullable and not; insert, update and delete from captured values at several offsets, compared on PostgreSQL 15 **[run: 18 F-11.4]** |
| `Sql.Uuid` | `UUID` | `TEXT`, lowercase canonical | The encoder writes lowercase and the parser rejects other forms, because SQLite compares text exactly |
| `Sql.Json(a)` | `JSONB` | `TEXT CHECK (json_valid(x))` | Path reads cast to the Roc type; `json_extract` on SQLite, since `->>` is absent at 3.37.2; JSON `null` decodes as a value of `a`; empty aggregates `COALESCE` to `[]` |
| `List(a)`, `a` not `U8` | `a[]` | **Refused**: use `Sql.Json(List(a))` | `= ANY` on an empty array is false |
| `[Red, Green]` (no payloads) | `TEXT` + `CHECK` | `TEXT` + `CHECK` | A native `ENUM` comes from a plugin: `ALTER TYPE .. ADD VALUE` cannot be used in its own transaction (§9.4) |
| A tag union with payloads, a nested record | **Refused** | **Refused** | Use `Sql.Json(a)` |
| Nominal `:=` over a mapped type | As the backing | As the backing | |
| Plugin opaque type | Its `types[].sql_type` | Same | Identified by `Code.type_id`; a `Named` type has no id (fork change F4) |

A nested list (§3.5, 03 R250) reads its elements from JSON, so only the types whose JSON form decodes to the same value on all five engines are elements; `Dec`, `List(U8)`, the date, time, UUID and JSON types, `Postgres.Timestamptz` and plugin types are refused there for now (03 R251).

Sources: **[01 §6.3; 02 Feature 10]**. Decoding a plugin type needs its `parser_for` against the row format, which 02 did not test (02 Feature 12, gap 9) **[unverified]**.

### 8.4 SQLite storage classes

Outside `STRICT` tables SQLite stores what it is given, so the decoder accepts only lossless widenings: an `Int` for `I64` and narrower (in range), `Real` or `Int` for `F64`, `Int` 0 or 1 for `Bool`, `Text` for `Str`; anything else is a `Decode` error naming the column **[01 §6.6, 02 Feature 10]**.

### 8.5 Builtins that map to SQL

A builtin maps only where a differential test on both engines gives Roc's answer; until then it is refused **[01 §3.4]**:

| Roc | PostgreSQL | SQLite | Status |
| --- | --- | --- | --- |
| `==` | `=`, or the null-safe form by polarity (§5.4) | `=` or `IS` | **[verified: g6]** for nullable integers |
| `<`, `<=` (arrive mirrored) | Same | Same | **[02, gen]** |
| `and`, `or`, `!` | `AND`, `OR`, `NOT` | Same | **[02, gen]** |
| `+`, `-`, `*` on integers | Same | Same | SQLite turns overflow into `REAL` where Roc crashes; the decode then fails |
| `//`, `%` | **Refused** until a differential test covers zero divisors | | Division by zero is an error on PostgreSQL and `NULL` on SQLite **[02 Feature 10, N6]** |
| `"${a}${b}"` | `\|\|` | `\|\|` | **[02, gen]** |
| `s.count_utf8_bytes()` | `octet_length(s)` | `length(CAST(s AS BLOB))` | **[01 §3.4]** |
| `starts_with`, `ends_with` | `left(s, length(p)) = p` form | `substr` form, guarding the empty suffix | Never `LIKE` **[01 §3.4]**; both mapped (`src/Builtins.roc`) |
| `s.contains(p)` | `0 < strpos(s, p)` | `0 < instr(s, p)` | Never `LIKE`; MySQL `INSTR`, SQL Server `CHARINDEX` with an empty-needle guard **[03 R210]** |
| `xs.contains(c)` | `c = ANY($1::T[])` | `c IN (SELECT value FROM json_each(?1))` | **[02, run]** |
| `u.?bio ?? "x"` | `COALESCE` | Same | **[02, gen]** |
| `is_ok`, `is_err` | `IS NOT NULL`, `IS NULL` | Same | **[02, gen]** |
| `with_ascii_lowercased`, `with_ascii_uppercased`, `caseless_ascii_equals` | `translate(s, 'AB..Z', 'ab..z')` (also DuckDB, SQL Server) | nested `REPLACE` (also MySQL) | Only `A` to `Z` change, as in Roc; never `lower` or `upper`, which follow the locale or Unicode. Replaces the refusal of 01 §3.4 (03 R266) |
| `Postgres.ilike(s, text, pattern)` | `ILIKE` | Type error (needs `postgres`) | By the database's locale, not portable; `Postgres.like_escaped` in the caller (03 R267) |
| `Sql.now(s)` | `(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')` | `strftime('%Y-%m-%dT%H:%M:%f000Z', 'now')` | DuckDB, MySQL and SQL Server UTC forms of 03 R123 (03 R260, R263, R264) |

---

## 9. Migrations (gap 5, 03 U5)

The design follows roc-reify-surrealdb's: the Roc schema is the source of truth, a plan writes reviewed migration files and a snapshot, CI checks the snapshot against the schema, and the app applies the files at start with a checksummed history **[source: roc-reify-surrealdb/docs/schema.md "Migrations"; src/Migrate.roc]**. This replaces 02 Feature 7's hand-written migration values (03 U5). Phase 8 built it (`src/Migrate.roc`, the runner at the end of `src/Sql.roc`) and ran 8 schema versions on PostgreSQL 15.18, SQLite 3.37.2 and 3.46.1, and basic-cli **[built: 15 §1, F-8.1]**. Phase 9 added table renames (R46) and the kept `NOT NULL` rule (R47) **[built: 16 "Phase 9 migration items"]**. Phase 10 added `-- reify: no-transaction` sections, the runner's session lock on PostgreSQL, the two-process race on both engines, and the tool's acceptance of kept drift (R76) **[built: 17 F-10.5, F-10.8, F-10.9]**. Phase 10b added a PostgreSQL race where two runners interleave sections (`scripts/race.sh postgres-interleave`) and ran the migrations on basic-webserver through `PgServer` **[built: 17 F-10b.2, F-10b.6]**. Phase 14 made the tool a function of the basic-cli package, `MigrateCli`, with `squash`, `files` and `verify` commands and a module it writes (03 R274 to R279) **[built: 22 §11]**. Decisions: 03 R45 to R56, R71 to R79, R82, R83, R87, R274 to R279.

### 9.1 The pieces

| Part | What it is | Where |
| --- | --- | --- |
| Schema | `List(Sql.Defined(db))` | A module of the app |
| Snapshot | The DDL text of the schema for one dialect, one statement per line, as `Sql.schema_text(schema)` writes it, plus the columns and tables that `KeepData` files kept | `db/<dialect>/schema.sql`, committed (03 Q8) |
| Migration file | A header, warnings as comments, sections | `db/<dialect>/migrations/0002_x.sql`, committed, embedded with `import "…" as m : Str` |
| History | `_reify_sql_migration (name PRIMARY KEY, checksum, sections, done, kind, applied_at)` | In the database; created by the runner |
| Plan tool | `MigrateCli` of the basic-cli package, called by the app's `migrate.roc` (§3.12, 03 R275) | The package; the app's `migrate.roc` gives its schema, files and connection |
| File list | `Migrations.roc`, written by the tool: the snapshot and each file imported, and the list (03 R274) | The app's repository |

The file format **[built: 15 F-8.8]**:

| Part | Form |
| --- | --- |
| Header | `-- reify-sql migration <name> dialect <postgres or sqlite> from <sha256 of the old snapshot> [replaces a, b]` |
| Warnings | `-- warning: ..` lines; the runner ignores them |
| Sections | separated by `-- reify: commit`; one section is one transaction |
| Edit marker | `-- reify: edit ..; then remove this line`: `Sql.migration` refuses the file (`Edit`) while one is there |
| Rebuild | `-- reify: sqlite-rebuild "t"` as the first line of a section (§9.5) |
| No transaction | `-- reify: no-transaction` in a section: its statements run one by one with no transaction (§9.4). A rebuild section with it is a parse error. A person writes it; the plan does not (03 R83) **[built: 17 F-10.9]** |
| Statement end | a `;` that ends a line, outside quotes and comments. A trigger body over several lines breaks this rule; it changes when triggers enter the schema (§15, later) |
| Checksum | SHA-256 of the whole text |

### 9.2 The API and the flow

| Name | Signature (built) | Use |
| --- | --- | --- |
| `Sql.plan` | `Str, List(Sql.Defined(Sql.Db(d, c))) -> Try(Sql.Plan, [Db(Sql.Error)])` | The diff from a snapshot (`""` for an empty database) to the schema |
| `Plan.renaming` | `Plan, Str, Str, Str -> Try(Plan, [Db(Sql.Error)])` | Column `from` of a table is renamed to `to` (R46). The table is named by its new name when it is also renamed (R71) |
| `Plan.renaming_table` | `Plan, Str, Str -> Try(Plan, [Db(Sql.Error)])` | Table `from` is renamed to `to` (R46). Refuses a `from` that the snapshot does not have or that the schema still has, a `to` that the schema does not have or that the snapshot already has, and a second rename of either name |
| `Plan.to_file`, `Plan.snapshot` | `Plan, Str, [KeepData, DropData] -> Str`; `Plan, [KeepData, DropData] -> Str` | The file text and the new snapshot |
| `Plan.warnings`, `statements`, `dropped`, `is_empty`, `replacing` | | Review; `replacing(names)` makes a squashed file |
| `Sql.check` | `Str, List(Sql.Defined(Sql.Db(d, c))) -> Try({ pending_drops : List(Str) }, [Db(Sql.Error)])` | `Err(Db(Migration({ problem: Unplanned(statements) })))` when a file is missing |
| `Sql.migration` | `Str, Str -> Try(Sql.Migration, [Db(Sql.Error)])` | Reads a file; `name`, `checksum`, `sections`, `replaces`, `dialect_name` |
| `conn.migrate!` | `Conn(db), List(Sql.Migration) => Try(Sql.Applied, [Db(Sql.Error)])` | `Applied : { ran, adopted, ahead }`. Not on `Tx` (must-not-compile case) |
| `conn.verify!` | `Conn(db), List(Sql.Defined(db)) => Try(List(Sql.Drift), [Db(Sql.Error)])` | §9.6 |
| `Sql.warning_text`, `Sql.drift_text` | `Sql.Warning -> Str`, `Sql.Drift -> Str` | One line each |
| `Sql.kept_drift` | `List(Sql.Drift), List(Str) -> { kept : List(Sql.Drift), not_compared : List(Sql.Drift), other : List(Sql.Drift) }` | Splits `verify!`'s drift by `Sql.check(..).pending_drops`: what `KeepData` kept, what `Canon` could not read, and the rest (R76, R87, R222) |
| `Sql.create` | `List(Sql.Defined(db)) -> Sql.Prepared(db, {})` | Tests and throwaway databases only (R52) |

A `Migration` is not typed by its dialect: the header names it, and `migrate!` refuses a file of another dialect before any statement runs (R53).

| Stage | Action |
| --- | --- |
| Dev | Change the row types and definitions. Run `plan 0003_x` (§3.12). Read the warnings; for each `MaybeRenamedTable` or `MaybeRenamed` that is a rename, plan again with `--rename-table` or `--rename`; fill each `-- reify: edit`. The tool writes `Migrations.roc` itself (R274) |
| CI | `roc test` runs `expect Sql.check(snapshot, schema).is_ok()` per dialect; `scripts/snapshot_check.sh` also proves that the check fails on an unplanned change. Then the files apply to empty databases and `conn.verify!` must return only the kept columns and tables that `Sql.check(..).pending_drops` lists (R76) |
| Deploy | `conn.migrate!(migrations)` at start, on a connection the driver keeps for the whole run. On basic-webserver with SQLite, run the tool's `up` (basic-cli) before the server starts (R50, §9.5) |

**How it reads the old schema (R45).** `Migrate.read` parses the snapshot back into a `Model` of tables, columns, constraints and indexes; the new side is the same parse of `Schema.text` of the Roc schema. One type for both sides, so `Sql.check` is "the plan is empty". A snapshot line of another form is a `Text` error that names the line **[built: 15 F-8.2]**.

**How the typed schema stays in sync.** The row type fixes the columns of the definition; the snapshot is checked against the definitions in CI; the history checksum ties the database to the files. The check is an `expect` (03 Q4), so tests run while a plan is pending; a project that wants the build stopped writes the same check as a top-level constant **[02 Feature 7, s2_drift_stops_build.roc]**. A table left out of the schema list is not checked (§4.2).

### 9.3 What a plan writes

`Migrate.plan` is pure Roc; `tests/migrate/main.roc` holds its expects and the golden `tests/expected/migrate_plans.txt` **[built: 15]**. `Adapter.alter` chooses the column (R54).

| Change | PostgreSQL (`InPlace`) | SQLite (`Rebuild`) | Warning, edit |
| --- | --- | --- | --- |
| New table | `CREATE TABLE` | `CREATE TABLE .. STRICT` | |
| New nullable column, or `NOT NULL` with a constant default | `ADD COLUMN` | `ADD COLUMN` when SQLite allows it (no key, no FK with a default); else rebuild | |
| New column with the clock as its default (`default_now`, 03 R265) | `ADD COLUMN .. DEFAULT ((CURRENT_TIMESTAMP AT TIME ZONE 'UTC'))`; DuckDB copies the table for a `NOT NULL` one | Rebuild: SQLite adds no column with a non-constant default (`Migrate.constant_default`) | |
| New `NOT NULL` column, no default | `ADD COLUMN .. DEFAULT (NULL)` with an edit, then `ALTER COLUMN .. DROP DEFAULT` | Rebuild, edit on the copied `NULL` | `NoDefault`, edit |
| Type change | `ALTER COLUMN .. TYPE` (widening); `.. TYPE .. USING "c"::T` with an edit (other) | Rebuild (a range `CHECK` goes with the old type) | `TypeChanged` |
| Becomes `NOT NULL` | `ALTER COLUMN .. SET NOT NULL` | Rebuild | `NotNullAdded` |
| Default, column `CHECK` | `ALTER COLUMN` forms; a column `CHECK` by PostgreSQL's name `<t>_<c>_check` | Rebuild | `ConstraintAdded` for a check |
| Table constraint (FK, `UNIQUE`, `CHECK`, PK) | `DROP CONSTRAINT`, `ADD CONSTRAINT` | Rebuild | `ConstraintAdded`; `Rebuilt` on SQLite |
| Index | `DROP INDEX` in the first section, `CREATE INDEX` in the last | Same | |
| Column renamed by `Plan.renaming` | `RENAME COLUMN`, and `RENAME CONSTRAINT` of its column `CHECK` | `RENAME COLUMN` | |
| Table renamed by `Plan.renaming_table` (R46) | `ALTER TABLE .. RENAME TO`, first in section 1; the names that follow it are renamed (below) | `ALTER TABLE .. RENAME TO`; SQLite 3.26+ moves the `REFERENCES` of other tables. Constraint names stay (R72); an index that follows is `DROP INDEX` in section 1 and `CREATE INDEX` in the last section | |
| A dropped and an added table with the same column names and types, in order (R74) | Both written | Same | `MaybeRenamedTable`: plan again with `renaming_table` |
| A drop and an add of the same type in one table | Both written | Same | `MaybeRenamed`: plan again with `renaming` |
| Column or table removed, `KeepData` (the default) | Nothing; it stays in the snapshot. A kept column that is `NOT NULL` with no default and not an identity gets `ALTER COLUMN .. DROP NOT NULL`, after the constraint drops of its table, and the snapshot records it nullable (R47) | Nothing; a kept `NOT NULL` column with no default makes a rebuild with the column nullable (R47) | `Dropped` (its text says what `KeepData` does; no other warning, R75) |
| Column or table removed, `DropData` | `DROP COLUMN`, `DROP TABLE` | `DROP COLUMN` when not in a key, index or constraint; else rebuild | `Dropped` |
| Generated column | Not in the schema yet; the snapshot parser refuses it | Same | |

**Table renames (R46, R71, R73).** The plan reads the snapshot with the tables renamed, then diffs as before. Table renames come before column renames. These names follow the table:

| Name | PostgreSQL | SQLite |
| --- | --- | --- |
| `<from>_pkey`, `<from>_<c>_check` | `RENAME CONSTRAINT` to the `<to>_` form | No name to change |
| A constraint `<from>_x` when the schema has `<to>_x` | `RENAME CONSTRAINT` | The model takes the new name; the live DDL keeps the old one until the next rebuild (R72) |
| An index `<from>_x` when the schema has `<to>_x` | `ALTER INDEX .. RENAME TO` | `DROP INDEX`, then `CREATE INDEX` in the last section (no index rename) |
| Any other changed name | `DROP CONSTRAINT` and `ADD`, as for a changed constraint | Rebuild |

A snapshot written before R47 with a kept loose column fails `Sql.check` with the missing `DROP NOT NULL` (or rebuild) until one more file is planned (R77).

**Sections (R49).** Table and column changes first, each SQLite rebuild alone in its own section, index builds in a last section. An index build failure does not undo the table changes, and the foreign key check stays per table.

**Squashing.** `Plan.replacing(names)` on a plan from `""` writes a file whose header has `replaces`: a database that applied every replaced file records it without running it (`adopted`); an empty database runs it.

### 9.4 The runner

The decision of what to run is roc-reify-surrealdb's `Migrate.decide`, ported: the order is the list order; a changed checksum is `Changed` and nothing runs; a file older than an applied one is `OutOfOrder`; a file of another dialect is refused; a partly applied file continues at its next section; a squashed file over a partly applied list is refused; history rows no file knows are `ahead`, not an error **[built: 15 F-8.8]**. A file with no section (comments only, or the empty file of one dialect that the tool writes) is no action, gets no history row, and is never `OutOfOrder` (R79) **[built: 16 F-9.m6]**.

Each section is one `conn.transaction!` (so its retries apply), whose body is **[built: `mig_job!`, src/Sql.roc]**. On PostgreSQL the runner first takes the session lock, outside the transaction **[built: `mig_lock!`, src/Sql.roc; 17 F-10.5]**:

```text
(PostgreSQL) SELECT pg_try_advisory_lock(k)   polled: sleep! 50 ms between tries, at most 12,000 tries, then Timeout
BEGIN                                     (SQLite: BEGIN IMMEDIATE)
<lock>                                    PostgreSQL: SELECT pg_advisory_xact_lock(<Adapter.migration_lock>)
<read the history row again>              Migrate.mark: Skip (another runner did it), Fail (Changed), or Write
<write the history row: done = k>
<the section's statements>                or the rebuild of §9.5
COMMIT
(PostgreSQL) SELECT pg_advisory_unlock(k)
```

The session lock is polled, never waited for in one statement: a statement that waits holds a snapshot, and another runner's `CREATE INDEX CONCURRENTLY` waits for every older snapshot, so a blocking lock deadlocks the two runners (17 F-10.5, 03 R82). Inside the transaction `pg_advisory_xact_lock(k)` returns at once. The lock and the transaction must be on one database session: a pooled driver gives `migrate!` one session for the whole run (03 R82).

A `-- reify: no-transaction` section runs as follows **[built: `mig_outside!`, src/Sql.roc; 17 F-10.9]**:

| Step | What the runner does |
| --- | --- |
| 1 | Takes the session lock (PostgreSQL; SQLite has none) |
| 2 | Reads the file's history row; `Skip` when another runner did the section |
| 3 | Runs each statement alone, with no transaction |
| 4 | Records the section in a transaction of its own, which takes the lock and reads the row again |
| 5 | Releases the lock on every path |

A failed statement leaves the history row at the section before, so the next run runs the whole section again: each statement must be safe to run twice (`DROP INDEX CONCURRENTLY IF EXISTS x;` before `CREATE INDEX CONCURRENTLY x ..`; a failed concurrent build leaves an invalid index). On SQLite two runners can both run such a section (for example `VACUUM`); the history row is still written once (03 R83).

| Topic | PostgreSQL | SQLite |
| --- | --- | --- |
| Transactional DDL | Yes: a failed section leaves nothing, and `done` stays at the last committed section; the next run continues there | Yes for ordinary DDL; a rebuild also, with the pragmas restored on every path |
| Two runners at once (R56) | The session lock and the advisory lock serialise sections; the re-read makes the second runner skip done work **[run: scripted runner; two processes, `scripts/race.sh postgres`, 17 F-10.8]** | `BEGIN IMMEDIATE` serialises writers; the same re-read **[run: scripted runner; two processes, `scripts/race.sh sqlite`]** |
| A pool (R50) | No rebuild, but the session lock and the section's transaction must be on one session: a pooled driver gives `migrate!` one session for the whole run (R82) | A rebuild needs `PRAGMA foreign_keys = OFF` on the connection of its transaction. A pool may lease another one, so the runner checks the pragma inside the transaction and refuses (`Text("foreign keys are on ..")`). basic-webserver turns keys on for every pooled connection, so there a rebuild is always refused: apply files with the basic-cli tool |
| `CREATE INDEX CONCURRENTLY`, `VACUUM` | Cannot run in a transaction **[02, run]**. A person moves the statements into a section marked `-- reify: no-transaction` (above); the plan writes a plain `CREATE INDEX` in its last section (03 R83; a plan that writes the marked section is Later) **[built: 17 F-10.9]** | `VACUUM` the same way; no session lock |
| `ALTER TYPE .. ADD VALUE` (plugin enums) | Its value cannot be used in the same transaction **[02, run]**: the plan puts it in its own section **[not built: no enum plugin yet]** | Not applicable |
| Irreversible steps | No down migrations. `DropData` drops are written only when asked; recovery is a new file, rolled forward | Same |

### 9.5 The SQLite table rebuild

SQLite's `ALTER TABLE` cannot change a column's type, nullability or constraints, cannot add some columns to a table with rows, and cannot drop an indexed or key column **[02 Feature 7, facts/f_tx_mig.out]**. A naive rebuild deletes every child row: with foreign keys on, `DROP TABLE` cascades, and `PRAGMA foreign_keys` is a no-op inside a transaction **[02 Feature 7, run]**.

A rebuild section holds only the two statements a person may need to edit; the runner adds the rest, so a file cannot forget a step (R48) **[built: `mig_rebuild!`, src/Sql.roc; 15 F-8.3]**:

```text
outside the transaction   PRAGMA foreign_keys = OFF; PRAGMA legacy_alter_table = ON
BEGIN IMMEDIATE
  PRAGMA foreign_keys            -> still 1? refuse (a pool, §9.4)
  save the indexes and triggers of <t> from sqlite_schema
  the file's CREATE TABLE "<t>_reify_new" and INSERT .. SELECT
  DROP TABLE <t>; ALTER TABLE "<t>_reify_new" RENAME TO <t>
  the saved CREATE INDEX and CREATE TRIGGER
  PRAGMA foreign_key_check       -> a row? ForeignKeyCheck(<t>), ROLLBACK
  history row: done + 1
COMMIT
outside, on every path    PRAGMA legacy_alter_table = OFF; PRAGMA foreign_keys = ON
```

`legacy_alter_table = ON` stops SQLite 3.26+ from rewriting the foreign keys of other tables to point at `<t>_reify_new`. `Adapter.fk_pragma_outside_tx` tells the runner to send the pragmas; it is the only part of the runner that sends statements outside `transaction!`. A concurrent writer that breaks a key while the pragma is off is caught by `foreign_key_check`.

### 9.6 Live drift

`conn.verify!(schema)` reads the live catalog (`Adapter.catalog`: `pg_catalog` on PostgreSQL; `sqlite_schema` with `pragma_table_info`, `pragma_index_list`, `pragma_foreign_key_list` on SQLite) and compares it with the Roc schema **[built: 15 F-8.11]**. It compares tables, columns (type and `NOT NULL`), primary and unique keys, foreign keys, indexes and `STRICT`; `[]` means the database is the schema. It does not compare default and `CHECK` texts, which the engines store rewritten (R51). The history table is not reported. It is a CI step and an optional start-up check, not part of `migrate!`. A column or table that a `KeepData` file kept is in the database and not in the schema, so `verify!` reports it as `ExtraColumn` or `ExtraTable`; the tool's `up` and the CI step accept exactly the ones that `Sql.check(..).pending_drops` lists, through `Sql.kept_drift` (R76, R87) **[built: 17 §7]**.

| `Sql.Drift` | Meaning |
| --- | --- |
| `MissingTable(t)`, `ExtraTable(t)` | A table only in the schema, or only in the database |
| `MissingColumn`, `ExtraColumn` | The same for a column |
| `Column({ table, column, expected, found })` | Type or `NOT NULL` differ |
| `Keys({ table, missing, extra })` | Primary, unique or foreign keys differ |
| `MissingIndex`, `ExtraIndex` | An index |
| `Strict({ table, expected })` | SQLite `STRICT` differs |

---


## 10. Error UX

### 10.1 One error type, three phases

*Illustrative*

```roc
## Every public function that can fail with it returns it tagged: Try(a, [Db(Error)]) (03 R488).
## A plain tag union (03 R495): its text is error_text(e), a server error's fields s.info() (R496, R497).
Error : [
	Unsupported(Str),                                  ## translation or rendering, only on the run-time path
	Server(Dialect.ServerError),                       ## the database said no, classified
	Decode({ column : Str, expected : Str, found : Str }),
	Bind({ slot : U64, message : Str }),               ## also a missing extra (§7.5)
	Connection(Str),
	Timeout(Str),
	Protocol(Str),
	Busy([InTransaction, Pool]),
	RolledBack,
	Migration({ name : Str, problem : [Changed, OutOfOrder, Text(Str), Edit, ForeignKeyCheck(Str), Unplanned(List(Str))] }),
	NotFound,
]
```

| Phase | Errors |
| --- | --- |
| Build | Type errors, reifier reports, `translation refused`, compile-time crashes of the schema and config checks |
| Run, dynamic path only | `Unsupported` cannot occur for a clause (its translation is compile time); it can for a dynamic statement whose render fails, such as a plugin node on a dialect it does not support |
| Run | `Server`, `Decode`, `Bind`, `Connection`, `Timeout`, `Protocol`, `Busy`, `RolledBack`, `NotFound` |
| Start | `Migration` |

**The tag `Db`** (03 R487 to R489, 24). The 16 public functions whose error is an `Error` (`Sql.connect!`, `Conn.run!`, `ping!`, `prepare!`, `migrate!`, `adopt!`, `verify!`, `Sql.plan`, `Sql.check`, `Plan.renaming`, `Plan.renaming_table`, `Sql.migration`, `Prepared.to_sql`, `checked`, `params`, `params_with`) return `Try(a, [Db(Error)])`, closed, as `Tx.run!` and `transaction!` do, so `?` merges a database error with the platform's and the app's own in one function. `Error` is a plain tag union (R495, option E2 of 24 §10): no methods, `==` derived. Its text is the function `Sql.error_text : Error -> Str` (R496); the one payload with a method is `Dialect.ServerError`, nominal with `is_eq` and `info : ServerError -> ServerInfo` (R497). `Error` appears bare only inside `TooManyRetries(..)`, as the argument of `Sql.error_text` and `Sql.unique_columns`, and in a payload's reader. User code matches `Err(Db(Server(Unique(u))))`, `Err(Db(Server(s))) => s.info().code` and `Err(Db(e)) => Sql.error_text(e)`, and passes `result.map_err(|Db(e)| e)` to a function of a bare `Error` (R490).

`Dialect.ServerError` is classified from SQLSTATE or SQLite's extended codes into `Unique({ constraint })`, `ForeignKey`, `Check`, `NotNull`, `Serialization`, `Deadlock`, `Busy`, `BusySnapshot`, `LockNotAvailable` (`55P03`) and `Other` **[01 §7.2, 02 Feature 8, 11]**.

### 10.2 Compile-time errors, by source

| Mistake | Reported by | Evidence |
| --- | --- | --- |
| Misspelled column, wrong type, nullable read as required | Type checker, at the line | **[01 §7.3, n05, n06; 02 msg_m5]** |
| Insert missing a field or with a wrong type | Type checker. With `Sql.insert(t, record)` the report lands on the table argument; the hint lists optional fields as missing (upstream report pending) | **[01 n07; 02 Feature 6]** |
| Result type disagrees with the annotation | Type checker | **[01 n13]** |
| Clause in the wrong state (`limit` then `filter`, lock after group) | Type checker, with no hint | **[02 §2.3, surface2/]** |
| Feature or plugin absent from the dialect | Type checker, `Hint: This record is missing the field: pgvector` for witnesses; only `incompatible type` for method gates | **[01 n01–n04; 02 Feature 11]** |
| Statement run on another dialect's connection | Type checker | **[01 n11]** |
| A clause with no SQL form | `translation refused` at the expression, with the translator's reason | **[verified: g1_refuse_generic.roc]** |
| The same inside a generic query | Reported once a use fixes the dialect; the caret is inside the generic function | **[verified: g1_refuse_generic.roc]** |
| A capture that cannot be bound (a match-bound name, a plain run-time argument) | The reifier, with its chain-rule explanation | **[verified: g1_db_param_capture.roc; 01 i_c]** |
| `.ready().map(..)` in a chain whose lambda captures | `cannot bind this captured value`, with the caret on the `filter` lambda, which misleads; `ready_one` and `ready_value` need no `map` (03 R230). A clearer message is fork work (§15 Later) | **[run: tests/must-not-compile/map_capture_one_row]** |
| A query fragment that takes a run-time value (`\|q, id\| q.filter(..id..)`) | `reified function captures a value` / `The chain ends in a value of type Sql.Query(Pg, Post), which is neither.`; the guide's row-function pattern instead (03 R269) | **[run: tests/must-not-compile/fragment_capture]** |
| A forgotten `Sql.null` | `does not have a method named parser_for`, naming `Try(Str, [MissingField])`; the docs need a row for it | **[02 §2.2]** |
| Row and an insert type of `insert_type` disagree, unmappable column, plugin conflict | Compile-time crash naming the table, field or plugins | **[02 s3_bad_new.roc; 01 e_h]** |
| A crashing plugin transform | Compile-time crash with the transform's message | **[verified: g4_transform_crash.roc]** |
| A plugin capability in the `db` type with no plugin in the config; a table with no shape while the config has transforms | Compile-time crash in `define()` naming the table, with the messages of §4.1 | **[run: 18 F-11.5]** |

The `translation refused` report, as the prototype produces it for a generic query **[verified: g1_refuse_generic.roc, out_g1_variants.txt]**:

```text
── ✗ translation refused ─────────────────────────── g1_refuse_generic.roc:13:45
A translator refused code that this expression built.
bad = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n and u.name.starts_with("a")).select(|u| { name: u.name }).ready()
                                            ^^^^^^^^
The translator gave this reason:
    `Str.starts_with` has no SQL form on this dialect
```

The caret marks the first node of the lambda, not the refused call; the prototype refuses at node 0 because `Code.Tree` has no node index (fork change F2). A real translator walks `row.nodes` to refuse at the exact node **[01 §7.3]**.

### 10.3 The remaining run-time crash and F1

`refuse_at` stops the build only when the compiler runs the translator. A chain that runs at run time crashes there instead **[01 §7.3, f_a, f_b]**: the binary prints the translator's reason and exits. Fork change F1 (`code.refuse_or(at, reason, fallback)`: a refusal while the compiler runs, the fallback at run time) turns that into an `Err(Unsupported)` value; 02 tried three package-side workarounds and none kept compile errors **[02 §4.2]**. 03 U4 decided to propose F1 (§16).

The API keeps users away from the run-time regime by one rule: **no function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes a plain run-time argument outside a lambda**; a run-time value is a capture, or a `Code(a)` value place such as `limit`. §14.2 shows why this matters for build time too.

---

## 11. The transport boundary

*Illustrative* (02's form, with `tag`)

```roc
## Every value a statement can bind, and every value a driver can return.
Param : [Null, Bool(Bool), Int(I64), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]
Cell : [Null, Bool(Bool), Int(I64), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]
Row : List({ name : Str, cell : Cell })

Request : { sql : Str, params : List(Param), columns : List(Str), returns_rows : Bool }
Reply : { rows : List(Row), affected : U64, tag : Str }

## `InTransaction`: the connection is pinned by an open transaction and the statement
## did not come through its `Pinned` (the busy guard, §6.3). The runner returns `Busy(InTransaction)`.
DriverError : [Server(ServerFailure), Connection(Str), Timeout(Str), Protocol(Str), InTransaction]

## A connection held inside a transaction that `begin!` started (03 R14).
Pinned : { execute! : Request => Try(Reply, DriverError) }

## `begin!` starts a transaction with the given `BEGIN` text and returns the
## connection that holds it: the same connection on basic-cli; on a pool
## (basic-webserver) the pooled connection that the platform's transaction pins.
Connection : { execute! : Request => Try(Reply, DriverError), begin! : Str => Try(Pinned, DriverError), release! : {} => {} }
## `sleep!` (optional, 03 R44, R86): waits about the given milliseconds (§6.3, §9.4).
Driver : { acquire! : {} => Try(Connection, DriverError), shutdown! : {} => {}, sleep! ?: U64 => {} }
```

- **Transactions pin a connection** (03 R14): `atomic` calls `begin!` and sends the transaction's statements, then `COMMIT` or `ROLLBACK`, through the `Pinned` it returns. A pool cannot keep `BEGIN` and the statements after it on one connection otherwise **[run: 11 F-4.5]**.

- **The core imports no platform** **[01 §8]**. The app builds a `Driver` from its platform's calls.
- **`Reply.tag` is required**: a PostgreSQL `COMMIT` of an aborted transaction succeeds with the tag `ROLLBACK` **[02 Feature 8, run]**.
- **`Request.columns`** exists because basic-cli's SQLite API decodes columns by name **[01 §8]**.
- **Opening a connection** runs, in order: `SET TimeZone = 'UTC'` (PostgreSQL), `PRAGMA foreign_keys = ON` and `PRAGMA busy_timeout` (SQLite), the `Spec.on_connect` statements, each plugin's `on_connect`. **On a pooled platform these reach one pooled connection only** (03 R16): `connect!` runs them once, on the connection it acquires, and basic-webserver has no per-connection hook, so another connection of its pool does not get them. basic-webserver sets `foreign_keys` itself on every connection; a plugin whose `on_connect` matters must not rely on it there until the platform has such a hook. No extra round trip per checkout is added.
- **Binding.** `run!` reads the plan of each step, takes each value from the inputs, `pre` or the connection's extras, converts it to `Param` (a captured opaque value, plugin types too, through its own `encoder_for`, 03 R59), and checks `max_params` **[verified for the plan: Sb.roc `bind_plan`]**. A batch insert above `max_params` is split into steps of one transaction **[run: 12 F-5.5, at SQLite's 32,766 on 3.37.2 and 3.49; PostgreSQL's 65,535 limit unverified, 02 §4.4]**.
- **Transports.** **[built: 17 §2, F-10.1]**

| Platform | SQLite | PostgreSQL |
| --- | --- | --- |
| basic-cli 0.28.1 | `SqliteCli` over the platform's `Sqlite` module | `PgCli` (`adapters/basic-cli/PgCli.roc`): `postgres-wire/` over `Tcp.connect!` (10 s connect, 120 s I/O), one session per `acquire!`; `sleep!` is `Sleep.millis!`; the SCRAM nonce from `Random.seed_u64!` (OS entropy) |
| basic-webserver 0.22.0 | The platform's pooled `Sqlite` | `PgServer` (`adapters/basic-webserver/PgServer.roc`): `postgres-wire/` over `Tcp.connect!` (the platform's 30 s for connect, read and write), one session per `acquire!` and no pool (03 R93); `sleep!` is `Sleep.millis!`; the SCRAM nonce from `/dev/urandom` (03 R97) **[built: 17 F-10b.2]** |

  Both PostgreSQL adapters use `PgSession` (`adapters/postgres/`, a package with no platform, 03 R99): the login with the allow-list, the `Dialect.Connection` with the busy guard, and the value mapping. The adapter gives the byte stream, the nonce and `sleep!`. `PgSession.Config` is `{ host, port, user, database, password, allow ?: List(PgWire.Method) }`; `PgCli.Config` and `PgServer.Config` are the same.

  basic-webserver limits, and what the app does about them:

| Limit | Result | Rule |
| --- | --- | --- |
| At most 64 open TCP streams per process (all `Tcp` use) | The 65th `acquire!` is `Connection("cannot connect to ..: CapacityExhausted")` (03 R96) | Answer it with HTTP 503 |
| A stream closes when its last reference goes, not at `release!` (17 F-10b.3) | A `Conn` kept in the context or a list keeps its stream | Make the `Conn` in the handler and let it go at the end (03 R93). No path leaks: `close!`, an early return, a failed login, an error inside `transaction!`, 64 at once then a 503; a new `Conn` opens after them (03 R101) **[run: 18 F-11.2]** |
| `StreamBusy` | Two handlers on one stream at once: a `Connection` error | Only a shared `Conn` can do it; do not share one |
| A read of more than 8 MiB at once fails (`ReadLimitExceeded`) | None for the app: `PgServer`'s `read!` reads a message larger than 8 MiB in parts of at most 8 MiB and joins them (03 R102). A 9 MiB `TEXT` and a 5 MiB `BYTEA` read back whole | **[built: 18 F-11.1]**. After any `Connection` error from `read!` or `write!`, let that `Conn` go (docs) |
| A Roc `crash` in a handler ends the process (exit 1, `[ROC CRASHED]`) | Every request in flight fails; the exit frees every stream | Run the server under a supervisor that restarts it; return errors as values (03 R105) **[run: 18 F-11.2]** |
| `max_handlers` (default 32) queues requests above it | A request waits in the queue instead of getting the 503 | Set `max_handlers` above the number of concurrent `Conn`s that should get 503 instead of waiting (18 F-11.2) |
| No pool | One TCP connect and one login per `acquire!`, about 5 ms on localhost | A pool waits for a platform lease or a per-connection state cell (the user's go-ahead) |

  `postgres-wire/` (`PgWire`, `Scram`, `Md5`) is the protocol v3 in pure Roc over `PgWire.Transport : { read! : U64 => Try(List(U8), Str), write! : List(U8) => Try({}, Str) }`. It imports no platform and not this package (03 R89). It uses the extended protocol with the unnamed statement and portal, text format for every value, and no statement cache (03 R90). Every parameter has type OID 0; a cast the server needs is in the rendered SQL (03 R88). Results: `int2`, `int4`, `int8`, `oid` as `Int`; `float4`, `float8` as `Real`; `bool`; `bytea` as `Bytes`; any other type as `Text`. Login: trust, cleartext, `md5`, SCRAM-SHA-256 without SASLprep (03 R85). The allow-list `PgWire.Login.allow ?: List(PgWire.Method)` (`Method : [Scram, Md5, Cleartext]`) defaults to `[Scram]`; a server request for a method not allowed is refused before any password byte is sent, and the error names the method and the option `allow` (03 R92, R98). A failed SCRAM login with a non-ASCII password adds a hint that the driver does not apply SASLprep (03 R85) **[built: 17 F-10b.4]**. There is no TLS: neither platform's `Tcp` has it, and the driver never sends `SSLRequest`, so a TLS-only server refuses it. The README section "The PostgreSQL driver" and the module docs of `PgCli`, `PgServer` and `PgSession` say: every byte is plain text, the login included; SCRAM-SHA-256 keeps the password off the wire but does not protect the session; use the driver only to a server on the same host, on a private network you control, or through a local TLS tunnel on `127.0.0.1`; a server that requires TLS refuses the login (03 R91) **[built: 17 F-10b.5; the full text is Phase 11]**. No cancel request and no driver statement timeout: a long statement holds the app until the I/O timeout (120 s on basic-cli, 30 s on basic-webserver; Later). Both platforms build and run on the fork **[run: 17 F-10.1, F-10b.2; 02 V14 answered]**.
- **Pure parts stay testable.** `prepared.to_sql()` returns the steps' text and plans with no connection, and replies decode from recorded fixtures.

---

## 12. Package layout

| Module | Role | Public |
| --- | --- | --- |
| `src/main.roc` | `package [Sql, Ast, Dialect, Postgres, Sqlite]` | Header |
| `src/internal.roc` | Second header for the package's own tests | Tests |
| `src/Sql.roc` | User API: `Db`, tables and definitions, builder states, `Prepared`, `Clause`, `Order`, `Dynamic`, `Conn`, `Tx`, `Migration`. Long but shallow: each method delegates | Yes |
| `src/Ast.roc` | The AST and the package-supplied walker | Yes, for plugins |
| `src/Dialect.roc` | `Spec`, `Compiler`, `Adapter`, `Plugin`, `Pieces`, `Driver`, `Param`, `Cell` | Yes, for plugins and dialects |
| `src/Postgres.roc`, `src/Sqlite.roc` | The two dialects, their `Plain` types, caps, functions and types. Built only from the public plugin and dialect API | Yes |
| `src/Translate.roc` | `Code.Graph` to AST, refusals | Internal |
| `src/Builtins.roc` | The table of builtin mappings, keyed by `Code.prim` | Internal |
| `src/Render.roc` | The default `Compiler`, null lowering, finishing | Internal |
| `src/Schema.roc` | Definitions, checks, DDL, snapshot text | Internal |
| `src/Migrate.roc` | Snapshot parser, plan, file format, `decide`, `mark`, runner requests, catalog reads for `verify!` (ported from roc-reify-surrealdb and extended, 15) | Internal |
| `src/Types.roc` | `Code.Ty` to `SqlType` | Internal |
| `src/Bind.roc` | The bind format of `Code.Binds` (`Bind.Format`), inputs to `Param` | Internal |
| `src/Decode.roc` | The row format and `parser_for` support | Internal |
| `src/Run.roc` | `run!`, transactions, retries, the one-function call path of §4.6 | Internal |
| `postgres-wire/` | `roc-postgres-wire`: `package [Md5, PgWire, Scram]`, no platform, its own tests and scripts (§11, 03 R89). Published as its own bundle at release | Yes, a separate package |
| `adapters/postgres/` | `PgSession`: the platform-free half of the PostgreSQL drivers (login, busy guard, value mapping); imports `pg` and `sql`, no platform (03 R99) | Through `PgCli` and `PgServer` |
| `adapters/basic-cli/` | `SqliteCli`, `PgCli`: the drivers for basic-cli | Yes, for apps |
| `adapters/basic-webserver/` | `SqliteServer`, `PgServer`: the drivers for basic-webserver | Yes, for apps |

`Postgres` and `Sqlite` using only the public API is the proof that a third-party dialect can be written. Builder methods live in the `.{ }` block of their type, so the builders stay in `Sql.roc` with thin bodies; `code_primitives` cannot name a constant of another module, so the cut list stays where it is used **[00 §8.1, G20]**.

---

## 13. Testing strategy

| Layer | What it proves | Tool |
| --- | --- | --- |
| Renderer unit tests | AST to text for each dialect, each rule of §5.5 | `expect`, no reify |
| Translator unit tests | Lambda to AST, including the normal forms of 02 V11 | `expect` with a describe helper |
| Null lowering tests | The polarity table of §5.4 on hand-built ASTs | `expect` |
| Golden files | Whole statements stay stable | `diff` |
| Refactor safety | Renamed and extracted helpers give the same SQL | A second source, same golden |
| Must-not-compile | Every row of §10.2, with its line and message | Shell harness over `roc check`, from 01 n01–n14, 02 surface2/, and this document's g1 probes |
| **Differential** | SQL gives Roc's answer on real PostgreSQL 15 and SQLite 3.37.2 and current; PostgreSQL through `psql` and through the driver (`pgwire`, 17 F-10.6) | §13.1 |
| Decoder fixtures | Recorded replies decode, including affinity and timestamps | `expect` |
| Migration logic | `plan`, file parsing, `decide`, `mark`, renames, the plan text per dialect, with no server | `expect` and the golden `tests/expected/migrate_plans.txt` (`tests/migrate/main.roc`) **[built: 15]** |
| Migration on servers | 8 schema versions apply in turn on both engines with the data kept; history and checksums; an edited file refused; an idempotent rerun; the SQLite rebuild keeps child rows; a failing `foreign_key_check` rolls back; two runners in two processes apply each section once, also with a no-transaction section | `examples/e2e/Migrations.roc` (PostgreSQL through the driver); `scripts/race.sh`; the scripted runner (`tests/runner/main.roc`) for the pragmas, the skip of a done section, the pool refusal and the backoff **[built: 15, 17]** |
| PostgreSQL driver | Values both ways, SQLSTATE, the busy guard, the `ROLLBACK` tag, large results, the three login methods with a right and a wrong password; a real deadlock (`40P01`) and its retry | `postgres-wire/tests/driver.roc`; `BankPg.deadlock!` in `examples/e2e/cli.roc pg` **[built: 17]** |
| Snapshot check | `Sql.check` fails on a schema change with no file | `scripts/snapshot_check.sh` **[built: 15]** |
| Build budget | §14 | Script, opt-in in CI |
| Third-party plugin and dialect | A plugin and a toy dialect outside the repository compile against the public surface | CI |
| Bundle | The published archive works | CI |

### 13.1 Differential tests

Each case is an ordinary Roc function. The harness evaluates it in plain Roc on fixture rows and writes the expected answer; the same function goes through the translator for each dialect, and the SQL runs on the engines; any difference fails. The g6 probe is this harness in miniature: one generic query per case, instantiated at PostgreSQL and SQLite, `EXPECT` from plain Roc, and a Python runner for PostgreSQL 15.18, SQLite 3.46.1 and the real SQLite 3.37.2 library **[verified: g6_nulls.roc, g6_exec.py, out_g6.txt]**.

Rules:
- Every builtin of §8.5 needs passing cases on both engines, or it is refused.
- Seeds include `NULL` in every nullable column, empty strings, Unicode, boundary integers, negative division and duplicate keys.
- SQLite runs at 3.37.2 (the floor) and the newest available; PostgreSQL at 15 and the newest.
- Each run has a time limit; every compile and server runs in a memory-capped scope; PostgreSQL's data directory is temporary.

---


## 14. Build-time budget (gaps 2 and 8)

### 14.1 Method

`bt/m.sh` runs one cold `roc build --opt=speed --timings` (or `--opt=dev`) in its own capped scope (`MemoryMax=16G`, `MemorySwapMax=0`, `timeout 300`) with a fresh cache, appends one line to `bt/results.txt` and deletes the cache and binary. Programs are generated: `sb_400.roc` is 04's static program (400 queries, the 12 shapes of g12 cycled, each with a capture) on the current payload; `bt/gen_dyn4.py N` writes N dynamic queries cycling four shapes (optional clauses, a left-joined clause plus a run-time sort direction, a fold over a list of clause values, a two-capture keyset clause). Builds ran one at a time on a shared 24-core machine at load 4 to 7, so a single number is good to about ±30% (04 §9). `bt/ir.sh` and `bt/irnames.py` measure LLVM IR before optimisation, by function and by source name.

### 14.2 What the measurements showed

**Static path** **[verified: bt/results.txt, `sb_v2_400`]**: 400 queries build in **8.2 s** with `--opt=speed`, peak RSS 0.83 GB. LLVM takes 4.1 s. 04's result holds with the new payload (one dialect's text, a plan, a decoder, behind `Box`).

**Dynamic path**, in the order the probes ran:

| Variant | Change | 8 | 100 | 200 | 400 | Peak RSS at largest |
| --- | --- | --- | --- | --- | --- | --- |
| `sb_orig` | 04's library, unchanged | | 118 s | | | 1.7 GB |
| `v2` | Clauses behind `Box` | | 183 s | | | 1.7 GB |
| `v3` | Each step only appends; all work in one `rendered` | 60 s | 221 s | | | 1.7 GB |
| `v3`, shared base hoisted to a top-level constant (02's form) | | | > 300 s, stopped | | | |
| `v4` | `t.dynamic()` bound; direction moved out of `order`; base written inline | 23 s | 44 s | 90 s | 281 s | 2.5 GB |
| `v6` | As v4, and the value holds **no functions** (the config is not stored) | 23 s | 34 s | 55 s | **91 s** | 1.7 GB |
| `v6`, `--opt=dev` | | | | | 7.0 s | 1.0 GB |

What each step found **[verified: bt/ird_*.txt, bt/logs/]**:

1. **Boxing was not the cause.** v2 and v3 were as slow as or slower than 04's unboxed library.
2. **The translator was in the binary.** At 8 queries the pre-optimisation IR was 798,000 instructions, against 20,000 for the 12 static queries of g12. 417,000 of them were derived equality on `List` and `Try` of AST nodes, used only by the translator. Isolating shapes at 4 queries each: shape 1 (the joined clause and sort) alone produced 788,000; shapes 0, 2 and 3 about 219,000.
3. **Two things pulled it in, both from 02 Feature 9's form.** (a) `o = \|dir\| joined.order(\|(u, _)\| u.name, dir)`: a plain run-time argument outside the lambda makes the whole chain run at run time (the chain rule, reifying.md:624), so the translator is compiled into the program. The output is identical, which is why 02 did not see it. (b) A shared base `joined = db.from(users).left_join(..)` as a top-level constant, or as a function `joined({})`, also kept the translator in (788,000 at 4 queries); writing the same chain inline in each clause dropped it to 153,000 **[verified: bt/v4/dyn_s1i_4.roc, dyn_s1f_4.roc]**. Why (b) happens is not understood (fork change F7).
4. **What remains is the run-time pipeline**: null lowering (`pol_expr` 80,000 instructions, `pol_stmt` 24,000), rendering and sorting: about 150,000 instructions, compiled once. It costs about 20 s of LLVM time in every optimised build that uses dynamic statements; it does not grow with the number of queries.
5. **The per-query cost was LLVM's `MemCpyOptPass` on the callers, and it fell when the value stopped holding a function.** Before optimisation the per-query IR is similar in v4 and v6 (about 570 and 495 instructions per added query, measured between 8 and 16 queries, mostly 24-byte `memcpy` and `memset`). After optimisation they differ: in the 400-query v4 build `MemCpyOptPass` took 164 s (superlinear, as in 04 §7.3); in v6, 17 s. The v4 value stored the dialect config, which holds the plugin functions; v6 stores only the AST and the clause values and gets the config at render time. The 400-query build fell from 281 s to 91 s. That the stored functions are the cause is an inference from this one change, not isolated further. v5 (a single large `step` function for every change) gave IR of the same size as v4 and was not timed **[verified: bt/ird_ir_v4_*.txt, bt/ird_ir_v6_*.txt, bt/logs/dyni_v4_400.log, dyni_v6_400.log]**.
6. **A one-call consumer** (rendering and binding in one function at each call site, `dynl_100.roc`) changed nothing (34.0 s against 34.3 s).

In v6 the config is fixed to PostgreSQL inside `rendered`, because the budget programs use the prototype's value-based `db`. In the package `rendered` reads it from the dialect type, as `from_t` does at compile time (`D : d; D.config({})`). That lookup **at run time** is **[unverified]**; it is a static method call and holds no function in the value, so it should not reintroduce the growth.

**Rules that follow, enforced by the API (§4.7, §10.3):**
- No builder function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes a plain run-time argument outside a lambda.
- A `Dynamic`, `Clause` or `Order` value holds data only: ASTs and captured inputs, never functions.
- The docs show bases written inline; a shared base is a known cost until F7 is understood.

### 14.3 The budget

| Program | Limit (`--opt=speed`, cold, one job) | Measured | Status |
| --- | --- | --- | --- |
| 400 static queries (`sb_400.roc`) | 30 s, 4 GB | 8.2 s, 0.83 GB | Within |
| 400 dynamic queries (`dyni_400.roc`, v6) | 150 s, 4 GB | 91 s, 1.7 GB | Within; the only margin is the ~20 s fixed cost and the mildly superlinear `MemCpyOptPass` |
| 400 dynamic queries, `--opt=dev` | 20 s (15 s until 2026-11-26, user decision R178) | 7.0 s | Within |
| Any program, peak RSS | 8 GB | 2.5 GB worst (v4) | Within |

The budget script runs in Phase 0, and again at the ends of Phases 2 and 6. A build over its limit blocks the phase.

**Upstream.** The superlinear `MemCpyOptPass` and LIR-pass costs are upstream Roc behaviour: stock upstream at the fork's base behaves the same (04 §9). The newest upstream nightly made `MemCpyOptPass` 3 to 5 times slower on unboxed AST constants; that regression is filed as roc-lang/roc#13234 (04 §10). `Box` avoids it on all three compilers 04 tried. When the fork moves to a newer upstream, the budget script must run first: if #13234 is not fixed by then, the dynamic path, whose remaining cost is `MemCpyOptPass`, is the first to show it. Every number above was taken on `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`.

---


## 15. Phased implementation plan

Each phase ends when its exit test passes. Phase 0 can still change the design.

| Phase | Scope | Exit test |
| --- | --- | --- |
| **0. Spike and budget** | The build-budget script and its two generated programs (§14.3); the must-not-compile harness; a PostgreSQL 15 and SQLite 3.37.2 CI matrix; the `Sql.Db(d, c)` type with `Postgres.Plain` and `Sqlite.Plain`; the F1 proposal sent to the fork | Both budget programs build under the limits of §14.3 on the current prototype; the harness runs the probes of this document |
| **1. AST, null lowering, rendering** | `Ast`, `Dialect.Spec`, `Pieces`, the default `Compiler`, both dialects, null lowering, finishing and the plan, from hand-built ASTs; every rule of §5.5 | Rendered SQL runs on both engines; the polarity tests of §5.4 pass on both |
| **2. Translator and reads** | `Translate`, `Builtins`, the states of §4.3; filter, select, order, limit, **joins, aggregates, windows, subqueries, CTEs, set operations** (02 M9); alias renumbering; refusals | Golden, refactor and must-not-compile tests; the differential suite for every mapped builtin; the budget still holds |
| **3. Schema and DDL** | `define()..done()`, the five checks, `CREATE TABLE`, type mapping, snapshot text | Generated DDL creates working tables on both engines |
| **4. Decoding and drivers** | The row format, `Conn`, `run!`, `then`, `all`, `atomic`, extras, `on_connect`; the SQLite adapters for basic-cli and basic-webserver | End-to-end reads on SQLite through a real platform |
| **5. Writes** | Insert (all shapes), update, delete, upsert, returning, `insert_from`, `update_from` | Differential tests for writes |
| **6. Dynamic** | `Clause`, `Order`, `Dynamic` as in §4.7, `ready_paged` | A search example with optional filters and a page total; the dynamic budget holds |
| **7. Transactions** | `transaction!`, `Tx`, `savepoint!`, retries, the `ROLLBACK`-tag check, the busy guard (a driver contract, 03 R33). Built: 14 | Scripted-driver tests plus real-engine tests of retry and rollback |
| **8. Migrations** | `Migrate` ported from roc-reify-surrealdb; plan, files, check, runner, the SQLite rebuild, `verify!`. `migrate!` on `Conn` only, with a must-not-compile case on `Tx` (14 F-7.8). First, from Phase 7: `transaction!` reports a `COMMIT` answered `ROLLBACK` as `Db(RolledBack)` (03 R43) | The migration server tests of §13 on both engines. Built: 15; decisions 03 R45 to R56 |
| **9. Plugins** | First: find the cause of the `dynamic_speed` build-time rise from 91 s (Phase 7) to 117 s (Phase 8), see 15 "Budget at the end of Phase 8". Done: machine load, not a change; the IR is the same as Phase 7's and `dynamic_speed` is 99.1 s (15 "Phase 9 follow-up: dynamic_speed rise"). The `ci_local.sh` result of Phase 8 is recorded (pass, 15 §1.1). Then: the public plugin API complete (§7.3), the walker, pgvector, FTS5, soft delete, tenancy and camelCase as examples outside the core; the toy dialect fills `Adapter.alter` and `Adapter.catalog` (03 R54). Built: 16 (plugins; migration items in 16 "Phase 9 migration items"); decisions 03 R57 to R70 (plugins) and R71 to R79 (migration items). From Phase 8: table renames, `Plan.renaming_table` and `MaybeRenamedTable` (03 R46); a kept `NOT NULL` column with no default made nullable under `KeepData` (03 R47); the docs say to apply SQLite migrations for a basic-webserver app with the basic-cli tool before the server starts (03 R50) | A plugin and a toy dialect in a separate repository pass CI; the dynamic budget is under its limit (the Phase 8 rise was load, 15 "Phase 9 follow-up"); the golden plans cover a table rename and a kept `NOT NULL` column |
| **10. PostgreSQL driver** | `roc-postgres-wire`. From Phase 7 (14 §6): the driver refuses an unpinned statement while its session is in a transaction (`InTransaction`, from `ReadyForQuery`), and replaces `tests/tx_pg.py`; a backoff between retries (a driver `sleep!` hook, 03 R44); a deadlock (`40P01`) on the engine if the driver runs two sessions at once. From Phase 8 (15 §6): `conn.migrate!` applies the PostgreSQL files through the driver; sections outside a transaction (`-- reify: no-transaction`: `CREATE INDEX CONCURRENTLY`, `VACUUM`, §9.4); a two-process race of two runners on PostgreSQL and on SQLite (03 R56). From Phase 9 (16 §6): the pgvector cases on PostgreSQL 15 with the extension, in the `external` CI job (for example the `pgvector/pgvector:pg15` image, 03 R69); a smaller repro of 16 F-9.1, ready for the user's go-ahead to file (F9, §16). From the Phase 9 migration items (03 R76): the tool's `up` and the docs' CI step accept an `ExtraColumn` or `ExtraTable` that `Sql.check(..).pending_drops` lists, print it as kept, and fail only on other drift; `examples/e2e/Migrations.roc` checks both cases. Built: 17; decisions 03 R80 to R92. Not done, moved to Phase 10b: the pgvector cases on the engine (17 F-10.10), the F-9.1 repro (17 F-10.11), `Postgres.Timestamptz` (03 R24) | The differential suite and `examples/e2e/Migrations.roc` run through it; two runners in two processes apply each section once; the pgvector cases pass on the engine. Passed (17 §1) except pgvector, which was not run |
| **10b. PostgreSQL follow-ups** (before release) | From Phase 10 (17 §6, §7): the login allow-list, SCRAM-SHA-256 only by default, `md5` and cleartext opt-in (03 R92); the SASLprep hint in the error of a failed SCRAM login with a non-ASCII password (03 R85); the no-TLS warning in the `PgCli` module doc and the README's PostgreSQL section (03 R91); `Postgres.Timestamptz` binding and reading, with a cast in the rendered SQL (03 R24, R88); a basic-webserver PostgreSQL adapter: first a probe of the platform's `Tcp` (retained streams, the 64-stream limit, `StreamBusy`) to choose a session per request or a pool of retained streams, then the adapter, with one session for the whole of `migrate!` (03 R82); the pgvector cases in the `external` CI job with the `pgvector/pgvector:pg15` image (03 R69; a local run needs the user's go-ahead to pull the image); a smaller repro of 16 F-9.1 for F9 (§16). Built: 17 "Phase 10 follow-up" (`Postgres.Timestamptz` with `Dialect.Spec.functions`; `PgServer` with one session per `acquire!`; `PgSession` in `adapters/postgres/`; the allow-list and the SASLprep hint; the no-TLS text; a race where two runners interleave sections, `scripts/race.sh postgres-interleave`; a 10-line repro of F-9.1, 17 F-10b.9); decisions 03 R93 to R102. Not done: the pgvector cases on the engine (the image pull waits for the user's go-ahead) | The driver tests refuse `md5` and cleartext without the opt-in and pass with it; `Timestamptz` round-trips on PostgreSQL 15 through the driver and through `psql`; `examples/e2e` runs on basic-webserver with PostgreSQL, the migration files included; the `external` job passes the pgvector cases on the engine (or the job is recorded as not run locally). Passed (17 §10b.3: `server_pg.roc` 97 checks, the driver 23, `ci_local.sh` exit 0); pgvector not run |
| **11. Release** | Two parts. Part A is built without the user's go-ahead; part B waits for it. Part A, built (18; decisions 03 R103 to R107): `PgServer` reads a message larger than 8 MiB in parts (03 R102, 18 F-11.1); the HTTP stream check of 03 R101 on a running `PgServer` app, `examples/e2e/serve_pg.roc` and `tests/http_pg.py` (no path keeps its stream; a handler crash ends the process, 03 R105; 18 F-11.2); two handlers at once through HTTP, each with its own session (18 F-11.3); `Postgres.Timestamptz` in `tests/writes` and `tests/schema` (18 F-11.4); the capability lie (03 R67) and the missing shape (03 R61) as compile-time crashes in `define()`, `Sql.config_problems` public, with must-not-compile cases (18 F-11.5); tenancy adds its column to `INSERT .. SELECT`, `Tenancy.with_output` (16 F-9.6, 18 F-11.6); the pgvector cases on PostgreSQL 15 with the extension, target `postgres+pgvector`, local and in the `external` CI job (03 R69, 18 F-11.7). Part A, left (the next agent, in this order): (1) the docs with tested snippets, every row of §15.1; (2) the error catalogue (§15.1, rows ERR1 to ERR4); (3) the bundle build: the package, `postgres-wire/` as its own bundle (03 R89), `adapters/postgres/`, `adapters/basic-cli/` and `adapters/basic-webserver/`, each header resolving `pg_session`, `pg` and `sql` from bundle URLs, not relative paths (03 R99); (4) the local bundle test: the bundles served from a local path or a local HTTP server, with `external/` (03 R68), `postgres-wire/` (03 R89), `PgCli` and `PgServer` (03 R99) imported from those bundles. Part A, waits for a platform release (not a blocker): the busy guard in the basic-cli and basic-webserver drivers when the platforms expose the transaction state (03 R33; requests filed); migrations inside a basic-webserver app on SQLite (03 R50; request filed); until then the Phase 9 docs stand. Part B (after the user's go-ahead): the `0.0.1` tag, the GitHub release, the published bundle URLs, and the bundle test against those URLs | Part A: the 8 MiB test and the HTTP stream check pass (passed, 18 §3); must-not-compile cases for the capability lie and a missing shape (passed, 18 F-11.5); every snippet of §15.1 is checked by a script in `scripts/all_tests.sh`; the local bundle test passes, the `external/`, `postgres-wire/` and adapter packages included. Part B (after the user's go-ahead): the same bundle test against the published URLs |
| **12.0 New dialects: probes and relays** | The user's decision of 2026-11-25: MySQL 8.4, SQL Server 2022 and DuckDB 2.0.1 before the release (19, 03 R108 to R127). One stdlib-Python relay per engine in pipe mode (MySQL through `mysqlsh`, SQL Server through `sqlcmd`, the DuckDB CLI with `-no-agent`), the engine scripts with memory limits, the probes P1 to P15 of 19 §9.1 | Each relay answers its fixed script of about 40 requests; every probe has an answer; a probe that contradicts a decision returns to the design agent |
| **12.1 New dialects: shared interface** | 19 §3: the `Adapter` split and `Dialect.Migrations` (R110), `begin` as `Try`, the optional fields (with `error_aborts` and its probe before `COMMIT`, R134, R142), the `Copy` tag of `Migrations.alter` (R132), positional placeholders (R111), the 11 `Ast.Ddl` nodes with snapshot records and the plan through the compiler (R140, R146), the canonical snapshot reader (R112), `ColumnDef.keyed`, capabilities `on_conflict` and `savepoints` (R113), the case-collision check (R126), the toy's migration (19 §3.6, five changes, R144), the build-cost measurement (R124). Built (20 §8 to §13) | PostgreSQL and SQLite goldens, `migrate_plans.txt` and snapshots unchanged byte for byte (passed; `database_types.txt` changed by design, 20 F-12.1.1); `all_tests.sh` passes (passed); the toy passes with the five changes (passed); the budget within §14.3 (passed); R124's 0.5 s check decided (+0.32 s: the dialects stay modules, R146) |
| **12.2 DuckDB** | `src/Duckdb.roc`, 19 §2 for DuckDB, `Postgres.Timestamptz` on DuckDB (R123), the `Copy` plan (R132), the canonical snapshot (R143), `transactional_ddl`, `drop_dependents` and `identity` read by the plan and the runner, the repeated-key guard of an upsert (R136), `error_aborts: true` with no `COMMIT` after a failed probe (R134, R142), the relay's `--lib` mode through `libduckdb` (R138; the coordinator supplies the file) and `--contend` hook (R135). Built (20 §14 to §19; decisions R147 to R154). Follow-up 12.2b, after the 12.3 commits and before 12.4: the repeated-key check of captured upsert rows in `Batch.expand` (`Adapter.repeated_upsert_key`, R147); a captured upsert with `returning` one row per step (`Adapter.upsert_returning_in_order`, `Batch.Template.one_row_steps`, which is also the `Batch` part of R145, R150); the `RETURNING` order of a rendered upsert and of `on_conflict_ignore` checked, and a refusal if needed (R150). 12.2b built (20 §26 to §31; decisions R166 to R172). Follow-up 12.2b2, before 12.3b: the check reached only through the template of a captured list upsert, so a program without one does not hold its code (R166); the check on every dialect when a captured list upsert becomes more than one statement (R167); SQLite `repeated_upsert_key: EachInTurn` and the guard of a rendered multi-row `DO UPDATE`, after its probes (R168). 12.2b2 built (20 §32 to §38; decisions R173 to R177) | Golden; must-not-compile cases; the differential suite on DuckDB 2.0.1 with the g6 mutant failing; writes, schema, transactions with a real conflict (if the `libduckdb` file is there), the aborted `COMMIT` as `Db(RolledBack)` and the other probe cases of R142, migrations e2e and `verify!`; the budget (passed, 20 §15, §17). 12.2b: captured rows with a repeated key an error on DuckDB and PostgreSQL with nothing kept, and the upsert's `RETURNING` in input order on DuckDB, each with its revert check; PostgreSQL and SQLite golden files unchanged; R124 and the budget within §14.3 (passed, 20 §27, §29; over R164's 16 KB, so R166). 12.2b2: the verification table of 03 R166 (`static_speed` at most +1,024 bytes against before 12.2b, a positive control and a mutant); the `tiny_pg` split case with a repeated key and its revert check (R167); the R168 probes recorded, SQLite golden lines changed only for a multi-row `DO UPDATE`, the R136 differential cases and the `codes` write cases on SQLite, each with its revert check (passed, 20 §33, §34; the bytes of `dynamic_speed` and `dynamic_dev` accepted as shared code, R175; one `dynamic_dev` run of 14.54 s not a regression in paired runs, R173) |
| **12.3 MySQL** | `src/Mysql.roc`, 19 §2 for MySQL, `.on_duplicate_key` (R122), one DDL statement per section (R117), one `MODIFY COLUMN` per changed column (`alter_column: WholeColumn`, R141), snapshot identifiers spelled with backticks (R140), `GET_LOCK` (R118), the relay's `--contend` hook (R135); the partial index refused at render with an expect, not a must-not-compile case (R152); suites set up with `Sql.create` (R151). Built (20 §20 to §25; decisions R155 to R165). Follow-up 12.3b, after `scripts/ci_local.sh` passes on the 12.2b2 commits and before 12.4 (R177): part A (shared) the paired budget of R173 with its reference tree `8f48bbe` and reference numbers, and the `NoForm` of a `DO UPDATE` whose rows become more than one statement (R176); part B an explicit index for each foreign key in MySQL DDL, and `Ast.DropConstraint.kind` so that a dropped foreign key drops its index (19 G54, R156) | Golden; must-not-compile cases; the differential suite on MySQL 8.4; writes; a real deadlock retried; migrations e2e (with a type change of a `CHECK` column, R153), a failed DDL section, two runners in two processes; the budget (passed, 20 §21, §23; R164 judges the shared-code bytes as met). 12.3b: part A, the reference numbers recorded (R173 (3), (5)) and the R176 expects and SQLite write cases with the revert check; part B, a dropped index of the schema on foreign key columns passes (revert: 1553), the e2e drops the index on `posts.author` and a foreign key and `verify!` passes; golden lines change only for MySQL (part B) and for a two-shape `DO UPDATE` on SQLite and the toy (part A); R124 and the budget within §14.3, with the section bytes of each row (R175) and the paired budget of `dynamic_dev` (R173) |
| **12.4 SQL Server** | `src/Mssql.roc`, 19 §2 for SQL Server, predicate and value contexts (R114), `OUTPUT` (R121), `MERGE` (R122), sequences (R116), `sp_getapplock` (R118), `count_utf8_bytes` (R131), bytes slot casts (R133), `returning_in_order: false` (R145; the `Batch` split is built in 12.2b, R150), the form of a captured `MERGE` (`USING (VALUES ..) AS src (..)` does not fit the `Batch` template: a question to the design agent first, R147), the relay's `--contend` hook (R135); suites set up with `Sql.create` (R151); `Migrations.history_table` for G53 (R155); `DropIndex.table` and `DropConstraint.kind` in `Mssql.compiler` (R156, R160); the captured `MERGE` template with the `repeat_check` of R166 (`Split`, R167) and `Field.key` (R174); a rendered `MERGE` with `returning` split by `row_each` is `NoForm` (R176). Built (20 §47 to §52; decisions R179 to R185) | Golden; must-not-compile cases; the differential suite on SQL Server 2022 with the trailing-space differences listed (R115); `RETURNING` order of a rendered insert and of `insert_many` (R145); a real deadlock retried; migrations e2e (with a type change of a `CHECK` column, R153) and two runners; the R136 repeated-key cases (an error on both); an insert of a bound timestamp and time (R157); the order check of 50 rows for a captured upsert with `returning` (R172) and a captured upsert split with a repeated key (R167); the R176 expect; the budget with the section bytes of each row (R175) and the paired budget within the allowance of R173 (4) |
| **12.5 New dialects: close** | Docs rows DOC30 to DOC35 (19 §8.1), the error catalogue for each new dialect, the new modules in the bundles (B1) and the local bundle test (B2), three engine jobs in `ci_local.sh`, one at a time; a MySQL race that interleaves sections, and the translated `GROUPS` and `RIGHT JOIN` cases written with `ROWS` and `LEFT JOIN` on MySQL (R165); the SQLite guide and error catalogue rows of R168, and the guide line that the `RETURNING` rows of `insert_from` have no order (R170); the refusal of R176 on the SQLite page. From 12.4 (03 R179 to R185): `Dialect.Adapter.max_rows ?: U64` (SQL Server 1,000), copied by `Render.template` into a plain `U64` field of `Batch.Template` and read by `Batch.expand` where it ends a step, with its byte gate (R184; on a failed gate it is not committed and becomes a DOC32 row, a 10738 catalogue row and a Later item); the SQL Server rows of DOC32 and the catalogue that R179 to R185 name (§15.1, "Rows from Phase 12.4"); the wording of 19 §8 for `mssql_distinct_on` (R182). The release (Phase 11 part B) comes after this phase (R125). Built (20 §53 to §59; decisions R186 to R190); the R184 gate passed, so no fallback rows. DOC32's trigger rows (R190) done before the release | `ci_local.sh` passes; the bundle test passes with the new dialects; every §14.3 row within its limit, `dynamic_dev` by the paired budget (R173); R184: a captured insert of 1,500 two-column rows on SQL Server writes 1,500 rows (revert: 10738), a captured upsert of 1,500 rows with a key repeated across the split refused before any statement, `static_speed` within +1,024 bytes of the reference and no row more than +2 KB from R184 (R175), or the gate's fallback recorded |
| **13a. DISTINCT ON, filtered unique index** | The user's request after 0.0.1 (03 R191 to R193): `Selected.distinct_on(key, direction)`, gated by `distinct_on`, which writes the key at the front of the `ORDER BY` (R191); `Def.unique_index(key)`, a unique index on every dialect, filtered (`c IS NOT NULL`) where `Migrations.unique_nulls` is `One` (SQL Server), never the target of a foreign key (R192); `Sql.create` runs the checks of a schema list (R193). Built (21) | Differential cases on PostgreSQL and DuckDB; `mysql_distinct_on`, `mssql_distinct_on` and `schema_fk_unique_index` with their controls; the schema suite on all five engines; the migration plans of v11 and v12; the SQL Server migration e2e of v11 and v12; every golden unchanged but for additions; the paired budget (R173, R178) |
| **13b. Examples** | The user's request (03 R194 to R198): two apps with their migrations, `examples/shop/` (PostgreSQL, basic-webserver) and `examples/tasks/` (SQLite, basic-cli), each with its schema module, migration tool and `db/` with two files; `examples/main.roc`, the statements of one schema on all five dialects; `examples/README.md`; the test-only programs moved to `tests/` (`e2e/`, `search/`, `snapshot/`, `types/`); `scripts/examples.sh` and `tests/shop_http.py`. Built (21 §6 to §8) | `scripts/all_tests.sh` (the apps checked and tested, `main.roc` against its golden file, the snapshot checks of both tools); `scripts/ci_local.sh` (each app against its engine: migrations up, then its checks, `ok`/`FAIL`); `scripts/bundle_test.sh`; every golden unchanged but for the new `main.txt` |
| **14. After the 0.0.1 pre-release** | Follow-up items of the Later row below. Wave 1, items 1, 2, 3, 4, 6 and 9, built (22 §1 to §5; 03 R202 to R223): the constraint name of a PostgreSQL unique error (R202); a statement timeout, 57014 as `Timeout`, and a cancel request in `postgres-wire`, `PgSession`, `PgCli` and `PgServer` (R203 to R209); `Str.contains` on all five dialects and `map_ok` of an absent value (R210, R211); R188's must-not-compile case, catalogue row and SQL Server page row, and the five-dialect types table (R215 to R218); `verify!` compares defaults and checks through `Canon` (R220 to R223). Wave 2, G1 to G9 of the developer-experience review (22 §6), built (22 §7 to §12; agents F to J, 03 R230 to R279): one-row results `ready_one`, `ready_value` and `returning_one` (R230 to R232); `tx.run!` gives `[Db(Sql.Error)]`, a deliberate API break (R233); raw SQL `Sql.Unchecked.query`, `execute` and `pieces` with bound values and a typed result (R240 to R244); related rows as a nested list in one statement, a correlated JSON-array subquery on all five dialects, and `Sql.group_children` (R250 to R254); the database clock `Sql.now`, `Sql.update_with`, `Postgres.now_tz` and `Def.default_now`, with the SQLite rebuild and DuckDB copy for a clock column and `verify!` reading every clock spelling (R260 to R265); the ASCII case functions on every dialect, `Postgres.ilike` and `like_escaped`, `Clause.all_of`, `Clause.negated` and `Prepared.checked` (R266 to R268); the row-function pattern for reusable pieces, with no fragment type (R269); `Sql.unique_columns` and MySQL's `<t>.PRIMARY` (R270 to R273); the migration tool as `MigrateCli` in the basic-cli package, with `plan`, `check`, `files`, `squash`, `up` and `verify` and a `Migrations.roc` it writes (R274 to R279); `scripts/e2e.sh` builds once and runs each engine in its own job (`E2E_BUILD_ONLY`, `E2E_NO_BUILD`, `E2E_PG_PARTS`). Then the release: the `0.0.1` tag moved to the new commit as a normal release (no longer a pre-release), and roc-postgres-wire's `0.0.1` likewise | Wave 1: `scripts/all_tests.sh` in parts (`PARTS`), the engine suites each item touches (differential on all five engines, `pg_driver.sh`, e2e `exprs!` on all five), revert checks, the budget within §14.3 (passed on the three trees that changed `src/`, 22 §5). Wave 2: the same, passed on each agent's tree (22 §7 to §12: differential on all five engines, must-not-compile cases with controls, revert checks, every budget row within §14.3); left before the tags move: the budget on the merged tree, `scripts/ci_local.sh` and `scripts/bundle_test.sh` (22 N-14.3) |
| **15. The gaps against roc-pg (0.0.2)** | Gaps 1 to 17 of a comparison with a fork of roc-pg, for release 0.0.2 of the package and of roc-postgres-wire (03 R282 to R310; breaks R282, R308). PostgreSQL and shared code first; the other four dialects got stubs only in that pass (R309). The second pass for those dialects and the error change, planned as 0.0.3, are part of 0.0.2 as well (03 R498, the user, 2026-12-03). Three waves of worktrees for PostgreSQL. Wave 1, built and merged (23 §1 to §5; 03 R311 to R349): A, server errors keep their detail, a payload on every `ServerError` class, `Sql.Error.to_str` and `info` (R282 to R284); B, flights through an optional `run_all!` (two or more reads, `atomic()`, savepoint flights), `Step.kind`, `Sql.Unchecked.script`, `Conn.ping!`, the NUL refusal (R285 to R291); C, PostgreSQL session settings, `application_name`, `TimeZone` at login, PgBouncer in transaction mode, a connection URL, `require_password`, `connect_timeout` (R291 to R296); D, `Sql.Numeric` and `Def.numeric` on PostgreSQL (R298, R299). Wave 2, built and merged (23 §8 to §13; 03 R350 to R379): E `ready_single`, raw rows `Sql.Unchecked.rows`, the reply check with `Reply.columns` (R297, R301, R302); G arrays read back and list columns written (R300); H schema-qualified tables `Sql.table_in`, with `LiveTable.schema` and `current` (R304, R366); I named prepared statements `conn.prepare!`, the 26000 retry in one write, `Connection.preset` (R303, R375, R376). Wave 3 (23 §14, §15; 03 R380 to R394): J, built and merged at `39adb5e`, native enum and domain columns `Postgres.native_type` and `native_types`, `Conn.adopt!`, `MigrateCli import` and `adopt` (R305, R306, R380 to R388); K, built and merged at `d88be50`, the API reference `scripts/api_docs.sh` and a Pages workflow on a push to `main` (R307, R390, R391), the guide index `docs/guide/README.md`, links between the guide's sections and a link check (R392, R393). The dialects pass (23 §16 to §23; 03 R395 to R486), merged: L1 and L2 (shared mechanisms, test hooks), Q SQLite, M DuckDB, N MySQL, O SQL Server, J2 the importer on four dialects, S the split of the dialects tests, K2 the docs pass and F the last follow-up (merged at `4e3fd2d`). The error change (24; 03 R487 to R497): E24, the 16 functions give `[Db(Sql.Error)]`, and E24b, `Sql.Error` a plain tag union with `Sql.error_text` (merged at `13c63ff` and `5e0894b`). The compiler pin moved to reify `ca3c36c` (23 F-15c.1) | Each package: `scripts/all_tests.sh` in parts, the engine suites it touches, must-not-compile cases with controls, revert checks, the budget within §14.3 when `src/` changes. After each wave the coordinator runs the suite on the merged tree. Wave 1: passed (23 §5, 2026-12-02: differential PostgreSQL 282, SQLite 3.37.2 and 3.46.1 255, DuckDB 261, MySQL 250, SQL Server 247, schema PostgreSQL 38, SQLite 33, all 0 failed; budget 15.55 s, 69.46 s, 9.38 s, 17.94 s). Wave 2: each package passed its suites and the budget on its branch (23 §12; `dynamic_speed` 62.2 s to 78.08 s); Wave 3: J passed its suites and the budget on its branch (14.85 s, 70.9 s, 12.71 s, 15.51 s); K changed no `src/` file, and its `docs` part passed. The dialects pass and the error change: each package ran its suites on its branch (23 §16 to §23, 24). The full suite on the merged tree on `ca3c36c` (every part of `scripts/all_tests.sh`, the engine suites of all five engines, the e2e apps, `scripts/bundle_test.sh` in three parts, the budget): 59 of 59 steps at `7636179`; at `e198a37` 58 of 59, `pg-e2e-cli` failing once on a PostgreSQL startup race (23 F-15c.2), fixed in `6a99e09` and passing on a rerun; the budget's four rows within the limits on both (23 F-15n.7). The Pages source is set to GitHub Actions (the user's); the first deploy of the reference runs on the push to `main`. Left before the 0.0.2 tags: the user's push, the tags of the package and of roc-postgres-wire, and their release notes |
| **16. One row type per table (0.0.4)** | Design 25, option O4, with the answers of the user (25 §10.1; 03 R501 to R510): `Sql.Table(db, row)`; `Sql.insert`, `insert_many` and `insert_from` take the row; `Sql.insert_new` the row less `id` (the only `*_new` function); `Sql.Into(db, row, new)` from `Table.without(remover)` and `Table.into()`; `Def.insert_type(target)`; the import tool writes an insert type and a target only for a table with a column the database fills (R509). Built (25 §12) | `scripts/all_tests.sh`; the engine suites; must-not-compile cases for each type error of 25 §6 and each 0.0.3 form (25 §7.2); `budget_pair.sh bytes` within 0.5 % (R491) |
| **0.0.6 (next patch): key gaps** | The gaps that `guide/keys.md` found (2026-12-13), scheduled at the user's request. Open design questions go to a design agent first. K1 `insert_new` on a table whose key the app gives (no `identity`) compiles and fails at run time: make it a type error, tied to `identity` (fix first: a typing bug). K2 a per-column SQL type or length in `define()` (e.g. `VARCHAR(36)` for a text key) without a plugin column type. K3 a database default for a given key, such as a generated UUID (`gen_random_uuid()` and each dialect's form, or the reason a dialect has none). K4 generated keys of other storage types: `identity` on `I32`/`I16` keys, a generated `Sql.Uuid` key, and a choice of `AUTOINCREMENT` on SQLite. K5 reading a generated key back on MySQL, which has no `RETURNING` (`LAST_INSERT_ID()` in the same round trip, or a documented refusal). K6 `ON UPDATE` actions, `DEFERRABLE` constraints and named foreign key constraints, with `verify!` and the plan reading them. K7 SQL Server's second cascade path (error 1785) found at build time, in `Sql.config_problems` (the older Later item of 03 R181). K8 text keys longer than 255 characters on MySQL and 450 on SQL Server: a documented way (a prefix index, a hash column) or a refusal with that advice. Issue #1 (built-in plugins for u128), as P1a (a plugin maps a builtin Roc type, `Plugin.dialects`, setup statements in the snapshot and the plan) and P1b (the u128 plugins of the five dialects, `Postgres.uint128`). Built (27, 27-wp2 to 27-wp9; decisions R533 to R549): K1 to K8 and P1a and P1b; G14 stays Later (R546); the engine case of `Postgres.uint128` is skipped until a local image exists (R545) | Each item: must-not-compile cases where it is a type error, golden plans and differential cases on the dialects it touches, e2e on the engines whose DDL changes, the budget within §14.3, `guide/keys.md` updated |
| **Compiler pin 2026-12-16** | The pin moves from reify `2ceefc5` (`nightly-reify-2026-12-08-2ceefc5`) to `874f20a` (`nightly-reify-2026-12-16-874f20a`): `.roc-version` of both packages, every app header, the guide and the READMEs | The gates of `scripts/all_tests.sh` and `scripts/ci_local.sh` on the new compiler, and the budget, as in the entry that moved the pin before |
| **Later** (after 0.0.1) | From Phase 15: the items of 23 §7 marked "05 §15 Later" (N-15.4 to N-15.8, N-15.14, N-15.17, N-15.28 to N-15.30); the second pass for SQLite, DuckDB, MySQL and SQL Server (N-15.3) is done in 0.0.2 (03 R498). From Phase 14 (22): `COLLATE "C"` on PostgreSQL text columns, so that text order is Roc's on any database (03 R281, 22 F-14k.2; needs a migration of existing columns and `verify!` support); G10 no logging, tracing or `EXPLAIN` hook (`Dialect.traced(driver, log!)`); G11 a testing guide and a throwaway-database helper; G12 connection config from the environment (the URL is built, Phase 15, 03 R296); G13 a structured tag for the capacity error (`CapacityExhausted` is matched as text today); G14 the plugins of `external/` in a bundle; ~~G15 typed keys (`Sql.Key(row)`), so that `p.author == c.id` against the wrong table does not compile~~: done (26 §13, 03 R511 to R532); G16 a keyset-pagination recipe; list columns (`T[]`) read back, since no suite reads them and the generic `Decode` handles only `List(U8)` (22 F-14c.3; Phase 15 wave 2 builds it on PostgreSQL, 03 R300); `PgServer`'s cancel after 30 s is not in CI (22 F-14a.2). (`ForeignKey` and `Check` errors now carry their constraint name: Phase 15, 03 R282.) From Phase 14 wave 2 (22 §7 to §13): `Sql.Unchecked.expr`, a raw expression inside a typed lambda (a raw `Ast` node in every dialect compiler and the toy, a translator hook, `Shift`; size L, 03 R245), and a generic `Sql.Unchecked.value(a)` for the package's column types through `Bind.Format` (R243); `ready_value` on `Dynamic` (R232); `returning_one` on `update` and `delete` (R231); a clear compiler message for the review's probe p9 (`.ready().map(..)` in a chain whose lambda captures is refused with the caret on the `filter` lambda; fork side); a fragment type that takes run-time values, which needs a compiler change (a `Query` that carries binds, or binding the captures of a fragment called inside a `Code.Bound` chain; 22 F-14i.4, R269); nested lists: dates, timestamps, UUID, `Dec` and bytes as elements (as the package's text, `Dec` as text, bytes as hex), a list in a list (R251), a nested list over the rows of a group (R250), a refusal of `union` and `intersect` of results with a nested list on PostgreSQL (`json` has no equality; `union_all` works), the `ready_paged` count without the JSON subquery, element decode errors that name the path inside the list (22 F-14h.8), and a look at `dynamic_speed`'s +12.7% bytes from nested lists (22 §9.3); a dynamic clock case in the differential suite (22 §10.2); the module that `MigrateCli` writes imports the package as `sql`, fixed (R274); the unique checks are not inside `tests/e2e/cli.roc` (22 F-14j.2), and that app's build is near or over 600 s under load (22 F-14f.4, F-14h.5, F-14h.7): split into one app per engine (`tests/e2e/cli_lite.roc`, `cli_pg`, `cli_duck`, `cli_my`, `cli_ms`), each within one 600 s job cold: done (23 §27). Not planned unless the user asks: a clock default for a `Postgres.Timestamptz` column (struck, R262). From Phase 9 (16 "Phase 9 migration items"): the tool skips a file for a dialect whose plan is empty (03 R79: such a file is harmless today); SQLite index renames stay a drop and a create. From Phase 8 (15 §6): a statement splitter for `;` inside a line or a body, when triggers enter the schema; generated columns in the plan and the snapshot parser, when the schema has them. From Phase 9 (16 §6): `Sql.from_fn` for table-valued functions (`Source.Ext`), when a real need appears (03 R66); ~~a plan that writes plugin setup statements (03 R62)~~: done in 0.0.6 (03 R543). From Phase 10 (17 §6): the plan writes `CREATE INDEX CONCURRENTLY` in a `-- reify: no-transaction` section, optional per index (03 R83); a Unix-socket transport for `PgCli` (basic-cli's `UnixSocket`, 03 R91); a statement cache and the removal of the busy-guard probe, when a platform gives a per-connection state cell (03 R80, R90; a platform request); SCRAM channel binding, when a platform has TLS. From the Phase 10 follow-up (17 §10b.6): a SQLite race where two runners interleave sections (the PostgreSQL one is built, 17 F-10b.6); a pool of PostgreSQL sessions for basic-webserver, when a platform gives a lease or a state cell (03 R93). From Phase 12: a T-SQL type for `DATETIMEOFFSET`; a DuckDB plan that copies a referenced table with its referencing tables (03 R149). From Phase 12.4: a SQL Server check in `Sql.config_problems` for a second path of foreign key actions, error 1785 (03 R181). Drivers for MySQL, SQL Server and DuckDB are out of scope, not Later (03 R128, R154) | Each with its own golden plans and e2e step |

The order differs from 01 §10 in three places: joins, aggregates, subqueries and CTEs move to Phase 2 (02 M9); null lowering moves into Phase 1, because it is part of rendering; the build budget is in Phase 0 and rechecked at Phases 2 and 6.

Waiting for the user's go-ahead (not scheduled):

| Item | Ready to go | After the go-ahead |
| --- | --- | --- |
| Filing F10 (18 F-11.8, a compiler `SIGSEGV` on two type errors) with the fork (§16) | Not ready: a smaller repro comes first. Making it is local work and needs no go-ahead; it is not a release blocker | File it |
| A platform request: basic-webserver answers 500 and goes on after a handler crash (03 R105, optional) | 18 F-11.2 shows the process ends | Remove the supervisor rule from the docs |
| A platform release with a pool, a lease or a per-connection state cell for basic-webserver PostgreSQL sessions (03 R80, R90, R93; filed as basic-webserver #274) | 17 F-10b.2 says why a pool cannot be built today | A pool in `PgServer`, no busy-guard probe, a statement cache (Later) |
| A platform request: TLS in `Tcp` for basic-cli and basic-webserver (03 R91) | | The TLS driver work, then SCRAM channel binding |
| A platform release with a random module for basic-webserver (03 R97, optional; already requested as basic-webserver #198) | | The nonce from it, no `/dev/urandom` |
| Publishing the release: the tag, the GitHub release, the bundle URLs (Phase 11 part B) | Phase 11 part A and Phase 12 (03 R125) | The bundle test against the published URLs |

Platform requests filed on 2026-11-25 with the user's go-ahead: the transaction state, 03 R33 (basic-cli [#560](https://github.com/roc-lang/basic-cli/issues/560), basic-webserver [#272](https://github.com/roc-lang/basic-webserver/issues/272)); a pooled-connection lease, 03 R50 (basic-webserver [#273](https://github.com/roc-lang/basic-webserver/issues/273)). The driver work starts when a platform release has them (Phase 11 or later). Filed later with the user's go-ahead (03, "Requests and issues filed later"): basic-webserver [#274](https://github.com/roc-lang/basic-webserver/issues/274) (a pool with per-connection state, 03 R80, R90, R93); F8 as Karakatiza666/roc#13 and F9 as Karakatiza666/roc#12 (§16). The `pgvector/pgvector:pg15` image was pulled with the user's go-ahead, and the pgvector cases ran (18 F-11.7).

### 15.1 Phase 11 part A: what is left

The next agent builds these. A row is done when its text is in the user docs and, for a row with a snippet, the snippet is checked by a test.

**Snippet rule.** Every Roc snippet in the user docs is a whole `.roc` file under `docs/guide/snippets/` (or is cut from one by markers). A script in `scripts/all_tests.sh` runs `roc check` on each file, and a second check fails when the text in the docs differs from the file. A snippet that must not compile goes to `tests/must-not-compile/` and the docs quote its message. SQL text in the docs comes from the golden files.

**Place.** `README.md` keeps the setup and a map; topic pages go under `docs/guide/` (setup, queries, writes, transactions, migrations, plugins, PostgreSQL driver, basic-webserver, errors).

Docs checklist (DOC1 to DOC29, ERR1 to ERR4):

| # | Topic | What the docs say | Source | Snippet |
| --- | --- | --- | --- | --- |
| DOC1 | basic-webserver | A Roc `crash` in a handler ends the whole process; run it under a supervisor (systemd `Restart=always`, a container restart policy); return errors as values | 03 R105, 18 F-11.2 | No |
| DOC2 | basic-webserver | Set `max_handlers` above the number of concurrent `Conn`s that should get HTTP 503 instead of waiting in the queue (default 32) | 18 F-11.2, §6 | Yes (`serve_pg.roc` config) |
| DOC3 | basic-webserver | Make the `Conn` in the handler, once per request; let it go at the end; never keep it in the context, a list or another long-lived value. A `Conn` in the context compiles: this is a rule of the docs, not of the types | 03 R93, 18 F-11.2 | Yes |
| DOC4 | basic-webserver | At most 64 open streams per process for all `Tcp` use; the 65th `acquire!` is `Connection(..CapacityExhausted)`; answer it with HTTP 503 | 03 R96 | Yes |
| DOC5 | basic-webserver | The SCRAM nonce comes from `/dev/urandom`; a host without it fails closed | 03 R97 | No |
| DOC6 | PostgreSQL driver | After any `Connection` error from `read!` or `write!` the session is out of step: let that `Conn` go | 03 R102 | No |
| DOC7 | PostgreSQL driver | No TLS, full text: plain text on the wire; SCRAM does not protect the session; same host, private network or a local TLS tunnel on `127.0.0.1`; TLS-only hosted services refuse it (README section exists since 10b; the full text now) | 03 R91 | No |
| DOC8 | PostgreSQL driver | Login methods: `allow` defaults to `[Scram]`; `md5` and cleartext are opt-in; use `scram-sha-256` in `pg_hba.conf` | 03 R92, R98 | Yes |
| DOC9 | PostgreSQL driver | SCRAM without SASLprep: use an ASCII password, or Unicode text that SASLprep does not change | 03 R85 | No |
| DOC10 | PostgreSQL driver | No cancel and no driver statement timeout: use the server's `statement_timeout` (for example `ALTER ROLE .. SET statement_timeout`) | 05 §11, §15 | No |
| DOC11 | PostgreSQL driver | The busy-guard probe: an unpinned statement sends a Sync first (about 50 µs on localhost) | 03 R80 | No |
| DOC12 | PostgreSQL driver | A PostgreSQL `Driver` must give `sleep!`; without it the runner lock polls with no wait | 03 R82 | Yes (a third-party driver record) |
| DOC13 | Types | `Postgres.Timestamptz` `==` and the orders compare the instant; two values can be `==` with a different `to_str`; compare `offset_minutes` when the offset matters; `from_str` needs an offset | 03 R95, R100 | Yes |
| DOC14 | Types | SQLite dates compare the package's fixed-width text; values written in another form (`CURRENT_TIMESTAMP`) compare wrongly | 03 R23 | No |
| DOC15 | Transactions | Do not capture the outer `Conn` in a transaction body; what a captured `Conn` does on each platform (`Busy(InTransaction)` on PostgreSQL; not refused yet on basic-cli and basic-webserver SQLite) | 03 Q5, R33 | Yes |
| DOC16 | Transactions | A body that goes on after a failed statement: a dialect difference (PostgreSQL reports a rolled-back `COMMIT`, `Db(RolledBack)`); `savepoint!` is the portable way | 03 R42, R43, 14 F-7.9 | Yes |
| DOC17 | Transactions | On a retry the body runs again: effects other than database work repeat; `tx.attempt()` shows the attempt | 14 F-7.4 | Yes |
| DOC18 | Plugins | When the config has a plugin with transforms, list `Sql.shape(..)` of every table of the schema list in `config_with` (camelCase too) | 03 R61, R103 | Yes |
| DOC19 | Plugins | Keep the schema list in a module that the query program and the CI snapshot test import, so the capability-lie and missing-shape checks run for each database type in use | 03 R104 | Yes |
| DOC20 | Plugins | Plugin setup DDL (`Sql.setup({})`) is not in the snapshot or the plan: put the same statements at the top of the first migration file, or of the file that adds the plugin | 03 R62 | Yes |
| DOC21 | Plugins | Transforms never conflict; they run in list order | 05 §7.6 | No |
| DOC22 | Plugins | `on_connect` reaches one pooled connection only on basic-webserver | 03 R16, 05 §11 | No |
| DOC23 | Plugins | `Sql.config_problems` and `Sql.conflicts`: check a config from a tool or a test | 03 R106 | Yes |
| DOC24 | Migrations | The CI snapshot check is an `expect` run by a CI test, part of the app setup; the CI step accepts kept drift (`pending_drops`) and fails on other drift | 03 Q4, R76 | Yes |
| DOC25 | Migrations | SQLite migrations for a basic-webserver app: run the basic-cli tool's `up` before the server starts (README since Phase 9; carry into the guide) | 03 R50 | Yes (shell) |
| DOC26 | Migrations | Write a `-- reify: no-transaction` section by hand: `DROP INDEX CONCURRENTLY IF EXISTS` then `CREATE INDEX CONCURRENTLY`; each statement safe to run twice; on SQLite two runners can both run it | 03 R83 | Yes (SQL) |
| DOC27 | Queries | Shared bases: write the base inside each chain, or use a generic helper; a top-level base puts the translator in the binary (F7) | 05 §14.2, §16 F7 | Yes |
| DOC28 | Queries | No function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes a plain run-time argument outside a lambda; a run-time value is a capture | 05 §10.3 | Yes |
| DOC29 | Bundles | How an app imports the package, `postgres-wire/` and the adapters from bundle URLs (written in part A against the local bundles; URLs filled in part B) | 03 R68, R89, R99 | Yes |
| ERR1 | Error catalogue | One row per compile-time error of §10.2, with the message text and the fix; each row has a must-not-compile case (§2.3) | 05 §2.3, §10.2 | Yes (must-not-compile) |
| ERR2 | Error catalogue | The R61 and R67 messages of §4.1, and the plugin conflict messages of §7.6 | 03 R61, R67, 18 §6 | Yes (must-not-compile) |
| ERR3 | Error catalogue | Method-gate capability errors (`has an incompatible type`, no hint) and a forgotten `Sql.null` (`does not have a method named parser_for`) | 05 §4.5, §10.2 | Yes (must-not-compile) |
| ERR4 | Error catalogue | The run-time errors of §10.1 (`Server` classes, `Decode`, `Bind`, `Connection` with `CapacityExhausted`, `Busy`, `RolledBack`, `Migration`): when each comes and what to do | 05 §10.1 | No |

Size: 29 docs rows (DOC1 to DOC29) and 4 error-catalogue rows (ERR1 to ERR4), 33 in all.

Rows from Phase 12.4 (03 R179 to R185), done in 12.5 with DOC30, DOC32 and the error catalogue (19 §8.1). Status checked against `docs/guide/` by the design agent (03 R190):

| # | Topic | What the docs say | Source | Snippet | Status |
| --- | --- | --- | --- | --- | --- |
| DOC30a | Dialects | `repeated_upsert_key` describes `DO UPDATE` only; `max_rows` (absent: no limit) caps the rows of one statement of captured rows | 03 R184, R185 | No | Done: `dialects.md` (`Adapter` table) |
| DOC32a | SQL Server | A captured upsert (`MERGE`) refuses a `?:` field or a default cell, and a `RETURNING` that reads a captured value: give every field, return columns of the row | 03 R179 | Yes (must-not-compile: `mssql_upsert_optional`) | Done: `mssql.md`, `errors.md` (`mssql_upsert_optional`, `mssql_returning_capture`) |
| DOC32b | SQL Server | A unique key holds one `NULL`; a second, or an upsert with two `NULL` keys, is 2627 with nothing kept | 03 R180 | No | Done: `mssql.md`, `errors.md` |
| DOC32c | SQL Server | A second path of foreign key actions, or an action on a self-reference, is 1785 when the DDL runs; use `Restrict` on one key | 03 R181 | No | Done: `mssql.md`, `errors.md` |
| DOC32d | SQL Server | A limit of 0 is 10744: check a page size of at least 1 | 03 R183 | No | Done: `mssql.md`, `errors.md` |
| DOC32e | SQL Server | `on_conflict_ignore` with a key repeated in one statement is 2627 with nothing kept (PostgreSQL keeps the first row) | 03 R185 | No | Done: `mssql.md`, `errors.md` |
| DOC32f | SQL Server | Captured rows go 1,000 to a statement (R184); a rendered insert of more than 1,000 literal rows is 10738. If R184's gate fails: captured rows of one or two columns above 1,000 are 10738 too | 03 R184 | No | Done: `mssql.md`, `errors.md` (the gate passed: 10738 for literal rows only) |
| ERR5 | Error catalogue | The SQL Server texts 2627 (repeated key, one `NULL` in a unique key, a repeated key in `on_conflict_ignore`), 8672, 1785, 10744, 2628, and 10738 if R184's gate fails | 03 R180, R181, R183 to R185 | No | Done: `errors.md`, run-time table |

Rows from 19 §8.1, done in 12.5 (status checked against `docs/guide/`, 03 R190):

| # | Topic | What the docs say | Source | Snippet | Status |
| --- | --- | --- | --- | --- | --- |
| DOC30 | Dialects | How a third-party dialect fills `Spec`, `Adapter` and `Migrations`; the five changes of 19 §3.6; `Dialect.Catalog.from`, `Dialect.LockPoll.from` and the `cell_*` helpers; `alter_column`; `history_table`; `DropIndex.table` and `DropConstraint.kind`; what `error_aborts` costs and the `SELECT 1 AS "alive"` it needs; `repeated_upsert_key` and its three values; a driver gives engine errors as `Server` | 03 R141, R142, R144, R146, R155, R156, R160, R168 | Yes (the toy, quoted from `external/src/Toy.roc`) | Done: `dialects.md` |
| DOC31 | MySQL | `Sql.create`, not `Sql.schema_text`; no `RETURNING`; `.on_duplicate_key` on any unique key; DDL not transactional, one statement per section, what to do after a failed section; binary text; a long key value is an error; the index of each foreign key, a second index of your own, 1061; a renamed constraint is a section you write | 03 R117, R151, R156, R158 | No | Done: `mysql.md` |
| DOC32 | SQL Server | `Sql.create`, not `Sql.schema_text`; trailing spaces (G17); order above U+FFFF; `OUTPUT` and triggers; no read-only transactions; `Dec` range; identity through sequences | 03 R121, R129, R151; 19 G17, G27, §2.5 | No | Done: the 334 rows in `mssql.md` and `errors.md` (03 R190). The `Dec` range is in `types.md` (03 R189); the other items are in `mssql.md` |
| DOC33 | DuckDB | One writer process; no savepoints; foreign keys without actions; `Unique({ constraint })` is `""`; the copy of a table and the referenced table that cannot be copied; a repeated upsert key fails, captured rows `Unsupported` first; a captured upsert and `on_conflict_ignore` with `returning` one row per step; a change of a referenced table written by hand; `Sql.create` | 03 R132, R136, R137, R147, R149, R150, R151, R169 | No | Done: `duckdb.md` |
| DOC34 | Drivers | No platform driver for the three engines; supply a `Dialect.Driver`, or use `to_sql()` | 03 R128 | Yes (`engines.roc`, also built from the bundle) | Done: `dialects.md` |
| DOC35 | Error catalogue | The must-not-compile messages of each new dialect (ERR1 to ERR3 extended) | 19 §7 | Yes (must-not-compile) | Done: `errors.md` has all 17 cases of `tests/must-not-compile/` named `duckdb_*`, `mysql_*`, `mssql_*` |

Bundles (after the docs and the catalogue):

| # | Item | Source | Done when |
| --- | --- | --- | --- |
| B1 | The bundle build: the package (`src/`), `postgres-wire/`, `adapters/postgres/`, `adapters/basic-cli/`, `adapters/basic-webserver/`, each a bundle; a header that names `"../postgres/main.roc"` or another relative path gets the bundle URL instead | 03 R89, R99 | A script builds every bundle under `.tmp/`, and no bundle header has a relative path |
| B2 | The local bundle test: the bundles served from a local path or a local HTTP server; `external/` (its tests and engine cases), `postgres-wire/` tests, and small `PgCli` and `PgServer` apps import them | 03 R68, R89, R99 | It passes in `scripts/ci_local.sh` |
| B3 | Part B: the `0.0.1` tag, the GitHub release, the published URLs, B2 against them | 05 §15 | Waits for the user's go-ahead |

---

## 16. Proposed fork changes

The design works without any of them; each row says what happens without it.

| # | Change | Benefit | Without it |
| --- | --- | --- | --- |
| **F1** | `code.refuse_or(at, reason, fallback)`: a refusal while the compiler runs the translator, `fallback` when the program runs it. Equivalent: a public way to ask which regime runs | Removes the one run-time crash (§10.3). **Proposed, per 03 U4** | A chain that runs at run time crashes on an unsupported clause. The API rule of §10.3 keeps users out of that case |
| **F2** | A node index on `Code.Tree` | The translator uses `to_tree` and still refuses at the exact node | The translator walks `row.nodes`; until then the prototype's caret is the lambda's first node (§10.2) |
| **F3** | Allow a capture of a name bound by a `match` pattern in a pure function | `Ok(n) => q.filter(users.clause(\|u\| u.x == n))` works inline | A helper function is needed **[01 §3.2]** |
| **F4** | A type id on `Code.Ty.Named` | Plugins can map `:=` types by identity | Plugin types must be opaque `::` types |
| **F5** | Build time of optimised builds: a node budget for SpecConstr's expansion of static-data candidates, a call-site-aware LLVM inline policy, and the LIR pass that is superlinear in procedure size **[04 §7.3]**. The newer upstream regression is filed as roc-lang/roc#13234 **[04 §10]** | Removes the need for `Box` and the one-function call path | The package workarounds of §4.6, §4.7 and §14 |
| **F6** (new) | `roc run` of a program with a `cannot bind this captured value` error in a closure factory segfaults the compiler in monotype lowering; `roc check` reports the error correctly | A clean error | Harmless: the program has a compile error anyway **[verified: g1_factory.roc, out_factory.txt]** |
| **F7** (new) | Report why a top-level builder value used as the receiver of a bound chain makes that chain's translator part of the run-time program (§14.2) | Lets users name a shared base query | The docs tell users to write the base inside each chain or use a generic helper that is inlined at compile time **[verified: bt/v4 shape tests; cause unverified]** |
| **F8** (new, 15 F-8.10) | A query whose dialect is a type variable inside a module crashes the compiler: "discovery-only specialization reached at compile time" | Generic data queries in a module | Per-dialect query records in top-level constants. Filed as Karakatiza666/roc#13 (03, "Requests and issues filed later") |
| **F9** (new, 16 F-9.1) | A function whose argument type holds `Dialect.Cell` (a closed tag union with `Null`), stored in a field of `Dialect.Plugin`, makes `roc check` report a false error in an unrelated module: `==` "compares values whose type never resolved" (`src/Schema.roc:194`). The cause, from a 10-line repro with no package and no platform (17 F-10b.9): a function parameter whose argument type is a tag union (`([A] -> Str)`) makes an unrelated `[None]` in the same function unresolved, at a later `==` | Plain functions in plugin records | The nominal `Dialect.RowTransform`, which stays the public form (03 R63). Filed as Karakatiza666/roc#12 (03, "Requests and issues filed later") |
| **F10** (candidate, 18 F-11.8) | `roc check` crashes (`SIGSEGV` in `post-check boxy_lowering`) instead of reporting two type errors: a one-field record `{ owner }` (read as a block) and a config record with no `allow` field, seen while `examples/e2e/serve_pg.roc` was written | Type errors reported, not a crash | Harmless once the errors are fixed. Not filed: a smaller repro comes first (not reduced yet), then filing needs the user's go-ahead |

---

## 17. Resolved inconsistencies

Contradictions found while merging 00 to 04, and how this document settles them.

| # | Where | Inconsistency | Resolution |
| --- | --- | --- | --- |
| R1 | 01 §4.2 against 04 §6 | 01 renders at run time "so one statement can serve two dialects"; 04 renders at compile time | Compile time, for the one dialect of the type (§4.1). A portable query is a generic function, rendered once per dialect at compile time (§3.11) |
| R2 | 04 §6 prototype against goal 3 | `Box({ pg, lite, read })` hard-codes two dialects | The dialect comes from the type through a `where` method (§4.1) |
| R3 | 02 B1 against R1 | B1 put plugins in a `Db(db)` value; a value cannot carry a query across dialects when the query captures (§4.1 table) | Plugins and the dialect live in the config returned by the dialect type; conflicts are still checked in a top-level constant |
| R4 | 01 §5.6, 02 U6, 03 U6 | 01 forbids transforms that add run-time values; 03 allows them "appended after the statement's slots"; with dense numbering, placeholders follow the text | Extras are named; the *inputs* are appended, the placeholders follow first use (§7.5) |
| R5 | 02 U8 ("a compile error for using the outer connection") against Roc's semantics | Roc has no linear types; a closure can capture the outer `Conn` | The `Tx` type catches nesting and misuse of transaction-only functions; capture of the outer connection is a run-time `Busy(InTransaction)` (§6.3) |
| R6 | 02 Feature 7 against 03 U5 | Hand-written migration values against roc-reify-surrealdb's snapshot and files | Snapshot and files (§9); 02's engine facts and rebuild procedure are kept |
| R7 | 02 Feature 7 "`in_sync` constant stops the build" against roc-reify-surrealdb's `expect` | Two ways to check | `expect` by default, the constant as an opt-in (§9.2) |
| R8 | 02 §2.5 table against 03 U7 | The table's last row says "any comparison used as a value: the null-safe form", the first row "`a = b`"; neither covers `CASE` tests or `OR` under `NOT` | One polarity pass with Pos, Neg and Exact (§5.4), tested on the engines |
| R9 | 01 §3.4 maps `//` and `%`; 02 N6 says not to | Division by zero differs | Refused until a differential test covers it (§8.5) |
| R10 | 01 §1.2 PostgreSQL floor 13; 03 U2 | | 15 |
| R11 | 01 §6.5 `Try(b, [NoMatch])` | Does not decode | `Try(b, [Null])` (02 B2) |
| R12 | 01 §3.3 three states; 02 M2 five | | Five plus write states (§4.3) |
| R13 | 01 §5.3 drops camelCase | 02 proved it works as a transform | Kept as a transform (§7.8) |
| R14 | 02 Feature 9 `by_name = \|dir\| joined.order(.., dir)` | A plain run-time argument outside the lambda makes the chain run at run time, with the translator in the binary (§14.2). 02 did not notice because the output was right | `order` takes only the lambda; the direction is a run-time argument of `Dynamic.order` |
| R15 | 02 Feature 9 `joined = db.from(users).left_join(..)` as a top-level base | The same consequence (§14.2) | The base is written inline in each chain, or a future fork fix (F7) |
| R16 | 01 §4.2 "a per-connection statement cache is the fallback"; 02 N4 removes it | | No cache: static text is built at compile time, dynamic rendering is cheap |
| R17 | 01 §2.4 `Schema.of` gives tables their plugins; 02 `Db.of` | Two places for plugins | One: the dialect type's config (§3.1) |
| R18 | 04 §6 "the payload is the SQL text, the slot plan and the read decoder" | A `ready_paged()` or multi-shape insert needs several statements | `steps : List(Step)` (§4.6) |
| R19 | 00 §4.6 slot marks "for joining statements" | Marks were for composing finished statements; this design composes before `ready()` | Marks are used only inside one rendering, before placeholders are numbered (§4.6) |
| R20 | 02 §2.2 marker on "a required column" against tables with none | | Refused, as 02 proposed; listed as unverified (§4.4) |

---

## 18. Open questions for the user

| # | Question | Recommendation |
| --- | --- | --- |
| Q1 | **Accept the type-directed dialect** (`Sql.Db(d, caps)` with a nominal dialect type) in place of 02's `Db(db)` value? It costs one nominal type and one config constant per application, and buys dialect-generic queries rendered at compile time | **Yes.** It is the only verified shape in which a capturing query can be shared across dialects, and it removes the `Db` value from every chain |
| Q2 | **Dynamic queries cost a fixed 20 s or so in every optimised build that uses them** (the run-time renderer, §14.2). Accept, or make dynamic statements a separate package module that only apps using them compile? | **Accept for now**, keep the run-time pipeline in one function, and track it in the budget. Revisit if the renderer grows |
| Q3 | Shared joined bases for dynamic clauses must be written inline in each chain (R15). Accept the repetition until F7 is understood? | **Yes**, and investigate F7 in Phase 6 |
| Q4 | The snapshot check: `expect` (CI) by default, or a constant that stops every build? | **`expect` by default**, as roc-reify-surrealdb |
| Q5 | `Tx` cannot stop a body from capturing the outer `Conn`. Accept a run-time `Busy(InTransaction)` for that case? | **Yes** |
| Q6 | Extras by name, with plugins wrapping the names in typed functions (`Tenancy.scoped(conn, id)`)? | **Yes**. A fully typed alternative would put the extras in the `db` type and was not explored |
| Q7 | A page total as a second statement (`ready_paged`) rather than `COUNT(*) OVER ()`, which returns no total for an empty page? | **Two statements** |
| Q8 | One snapshot per dialect for an app that targets both PostgreSQL and SQLite? | **Yes**: the DDL differs, and each file names its dialect in the header |

---


## 19. What remains unverified, and probes that failed

### 19.1 Failed or negative probes of this document

| Probe | Outcome |
| --- | --- |
| `g1_db_param_capture.roc` | A dialect passed as a value cannot be shared by a capturing query: `cannot bind this captured value`. Expected; it rules out 02's `Db` value for portable queries |
| `g1_factory.roc` | Refused the same way, and `roc run` then segfaults the compiler (F6) |
| `g1_fragment_capture.roc` | A query fragment that captures its parameter is refused |
| `bt/v2`, `bt/v3` dynamic builds | 183 s and 221 s at 100 queries; the hoisted variant over 300 s (stopped). The cause was not the clause payload (§14.2) |
| `bt/v4` with a top-level `joined` base or a `joined({})` function | The translator stays in the binary (788,000 IR instructions at 4 queries) |
| `bt/v4` at 400 dynamic queries | 281 s, within the 300 s stop but over the 150 s limit; fixed in v6 |
| `bt/v5` (one large `step` function) | No change in IR size; not pursued |
| `bt/v6/dynl_100.roc` (one-call consumer) | No change in build time |
| `g6_nulls.roc`, first two attempts | `expect` is a reserved word; a generic helper `fq = \|f\| ..filter(f)` is refused (`cannot reify this function`); `r.?a == m` with a captured `Try(I64, [Null])` is a type mismatch. All three fixed; the second and third shaped §5.4 |
| `g1_refuse_generic.roc` caret | The refusal points at the lambda's first node, not the refused call (F2) |

### 19.2 Unverified, by section

| Section | Claim |
| --- | --- |
| §3.10 | `ready_paged()`: not built |
| §4.1 | A program with queries and no schema list: the capability-lie and missing-shape checks do not run there (03 R104) |
| §4.2 | Renames through the config. Rules 1 to 4 run only for the insert types that `insert_type` gives (03 R507); an `insert_new` of a table with no definition clause is not checked |
| §4.4 | Refusing an outer join of a table with no required column; refusing nested `Try` |
| §5.2 | `Keyword`, `Source.Ext`, `Ddl.Ext`, typed locks, `materialized`: not in the prototype |
| §5.6 | Alias renumbering of nested statements: not built |
| §6.2 | `then` and `all` with `pre` inputs: not built in this prototype (roc-reify-surrealdb's equivalent exists) |
| §6.3 | Built (14, 17). The busy guard refuses only in the PostgreSQL driver and the test transports; basic-cli and basic-webserver SQLite wait for the platforms (03 R33) |
| §7.3 | Built and run in Phase 9 (16); the missing-shape and capability-lie checks in Phase 11 (18 F-11.5). Not built: `Sql.from_fn` (Later, 03 R66) |
| §8 | Decoding of plugin types; PostgreSQL `numeric` as `F64`; every row not marked as tested in 02 |
| §9 | Built and run in Phases 8, 10 and 10b (15, 17). Untested: the pragma window against a concurrent writer; two SQLite runners that interleave sections (Later; the PostgreSQL case is built, 17 F-10b.6) |
| §11 | PostgreSQL's parameter limit at the protocol level; TLS (none, 03 R91). `PgServer`: the stream check (03 R101), the two-handler check and reads above 8 MiB (03 R102) run in Phase 11 (18 F-11.1 to F-11.3); a handler crash is not covered, it ends the process (03 R105) |
| §14.2 | Reading the dialect config from the type inside run-time `rendered` (v6 hard-codes PostgreSQL); that stored functions, rather than something else in the stored config, caused the growth |
| §14 | The budget numbers were taken on a loaded shared machine (load 4 to 7 on 24 cores); treat single points as ±30% (04 §9) |
| Real pgvector | Run on PostgreSQL 15.20 with the extension (`pgvector/pgvector:pg15`): two engine cases, local and CI (18 F-11.7). Other pgvector versions not run |
| PostgreSQL versions | Only 15.18 was run |

---

## Appendix A. Probe index (`.tmp/proto-v2/`)

Run a probe with `./run.sh <check|run> file.roc [args]` (capped scope, own cache, no `/tmp`). The prototype library is `Sb.roc` (translator, renderer, `finished`, null lowering, plan), `Ast.roc`, `Bf.roc` (bind format), `Rd2.roc` (row format), `Fx.roc` (fixture tables), `Dl.roc`, `Dl2.roc` (dialect types), `Duck.roc` (third-party dialect), `Tenancy.roc` (plugin).

| Probe | Shows | Result |
| --- | --- | --- |
| `g12.roc` | The 04 SB check program on the new payload (one dialect's text and a plan) | Runs; `out_g12.txt` |
| `g1_dialects.roc` | One statement per dialect; a third-party dialect; a generic query at three dialects | Runs; `out_g1.txt` |
| `g1_refuse_generic.roc` | A refusal inside a generic query | Compile error at the use |
| `g1_generic_unused.roc` | A generic query no use fixes | Never translated; no error |
| `g1_db_param_capture.roc`, `g1_db_param_nocapture.roc`, `g1_db_param_nocapture_refuse.roc`, `g1_factory.roc`, `g1_fragment_capture.roc` | The value-based alternatives | See §4.1; `out_g1_variants.txt`, `out_factory.txt` |
| `g4_tenant.roc`, `g4_transform_crash.roc` | Extras from a transform; when transforms run | `out_g4.txt`, `out_g4_crash.txt` |
| `g6_nulls.roc`, `g6_exec.py`, `g6_seed.sql` | Null lowering against plain Roc on PostgreSQL 15.18, SQLite 3.46.1 and 3.37.2 | `out_g6.txt` |
| `dyn8.roc`; `bt/v3/dyn_8.roc`, `bt/v4/dyn_8.roc`, `bt/v5/dyni_8.roc` | Dynamic statements, four implementations, same output | `out_dyn8_v2.txt` … `out_dyn8_v5.txt` |
| `bt/gen_dyn.py`, `bt/gen_dyn4.py` | Dynamic budget programs (`SHAPE=k` for one shape, `INLINE=1` for inline bases) | |
| `bt/m.sh`, `bt/ir.sh`, `bt/ir_dbg.sh`, `bt/irnames.py` | One capped cold build with `--timings`; pre-optimisation IR sizes, by source name | `bt/results.txt`, `bt/logs/`, IR files deleted after measuring; per-name summaries kept in `bt/ird_*.txt` |
| `bt/sb_orig/` | 04's SB library, unchanged, for the dynamic baseline | |
| `bt/v2/` … `bt/v6/` | The library variants of §14.2; `bt/v6` is the one the design adopts | |
| `bt/v2/sb_400.roc` | Static budget program | `bt/results.txt`, `sb_v2_400` |
| `out_g6_mutant.txt` | The g6 cases with every null-safe form replaced by `=` | 52 of 69 differ |

