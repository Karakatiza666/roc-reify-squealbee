# Detail pass: roc-reify-sql-builder

Status: stress test of [`01-design-draft.md`](01-design-draft.md). Date: 2026-11-19.
Compiler: `nightly-reify-2026-11-15-ee91030` (fork commit `ee91030491d78fa5367d82222cb4c2fe0781c5cb`).
Engines: PostgreSQL 15.18 and SQLite 3.46.1, plus real SQLite libraries 3.11.0, 3.22.0, 3.31.1, 3.37.2 and 3.45.1 for the version table.

## 0. Result in one page

**The core architecture survives, but the draft cannot be built as written.** Lambda clauses, `Clause` values, the AST inside `Prepared`, run-time rendering and capability records all held up in a 1,300-line prototype. Four parts of the draft fail and have replacements in this document:

| # | What fails in the draft | Why | Replacement |
| --- | --- | --- | --- |
| B1 | `schema.table("x").identity(..)` as the table handle | Reading that value inside a clause is a compile error, `cannot reify a code value` | A name-only handle, a separate definition constant, and plugins held by a `Db(db)` value |
| B2 | `Try(b, [NoMatch])` for outer joins | The compiler derives a parser only for `Try(a, [Null])` | `Try(b, [Null])`, plus `Sql.null` and `Sql.max_of` for values that would otherwise carry other error tags |
| B3 | `.with_query(q, \|cte\| ..)` | A lambda that receives a builder is refused | Nested chains as arguments, declared CTE handles, and `table.rows()` for correlated subqueries |
| B4 | `Lowering : { args : List(Ast.Expr), .. }` as the plugin interface | FTS5 needs a whole-row reference that carries both alias and table name | `Expr.RowRef`, table-valued sources, and DDL and connection hooks |

New risk found: **optimised builds grow about four times for each doubling of queries** whose arguments are run-time values: 24 s at 100 queries, 85 to 100 s at 200, and over the 280 s limit at 400. `roc check` and dev builds stay fast. The cause is not isolated ([§4.3](#43-compile-time-and-run-time-cost)).

The ordered change list is in [§5](#5-required-changes-to-the-draft), the verdict in [§6](#6-verdict-on-the-architecture), and the decisions needed from you in [§7](#7-decisions-needed).

## 1. How to read this document

### 1.1 Evidence labels

Every claim carries one of these. Probe paths are relative to `.tmp/proto-detail/`.

| Label | Meaning |
| --- | --- |
| **[gen: path]** | The prototype translator **generated** this SQL from a Roc lambda, and the SQL ran on both engines with matching rows (`exec.py`) |
| **[run: path]** | A probe compiled and ran on the pinned compiler, or hand-written SQL ran on the engines named. For SQL this proves the engine's behaviour, **not** that a translator generates it |
| **[types: path]** | Passes or fails `roc check` against the signature stub `surface2/Api.roc`. Types are proven, behaviour is not |
| **[src: file:line]** | Read in source at the pin |
| **[unverified]** | Nothing tested it. It comes from my knowledge or is a proposal |

A bare **[run]** refers to the nearest probe named before it in the same section.

### 1.2 What the prototype does and does not build

`Sb.roc` is a working translator and renderer for reads. **It does not render writes** apart from `delete_where`. The SQL shown for inserts, updates, upserts, locks, `DISTINCT ON`, `LATERAL`, `USING`, named windows, JSON operators and DDL is hand-written and labelled **[run]**. For those features the design is proven in pieces: the translator positions (`x4_binds_positions.roc`), the types (`surface2/`) and the engine behaviour (`facts/`), but not end to end.

### 1.3 Notation

Examples use the names this document recommends: `db.from(users)` rather than the draft's `Sql.from(users)`. The prototype spells the module `Sb` and the fixture `Fx`.

---

## 2. Cross-cutting redesign

Twelve features depend on these six decisions, so they come first.

### 2.1 Handle, definition and database value

A clause can only read top-level values that hold no `Code`. The draft's table value holds lambdas, so this fails:

```text
── cannot reify a code value
```

**[run: x1_table_chain_in_lambda.roc]**, and the fork documents the rule **[src: docs/langref/reifying.md:888]**. Any `PrimId` or `Code.ty_of` value stored in the handle has the same problem. Correlated subqueries, which must name a table inside a lambda, therefore cannot work with the draft's handle.

**Decision.** Split the one value into three.

```roc
## 1. Plugins and the dialect live here. A statement starts from this value.
db : Sql.Db(Pg)
db = Sql.Db.of([Pgvector.plugin])

## 2. The handle holds only a name, so a clause can read it.
users : Sql.Table(Pg, User, NewUser)
users = Sql.Table.handle("users")

## 3. The definition may hold lambdas. DDL and checks read it. Queries never do.
users_def : Sql.TableDef(Pg, User, NewUser)
users_def = users.define().identity(|u| u.id).primary_key(|u| u.id).default(|u| u.active, Bool.True)
```

Evidence: **[run: s1_schema.roc]** runs a handle inside a clause while a definition holds lambdas, **[types: surface2/use_ok.roc]** checks the surface, and **[run: x1b_plain_table_in_lambda.roc]** shows the name-only handle in a lambda. A `Db` holding `PrimId`s works as the receiver of a capturing chain **[run: p12_plugins.roc]**.

The draft rejected `.define()` as "a separate step that can drift" (§2.5). The drift risk is smaller than it looks. `users.define()` is typed by the handle, so the row and `new` types cannot differ, and the migration check in [Feature 7](#feature-7-migrations-and-ddl) compares each listed definition with the migrations. **One gap remains:** Roc has no registry of top-level values, so a table left out of that check's list goes unchecked.

The checks of §2.1 still stop the build **[run: s3_bad_new.roc]**:

```text
The crash happened with this message:
    table users: field `email` of the insert type disagrees with the row
```

### 2.2 Nullable results use exactly `Try(a, [Null])`

The compiler has one built-in nullable shape. In the fork, `src/postcheck/boxy/codec.zig:519` recognises a `Try` whose error is the unit tag `Null`, and line 2048 builds that tag **[src: src/postcheck/boxy/codec.zig:519]**. No other tag decodes:

| Type in the output | Decodes |
| --- | --- |
| `Try(b, [Null])` | Yes **[gen: f1_joins.roc]** |
| `Try(b, [NoMatch])` (the draft's choice) | No: `does not have a method named parser_for`. The same program with `[Null]` passes **[run: n_nomatch_tag.roc, n_null_tag_control.roc, output out/tag.txt]** |
| `Try(a, [MissingField])`, the type of `u.?bio` | No: `does not have a method named parser_for` **[run: msg_m1_nullable_natural.roc]** |
| `Try(a, [ListWasEmpty])`, the type of `List.max` | No **[run: msg_m3_max_builtin.roc]** |

**Decision.**

- An outer-joined side is `Try(b, [Null])`.
- `Sql.null(u.?bio)` converts a nullable read for output.
- `Sql.max_of`, `Sql.min_of` and `Sql.avg_of` replace `List.max` and friends in aggregates.
- A `?:` field in a whole selected row keeps working, because absence is not a `Try` in the output.

The error a user sees when they forget `Sql.null` names the right type but not the fix, so the docs need a row for it:

```text
The value's type, which does not have a method named parser_for, is:
    { bio: Try(Str, [MissingField]) }
```

**Decoding a whole outer row** needs a marker, because a joined row with all-`NULL` columns and a missing row look alike. The translator adds `CASE WHEN t2.id IS NOT NULL THEN 1 END AS "1.__present"` **[gen: f1_joins.roc, case left_whole]**. The marker needs a required column. A table with no required column has no marker, so such a join must be refused **[unverified: not built]**.

**Nested nullability** (`Try(Try(a, [Null]), [Null])`) is ambiguous because `parse_null` cannot thread state. The design refuses it, and the user collapses it with `match` **[gen: f1_joins.roc, case nullable_on_nullable]**. **The prototype does not refuse it yet**: `msg_m6_double_try.roc` passes `roc check`, so the refusal is still to be written.

### 2.3 More statement states than the draft's three

§3.3 has `Query`, `Selected` and `Limited`. Illegal SQL shapes need more. With these types, 15 wrong programs fail to compile and the valid control passes **[types: surface2/, results in out/surface2_neg.txt, messages in out/surface2_neg_msgs.txt]**. A sixteenth case, `neg_h`, fails because of a gap in the stub, described below the table.

| State | Reached by | Removes |
| --- | --- | --- |
| `Query(db, row)` | `db.from` | |
| `Grouped(db, row, k)` | `.group_by` | Everything except `.aggregate` |
| `Selected(db, out)` | `.select`, `.aggregate`, `.totals` | `.for_update`, joins |
| `Compound(db, out)` | `.union` and the other set operators | `.having`, `.for_update`, filters |
| `Locked(db, row)` | `.for_update` | Everything except the wait policy and `.ready` |

**Gap the stub exposed:** `a.union(b).union_all(c)` is refused because `Compound` has no set operators (`neg_h`). The real API must add them to `Compound`, rendering each nested compound through a wrapper ([Feature 5](#feature-5-set-operations)).

### 2.4 Aliases must be unique across nesting

The prototype numbers each chain's sources from `t1`, so a nested chain shadows its parent:

```sql
SELECT "t1"."name" AS "name" FROM "users" AS "t1"
WHERE (($1::BIGINT < "t1"."salary") AND ("t1"."id" IN
  (SELECT "t1"."author" AS "value" FROM "posts" AS "t1" WHERE ($2::BIGINT < "t1"."score"))))
```

This runs correctly only because that subquery is uncorrelated **[gen: f4_sub.roc, case in_chain]**. A nested chain that referred to its parent would silently bind to the wrong table.

**Decision.** The composing builder renumbers a nested statement's aliases with a depth prefix, the same pure tree walk that shifts slots (§4.4). Correlated reads through `table.rows()` already use a separate `s1` series **[gen: f4_sub.roc, case exists]**, but two levels of `rows()` would collide in the same way, so they need the same walk **[unverified: not built]**.

### 2.5 Null comparison must depend on polarity

§3.4 maps `==` on optional values to `IS NOT DISTINCT FROM`. That keeps Roc's meaning but costs the plan on PostgreSQL **[run: facts/f_joins_aggs.py, output facts/f_joins_aggs.out]**:

| Query | `=` | `IS NOT DISTINCT FROM` |
| --- | --- | --- |
| Join | Hash Join | Nested Loop with a Join Filter |
| Point lookup | Index Only Scan | Seq Scan |

SQLite's `IS` does use the index: `SEARCH p USING COVERING INDEX p_m (m=?)` **[run: facts/f_misc.out]**.

**Decision.** Lower `a == Ok(b)` by what is known:

| Situation | PostgreSQL | SQLite |
| --- | --- | --- |
| One side is a required value, in a positive position (`a == Ok(b)` in `WHERE` or `ON`) | `a = b`. A `NULL` gives no row, which is what Roc's `false` gives here | `a = b` |
| Same, under `!` | `a IS DISTINCT FROM b` | `a IS NOT b` |
| Both sides nullable | `IS NOT DISTINCT FROM` | `IS` |
| Any comparison used as a **value**: in the output, or inside `CASE` | The null-safe form | The null-safe form |

The first row is sound because `WHERE` and `ON` keep a row only when the test is true. As an output value, `a = b` would yield `NULL` where Roc yields `false`, hence the last row. This lowering is a proposal, and only its engine facts were tested. Under negation, `NOT (a = b)` would drop `NULL` rows, so the null-safe form is required **[run: facts/f_types.out, section THREE-VALUED LOGIC]**.

**The prototype does not do this yet.** It emits `IS NOT DISTINCT FROM` for `w.?manager == Ok(m.id)` **[gen: f1_joins.roc, case self_join]**.

SQLite must always render `IS` and `IS NOT`, since the long form is missing at 3.37.2 **[run: facts/sqlite_versions.out]**.

### 2.6 Every literal is typed by its Roc type

PostgreSQL fixes a recursive CTE's column from the seed, so `SELECT 0` against a `bigint` step fails **[run: facts/f_sub_set_write.out]**:

```text
recursive query "w" column 1 has type integer in non-recursive term but type bigint overall
```

**Decision.** An integer literal in an output position renders as `CAST(0 AS BIGINT)` when its Roc type is `I64`. The prototype's recursive case passes only because both terms happen to be `integer` **[gen: f4_sub.roc, case recursive]**. A literal compared with a column needs no cast.

### 2.7 AST changes

`Ast.roc` in the probes directory compiles with these changes to §4.3:

```roc
Compound({ op : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], left : Ast.Stmt, right : Ast.Stmt,
           order_by : List(Ast.Ordering), limit : Try(Ast.Expr, [None]), offset : Try(Ast.Expr, [None]) })

Join({ kind : [Inner, Left, Right, Full, Cross], left : Ast.Source, right : Ast.Source,
       on : [On(Ast.Expr), Using(List(Str)), Natural, NoCondition] })

RowRef({ alias : Str, table : Str })
Window({ call : Ast.Expr, over : Ast.WindowSpec })

WindowSpec : { base : Try(Str, [None]), partition : List(Ast.Expr), order_by : List(Ast.Ordering), frame : Try(Ast.Frame, [None]) }
Frame : { units : [Rows, Range, Groups], start : Ast.Bound, end : Ast.Bound, exclude : [NoOthers, CurrentRow, Group, Ties] }
Bound : [UnboundedPreceding, Preceding(Ast.Expr), Current, Following(Ast.Expr), UnboundedFollowing]
```

`Select` also gains `windows : List({ name : Str, spec : Ast.WindowSpec })`.

Proposed but **not** in the prototype **[unverified]**:

| Node | For |
| --- | --- |
| `Cte.materialized : [Default, Materialized, NotMaterialized]` | [Feature 4](#feature-4-subqueries-and-ctes) |
| `Source.Ext({ node : Ast.ExtNode, alias : Str })` | Table-valued functions such as `json_each` |
| `Ddl.Ext(Ast.ExtNode)` | `CREATE VIRTUAL TABLE`, `CREATE EXTENSION` |
| `Expr.Keyword([CurrentTimestamp, CurrentDate])` | Niladic SQL forms with no parentheses |
| `Select.locks : List(Ast.Lock)` with typed strength, tables and wait policy | [Feature 11](#feature-11-row-locks-and-dialect-only-clauses) |

---

## 3. Features

Each feature gives the API, the inferred type, the AST nodes, the SQL for both engines, what is caught when, the dialect differences and the change to the draft.

### Feature 1. Joins

**API and inferred types** **[gen: f1_joins.roc]**

```roc
## (User, Post)
db.from(users).join(posts, |u, p| p.author == u.id)

## (User, Try(Post, [Null]))
db.from(users).left_join(posts, |u, p| p.author == u.id)

## (Try(User, [Null]), Post)
db.from(users).right_join(posts, |u, p| p.author == u.id)

## (Try(User, [Null]), Try(Post, [Null]))
db.from(users).full_join(posts, |u, p| p.author == u.id)

## (User, Tag)
db.from(users).cross_join(tags)

## Self-join: the second use of the same handle gets its own alias.
db.from(users).left_join(users, |w, m| w.?manager == Ok(m.id))

## Chain: nested pairs, left to right. The joined side stays nullable.
db.from(users)
	.left_join(posts, |u, p| p.author == u.id)
	.left_join(tags, |(_, p), t| p.map_ok(|x| x.id) == Ok(t.post))
	.select(|((u, p), t)| { name: u.name, title: p.map_ok(|x| x.title), label: t.map_ok(|x| x.label) })
```

**A nullable column on an already nullable side** is one `Try`, reached with `match`:

```roc
note : Try(Str, [Null])
note: match p {
	Ok(x) => Sql.null(x.?note)
	Err(_) => Err(Null)
}
```

**AST:** `Source.Join`, `Column`, `Case`, `IsNull`, `Coalesce`.

**SQL** **[gen: f1_joins.roc, output out/f1.txt, 12 of 12 cases match on both engines]**

```sql
-- left_proj, PostgreSQL and SQLite
SELECT "t1"."name" AS "name", "t2"."title" AS "title"
FROM "users" AS "t1" LEFT JOIN "posts" AS "t2" ON ("t2"."author" = "t1"."id")

-- nullable_on_nullable, PostgreSQL and SQLite
SELECT "t1"."name" AS "name",
       CASE WHEN (NOT ("t2"."id" IS NULL)) THEN "t2"."note" ELSE NULL END AS "note"
FROM "users" AS "t1" LEFT JOIN "posts" AS "t2" ON ("t2"."author" = "t1"."id")

-- self_join, PostgreSQL (before the polarity fix of 2.5)
... LEFT JOIN "users" AS "t2" ON ("t1"."manager" IS NOT DISTINCT FROM "t2"."id")
-- self_join, SQLite
... LEFT JOIN "users" AS "t2" ON ("t1"."manager" IS "t2"."id")
```

**USING and LATERAL.** `USING` adds nothing a lambda cannot say, and it merges key columns in a way that breaks the "each side is a record" model. **Decision: no `USING` builder.** The AST keeps the node so a plugin or `Sql.Unchecked` can reach it.

`LATERAL` runs only on PostgreSQL. SQLite has a syntax error, and a correlated scalar subquery covers the common one-row case on both **[run: facts/f_joins_aggs.out]**:

```sql
-- PostgreSQL only
SELECT u.name, l.title FROM users u
CROSS JOIN LATERAL (SELECT title FROM posts p WHERE p.author = u.id ORDER BY score DESC LIMIT 1) l

-- Portable replacement for one column
SELECT u.name, (SELECT title FROM posts p WHERE p.author = u.id ORDER BY score DESC LIMIT 1) FROM users u
```

`.lateral(|u| ..)` needs a `lateral : {}` capability **[types: surface2/neg_f_lateral_on_sqlite.roc]**. Its translator is not built.

| Misuse | Caught |
| --- | --- |
| Reading `p.title` on a nullable side | Compile: `This is not a record` names `Try({..}, [Null])` **[run: msg_m4_outer_field.roc]** |
| Wrong number of `on` parameters | Compile, with `This function expects 2 arguments but got 1` **[run: msg_m9_wrong_arity_join.roc]** |
| Joining a table of another dialect | Compile (`Table(db, ..)` shares `db`) **[types: surface2/Api.roc]** |
| `right_join` or `full_join` on SQLite 3.37 | Compile, with a `right_join` capability **[types: surface2/Api.roc]**. The engine limit is **[run: facts/sqlite_versions.out]** |
| `FOR UPDATE` on a nullable side | **Run time** on PostgreSQL: `FOR UPDATE cannot be applied to the nullable side of an outer join` **[run: facts/f_joins_aggs.out]**. Needs a translator refusal |
| An `ON` over a nullable side that discards the outer rows | Not caught. It is valid SQL |

**Dialect differences.** `RIGHT` and `FULL` are absent at SQLite 3.37.2 and present at 3.45.1 **[run]**. PostgreSQL truncates identifiers at 63 bytes, so deep path aliases can collide, as in [§2.2](#22-nullable-results-use-exactly-trya-null) **[run: facts/f_joins_aggs.out]**.

**Changes to the draft:** §6.5 and §11 use `[Null]`. Add a `right_join` capability. Add the 63-byte alias check.

### Feature 2. Aggregates

**API and inferred types** **[gen: f2_aggs.roc]**

The group is a list, so aggregation is ordinary list code:

```roc
## List({ dept : Str, n : U64, total : I64 })
db.from(users)
	.group_by(|u| u.dept)
	.aggregate(|d, rows| { dept: d, n: rows.len(), total: rows.map(|r| r.salary).sum() })
	.order_by(|r| r.dept, Asc)

## Several keys: a record key.
.group_by(|u| { dept: u.dept, sal: u.salary }).aggregate(|k, rows| { dept: k.dept, sal: k.sal, n: rows.len() })

## HAVING is a filter after the aggregate. FILTER is keep_if.
.aggregate(|d, rows| { dept: d, rich: rows.keep_if(|r| r.salary > line).len() }).having(|r| r.rich > 1)

## COUNT(DISTINCT x)
Sql.count_distinct(rows.map(|r| r.salary))

## Possibly empty groups: the result says so.
Sql.max_of(rows.map(|r| r.salary))  ## Try(I64, [Null])

## No GROUP BY: one row.
db.from(users).totals(|rows| { n: rows.len(), top: Sql.max_of(rows.map(|r| r.salary)) })
```

**AST:** `Aggregate` with `filter` and `distinct`, `Select.group_by`, `Select.having`.

**SQL** **[gen: f2_aggs.roc, output out/f2.txt, 8 of 8 cases match]**. PostgreSQL shown. SQLite is identical with `?1` for `$1::BIGINT`.

```sql
SELECT "t1"."dept" AS "dept",
       COUNT(*) FILTER (WHERE ($1::BIGINT < "t1"."salary")) AS "rich",
       COALESCE(CAST(SUM("t1"."salary") FILTER (WHERE ($1::BIGINT < "t1"."salary")) AS BIGINT), 0) AS "rich_total"
FROM "users" AS "t1" GROUP BY "t1"."dept"

SELECT "t1"."dept" AS "dept", COALESCE(CAST(SUM("t1"."salary") AS BIGINT), 0) AS "total"
FROM "users" AS "t1" GROUP BY "t1"."dept"
HAVING ($1::BIGINT < COALESCE(CAST(SUM("t1"."salary") AS BIGINT), 0))
```

**NULL over empty sets.** `SUM` gives `NULL` on an empty set on both engines, and `COUNT` gives 0 **[run: facts/f_joins_aggs.out]**. Roc's `sum` of an empty list is 0, so the translator wraps `SUM` in `COALESCE(.., 0)`, and the type stays `I64`. `MAX`, `MIN` and `AVG` have no such default, so they return `Try(a, [Null])` **[gen: f2_aggs.roc, case totals_empty]**.

| Misuse | Caught |
| --- | --- |
| Selecting a column that is not in the key | Compile. `rows` is a list, so `rows.name` has no such field **[types: surface2/neg_i_select_ungrouped.roc]**, **[run: n_ungrouped.roc]** |
| Using `max()` from the builtins | Compile, through the missing parser **[run: msg_m3_max_builtin.roc]** |
| A plain column read from a row outside an aggregate | Compile. There is no row in scope |
| `SUM` overflow | **Run time.** SQLite raises `integer overflow` **[run: facts/f_joins_aggs.out]**. PostgreSQL's `numeric` sum holds the value, so the failure would come at the `BIGINT` cast **[unverified]** |

**Dialect differences** **[run: facts/f_joins_aggs.out]**

| Topic | PostgreSQL | SQLite | Decision |
| --- | --- | --- | --- |
| `SUM(bigint)` type | `numeric` | `integer` | Always `CAST(.. AS BIGINT)` |
| `AVG` type | `numeric` for integers | `real` | Cast to `DOUBLE PRECISION`. **The prototype does not yet, and decoding `numeric` as `F64` is untested** |
| Bare column with `GROUP BY` | Error | Allowed | Unreachable by types |
| `HAVING` reads an output alias | Error | Allowed | Repeat the expression |
| Two parameters in `GROUP BY` and output | Error, even with equal values | Allowed | Reuse one slot for one capture **[gen: f2_aggs.roc]** |
| `bool_or`, `every`, `array_agg` | Yes | No | PostgreSQL functions behind a witness |

**Change to the draft:** §11 needs the `rows` semantics above and `Sql.max_of`, `min_of`, `avg_of` and `count_distinct`.

### Feature 3. Window functions

**API and inferred types** **[gen: f3_windows.roc]**

`select_w` passes a window witness `Win(row)`. Only `select_w` provides one, so a window call cannot be written in a filter.

```roc
## List({ name : Str, r : I64, rn : I64 })
db.from(users).select_w(|w, u| {
	by_pay = Sql.over(w).partition(u.dept).order_desc(u.salary)
	{ name: u.name, r: Sql.rank(w, by_pay), rn: Sql.row_number(w, by_pay) }
})

## Offsets are nullable at the edges. prev : Try(I64, [Null])
{ prev: Sql.lag(w, o, u.salary), next: Sql.lead(w, o, u.salary) }

## Frames
Sql.sum_over(w, base.rows_between(Preceding(1), Current), u.salary)
Sql.sum_over(w, base.range_between(Preceding(20), Following(20)), u.salary)
Sql.sum_over(w, base.groups_between(UnboundedPreceding, Current), u.salary)
Sql.sum_over(w, base.rows_between(UnboundedPreceding, UnboundedFollowing).exclude_ties(), u.salary)
```

**AST:** `Window`, `WindowSpec`, `Frame`, `Bound`.

**SQL** **[gen: f3_windows.roc, output out/f3_windows.txt, 3 of 3 cases match]**. Identical on both engines.

```sql
SELECT DENSE_RANK() OVER (PARTITION BY "t1"."dept" ORDER BY "t1"."salary" DESC) AS "dr", "t1"."name" AS "name"
FROM "users" AS "t1"

SELECT SUM("t1"."salary") OVER (ORDER BY "t1"."salary" ASC ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) AS "a",
       SUM("t1"."salary") OVER (ORDER BY "t1"."salary" ASC RANGE BETWEEN 20 PRECEDING AND 20 FOLLOWING) AS "b",
       SUM("t1"."salary") OVER (ORDER BY "t1"."salary" ASC GROUPS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS "c",
       SUM("t1"."salary") OVER (ORDER BY "t1"."salary" ASC ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE TIES) AS "d"
FROM "users" AS "t1"
```

**Named windows.** A local value such as `by_pay` is the Roc form. **Decision:** the renderer may hoist repeated specs into a `WINDOW` clause later as a pure optimisation, with no API. The clause itself runs on both engines **[run: facts/f_joins_aggs.out]**, and the generator is not built.

| Misuse | Caught |
| --- | --- |
| Window call in `WHERE`, `GROUP BY`, `HAVING`, `ON`, `UPDATE` | Compile: no witness in scope **[run: n_window_in_where.roc]**, **[types: surface2/neg_j_window_in_filter.roc]** |
| Window nested in a window or an aggregate | Translator refusal at compile time **[unverified: not built]**. Both engines reject it **[run: facts/f_joins_aggs.out]** |
| `RANGE` offset with two sort keys | Translator refusal **[unverified: not built]**. Both engines reject it |
| `RANGE` offset on text | Translator refusal, needed because **SQLite accepts it** and PostgreSQL rejects it **[run]** |
| `GROUPS` without `ORDER BY` | Should be a compile error, by offering `groups_between` only after an order **[unverified: not enforced in the prototype]**. SQLite accepts the bad form **[run]** |
| `lag` default of another type | Should be a compile error, through one shared type parameter **[unverified: the prototype's `lag` has no default]**. SQLite accepts the bad form **[run]** |

**Filter on a window result** needs a derived table on both engines **[run: facts/f_joins_aggs.out]**: use `db.from_query(q).filter(..)`.

**Change to the draft:** §4.3 `Window` gains frames. §11's `Sql.Window.row_number(db, ..)` becomes the `select_w` witness.

### Feature 4. Subqueries and CTEs

**API and inferred types**

```roc
## EXISTS, correlated [gen: f4_sub.roc]
db.from(users).filter(|u| posts.rows().any(|p| p.author == u.id and p.score > min))

## NOT EXISTS
db.from(users).filter(|u| !posts.rows().any(|p| p.author == u.id))

## Scalar, with an inferred nullable where the answer can be empty
db.from(users).select(|u| {
	mine = posts.rows().keep_if(|p| p.author == u.id)
	{ name: u.name, n: mine.len(), best: Sql.max_of(mine.map(|p| p.score)) }
})

## IN, inline
.filter(|u| posts.rows().keep_if(|p| p.score > min).map(|p| p.author).contains(u.id))

## IN, from a nested chain with its own captures
.where_in(|u| u.id, db.from(posts).filter(|p| p.score > min).select(|p| p.author))

## Derived table
db.from_query(db.from(posts).group_by(|p| p.author).aggregate(|a, rows| { author: a, total: rows.map(|r| r.score).sum() }))
	.filter(|b| b.total > min)

## CTE: a declared handle gives the CTE its row type.
big : Sql.Table(Pg, Big, Big)
big = Sql.Table.handle("big")

db.with_cte(big, db.from(posts).filter(|p| p.score > min).group_by(..).aggregate(..))
	.from(big)
	.join(users, |b, u| u.id == b.author)

## Recursive
db.with_recursive(
	walk,
	db.from(nodes).filter(|n| n.id == start).select(|n| { id: n.id, depth: 0 }),
	db.from(walk).join(nodes, |w, n| n.?parent == Ok(w.id)).select(|(w, n)| { id: n.id, depth: w.depth + 1 }),
).from(walk)
```

Three mechanisms make this work, and each was tested:

1. **`table.rows()` is an intrinsic** returning `List(row)`, so a subquery is list code inside the lambda **[run: x1b_plain_table_in_lambda.roc]**.
2. **A nested chain as an argument** keeps its captures, with correct slot numbers **[run: x2_nested_chain.roc]**.
3. **A CTE is a declared handle.** The draft's `|cte| ..` builder lambda is refused **[run: x3_cte_lambda.roc]**.

**AST:** `Exists`, `Scalar`, `InQuery`, `Derived`, `Cte`, and `Select.ctes`.

**SQL** **[gen: f4_sub.roc, output out/f4_sub.txt, 9 of 9 cases match]**

```sql
-- exists, PostgreSQL
SELECT "t1"."name" AS "name" FROM "users" AS "t1"
WHERE EXISTS (SELECT 1 AS "value" FROM "posts" AS "s1"
              WHERE (("s1"."author" = "t1"."id") AND ($1::BIGINT < "s1"."score")))
-- exists, SQLite: identical with ?1

-- recursive, PostgreSQL
WITH RECURSIVE "walk" AS (
  SELECT 0 AS "depth", "t1"."id" AS "id" FROM "nodes" AS "t1" WHERE ("t1"."id" = $1::BIGINT)
  UNION ALL
  SELECT ("t1"."depth" + 1) AS "depth", "t2"."id" AS "id" FROM "walk" AS "t1"
  INNER JOIN "nodes" AS "t2" ON ("t2"."parent" IS NOT DISTINCT FROM "t1"."id"))
SELECT "t1"."depth" AS "depth", "t1"."id" AS "id" FROM "walk" AS "t1"
-- recursive, SQLite: the same with ?1 and IS
```

**MATERIALIZED and data-modifying CTEs** are typed but have no translator:

```roc
## Needs cte_hints : {}
db.with_cte_materialized(big, q)

## PostgreSQL only: needs writable_cte : {} [types: surface2/neg_k_writable_cte_on_sqlite.roc]
db.with_write(removed, db.delete(users, |u| u.id == i).returning(|u| u))
```

PostgreSQL accepts the hints, and SQLite does from 3.37.2. Data-modifying CTEs are a syntax error on SQLite **[run: facts/f_sub_set_write.out, facts/sqlite_versions.out]**.

| Misuse | Caught |
| --- | --- |
| Recursive seed and step of different row types | Compile **[types: surface2/neg_p_recursive_row_differs.roc]** |
| `NOT IN` over a nullable column | Compile, because the list holds `Try` values until the user decides what `NULL` means **[gen: f4_sub.roc, case not_in_nullable]** |
| Scalar subquery with several rows | Unreachable: the scalar forms are aggregates. This matters because **SQLite silently takes the first row** and PostgreSQL errors **[run]** |
| Aggregate in a recursive step, two references to the CTE | **Run time** on both engines today. A translator refusal is **[unverified: not built]** |
| `ORDER BY` in a recursive step | Same |
| Correlated derived table without `LATERAL` | Unreachable: `from_query` receives no outer row |
| `xs.contains(c)` with an empty list | Safe by design: bind one list slot, with `= ANY` on PostgreSQL and `json_each` on SQLite, and never render `IN ()`, which is a PostgreSQL syntax error **[run: facts/f_sub_set_write.out, facts/f_types.out]** |

**`NOT IN` must lower to `NOT EXISTS` when the subquery can be nullable.** `NOT IN` over a set with `NULL` is empty on both engines, and `NOT EXISTS` answers the question the user meant **[run: facts/f_sub_set_write.out]**. The rewrite is not built.

**Change to the draft:** replace §11's rows for subqueries and CTEs with this section.

### Feature 5. Set operations

**API and inferred types** **[gen: f5_sets.roc]** for the arms, and **[types: surface2/use_ok.roc]** for the trailing `order_by` and `limit`

```roc
## List({ label : Str, n : I64 })
db.from(users).select(|u| { n: u.salary, label: u.name })
	.union_all(db.from(posts).select(|p| { label: p.title, n: p.score }))
	.order_by(|r| r.n, Desc)
	.limit(5)
```

**Column compatibility is structural.** Both arms must have the same record type, so names and types are checked by unification **[run: n_set_mismatch.roc]**, **[types: surface2/neg_o_union_columns_differ.roc]**. Roc sorts record fields, and the translator emits outputs in name order, so arms written in different orders still line up **[gen: f5_sets.roc, case union_all]**. That alignment is essential: engines match by position **[run: facts/f_sub_set_write.out, case "arm names differ"]**.

**AST:** `Compound` with `order_by`, `limit` and `offset`.

**SQL** **[gen: f5_sets.roc, output out/f5_sets.txt, 4 of 4 cases match]**

```sql
-- PostgreSQL
SELECT "t1"."name" AS "label", "t1"."salary" AS "n" FROM "users" AS "t1" WHERE ($1::BIGINT < "t1"."salary")
UNION ALL
SELECT "t1"."title" AS "label", "t1"."score" AS "n" FROM "posts" AS "t1"
-- SQLite: identical with ?1
```

**Rendering rules** **[run: facts/f_sub_set_write.out]**

| Rule | Why |
| --- | --- |
| **Wrap every nested compound in a derived table** | `A UNION B INTERSECT C` gives `{2}` on SQLite and `{1, 2}` on PostgreSQL |
| **Wrap an arm that has its own `ORDER BY` or `LIMIT`** in `SELECT * FROM (..)` | A parenthesised arm is a syntax error on SQLite. The wrapper works on both |
| `ORDER BY` on a compound uses output names only | Expressions and qualified columns fail on one or both engines |

| Misuse | Caught |
| --- | --- |
| Different columns or types | Compile. Important because **SQLite accepts mismatched types** **[run]** |
| `having` or `for_update` on a compound | Compile **[types: surface2/neg_g_filter_after_compound.roc, neg_c_lock_on_compound.roc]** |
| `ORDER BY` an expression over the result | Refusal needed **[unverified: not built]** |
| More than 500 arms on SQLite | **Run time** (`compound terms: 500`, build-dependent) **[run: facts/f_types.out]** |

**Dialect differences.** `INTERSECT ALL` and `EXCEPT ALL` run only on PostgreSQL, so they need a capability **[run]**.

**Change to the draft:** §4.3 `Compound` gains ordering and paging, and §3.3 gains the `Compound` state.

### Feature 6. Writes

The translator positions are proven **[run: x4_binds_positions.roc]**: `Code.Binds` works at update's two lambdas, the insert value place and upsert. The patch arrives as `rec{at,id,n}(IN0, .id(p0), .n(p0))`, which can be diffed, and in upsert `old` is `p0` and `new` is `p1`. **Rendering is not built, so the SQL below is hand-written.**

**API and inferred types** **[types: surface2/use_ok.roc]**. `insert_many` and `insert_from` are declared in `surface2/Api.roc` but have no use in that file.

```roc
## Prepared(Pg, { affected : U64 })
db.insert(users, form).ready()

## Several rows
db.insert_many(users, forms).ready()

## INSERT .. SELECT. The chain's output must be `new`.
db.insert_from(users, db.from(archive).select(|a| { name: a.name, team: a.team })).ready()

## Upsert. List({ id : I64 })
db.insert(users, form)
	.on_conflict(|u| u.name, |old, new| { ..old, team: new.team })
	.returning(|u| { id: u.id })
	.ready()

## UPDATE .. FROM
db.update_from(users, posts, |u, p| p.author == u.id, |u, p| { ..u, team: p.score }).ready()

## DELETE, with RETURNING
db.delete(users, |u| u.id == i).returning(|u| { id: u.id }).ready()
```

**AST:** `Insert`, `Update`, `Delete`, `Conflict`. `Update` gains a `from` source, and `Insert` gains a `Select` source.

**SQL for both engines.** These are the statement forms tested by hand **[run: facts/f_sub_set_write.out, facts/f_misc.out]**.

```sql
-- Upsert: both engines
INSERT INTO "users" AS "t1" ("name", "team") VALUES ($1, $2)
ON CONFLICT ("name") DO UPDATE SET "team" = excluded."team" RETURNING "id" AS "id"

-- INSERT .. SELECT with upsert. SQLite needs WHERE TRUE, or the parser reads ON as a join
INSERT INTO "tags" SELECT "id", "post", "label" FROM "old" WHERE TRUE
ON CONFLICT ("id") DO NOTHING

-- UPDATE .. FROM: both engines, target unaliased, RETURNING the target only
UPDATE users SET salary = m.salary FROM users AS m WHERE m.id = users.manager RETURNING users.id

-- DELETE with a join: PostgreSQL
DELETE FROM "tags" AS "t1" USING "posts" AS "t2" WHERE "t2"."id" = "t1"."post"
-- DELETE with a join: portable, so render this on both
DELETE FROM "tags" WHERE EXISTS (SELECT 1 FROM "posts" AS "t2" WHERE "t2"."id" = "tags"."post")
```

**Rendering rules** **[run]**

| Rule | Evidence |
| --- | --- |
| **`RETURNING` renders unqualified columns.** SQLite rejects the target alias there, and accepts `RETURNING id` | `facts/f_misc.out` |
| `DO UPDATE` always names a conflict target | PostgreSQL rejects it without one |
| `INSERT .. SELECT .. ON CONFLICT` always emits `WHERE TRUE` | SQLite parse error otherwise |
| Render `DELETE .. WHERE EXISTS` on both engines | `DELETE USING` is PostgreSQL only |
| Absent `?:` fields: `DEFAULT` on PostgreSQL, omit the column on SQLite, group rows of one shape into one statement | SQLite has no `DEFAULT` in `VALUES` |
| A SQLite identity column is exactly `INTEGER PRIMARY KEY` | `BIGINT PRIMARY KEY` is not a rowid alias, so the key stayed `NULL` |
| PostgreSQL identity uses `BY DEFAULT` | `ALWAYS` rejects explicit values |

| Misuse | Caught |
| --- | --- |
| Insert missing a required field, or with a wrong type | Compile **[run: .tmp/proto/surface/n07_insert_missing_field.roc]**. With `db.insert(users, record)` the report lands on the table argument instead of the record **[types: surface2/neg_n_insert_missing_field.roc]** |
| Patch changing a field's type | Compile **[types: surface2/neg_m_upsert_changes_type.roc]** |
| `RETURNING` type disagreeing with the annotation | Compile **[types: surface2/neg_l_returning_type.roc]** |
| Writing a generated column | Compile if absent from `new`, with a translator refusal for patches **[unverified: patch detection not built]** |
| The same row twice in one upsert | **Run time** on PostgreSQL only: `cannot affect row a second time`. SQLite accepts it **[run]** |
| `RETURNING` from the joined table of `UPDATE FROM` | Compile: `returning` reads the target row only. SQLite rejects the SQL **[run]** |

**Dialect differences.** `ON CONSTRAINT` is PostgreSQL only. Several `ON CONFLICT` clauses run only on SQLite (3.46.1 **[run: facts/f_misc.out]**). `UPDATE .. ORDER BY .. LIMIT` depends on the SQLite build, so it is left out. Generated columns: `VIRTUAL` is SQLite only, PostgreSQL needs an immutable expression, and SQLite accepted `datetime('now')` in a stored column **[run]**.

**Change to the draft:** add these rendering rules to §4 and `insert_from` and `update_from` to §3.3.

### Feature 7. Migrations and DDL

**Decision: hand-written steps as values, checked against the row types at compile time.** A schema diff cannot tell a rename from a drop and add, and it cannot plan a data backfill. A value-based list keeps the review in Roc and needs no CLI or generated files.

**API** **[run: s1_schema.roc]**, shape only

```roc
m1 : Migration
m1 = { id: "001_users", reversible: Bool.True, steps: [
	Create({ table: "users", cols: [
		{ name: "id", ty: "I64", nullable: Bool.False },
		{ name: "email", ty: "Str", nullable: Bool.False },
	] }),
] }

m2 : Migration
m2 = { id: "002_bio", reversible: Bool.True, steps: [
	AddColumn({ table: "users", col: { name: "bio", ty: "Str", nullable: Bool.True } }),
] }

## A top-level constant: drift stops the build.
in_sync : {}
in_sync = Sql.Migrations.check([m1, m2], [users_def.shape()])
```

**Keeping the typed schema in sync.** Replaying the steps gives a model, and the model is compared with each `TableDef`. Dropping `m2` reports `users.bio is never created` **[run: s1_schema.roc]**, and as a constant it stops the build **[run: s2_drift_stops_build.roc]**:

```text
This definition crashed during compile-time evaluation.
The crash happened with this message:
    schema drift: ["nickname"] has no migration
```

The probe compares names, types and nullability only. Defaults, indexes and foreign keys must be added to the model **[unverified]**.

**AST:** `Stmt.Ddl`, `Ddl.Ext`.

**Applying.** Each runner follows these steps. The locks and transaction behaviour were tested on the engines. The runner itself is not built.

| Step | PostgreSQL | SQLite |
| --- | --- | --- |
| 1. Take the lock | `pg_advisory_lock(k)` on one pinned session **[run: facts/f_tx_mig.out]** | Each migration's own `BEGIN IMMEDIATE`. A second runner gets `SQLITE_BUSY` **[run]** and retries |
| 2. Read history | `_sql_migrations(id, checksum, applied_at)` | Same, **inside** the transaction, so a concurrent runner's work is seen |
| 3. Verify checksums of applied steps | Refuse on mismatch | Same |
| 4. Apply each pending migration | One transaction per migration, with the history row inside it | Same |
| 5. Unlock | `pg_advisory_unlock(k)` | `COMMIT` ends each migration's lock |

**Transactional DDL differences** **[run: facts/f_tx_mig.out]**

| Statement | Behaviour | Rule |
| --- | --- | --- |
| Ordinary DDL | Rolls back on both | Default: transactional |
| `CREATE INDEX CONCURRENTLY` | Refuses to run in a transaction | Needs `transactional: Bool.False`, alone in its migration |
| `ALTER TYPE .. ADD VALUE` | The new value cannot be used in the same transaction | Same, and use the value in a later migration |
| FTS5 virtual tables | Rolled back in the probe's transaction, though the probe was noisy **[run: facts/f_plugins.out]** | Treat as needing a retest |

**SQLite's limited `ALTER TABLE`** **[run: facts/f_tx_mig.out]**

| Change | Direct `ALTER` | Otherwise |
| --- | --- | --- |
| Add a nullable column, or `NOT NULL` with a constant default | Yes | |
| Add `NOT NULL` with no default, `UNIQUE`, `PRIMARY KEY`, or a non-constant default | **Refused** | Rebuild |
| Add a `STORED` generated column | **Refused** on a table with rows | Rebuild |
| Add a `VIRTUAL` generated column | Yes | |
| Drop a plain column | Yes | |
| Drop an indexed, `UNIQUE` or primary key column | **Refused** | Rebuild |
| Change type, nullability or constraints | **No syntax** | Rebuild |
| Rename a column or table | Yes | |

**The rebuild procedure.** The obvious procedure destroys data. With foreign keys on, `DROP TABLE` runs an implicit `DELETE` that **cascades and deleted every child row** in the probe, and `PRAGMA foreign_keys` is ignored inside a transaction. The rename also fails when a view refers to the table **[run: facts/f_tx_mig.out]**. This sequence passed, keeping children, view, trigger and index **[run: facts/f_types.out, section REBUILD, CORRECTED]**:

```sql
PRAGMA foreign_keys = OFF;              -- outside the transaction
BEGIN IMMEDIATE;
PRAGMA legacy_alter_table = ON;
-- Save CREATE INDEX and CREATE TRIGGER text from sqlite_schema
CREATE TABLE "parent_new" (...);
INSERT INTO "parent_new" (...) SELECT ... FROM "parent";
DROP TABLE "parent";
ALTER TABLE "parent_new" RENAME TO "parent";
-- Recreate the saved indexes and triggers
PRAGMA foreign_key_check;               -- any row aborts the migration
PRAGMA legacy_alter_table = OFF;
COMMIT;
PRAGMA foreign_keys = ON;
```

The runner must therefore issue `PRAGMA foreign_keys = OFF` **before** `BEGIN IMMEDIATE`. The pragma applies per connection, so holding no lock at that moment should be harmless **[unverified]**.

**Irreversible steps.** `reversible : Bool.False` is required for `DropColumn`, `DropTable` and narrowing type changes. The runner has no automatic down path. Roll-forward is the supported recovery. A compile-time rule can require the flag **[unverified: not built]**.

**Introspection and drift detection** queries all ran **[run: facts/f_tx_mig.out, facts/f_types.out]**:

| Fact | PostgreSQL | SQLite |
| --- | --- | --- |
| Columns | `information_schema.columns` | `pragma_table_xinfo` (`hidden` 2 is virtual, 3 is stored) |
| Strictness | | `pragma_table_list.strict` |
| Foreign keys, indexes | Catalogs **[unverified: queries not written]** | `pragma_foreign_key_list`, `pragma_index_list` |

At start-up, `Sql.Migrations.verify!` compares the live schema with the replayed model and returns a list of differences.

| Misuse | Caught |
| --- | --- |
| A row type with no migration | Compile **[run: s2_drift_stops_build.roc]** |
| An insert type that disagrees with the row | Compile **[run: s3_bad_new.roc]** |
| An edited, already applied migration | **Run time**, by checksum |
| Live schema changed by hand | **Run time**, by `verify!` |
| Two runners at once | Serialised by the lock |

**Change to the draft:** replace §11's migrations and introspection rows. `Adapter.migration_lock` stays. Add `Adapter.fk_pragma_outside_tx`.

### Feature 8. Transactions

**The API and control flow ran with a scripted driver** **[run: t1_tx.roc, output out/t1.txt]**. No real database was connected to this Roc code. The engine behaviour was tested separately **[run: facts/f_tx_mig.out]**.

```roc
Options : { retries : U64, isolation : [Default, ReadCommitted, RepeatableRead, Serializable], sqlite_mode : [Deferred, Immediate, Exclusive] }

transaction! : Conn, Options, (Conn => Try(a, [Db(Failure), App(e)])) => Try(a, [Db(Failure), App(e), RolledBack, TooManyRetries])
savepoint! : Conn, Str, (Conn => Try(a, [Db(Failure), App(e)])) => Try(a, [Db(Failure), App(e)])
```

The app's own error sits inside `App(e)`. An open tag union such as `[Db(Failure), ..e]` failed to type-check through the retry loop in my probe, and the closed form passes.

The scripted run shows the retry bound and the commit check:

```text
retry on a serialization failure, bounded
  sql: BEGIN ISOLATION LEVEL SERIALIZABLE
  sql: UPDATE a SET b = 1
  sql: ROLLBACK
  (three attempts in all)
result: Err(TooManyRetries)
a COMMIT answered with ROLLBACK
  sql: COMMIT
result: Err(RolledBack)
```

**Transport changes**

```roc
Reply : { rows : List(Dialect.Row), affected : U64, tag : Str }
```

**`Reply.tag` is required.** `COMMIT` of an aborted PostgreSQL transaction **succeeds with the command tag `ROLLBACK`** and no error **[run: facts/f_tx_mig.out]**. Without the tag, a lost transaction looks committed.

| Topic | PostgreSQL | SQLite | Decision |
| --- | --- | --- | --- |
| Isolation syntax | `BEGIN ISOLATION LEVEL ..` | None: syntax error | The option is ignored on SQLite, which is serialisable by design **[unverified: claim from documentation]** |
| Retry class | `40001` at `COMMIT` **[run]**, deadlock detected **[run]** | `SQLITE_BUSY` (5), `SQLITE_BUSY_SNAPSHOT` (517) **[run]** | `Failure` has `Serialization`, `Deadlock`, `Busy`, `BusySnapshot` |
| Failed statement in a transaction | **Aborts the transaction**. Later statements fail until `ROLLBACK` **[run]** | **Does not abort** **[run]** | Treat any error as ending the body. A savepoint recovers on both **[run]** |
| Read then write | Fine | In WAL, a deferred upgrade fails **immediately** with 517, ignoring `busy_timeout` **[run]** | **Default a writing transaction to `BEGIN IMMEDIATE`** |
| `SET TRANSACTION` | Must come first **[run]** | None | Put the options on `BEGIN` |
| `now()` | Frozen for the transaction **[run]** | | Document |

A retry reruns the whole body, so effects inside it repeat. The docs must say so. The body should do database work only.

| Misuse | Caught |
| --- | --- |
| Using the outer connection inside the body | **Not caught**: both are `Conn`. A distinct `Tx` type would make it a compile error **[unverified: not built]** |
| Isolation option on SQLite | Ignored. A capability could make it a compile error |
| Lost commit | Run time, returned as `RolledBack` |

**Change to the draft:** §8 `Reply` gains `tag`, and §11's transaction row is replaced by this section.

### Feature 9. Dynamic queries

**API** **[gen: f9_dynamic.roc, output out/f9.txt, 6 of 6 cases match]**

```roc
## A top-level joined query fixes the pair type for clauses (V10).
joined = db.from(users).left_join(posts, |u, p| p.author == u.id)

min_score : I64 -> Sql.Clause(Pg, (User, Try(Post, [Null])))
min_score = |n| joined.clause(|(_, p)| (p.map_ok(|x| x.score) ?? 0) >= n)

in_dept : Str -> Sql.Clause(Pg, (User, Try(Post, [Null])))
in_dept = |d| joined.clause(|(u, _)| u.dept == d)

## A run-time sort column is a choice between whole Order values.
by_name : [Asc, Desc] -> Sql.Order(Pg, (User, Try(Post, [Null])))
by_name = |dir| joined.order(|(u, _)| u.name, dir)

search = |form| {
	start = joined.dynamic()
	a = match form.dept {
		Ok(d) => start.filter(in_dept(d))
		Err(_) => start
	}
	b = form.mins.fold(a, |q, n| q.filter(min_score(n)))
	match form.sort {
		Name => b.order(by_name(Asc))
		Score => b.order(by_score)
	}
}

## Keyset pagination: plain logic, with the mixed-direction form written out.
after = |sal, id| db.clause(users, |u| u.salary < sal or (u.salary == sal and u.id > id))

## A reusable fragment over an open row.
well_paid : Sql.Query(Pg, { salary : I64, ..r }) -> Sql.Query(Pg, { salary : I64, ..r })
well_paid = |q| q.filter(|x| x.salary > 70)
```

**AST:** none beyond the core. Slots shift when clauses join.

**SQL** **[gen: f9_dynamic.roc]**

```sql
-- keyset_next, PostgreSQL. One capture used twice stays one slot.
... WHERE (("t1"."salary" < $1::BIGINT) OR (("t1"."salary" = $1::BIGINT) AND ($2::BIGINT < "t1"."id")))
-- keyset_next, SQLite
... WHERE (("t1"."salary" < ?1) OR (("t1"."salary" = ?1) AND (?2 < "t1"."id")))
```

**Static inputs combine with dynamic clauses** with correct numbering, including a run-time limit **[gen: d1_dyn_static_inputs.roc, d2_dyn_limit.roc]**:

```sql
... WHERE (($1::BIGINT < "t1"."salary") AND ("t1"."dept" = $3::TEXT)) ORDER BY "t1"."id" ASC LIMIT $2::BIGINT
```

**Optional joins.** Two whole shapes, chosen by `if`, because a join changes the row type. Each shape is a top-level query with its own clauses **[unverified: design only, no probe]**.

**Pagination rules** **[run: facts/f_types.out]**

| Rule | Why |
| --- | --- |
| `ORDER BY` a bound parameter is never generated | `ORDER BY $1` sorts by a constant. Run-time sorting is a choice of `Order` values |
| `offset` without `limit` renders `LIMIT -1` on SQLite | `OFFSET` alone is a SQLite syntax error **[unverified: rendering not built]** |
| `limit` is checked against `I64` max before binding | A `U64` above it fails on both engines at run time |
| Keyset sorts need explicit `NULLS` handling | Default `NULL` order differs: first on SQLite, last on PostgreSQL, for ascending |

| Misuse | Caught |
| --- | --- |
| Clause from another row type | Compile, by the draft's probe `.tmp/proto/surface/n10_clause_other_table.roc`, which I did not rerun |
| Inline clause capturing a `match`-bound name | Compile: `cannot bind this captured value` **[run: .tmp/proto/i_c_inline_match_bound.roc]**. F3 still applies, and helpers are the workaround |
| Clause untranslatable | Compile **[run: s800bad.roc]** |

**Answers to the draft's questions:** V10 and V12 pass. **Q3: yes**, allow `q.dynamic()` on a top-level static query, since `joined.dynamic()` works.

### Feature 10. Types

**JSON** **[run: facts/f_types.out]**

| Operation | PostgreSQL | SQLite | Decision |
| --- | --- | --- | --- |
| Read as text | `->>` returns `text` | `->>` returns the **JSON's type** | Cast to the Roc type on PostgreSQL. Use `json_extract` on SQLite, since `->>` is missing at 3.37.2 |
| JSON `null` | `->` gives JSON null, not SQL `NULL` | Same for `->`. `->>` gives SQL `NULL` on both | `Sql.Json(a)` decodes `null` as a value of `a` |
| `@>` | Yes | No | PostgreSQL function behind a witness |
| `?` key test | Yes, but `?` clashes with placeholders | No | Render `jsonb_exists(a, b)` |
| Duplicate keys | `jsonb` keeps the last | Text keeps them | Document |
| Aggregate over no rows | `json_agg` gives `NULL` | `json_group_array` gives `[]` | `COALESCE` to `[]` |
| Expression index | | Needs a **literal** path, as a bound path scans the table **[run: facts/f_plugins.out]** | Inline paths known at compile time |

**Arrays** (PostgreSQL). `= ANY` on an empty array is false, and `array_agg` over no rows is `NULL` **[run]**. `xs.contains(c)` binds one array slot, and SQLite binds JSON through `json_each` **[run]**.

**Enums.** Keep `TEXT` + `CHECK` in the core. Native enums complicate migrations, since `ALTER TYPE ADD VALUE` cannot be used in its own transaction, and they sort by declaration **[run: facts/f_tx_mig.out]**. A plugin can add them.

**UUID.** PostgreSQL normalises case and SQLite compares text exactly **[run]**. `Sql.Uuid`'s encoder must write lowercase canonical text, and its parser must reject other forms.

**Timestamps** **[run: facts/f_types.out]**

| Fact | Decision |
| --- | --- |
| `timestamptz` output follows the session zone | Set `TimeZone = 'UTC'` on connection, and decode with the offset |
| PostgreSQL rounds to microseconds | `Sql.Timestamp` holds microseconds |
| `infinity` and BC dates exist | The parser returns a decode error for them |
| SQLite text with `T` and with a space sort wrongly against each other | **One fixed-width form**: `YYYY-MM-DDTHH:MM:SS.ffffffZ` |
| Text with offsets does not sort by time | Refuse offsets on SQLite |

**Numeric** **[run: facts/f_types.out]**. `NUMERIC(39, 18)` holds `Dec`'s maximum. PostgreSQL's `NaN` and `Infinity` have no `Dec` form, so they are decode errors. Division by zero is an error on PostgreSQL and `NULL` on SQLite. Integer overflow is an error on PostgreSQL and becomes `REAL` on SQLite. **Division needs a differential test before it is mapped**: the `//` row of §3.4 does not hold for a zero divisor.

**Bytes** **[run: facts/f_types.out]**. `||` on blobs gives **text** on SQLite, so byte concatenation stays unmapped. PostgreSQL rejects a NUL byte in text, so `Str` values containing NUL fail at run time on PostgreSQL.

**SQLite affinity and STRICT** **[run: facts/f_types.out]**. `STRICT` allows only `INT`, `INTEGER`, `REAL`, `TEXT`, `BLOB` and `ANY`. Comparison of a bound value against a column follows column affinity, but an expression loses affinity. The decoder rules of §6.6 stand.

**Three-valued logic** **[run: facts/f_types.out, section THREE-VALUED LOGIC]**

| User writes | Trap | Lowering |
| --- | --- | --- |
| `u.?bio == Err(Null)` style tests, `is_err` | `= NULL` is never true on either engine | `IS NULL` **[gen: f1_joins.roc, case anti]** |
| `!(a == b)` on nullable values | `NOT (x = y)` drops `NULL` rows: 1 row against 4 | `IS DISTINCT FROM` on PostgreSQL, `IS NOT` on SQLite |
| `!xs.contains(x)` over a nullable set | `NOT IN (1, NULL)` is empty | `NOT EXISTS`, or the list is forced non-null by types |
| `u.?a ?? d` | | `COALESCE` |

**Normal forms (V11)** **[run: nf1.roc, nf2.roc]**: `.?f` arrives as `OptField`, `is_ok` as `Try.is_ok`, `==` as `Try.is_eq`, and `??` or `match` as `Unwrap` with `Switch[Err|Ok]`.

| Misuse | Caught |
| --- | --- |
| Reading a nullable column as required | Compile, with a helpful message **[run: msg_m5_required_nullable.roc]** |
| Division by zero on PostgreSQL | **Run time** |
| An `Infinity` date or `NaN` numeric in a row | **Run time**, as a decode error **[unverified: decoders not built]** |

**Change to the draft:** add these rules to §6, and restrict §3.4's division row.

### Feature 11. Row locks and dialect-only clauses

**API** **[types: surface2/use_ok.roc]**

```roc
## List(User). A locked query offers only a wait policy and the terminal.
db.from(users).filter(|u| u.team == i).for_update().skip_locked().ready()

## PostgreSQL only: needs distinct_on : {}
db.from(users).distinct_on(|u| u.team).order_by(|u| u.team, Asc).ready()

## Dialect expression: a witness argument
db.from(users).filter_with(|db, u| Postgres.ilike(db, u.name, p))
```

**AST:** `Select.locks` with typed strength, `Select.distinct = DistinctOn(..)`, and `Ext` for `ILIKE`.

**SQL** **[run: facts/f_tx_mig.out, facts/f_types.out]**. Hand-written, since no renderer exists for these.

```sql
-- PostgreSQL. SQLite has no form for any of these three.
SELECT "t1"."id" AS "id" FROM "users" AS "t1" WHERE "t1"."team" = $1 FOR UPDATE SKIP LOCKED
SELECT DISTINCT ON ("t1"."team") "t1"."id" AS "id" FROM "users" AS "t1" ORDER BY "t1"."team" ASC
SELECT "t1"."id" AS "id" FROM "users" AS "t1" WHERE "t1"."name" ILIKE $1

-- Portable replacement for DISTINCT ON: this form ran on both engines
SELECT dept, name FROM (SELECT dept, name, row_number() OVER (PARTITION BY dept ORDER BY salary DESC) AS rn FROM users) WHERE rn = 1
```

| Misuse | Caught |
| --- | --- |
| Locks on SQLite | Compile **[types: surface2/neg_d_lock_on_sqlite.roc]** |
| `FOR UPDATE` with `GROUP BY`, `DISTINCT`, `UNION`, aggregates | Compile, by state **[types: surface2/neg_a_lock_after_group.roc, neg_b_lock_after_distinct.roc, neg_c_lock_on_compound.roc]** |
| `FOR UPDATE` with a window function | Compile by construction: `select_w` returns `Selected`, which has no `for_update` **[types: surface2/Api.roc]** |
| `DISTINCT ON` on SQLite | Compile **[types: surface2/neg_e_distinct_on_sqlite.roc]** |
| `DISTINCT ON` keys not leading `ORDER BY` | **Run time** on PostgreSQL. Translator refusal needed **[unverified: not built]** |
| Lock timeout, `NOWAIT` conflict | **Run time**: `55P03` **[run]** classified as `LockNotAvailable` |

**The capability error message is acceptable but uneven** **[run: caps/, output out/caps.txt]**. A witness gives `Hint: This record is missing the field: postgres`. A method gate says only `The for_update method on Api.Query has an incompatible type`, with no hint. When the receiver's `db` is not pinned by an annotation, the report lands on the whole expression. Keep the method gate, annotate `db` constants, and list the common messages in the docs.

**`RETURNING` by SQLite version** **[run: facts/sqlite_versions.out]**. Present at 3.37.2 and absent at 3.31.1. SQLite 3.35 is the documented start **[unverified]**.

| SQLite feature | 3.31.1 | 3.37.2 | 3.45.1 |
| --- | --- | --- | --- |
| `RETURNING`, `STRICT`, `UPDATE FROM`, `MATERIALIZED`, `DROP COLUMN` | No | **Yes** | Yes |
| `RIGHT`/`FULL JOIN`, `IS DISTINCT FROM`, `->`, `->>`, `unixepoch` | No | **No** | Yes |
| `string_agg`, `ORDER BY` in aggregates, `jsonb()` | No | No | Yes |

**Other PostgreSQL-only clauses** that all ran: `FETCH .. WITH TIES`, `TABLESAMPLE`, `GROUPING SETS`, `ROLLUP`, `MERGE` **[run: facts/f_types.out]**. **Decision:** none are in the core for now. `Sql.Unchecked` or a plugin can provide them.

**Change to the draft:** §5.1 `Caps` gains the capabilities used here.

### Feature 12. Plugin system proof

Four third-party modules were written against the prototype's public surface, in separate files that import only `Sb`, `Ast` and `Bf`. All run through one probe **[gen: p12_plugins.roc, output out/p12.txt, executed by facts/exec_plugins.py, results in facts/exec_plugins.out]**.

**The pgvector extension binary was not available.** Its SQL ran against a stand-in on PostgreSQL: a `vector` domain over `float8[]`, a `<=>` operator defined in SQL, and the harness rewrote `[1,0]` to `{1,0}`. So the operator text, cast and slot positions are checked, while real pgvector behaviour, index use and the `[1,0]` input form are **[unverified]**.

#### Plugin 1: pgvector (PostgreSQL)

```roc
## Plugin 1, third party: pgvector for PostgreSQL. Uses only the public plugin surface.
import Sb
import Ast
import Bf

Pgvector :: {}.{
	## The column type. Opaque, so a captured value goes through the bind format.
	Vector :: { items : List(F64) }.{
		from_list : List(F64) -> Vector
		from_list = |items| Vector.({ items, })

		encoder_for : _
	}

	## Distances: intrinsics gated by the capability record.
	cosine_distance : Sb.Scope({ pgvector : {}, postgres : {}, ..c }), Pgvector.Vector, Pgvector.Vector -> F64
	l2_distance : Sb.Scope({ pgvector : {}, postgres : {}, ..c }), Pgvector.Vector, Pgvector.Vector -> F64
	inner_product : Sb.Scope({ pgvector : {}, postgres : {}, ..c }), Pgvector.Vector, Pgvector.Vector -> F64

	node : Str -> (List(Ast.Expr) -> Try(Ast.Expr, Str))
	node = |name| |args| match args {
		[_, _] => Ok(Ext({ plugin: "pgvector", name, args, attrs: [] }))
		_ => Err("`${name}` takes two vectors")
	}

	infix : Str, Str -> Sb.PluginNode
	infix = |name, symbol| {
		plugin: "pgvector",
		name,
		render: |args, _| match args {
			[a, b] => Ok("(${a} ${symbol} ${b})")
			_ => Err("`${name}` takes two vectors")
		},
	}

	vector_proxy : Code.Proxy(Pgvector.Vector)
	vector_proxy = Code.proxy()

	## pgvector's text input form: `[1,2,3]`.
	to_param : Bf.V -> Try(Str, Str)
	to_param = |v| match v {
		VRec([{ name: "items", value: VList(xs) }]) => {
			parts = xs.map_try(
				|x| match x {
					VF64(f) => Ok(f.to_str())
					VInt(i) => Ok(i.to_str())
					VDec(d) => Ok(d.to_str())
					_ => Err("a vector holds numbers")
				},
			)?
			Ok("[${Str.join_with(parts, ",")}]")
		}
		_ => Err("not a vector")
	}

	plugin : Sb.Plugin
	plugin = {
		name: "pgvector",
		capability: "pgvector",
		functions: [
			{ prim: Code.prim(Pgvector.cosine_distance), lower: Pgvector.node("cosine") },
			{ prim: Code.prim(Pgvector.l2_distance), lower: Pgvector.node("l2") },
			{ prim: Code.prim(Pgvector.inner_product), lower: Pgvector.node("inner") },
		],
		types: [{ type: Code.type_id(Pgvector.vector_proxy), sql: Named("vector"), to_param: Pgvector.to_param }],
		nodes: [Pgvector.infix("cosine", "<=>"), Pgvector.infix("l2", "<->"), Pgvector.infix("inner", "<#>")],
		transforms: [],
	}
}
```

```roc
## Use: the nearest neighbours, and a distance filter
knn = |probe, k|
	vdb.from(items)
		.select_with(|db, i| { id: i.id, dist: Pgvector.cosine_distance(db, i.embedding, probe) })
		.order_by(|r| r.dist, Asc)
		.limit(k)
		.ready()
```

```sql
SELECT ("t1"."embedding" <=> $1::vector) AS "dist", "t1"."id" AS "id" FROM "items" AS "t1"
ORDER BY ("t1"."embedding" <=> $1::vector) ASC LIMIT $2::BIGINT
```

Result against the stand-in: `0|1 ; 0.29289321881345254|3`.

#### Plugin 2: FTS5 (SQLite)

```roc
## Plugin 2, third party: SQLite FTS5.
import Sb
import Ast

Fts5 :: {}.{
	## `row MATCH query`. The whole row is the argument, because FTS5 matches a table, not a column.
	matches : Sb.Scope({ fts5 : {}, sqlite : {}, ..c }), row, Str -> Bool

	## Column-scoped match: an ordinary column is enough.
	column_matches : Sb.Scope({ fts5 : {}, sqlite : {}, ..c }), Str, Str -> Bool

	## Relevance. Lower is better in bm25.
	bm25 : Sb.Scope({ fts5 : {}, sqlite : {}, ..c }), row -> F64

	## Marked-up text of one column, chosen by its position in the virtual table.
	highlight : Sb.Scope({ fts5 : {}, sqlite : {}, ..c }), row, I64, Str, Str -> Str

	render_args : List(Str) -> Str
	render_args = |xs| Str.join_with(xs, ", ")

	nodes : List(Sb.PluginNode)
	nodes = [
		{ plugin: "fts5", name: "match", render: |args, _| match args {
			[a, b] => Ok("(${a} MATCH ${b})")
			_ => Err("MATCH takes two operands")
		} },
		{ plugin: "fts5", name: "bm25", render: |args, _| Ok("bm25(${Fts5.render_args(args)})") },
		{ plugin: "fts5", name: "highlight", render: |args, _| Ok("highlight(${Fts5.render_args(args)})") },
	]

	lower : Str -> (List(Ast.Expr) -> Try(Ast.Expr, Str))
	lower = |name| |args| Ok(Ext({ plugin: "fts5", name, args, attrs: [] }))

	plugin : Sb.Plugin
	plugin = {
		name: "fts5",
		capability: "fts5",
		functions: [
			{ prim: Code.prim(Fts5.matches), lower: Fts5.lower("match") },
			{ prim: Code.prim(Fts5.column_matches), lower: Fts5.lower("match") },
			{ prim: Code.prim(Fts5.bm25), lower: Fts5.lower("bm25") },
			{ prim: Code.prim(Fts5.highlight), lower: Fts5.lower("highlight") },
		],
		types: [],
		nodes: Fts5.nodes,
		transforms: [],
	}
}
```

```sql
SELECT highlight("t1"."docs", 0, '[', ']') AS "mark", "t1"."title" AS "title"
FROM "docs" AS "t1" WHERE ("t1"."docs" MATCH ?1)

SELECT bm25("t1"."docs") AS "rank", "t1"."title" AS "title"
FROM "docs" AS "t1" WHERE ("t1"."docs" MATCH ?1) ORDER BY bm25("t1"."docs") ASC
```

Results on real FTS5: `[('[Roc] language', 'Roc language')]`, and a ranked list with `Roc language` first.

**The whole-row form is the key finding.** A builder always aliases its tables, and FTS5 rejects the alias: `t1 MATCH ?` and `bm25(t1)` both fail with `no such column: t1`. The forms that work name the **alias and the table**: `t1.docs MATCH ?` and `bm25(t1.docs)` **[run: facts/f_plugins.out]**. The draft's `Lowering` passes only `args : List(Ast.Expr)`, with no way to express a whole row. The prototype added `RowRef({ alias, table })`.

#### Plugin 3: soft deletes (AST transform)

```roc
## Plugin 3, third party: soft deletes, as a pure AST transform.
import Sb
import Ast

SoftDelete :: {}.{
	## Every read of a listed table hides deleted rows, and DELETE becomes an UPDATE.
	plugin : List(Str), Str -> Sb.Plugin
	plugin = |tables, column| {
		name: "soft-delete",
		capability: "soft_delete",
		functions: [],
		types: [],
		nodes: [],
		transforms: [|s| SoftDelete.rewrite(s, tables, column)],
	}

	live : Str, Str -> Ast.Expr
	live = |alias, column| IsNull(Column({ source: alias, name: column }))

	## An outer-joined table takes the test in its ON clause, or the join would become an inner join.
	pushed : Ast.Source, List(Str), Str -> { source : Ast.Source, tests : List(Ast.Expr) }
	pushed = |src, tables, column| match src {
		Table(t) if tables.contains(t.name) => { source: Table(t), tests: [SoftDelete.live(t.alias, column)] }
		Join(j) => {
			l = SoftDelete.pushed(j.left, tables, column)
			r = SoftDelete.pushed(j.right, tables, column)
			with_on = |tests| match (j.on, tests) {
				(_, []) => j.on
				(On(e), _) => On(And([e].concat(tests)))
				(_, _) => On(And(tests))
			}
			match j.kind {
				Left => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(r.tests) }), tests: l.tests }
				Right => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(l.tests) }), tests: r.tests }
				Full => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(l.tests.concat(r.tests)) }), tests: [] }
				_ => { source: Join({ ..j, left: l.source, right: r.source }), tests: l.tests.concat(r.tests) }
			}
		}
		other => { source: other, tests: [] }
	}

	rewrite : Ast.Stmt, List(Str), Str -> Ast.Stmt
	rewrite = |stmt, tables, column| match stmt {
		Delete(d) if tables.contains(d.table) => Update({ ctes: d.ctes, table: d.table, alias: d.alias, set: [{ column, value: Call({ name: "CURRENT_TIMESTAMP_FN", args: [], distinct: Bool.False }) }], filter: d.filter, returning: d.returning })
		other => Sb.map_selects(
			other,
			|q| match q.source {
				Ok(src) => {
					done = SoftDelete.pushed(src, tables, column)
					{ ..q, source: Ok(done.source), filter: Sb.conj(q.filter, done.tests) }
				}
				Err(_) => q
			},
		)
	}
}
```

```sql
-- A LEFT JOIN keeps its outer rows: the joined table's test goes in ON
SELECT "t1"."name" AS "name", "t2"."title" AS "title" FROM "users" AS "t1"
LEFT JOIN "posts" AS "t2" ON (("t2"."author" = "t1"."id") AND ("t2"."deleted_at" IS NULL))
WHERE ("t1"."deleted_at" IS NULL)

-- A subquery is rewritten too
SELECT "t1"."name" AS "name" FROM "users" AS "t1"
WHERE (EXISTS (SELECT 1 AS "value" FROM "posts" AS "s1" WHERE (("s1"."author" = "t1"."id") AND ("s1"."deleted_at" IS NULL)))
       AND ("t1"."deleted_at" IS NULL))

-- DELETE becomes UPDATE. The function name below is a placeholder: see gap 5.
UPDATE "users" AS "t1" SET "deleted_at" = CURRENT_TIMESTAMP_FN() WHERE ("t1"."id" = $1::BIGINT)
```

Putting the test in `WHERE` would turn the `LEFT JOIN` into an inner join, which the probe confirmed **[run: facts/f_plugins.out]**.

#### Plugin 4: camelCase (AST transform)

```roc
## A fourth plugin: camelCase fields over snake_case columns, kept as a pure transform.
import Sb

CamelCase :: {}.{
	snake : Str -> Str
	snake = |name| Str.from_utf8_lossy(
		name.to_utf8().fold(
			[],
			|acc, b| if b >= 65 and b <= 90 acc.append(95).append(b + 32) else acc.append(b),
		),
	)

	plugin : Sb.Plugin
	plugin = { name: "camel-case", capability: "camel_case", functions: [], types: [], nodes: [], transforms: [|s| Sb.map_columns(s, CamelCase.snake)] }
}
```

```sql
SELECT "t1"."display_name" AS "displayName", "t1"."user_id" AS "userId" FROM "camel_users" AS "t1"
WHERE ("t1"."display_name" = $1::TEXT) ORDER BY "t1"."user_id" ASC
```

**§5.3 of the draft is wrong to drop this.** The output alias keeps the Roc field name, so the decoder needs no change and the types do not change. A column-renaming transform is enough.

#### What the plugin interface cannot express

| # | Gap | Evidence | Needed |
| --- | --- | --- | --- |
| 1 | A whole-row argument | FTS5 fails without alias and table name **[run]** | `RowRef`, in the prototype **[gen]** |
| 2 | Table-valued sources: `docs(?)`, `json_each(..)` | Valid SQL **[run: facts/f_plugins.out]**, with no builder path | `Source.Ext` and `db.from_fn` **[unverified]** |
| 3 | DDL: `CREATE EXTENSION`, `CREATE VIRTUAL TABLE`, index operator classes | FTS5 needs its own DDL and has no `STRICT` form **[run]** | `Ddl.Ext`, and a plugin column-type hook in `TableDef` **[unverified]** |
| 4 | Connection settings, such as `SET hnsw.ef_search` | No hook exists | `Plugin.on_connect : List(Str)` **[unverified]** |
| 5 | Niladic SQL keywords | `Call` always prints parentheses. The probe rendered `CURRENT_TIMESTAMP_FN()`, and **the harness replaced that text before executing it** | `Expr.Keyword` **[unverified]** |
| 6 | A transform adding a run-time value, such as a tenant id | §5.6 rules it out, and multi-tenancy is a main use of transforms | Decision needed: [§7](#7-decisions-needed), U6 |
| 7 | Schema knowledge in a transform | `SoftDelete.plugin` takes a hand-written table list | Pass the `TableDef` shapes to the transform **[unverified]** |
| 8 | Reaching every statement | **My soft-delete plugin misses `UPDATE`, upserts and subqueries inside a rewritten `DELETE`**, and a CTE named like a table would be wrongly filtered. A correct plugin needs a package-supplied walker over all statements and scopes | `Ast.walk` with scope information |
| 9 | Decoding a plugin type | `Vector` has `encoder_for` and no `parser_for`, so selecting an embedding is untested **[unverified]** | Plugin types implement `parser_for` against the row format |
| 10 | Ordering by a witness expression without selecting it | `order_by` reads the result row, so `dist` must be selected | `order_by_with` **[unverified]** |
| 11 | A renderer limited to one dialect | The probe's report rendered the pgvector node for SQLite too. Types stop this for users, but nothing stops it in the renderer | `PluginNode.dialects`, with `NoForm` otherwise |

The prototype's `render` receives already rendered strings, which is the weakness §5.4 warns about. The draft's `Piece` form should stay.

**Change to the draft:** §5.4 and §5.5 take the additions above, and §5.3's camelCase row becomes **Keep, as a transform**.

---

## 4. Verification results

### 4.1 Status of the draft's items

| Item | Status | Evidence |
| --- | --- | --- |
| **V1** Mechanisms at full size | **Holds** for reads, in a 1,300-line prototype. Writes are not rendered | `Sb.roc` |
| **V2** `Prepared` with a full AST and generic reader | **Holds** | `out/big.txt`, `out/big200.txt` |
| **V3** Compile-time cost | **`roc check` passes. Optimised builds do not scale** | [§4.3](#43-compile-time-and-run-time-cost) |
| **V4** `Code.Binds` at every position | **Holds** at filter, witness filter, select, order, limit, join, update's two lambdas, the insert value place and upsert | `x4_binds_positions.roc`, `f1`–`f9` |
| **V5** Self-describing bind format | **Holds**, tested with `Vector`. A whole row with an opaque field arrives as **one** `Encoded` blob, and absent `?:` fields write nothing, so counts cannot be trusted. `Uuid` and `Timestamp` were not run | `Bf.roc`, `p12_plugins.roc` |
| **V6** `Schema.of` reads `db` generically | **Holds** | `caps/case_schema_lie.roc` |
| **V7** Row and `new` check | **Holds** for rule 1 and generated-column detection. The other four rules are not written | `s1_schema.roc`, `s3_bad_new.roc` |
| **V8** Patch diff | **Holds**, including two lambdas. Detecting a generated column in a patch is not built | `x4_binds_positions.roc` |
| **V9** `new` as `excluded` | **Holds**: `old` is `p0` and `new` is `p1` | `x4_binds_positions.roc` |
| **V10** Joined `Clause` | **Holds** | `f9_dynamic.roc` |
| **V11** `.?field` normal forms | **Resolved** | `nf1.roc`, `nf2.roc` |
| **V12** Limit with static inputs | **Holds** for a static limit plus dynamic clauses. A `Dynamic.limit` method is not built | `d2_dyn_limit.roc` |
| **V13** Nested `Caps` aliases | **Holds** | `caps/case_ok_nested_alias.roc` |
| **V14** Platforms on the fork | **Unverified.** A local basic-cli checkout has `Sqlite.roc`, but nothing was built | |
| **V15** PostgreSQL behaviour | **Tested on 15.18 only.** PostgreSQL 13 and 14 are untested | `facts/` |
| **V16** Rendering cost | **Acceptable** | [§4.3](#43-compile-time-and-run-time-cost) |
| **V17** `n07` message | **Reproduced.** The hint lists optional fields as missing. Report upstream, and accept for now | `.tmp/proto/surface/n07_insert_missing_field.roc` |
| **Q1** `.default` plain value | **Yes**: `.default(\|u\| u.active, Bool.True)` compiles and arrives as a literal | `s1_schema.roc` |
| **Q2** Projections on `Clause` | Keep `dynamic_select` | No new evidence |
| **Q3** Static to `Dynamic` | **Yes** | `f9_dynamic.roc` |
| **Q4** `Sql.Timestamp` in core | Keep in core | [Feature 10](#feature-10-types) |
| **Q5** Inline or bind literals | **Inline**: an expression index needs a literal **[run: facts/f_plugins.out]** | |
| **Q6** Batch split | Keep. PostgreSQL's limit is unverified | [§4.4](#44-probes-that-failed-or-were-inconclusive) |
| **F1** `refuse_or` | **Still wanted**: no workaround keeps compile errors | `r1`, `r2`, `r3` |
| **F2**, **F4** | Not tested | |
| **F3** Match captures | **Still applies** | `.tmp/proto/i_c_inline_match_bound.roc` |

### 4.2 The `refuse_at` crash

No regime detection exists in `Builtin`. Three workarounds were tried:

| Attempt | Result | Probe |
| --- | --- | --- |
| Make every builder step a `Code.Bound` | Turns the crash into a compile error, **but breaks chains with several captures** (`cannot bind this captured value`) | `r1_bound_receiver.roc`, `r3_bound_chain_captures.roc` |
| Return `Err` as a fallback | No crash, but compile errors are lost | `r2_terminal_refusal.roc` |
| Keep `refuse_at` | The crash stays in the discouraged local-builder shape | Draft §7.3 |

**The draft's decision stands.** Fork change F1 remains the fix.

### 4.3 Compile-time and run-time cost

**`roc check`, cold, generated queries** **[run: scale.sh, out/scale.txt]**

| Queries | Time | Peak memory |
| --- | --- | --- |
| 6 | 1.19 s | 484 MB |
| 100 | 1.91 s | 524 MB |
| 200 | 2.54 s | 609 MB |
| 400 | 4.03 s | 762 MB |
| 800 | 7.07 s | 1.14 GB |

An unchanged file reruns in 0.1 to 0.5 s, so results are cached despite the fork docs' statement that they are not **[src: docs/langref/reifying.md:914]**. A refusal is still reported on the cached run, and any edit, even to a comment, reruns everything (7.3 s at 800). The translators really run: a bad clause at query 801 is refused **[run: s800bad.roc]**. **Caveat:** this prototype's translator is smaller than the real one. At about 7 ms per query now, I estimate up to 30 s at 800 queries for a full translator **[unverified]**.

**Optimised builds grow roughly quadratically with run-time arguments** **[run: out/build_scale3.txt, out/build_scale4.txt, out/build_scale5.txt]**

| Queries | `--opt=dev` | `--opt=speed` | `--opt=speed`, `main` split into 20-query functions |
| --- | --- | --- | --- |
| 100 | 0.4 s | 23.6 s | 24.0 s |
| 200 | | 84.9 s | 100.5 s |
| 400 | 1.1 s | **Over 280 s, stopped** | **Over 175 s, stopped** |

- Memory stayed under 1 GB at 200 queries, so this is time and not memory.
- Literal arguments hide the problem: 400 queries with constant arguments built in 5.0 s, because the compiler evaluates them away **[run: out/build_scale2.txt]**.
- Splitting `main` does not help, and **the cause is not isolated**. The growth might be in the fork's optimiser or in the generic code each query instantiates.
- The probe stopped at the first step that exceeded its limit, as the task required.

**One large statement** (200 output columns, 200 filters, 6 joins) **[run: out/big.txt, out/big200.txt]**: `roc check` 8.0 s and 3.55 GB, optimised build 123.8 s and 3.54 GB, binary 4.2 MB.

**Render cost** **[run: out/big.txt, out/big200.txt]**

| Statement | SQL size | Time per render |
| --- | --- | --- |
| 10 columns, 5 filters, 1 join | 1.1 KB | 15 µs |
| 100 columns, 100 filters, 4 joins | 14.4 KB | 141 µs |
| 200 columns, 200 filters, 6 joins | 28.8 KB | 404 µs |

The first two rows were measured before `And` was flattened, and the third after it. Each is 20,000 renders divided into the process's run time.

Rendering is negligible next to a round trip. **No statement cache is needed.**

**A deep AST overflows the stack.** A left-nested `And` of 200 filters overflowed at run time **[run: out/big.txt, last row]**. Flattening fixed it **[run: out/big200.txt]**. Which walk overflowed was not isolated. The rule: `And` and `Or` stay flat.

### 4.4 Probes that failed or were inconclusive

| Probe | Outcome |
| --- | --- |
| PostgreSQL's 65,535 parameter limit | **Inconclusive.** A text `PREPARE` accepted 65,536 parameters, and the limit applies at the protocol's Bind message, which I did not exercise. Treat Q6's number as unverified |
| Deadlock SQLSTATE | The deadlock was detected, but `40P01` was not captured in the session that received it |
| Stack overflow source | Fixed by flattening, without finding which walk overflowed |
| Collation-sensitive behaviour | The server ran in the `C` locale, so sort-order claims do not cover other locales |
| PostgreSQL versions | Only 15.18 was run |
| pgvector | The extension is not available here, so a stand-in was used |
| V14, basic-cli and basic-webserver on the fork | Not attempted |
| SQLite versions between 3.37.2 and 3.45.1 | Not available, so the exact introduction of `RIGHT JOIN` and friends is unknown. My recollection is 3.38 and 3.39 **[unverified]** |
| FTS5 inside a rolled-back transaction | The probe's output was mixed, so its behaviour is unsettled |
| `ADD COLUMN .. STORED` | Refused on a table with rows **[run: facts/f_tx_mig.out]**, but accepted by a second probe **[run: facts/f_sub_set_write.out]**. Always rebuild |

### 4.5 Review of the draft's survey corrections (§13.4)

| Correction | Review |
| --- | --- |
| Platforms have a SQLite client | **Confirmed in part**: a local basic-cli checkout has `platform/Sqlite.roc`. Versions were not compared |
| G7 applies to a pure `match` | **Confirmed** by rerunning `i_c_inline_match_bound.roc` |
| A computable chain runs at compile time | **Consistent** with `s800bad.roc`. `g_a` and `g_b` were not rerun |
| Bound clauses compose at run time | **Confirmed** by `f9_dynamic.roc` |

Further corrections to the draft itself:

| Draft claim | Finding |
| --- | --- |
| §5.3: camelCase must be dropped | Wrong: it works as a transform |
| §2.5: `.define()` should be rejected | Required: see B1 |
| §6.5, §11: `Try(b, [NoMatch])` | Does not decode |
| §1.2: SQLite 3.37 floor | `RIGHT JOIN`, `FULL JOIN`, `IS DISTINCT FROM` and `->` are absent at 3.37.2, so they need capabilities |
| §3.4: `==` on optionals is `IS NOT DISTINCT FROM` | Correct in meaning, costly on PostgreSQL |
| §13.1 V3: translators rerun uncached | Unchanged files are cached in practice |

---

## 5. Required changes to the draft

### Blockers

The design cannot be implemented until these are made.

| # | Amends | Replacement decision |
| --- | --- | --- |
| **B1** | §2.1, §2.2, §2.4, §2.5, §3.1, §5.6, §9.2, D7 | A table is a name-only handle `Table(db, row, new)`. Its properties live in a separate `TableDef` constant from `users.define()`. Plugins live in `Db(db)`, built by `Db.of(plugins)`. Statements start with `db.from(users)`. Plugin conflicts are checked in `Db.of` |
| **B2** | §6.5, §7.1, §11 | Outer joins yield `Try(b, [Null])`. Add `Sql.null`, `Sql.max_of`, `Sql.min_of` and `Sql.avg_of`. Whole outer rows use a `__present` marker. Nested nullable outputs are refused |
| **B3** | §11 (subqueries, CTEs), §3.3 | Subqueries use `table.rows()` inside a lambda, or nested chains as arguments (`where_in`, `from_query`). CTEs use declared handles: `db.with_cte(handle, query).from(handle)` and `db.with_recursive(handle, seed, step)`. Remove `.with_query(q, \|cte\| ..)` |
| **B4** | §4.3, §5.4, §5.5 | Add `Expr.RowRef`, `Source.Ext`, `Ddl.Ext` and `Expr.Keyword`. Add `Plugin.on_connect`, plugin column types in `TableDef`, `PluginNode.dialects`, and a package-supplied `Ast.walk` |

### Major

| # | Amends | Replacement decision |
| --- | --- | --- |
| **M1** | §3.4, §6.5 | Lower nullable equality by polarity ([§2.5](#25-null-comparison-must-depend-on-polarity)). SQLite always renders `IS` and `IS NOT` |
| **M2** | §3.3 | Statement states are `Query`, `Grouped`, `Selected`, `Compound` and `Locked`, plus `Limited` where needed |
| **M3** | §4.3, §4.4 | Adopt the AST changes of [§2.7](#27-ast-changes). A nested statement's aliases are renumbered when composed |
| **M4** | §4 (new section) | Add the rendering rules: wrap nested compounds and ordered arms, unqualified `RETURNING`, `WHERE TRUE` before `ON CONFLICT`, `EXISTS` for joined deletes, typed output literals, flat `And` and `Or`, `NOT EXISTS` for nullable `NOT IN` |
| **M5** | §1.2, §5.1 | Keep SQLite 3.37 as the floor, with `right_join` and `json_arrow` capabilities for newer versions (pending [U1](#7-decisions-needed)) |
| **M6** | §8, §11 | `Reply` gains `tag`. `transaction!` checks for a `ROLLBACK` tag, retries serialisation, deadlock and busy failures with a bound, and defaults SQLite writers to `BEGIN IMMEDIATE`. Savepoints are supported |
| **M7** | §11, new section | Migrations are checked values, with the runner, locks and SQLite rebuild procedure of [Feature 7](#feature-7-migrations-and-ddl) |
| **M8** | §1.3, §10, §13.3 | Add a release-build budget to Phase 0, and find the cause of the quadratic growth before Phase 2. Add it as fork issue **F5** |
| **M9** | §10 | Move joins, aggregates, subqueries and CTEs from Phase 10 into Phase 2, since they shape the translator, the handle and the alias walk |

### Minor

| # | Amends | Replacement decision |
| --- | --- | --- |
| **N1** | §2.2, Q1 | `.default` takes a plain value |
| **N2** | §5.3 | camelCase is kept as a transform |
| **N3** | §13.2, Q3 | `q.dynamic()` is allowed on a top-level static query |
| **N4** | §4.2 | Remove the statement cache fallback, since rendering is cheap |
| **N5** | §6.3 | Fix the timestamp text form, set the session zone to UTC, and write UUIDs in lowercase |
| **N6** | §3.4 | Do not map `//` and `%` until a differential test covers zero divisors. Cast `AVG` to `DOUBLE PRECISION` |
| **N7** | §7.3 | Add the new error rows: `Sql.null` forgotten, and lock states |
| **N8** | §9 | Avoid `match Code.ty_of(..)` directly in package code, because its warning (`unconditional condition`) appears in users' builds. Route it through a helper |
| **N9** | §4.3 | Check aliases against PostgreSQL's 63-byte limit |
| **N10** | §13.3 | Report the misleading format error: using an alias of the format type gives `needs encode_record`, when the format must be named directly |

---

## 6. Verdict on the architecture

**The core survives.** No finding requires a different architecture, and each decision below was tested:

| Decision | Verdict |
| --- | --- |
| D1 Lambda clauses over plain records | **Survives**, and extends to joins, groups, windows and subqueries |
| D2 `Clause` values for dynamic queries | **Survives**, including joined rows and static plus dynamic inputs |
| D3 No parameter records | **Survives** |
| D4 Capability records | **Survives**, with more capabilities and uneven but usable errors |
| D5 Witness arguments | **Survives**, with a second witness for windows |
| D6 AST between translation and rendering | **Survives**, at a measured 15 to 404 µs per render |
| D7 `Table(db, row, new)` | **Survives as a type, but the value is redesigned** (B1) |
| D8 `?:` means nullable | **Survives**, with polarity-aware lowering (M1) |
| D9 `refuse_at` | **Survives**, with the known crash until F1 |
| D10 Derived `parser_for` | **Survives**, restricted to `Try(a, [Null])` (B2) |
| D11 Injected transport | **Survives**, with `Reply.tag` |
| D12 Plugins merged in a constant | **Survives**, moved to `Db.of` |

**What must be redesigned:** the table handle and plugin location (B1), the nullable tag (B2), the subquery and CTE surface (B3) and the plugin interface (B4). These are bounded surface changes, and the first three are already working in the prototype.

**The open risk is build time.** If quadratic growth in optimised builds is inherent in the fork, a large application pays for it on every release build. It does not change the architecture, but it should be understood before Phase 2.

---

## 7. Decisions needed

| # | Decision | Options | Recommendation |
| --- | --- | --- | --- |
| **U1** | SQLite floor | (a) 3.37, with capabilities for newer features. (b) Raise to a version with `RIGHT JOIN` and `->` | **(a).** The tested 3.37.2 library has everything the core needs, and capabilities cover the rest |
| **U2** | PostgreSQL floor | (a) 13 as proposed. (b) 15, the only version tested | **(b)** until CI covers older versions |
| **U3** | Investigate the release-build growth now, or after Phase 2 | (a) Now. (b) Later | **(a).** A short investigation with a minimal reproduction, since it may change how `Prepared` is generated |
| **U4** | Pursue fork change F1 (`refuse_or`) | (a) Propose it now. (b) Live with the crash | **(a).** It is small and removes the one run-time crash in the design |
| **U5** | Migrations | (a) Hand-written values with a compile-time check. (b) Add a schema-diff generator | **(a)** first. A generator can be added later that writes the same values |
| **U6** | May a transform add run-time values, such as a tenant id? | (a) No, as §5.6 says. (b) Yes, with transform inputs appended after the statement's slots | **(b).** Multi-tenancy is a main reason to want transforms, and appended slots do not disturb existing numbering. It needs a probe first |
| **U7** | `==` on two nullable columns | (a) Keep Roc's meaning, `IS NOT DISTINCT FROM`, with its plan cost. (b) Refuse it and make the user choose | **(a).** It is correct by default, and the common case of a nullable against a required value gets a plain `=` |
| **U8** | A distinct `Tx` type for transaction bodies | (a) Yes, a compile error for using the outer connection. (b) No, one `Conn` type | **(a).** It costs one type and prevents a silent bug |
