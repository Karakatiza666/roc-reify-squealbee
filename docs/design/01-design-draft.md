# Design draft: roc-reify-sql-builder

Status: first draft, for review by the follow-up agent. Date: 2026-11-19.
Compiler: the `reify` fork of Roc, release `nightly-reify-2026-11-15-ee91030` (the survey's pin).
Input: [`00-surrealdb-survey.md`](00-surrealdb-survey.md), cited below as **S§n**.

## How to read this document

**Evidence.** A design choice that depends on the compiler cites its source:

| Tag | Meaning |
| --- | --- |
| **S§n** | A section of the survey |
| **P:name** | A probe I ran for this draft on the pinned compiler. [Appendix A](#appendix-a-probe-index) lists them. Files are in `.tmp/proto/` |
| **Fork docs** | `docs/langref/reifying.md` in the fork at the pin |
| **Unverified** | Nothing has tested it. Each one is listed in [§13](#13-open-questions-and-unverified-assumptions) |

**Roc snippets.** Each Roc block is labelled with one of three levels:

| Label | Meaning |
| --- | --- |
| **Checked (ran)** | Copied from a probe that compiled and ran on the pinned compiler, against a throwaway prototype translator (`.tmp/proto/Sq.roc`, about 260 lines) |
| **Checked (types)** | Copied from a file that passes `roc check` on the pinned compiler, against a **signature stub** of the proposed API (`.tmp/proto/surface/`). The types are proven. The stub's bodies are placeholders, so behaviour is not |
| **Illustrative** | Not compiled |

The stub is not vacuous: 14 deliberately wrong programs fail against it and one valid control passes (**P:n01–n14**, **P:p01**).

---

## 0. Decisions at a glance

| # | Decision | Why | Depends on |
| --- | --- | --- | --- |
| D1 | A query clause is a plain Roc lambda over a plain record | The strongest part of the surrealdb DevX | S§1.2, S§3.2 |
| D2 | **Dynamic queries are built from `Clause` values.** Each clause is its own compile-time translation holding its own captured values, and clauses compose at run time | Removes the survey's largest UX limit: captures and conditional building now mix | S§1.6, S§1.7, **P:t1**, **P:i_a** |
| D3 | **No parameter records.** Captures are the only way a run-time value enters a clause | D2 makes `filter_by` and `prepare(params)` unnecessary, which halves the API | D2 |
| D4 | **The dialect is a phantom record of capabilities**, such as `{ postgres : {}, returning : {}, pgvector : {} }` | Open to third parties with no registry, and wrong-dialect use is an ordinary type error | **P:c_d**, **P:f_g**, **P:e_f** |
| D5 | Dialect-specific functions take a **witness** argument: `\|db, u\| Postgres.ilike(db, u.name, p)` | Ties an expression to the query's dialect at the type level | S§4.8, **P:c_c**, **P:c_d** |
| D6 | A structured, function-free **AST** sits between translation and rendering. Translation runs at compile time, and rendering runs when the statement executes | Needed for plugins, and one statement can serve two dialects | S§5.2, S§10.3, **P:g_c** |
| D7 | A table is `Table(db, row, new)`: the row you read and the record you insert | Real type errors on inserts, without type-level record arithmetic | S§8.1 (G12, G13), **P:n07–n09** |
| D8 | `?:` means nullable. SQL's three-valued logic never reaches the user | The compiler forces `.?field` handling | S§3.3, S§9.4, **P:n06**, **P:d_decode** |
| D9 | An untranslatable clause is a **compile error at the user's line** through `refuse_at` | Replaces the surrealdb package's "one `expect` per query" | S§7.3, **P:c_e**, **P:c_f** |
| D10 | Rows decode through the derived `parser_for`, using a format this package owns | No user decoders, and no tie to a wire format | S§3.7, S§8.1 (G17), **P:d_decode** |
| D11 | The transport is a record of effectful functions supplied by the app | Works on any platform | S§5.3 |
| D12 | Plugins merge in a top-level constant, so a conflict stops the build | Conflicts cannot reach production | **P:e_h** |

The largest known weakness is in D9. A chain the compiler cannot compute crashes at run time on an unsupported clause instead of failing the build ([§7.3](#73-compile-time-errors)). Fork change **F1** closes that gap. The design works without F1.

---

## 1. Goals, non-goals and what DevX means here

### 1.1 Goals

1. **SQL users get what surrealdb users get**: queries written as Roc lambdas, inferred result types, no strings, no code generator and no decoders.
2. **Strict per-dialect typing.** A feature the connected database lacks is a compile error.
3. **Open extension.** A third party adds a dialect, function, type, operator or AST transform without changing this package.
4. **Conditional query building that feels natural**, because Kysely users expect it.
5. **Injection safety by construction.**
6. **Platform independence.** The core imports no platform.

### 1.2 Non-goals

| Non-goal | Reason |
| --- | --- |
| MySQL, MSSQL and others in this package | Out of scope. The plugin system must not prevent them |
| An ORM (identity map, lazy loading, change tracking) | This is a query builder |
| Hiding dialect differences | A portable subset exists, but the type system exposes the differences |
| Running on stock Roc | `Code` exists only in the fork (S§0, fact 3) |
| Supporting every SQL statement in the typed API | `Sql.Unchecked` is the escape hatch |
| SQLite older than 3.37 or PostgreSQL older than 13 | `RETURNING` needs SQLite 3.35 (S§10.2) and `STRICT` needs 3.37. The PostgreSQL floor is a proposal |

### 1.3 What DevX means, measurably

| Property | Test |
| --- | --- |
| No second language | A clause contains no column strings |
| No ceremony | A table is one type alias, one `new` alias and one declaration |
| Errors at your line | Each row of the [error catalogue](#73-compile-time-errors) has a must-not-compile test |
| One way to do each thing | No `x` / `x_by` doubling (S§10.3 lists that doubling as a wart) |
| Honest SQL | A `to_sql` for every statement, and output a reader would recognize |
| Nothing subtly wrong | A builtin maps to SQL only when a differential test shows the same answers (S§4.8) |

### 1.4 Side by side

**Setup.** Kysely needs a database interface and a dialect object. Here, the row types are the schema.

```ts
// Kysely (illustrative)
interface UserTable {
  id: Generated<number>
  email: string
  name: string
  bio: string | null
  active: ColumnType<boolean, boolean | undefined, boolean>
  created_at: ColumnType<Date, never, never>
}
interface Database { users: UserTable }
const db = new Kysely<Database>({ dialect: new PostgresDialect({ pool }) })
```

*Checked (types): `surface/Example.roc`*

```roc
User : { id : I64, email : Str, name : Str, bio ?: Str, active : Bool, created_at : Postgres.Timestamptz }

NewUser : { email : Str, name : Str, bio ?: Str, active ?: Bool }

users : Sql.Table(Pg, User, NewUser)
users =
	schema.table("users")
		.identity(|u| u.id)
		.primary_key(|u| u.id)
		.unique(|u| u.email)
		.default(|u| u.active, |_| Bool.True)
		.default_with(|u| u.created_at, |db| Postgres.now(db))
		.check(|u| u.name != "")
```

**A query.**

```ts
// Kysely (illustrative)
const cards = await db.selectFrom('users')
  .select(['email', 'name'])
  .where('active', '=', true)
  .where('email', 'like', `%${domain}`)   // the user must escape % and _
  .orderBy('name', 'asc')
  .limit(pageSize).offset(20)
  .execute()
```

*Checked (types): `surface/Example.roc`*

```roc
active_cards : Str, U64 -> Sql.Prepared(Pg, List(Card))
active_cards = |domain, page_size|
	Sql.from(users)
		.filter(|u| u.active and u.email.ends_with(domain))
		.select(|u| { email: u.email, name: u.name })
		.order_by(|c| c.name, Asc)
		.limit(page_size)
		.offset(20)
		.ready()
```

**Conditional building.** This is where the surrealdb package falls short (S§2.9). Kysely reassigns a variable. Here, a clause is a value.

```ts
// Kysely (illustrative)
let q = db.selectFrom('users').selectAll().where('active', '=', true)
if (form.name) q = q.where('name', 'ilike', form.name)
if (form.domains.length) q = q.where(eb => eb.or(form.domains.map(d => eb('email', 'like', `%${d}`))))
```

*Checked (types): `surface/Example.roc`*

```roc
named : Str -> Sql.Clause(Pg, User)
named = |text| users.clause_with(|db, u| Postgres.ilike(db, u.name, text))

in_domain : Str -> Sql.Clause(Pg, User)
in_domain = |domain| users.clause(|u| u.email.ends_with(domain))

search : Search -> Sql.Prepared(Pg, List(User))
search = |form| {
	base = users.dynamic().filter(users.clause(|u| u.active))
	with_name = match form.?name {
		Ok(text) => base.filter(named(text))
		Err(_) => base
	}
	with_domains =
		if form.domains.is_empty() {
			with_name
		} else {
			with_name.filter(Sql.Clause.any_of(form.domains.map(in_domain)))
		}
	ordered = with_domains.order_by(if form.newest_first users.order(|u| u.created_at, Desc) else users.order(|u| u.name, Asc))
	ordered.limit(50).offset(form.page * 50).ready()
}
```

**Against the surrealdb package.**

| Task | `roc-reify-surrealdb` (S§2) | This design |
| --- | --- | --- |
| Filter on a captured value | `.filter(\|i\| i.price < limit)` | The same |
| Optional filter with a capture | Compile error, so use a parameter record (S§2.9) | `base.filter(named(text))` |
| Filters from a run-time list | Compile error (`p13`) | `form.domains.map(in_domain)` |
| Unsupported clause | `Err(Unsupported)` at run time, plus an `expect` per query (S§7.3) | Compile error at the line |
| Terminals | `ready`, `prepare`, `ready_one`, `prepare_one` | `ready`, `ready_one` |
| Field typo in a `set` patch | Run-time `BadSchema` (S§2.5) | No `set`. Patches are `{ ..u, f: x }` |

---

## 2. Schema declaration

### 2.1 The decision

A table has three type parameters:

```text
Table(db, row, new)
      │    │    └── the record an INSERT takes
      │    └─────── the record a SELECT yields
      └──────────── the capability record of the database
```

Roc has no type for "this record minus its generated columns" (S§8.1, G12 and G13), so the user writes `new`. The package then **checks at compile time** that `row` and `new` agree, using `Code.ty_of` (S§3.1, fact 14) in a top-level constant, where a crash is a compile error (**P:e_h**).

| Rule checked when the table constant is evaluated | Failure |
| --- | --- |
| Each field of `new` exists in `row` with the same type | Compile-time crash naming the field |
| A required field of `new` is not `identity` or `computed` | Same |
| A field of `row` absent from `new` is nullable, or is declared `identity`, `default` or `computed` | Same |
| A field that is `?:` in `new` is nullable in `row` or has a `default` | Same |
| Each column type has a form on this dialect ([§6](#6-type-mapping)) | Same |

### 2.2 How each property is declared

| Property | Declaration | Flows into |
| --- | --- | --- |
| Column and type | A field of `row` | `Code.ty_of(row)` gives `CREATE TABLE` columns (S§3.1) |
| `NOT NULL` | A required field | Reading needs no handling |
| Nullable | `bio ?: Str` in `row` | Reading needs `.?bio` (**P:n06**) |
| Identity key | `.identity(\|u\| u.id)`, and the field is absent from `new` | `GENERATED BY DEFAULT AS IDENTITY`, or SQLite's `INTEGER PRIMARY KEY` |
| Primary key | `.primary_key(\|u\| u.id)`, or `\|m\| (m.a, m.b)` for a composite key | `PRIMARY KEY` |
| Constant default | `.default(\|u\| u.active, \|_\| Bool.True)` | `DEFAULT TRUE`, and `active ?: Bool` in `new` |
| SQL default | `.default_with(\|u\| u.created_at, \|db\| Postgres.now(db))` | `DEFAULT now()` |
| Generated column | `.computed(\|o\| o.total, \|o\| o.qty * o.price)` | `GENERATED ALWAYS AS (..) STORED`. Absent from `new`, and refused in patches |
| Unique | `.unique(\|u\| u.email)` | `UNIQUE` |
| Check | `.check(\|u\| u.name != "")` | `CHECK (..)`, the same function Roc can call |
| Foreign key | `.references(\|p\| p.author_id, users, \|u\| u.id)` | `FOREIGN KEY`. The key types must unify |
| Column name differs from the field | `.column(\|u\| u.kind, "type")` | Needed for reserved words: `in`, `with` and `targets` cannot be field names (S§8.1 G15, and I hit `targets` while writing the AST) |

A stored clause must not capture run-time values (S§4.6). The compiler already refuses that in a plain schema chain.

**Why `.default` takes a lambda** (`|_| Bool.True`): a `Code` place taking a plain value would work too (Fork docs, "Values at a Code Place"), but a lambda has one rule for constants and SQL expressions. Follow-up agent: decide whether `.default(|u| u.active, Bool.True)` reads better and compiles.

### 2.3 Plain tables

When nothing is generated, `new` equals `row`: `tags : Sql.Table(Pg, Tag, Tag)`. No second alias is needed.

### 2.4 The schema value

*Checked (types): `surface/Example.roc`*

```roc
Pg : Postgres.Caps({ pgvector : {} })

schema : Sql.Schema(Pg)
schema = Sql.Schema.of([Pgvector.plugin])
```

`Schema` holds the merged plugins, so a table declared from it gives the translator every plugin function. It is a top-level constant, and a table must be one too: a capturing chain refuses a table known only at run time (**P:c_h**, S§1.7).

**A portable table** is a generic function, because a generic top-level *constant* is refused (**P:e_b**, `value is not polymorphic`):

*Checked (ran): `f_e_portable_clause.roc`*

```roc
anywhere : {} -> Sq.Table(c, Item)
anywhere = |{}| Sq.Table.make("item", pg, [])

above : I64 -> Sq.Clause(c, Item)
above = |n| anywhere({}).clause(|i| n < i.stock)
```

The one `above` then works on both databases, and each connection renders its own placeholders (**P:f_e**, **P:g_c**):

```text
{ params: [Int(3)], sql: Ok("SELECT * FROM \"item\" WHERE ($1 < \"stock\")") }
{ params: [Int(4)], sql: Ok("SELECT * FROM \"item\" WHERE (?1 < \"stock\")") }
```

### 2.5 Rejected alternatives

| Alternative | Why not |
| --- | --- |
| Infer `new` from the argument of `insert` and check it in the translator | The check becomes a refusal without Roc's field-level type errors |
| Kysely's `Generated<T>` wrappers on row fields | Every read would have to unwrap, and clauses would stop being plain records |
| A second `Table` handle for inserts (S§2.4) | Two handles for one table is the ceremony the survey warns about |
| `.define()..done()` apart from the table (S§6.1) | A separate step that can drift from the table handle |
| Separate generated row types from a CLI | The goal is no code generator |

---

## 3. The query surface

### 3.1 Two builders, one rule

The compiler offers two regimes (S§1.6). A design that blurs them inherits the survey's worst errors, so the API separates them.

| | Static chain | Dynamic builder |
| --- | --- | --- |
| Starts with | `Sql.from(table)` | `table.dynamic()` |
| Shape | One expression ending in `.ready()` | Ordinary values in names, `if`, `match`, folds |
| Takes | Lambdas | `Clause` and `Order` **values**, plain `U64` limits |
| Translated | At compile time, as one chain | Each clause at compile time, composed at run time |
| Captures | Become input slots of the chain | Held inside each `Clause` |

**The key mechanism.** `Clause(db, row)` is a nominal type over `Code.Bound`, so `table.clause(..)` is its own chain root (S§1.6, S§1.7). The compiler translates its lambda once, and each call produces a value carrying that call's inputs. Nothing about that value is tied to a chain afterwards, so it can go in a list, pass through `if` or feed a fold.

*Checked (ran): `i_a_helpers.roc`*

```roc
dynamic : Try(Str, [None]), List(I64) -> Sq.Run(Item)
dynamic = |name, mins| {
	start = Sq.dynamic(items)
	named = match name {
		Ok(s) => start.where_(by_name(s))
		Err(_) => start
	}
	mins.fold(named, |q, n| q.where_(above(n))).run()
}
```

Output for `dynamic(Ok("x"), [1, 2])`, with slots renumbered as clauses join (**P:i_a**):

```text
("SELECT * FROM \"item\" WHERE (\"name\" = $1) AND ($2 < \"stock\") AND ($3 < \"stock\")", [Str("x"), Int(1), Int(2)])
```

The survey lists exactly this fold as a compile error when the lambda is passed to the builder directly (S§2.9, `p13`, `p13b`). Moving the bound root from the end of the chain to each clause is what makes it legal.

### 3.2 What a user may write in the dynamic path

Each row was compiled on the pinned compiler.

| Form | Result | Probe |
| --- | --- | --- |
| A helper function returning a clause, called anywhere | Works | **P:i_a** |
| Inline clause capturing a function parameter, under `if` | Works | **P:i_b** |
| Inline clause capturing a lambda parameter in `fold` or `map` | Works | **P:i_d**, **P:i_e** |
| A clause bound to a name, used later | Works | **P:i_h** |
| Whole clause per branch | Works | **P:m_if** |
| **Inline clause capturing a name bound by a `match` pattern** | **Compile error** `cannot bind this captured value` | **P:i_c**, **P:i_i** |
| Clause on a table passed as a run-time parameter | Compile error | **P:c_j** |

The `match` row needs a rule in the docs: **capture match-bound values through a helper function**. That is why `search` above calls `named(text)`. The survey records a related gap for values matched from effect results (S§8.1, G7). This probe shows it also applies to a pure `match`. Fork change **F3** would remove it.

### 3.3 Reference

Each form in the "User writes" column is exercised in `surface/Example.roc`, which passes `roc check` against the stub. The SQL column is illustrative.

| Operation | User writes | Result type | SQL (illustrative) |
| --- | --- | --- | --- |
| All rows | `Sql.from(users).ready()` | `Prepared(db, List(User))` | Names every column, never `*` |
| Filter | `.filter(\|u\| u.active)` | `Query(db, row)` | `WHERE active` |
| Several filters | `.filter(a).filter(b)` | `Query(db, row)` | `WHERE (a) AND (b)` |
| Dialect filter | `.filter_with(\|db, u\| Postgres.ilike(db, u.name, p))` | `Query(db, row)` | `WHERE name ILIKE $1` |
| Projection | `.select(\|u\| { email: u.email })` | `Selected(db, out)` | `SELECT email AS email` |
| Order | `.order_by(\|c\| c.name, Asc)`, reading the **result** row (S§2.3) | `Selected(db, out)` | `ORDER BY name ASC` |
| Limit | `.limit(page_size)`, typed `Code(U64)`, so a run-time value is a slot (S§1.7) | `Limited(db, out)` | `LIMIT $1` |
| Offset | `.offset(20)` | `Limited(db, out)` | `OFFSET 20` |
| One row | `.ready_one()` | `Prepared(db, Try(row, [NotFound]))` | `LIMIT 1` added |
| Insert | `users.insert(form)` | `Insert(db, row)` | `INSERT INTO users (..) VALUES (..)` |
| Insert many | `users.insert_many(forms)` | `Insert(db, row)` | Multi-row `VALUES` |
| Update | `users.update(\|u\| u.id == id, \|u\| { ..u, name: name })` | `Update(db, row)` | `UPDATE users SET name = $2 WHERE id = $1` |
| Clear a nullable column | `.clear(\|u\| u.?bio)` | `Update(db, row)` | `SET bio = NULL` |
| Delete | `users.delete(\|u\| u.id == id)` | `Delete(db, row)` | `DELETE FROM users WHERE id = $1` |
| Upsert | `.on_conflict(\|u\| u.email, \|old, new\| { ..old, name: new.name })` | `Insert(db, row)` | `ON CONFLICT (email) DO UPDATE SET name = excluded.name` |
| Ignore a conflict | `.on_conflict_ignore(\|u\| u.email)` | `Insert(db, row)` | `ON CONFLICT (email) DO NOTHING` |
| Returning | `.returning(\|u\| { id: u.id })` | `Returning(db, out)` | `RETURNING id AS id` |
| Write with no `returning` | `.ready()` | `Prepared(db, Written)` | `Written` is `{ affected : U64 }` |

Patches keep the surrealdb package's design: the patch is `row -> row`, and the translator diffs the result against the row, writing only changed fields (S§2.5). A record update cannot change a field's type (S§8.1, G12), so patches cannot be ill-typed. A patch that branches around the whole row is refused, so branch inside the field (S§2.5).

**Clause order** is enforced with distinct types (S§3.4), kept to three states to limit repeated methods (S§10.3): `Query`, `Selected`, `Limited`. **P:n12** shows the error.

### 3.4 How the lambda style maps onto SQL

The translator matches the **normal form**, not the source (S§1.4). Comparisons arrive flipped (`x > 10` as `is_lt(10, x)`), and the translator mirrors literals back so the SQL reads as written (S§0, fact 13). Fields arrive in name order, so decoding is by name (S§1.4, fact 12).

A builtin maps to SQL **only where the answers match Roc's** (S§4.8, S§9.4). First-pass table, to be settled by differential tests:

| Roc | PostgreSQL | SQLite | Note |
| --- | --- | --- | --- |
| `==`, `<`, `<=` | `=`, `<`, `<=` | Same | |
| `and`, `or`, `!` | `AND`, `OR`, `NOT` | Same | Arrive as `And`, `Or` and `Bool.not` |
| `+`, `-`, `*` on integers | Same | Same | SQLite turns overflow into `REAL` where Roc crashes (verified). A later decode fails, naming the column |
| `//` on integers | `/` | `/` | Both truncate like Roc (SQLite verified: `-7 / 2 = -3`) |
| `%` on integers | `%` | `%` | Follows the dividend, like Roc (SQLite verified: `-7 % 3 = -1`) |
| `"${a}${b}"` | `\|\|` | `\|\|` | An n-ary `Str.concat` (S§1.4) |
| `s.count_utf8_bytes()` | `octet_length(s)` | `length(CAST(s AS BLOB))` | Plain `length` counts characters (verified, S§9.4) |
| `s.starts_with(p)`, `s.ends_with(p)` | `left(s, length(p)) = p` form | `substr` form, guarding the empty suffix | **Never `LIKE`**: SQLite's `LIKE` ignores ASCII case (verified) and `%` would need escaping. `substr(s, -0)` returns all of `s` (verified), hence the guard |
| `xs.contains(c)` | `c = ANY($1::T[])` | `c IN (SELECT value FROM json_each(?1))` | A list is one slot (S§1.7). The SQLite form is verified |
| `u.?bio ?? "x"` | `COALESCE(bio, 'x')` | Same | S§9.4 |
| `u.?bio.is_ok()` | `bio IS NOT NULL` | Same | Follow-up: confirm the normal form of `is_ok` |
| `a == b` on optional values | `IS NOT DISTINCT FROM` | `IS` | S§9.4. SQLite also accepts the long form (verified) |
| `s.with_ascii_uppercased()` | **Refused** at first | `upper(s)` | Roc changes ASCII only. PostgreSQL's `upper` follows the locale |
| Recursion, loops, `crash` | Refused | Refused | S§9.4 |

**The derived-local trap** (S§1.8) stays: a block-local value is described and may become SQL. A value from a function parameter is computed in Roc. The docs will say to pass such values as function arguments.

### 3.5 Rejected alternatives

| Alternative | Why not |
| --- | --- |
| Parameter records (`filter_by`, `prepare(p)`), the surrealdb idiom | `Clause` values do the same job with captures. Dropping them removes a doubled API and the "unread parameters are bound" wart (S§2.9, S§10.3) |
| A lambda-taking `filter` on `Dynamic` | Captures would fail there (S§2.9). `Dynamic` takes values only, so the mistake cannot be written |
| Kysely's `.$if(cond, q => ..)` | A lambda receiving a builder breaks chains (S§1.7) |
| Kysely's `eb` expression builder | The lambda body already is the expression |

---

## 4. The AST and the layering

### 4.1 Layers

```text
user lambda
   │  Code(f)                                          compile time
   ▼
Translate   Code.Graph + plugins → Ast.Expr, or refuse_at
   │
Builders    Query / Clause / Insert ... → Ast.Stmt
   ▼
Prepared(db, out) = Code.Bound(Try(Ready(out), Error))  a constant plus run-time inputs
   ─────────────────────────────────────────────────────────────────
   │  Connection.run!                                  run time
   ▼
Transforms  each plugin's Ast.Stmt -> Ast.Stmt
   ▼
Render      Dialect.Compiler: Ast.Stmt → pieces → SQL text + placeholders
   ▼
Bind        inputs → List(Param)
   ▼
Driver      Request → Reply                              (effects, injected)
   ▼
Decode      Reply rows → out, through derived parser_for
```

### 4.2 Why render at run time

| Option | Verdict |
| --- | --- |
| Render at compile time | Fixes the dialect at the query, so a portable query needs one copy per dialect |
| **Render when executing** (chosen) | One statement, any connection (**P:g_c**). Plugin transforms apply uniformly, and rendering is a pure tree walk |

Insert shape also forces this. Whether a `?:` field is present is only known per row (**P:f_h**: `Absent` arrives in the input), and SQLite has no `DEFAULT` keyword inside `VALUES` (verified), so the text can depend on the data.

The cost is one tree walk per execution. **Unverified**: I expect it to be small next to a round trip, and a per-connection cache keyed by statement is the fallback.

### 4.3 The AST

The AST is **plain data with no functions**. It can be compared in tests, printed, walked by transforms and stored as a compile-time constant. A plugin's own syntax is the `Ext` node, which stores its children as `args` so a generic transform can still walk them.

Every run-time value is a `Slot` carrying its SQL type. PostgreSQL needs the type for parameters it cannot infer (`$1::int8`), and SQLite ignores it. The translator knows the type from `graph.slots()` (S§1.7).

*Checked (types): `surface/Ast.roc`*

```roc
	Stmt := [
		Select(Ast.Select),
		Compound({ op : [Union, UnionAll, Intersect, Except], left : Ast.Stmt, right : Ast.Stmt }),
		Insert(Ast.Insert),
		Update(Ast.Update),
		Delete(Ast.Delete),
		Ddl(Ast.Ddl),
		Ext(Ast.ExtNode),
	]

	Select : {
		ctes : List(Ast.Cte),
		distinct : [All, Distinct, DistinctOn(List(Ast.Expr))],
		outputs : List({ alias : Str, value : Ast.Expr }),
		source : Try(Ast.Source, [None]),
		filter : Try(Ast.Expr, [None]),
		group_by : List(Ast.Expr),
		having : Try(Ast.Expr, [None]),
		order_by : List(Ast.Ordering),
		limit : Try(Ast.Expr, [None]),
		offset : Try(Ast.Expr, [None]),
		locks : List(Ast.ExtNode),
	}

	Source := [
		Table({ name : Str, alias : Str }),
		Derived({ body : Ast.Stmt, alias : Str, lateral : Bool }),
		Join({ kind : [Inner, Left, Right, Full, Cross], left : Ast.Source, right : Ast.Source, on : Try(Ast.Expr, [None]) }),
		Ext(Ast.ExtNode),
	]

	Expr := [
		Column({ source : Str, name : Str }),
		Slot({ at : U64, ty : Ast.SqlType }),
		Literal(Ast.Literal),
		Not(Ast.Expr),
		And(List(Ast.Expr)),
		Or(List(Ast.Expr)),
		Compare({ op : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame], left : Ast.Expr, right : Ast.Expr }),
		Arith({ op : [Add, Sub, Mul, Div, Rem], left : Ast.Expr, right : Ast.Expr }),
		IsNull(Ast.Expr),
		Coalesce(List(Ast.Expr)),
		Case({ arms : List({ test : Ast.Expr, value : Ast.Expr }), otherwise : Try(Ast.Expr, [None]) }),
		Call({ name : Str, args : List(Ast.Expr), distinct : Bool }),
		Aggregate({ name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) }),
		Window({ call : Ast.Expr, partition : List(Ast.Expr), order_by : List(Ast.Ordering) }),
		Cast({ value : Ast.Expr, to : Ast.SqlType }),
		InList({ value : Ast.Expr, items : List(Ast.Expr) }),
		InSlot({ value : Ast.Expr, at : U64, item : Ast.SqlType }),
		InQuery({ value : Ast.Expr, body : Ast.Stmt }),
		Exists(Ast.Stmt),
		Scalar(Ast.Stmt),
		Ext(Ast.ExtNode),
	]

	ExtNode : { plugin : Str, name : Str, args : List(Ast.Expr), attrs : List({ key : Str, value : Str }) }
```

`Insert`, `Update`, `Delete`, `Conflict`, `Cte`, `Ordering`, `SqlType` and `Ddl` are in the same file. CTEs, windows, joins, subqueries, compound queries and DDL all have nodes now, so the follow-up work adds builders without changing this shape.

### 4.4 Slots and composition

A slot is a position in one statement's inputs. When a `Dynamic` joins clauses, it shifts each clause's slots by the number of inputs already collected, a pure tree walk (**P:t1**, **P:i_a**). The surrealdb package needs marker bytes in text for this (S§4.6). Structured slots remove the need.

Static chains number slots with `code.first_slot()` (S§1.7).

### 4.5 Rejected alternatives

| Alternative | Why not |
| --- | --- |
| Closures over text, as in the surrealdb package (S§5.2) | The survey says a multi-dialect builder should not copy this |
| Functions inside AST nodes | Loses equality, printing and constant storage |
| An untyped generic node tree | Exhaustive `match` is what keeps renderers complete |

---

## 5. The dialect and plugin system

### 5.1 Capability records

The `db` parameter is a record **type**. Its fields name what the database can do, and no value of it exists.

*Checked (types): `surface/Postgres.roc`, `surface/Sqlite.roc`*

```roc
	Caps(extra) : { postgres : {}, returning : {}, row_locks : {}, distinct_on : {}, ..extra }
```

```roc
	Caps(extra) : { sqlite : {}, returning : {}, ..extra }
```

Why a record:

- **Open.** Adding a capability needs no change to any existing type. A plugin picks a field name.
- **Composable.** `Postgres.Caps({ pgvector : {} })` enables a plugin (**P:f_g**). Writing `{ ..PgCaps, pgvector : {} }` does not parse, so the alias takes a parameter instead (**P:c_k**).
- **Checked by row polymorphism.** A requirement is `{ pgvector : {}, ..c }`, which accepts any database with at least that field.
- **Readable by the translator.** `Code.ty_of` of `db` gives the field list at each use (**P:e_d**).

### 5.2 Three levels of gating

| Level | Example | Mechanism | Error |
| --- | --- | --- | --- |
| **Statement** | `.for_update()`, `.returning(..)` | The method requires `Query({ row_locks : {}, ..db }, row)` | Type error (**P:n01**, **P:n14**) |
| **Expression** | `Postgres.ilike`, `Pgvector.cosine_distance` | The function's first parameter is `Sql.Scope({ postgres : {}, ..c })` | Type error at the argument (**P:n02–n04**) |
| **Statement to connection** | Running a Postgres statement on SQLite | `run! : Db(db), Prepared(db, out)` | Type error (**P:n11**, **P:g_d**) |

*Checked (types): `surface/Sql.roc`*

```roc
		for_update : Query({ row_locks : {}, ..db }, row) -> Query({ row_locks : {}, ..db }, row)
		for_update = |q| q
```

**The witness.** A plain `filter` lambda has no link to the query's `db`, so `|u| Postgres.ilike(u.name, p)` could not be rejected by types. The `_with` builders pass a witness as an extra first parameter:

*Checked (types): `surface/Sql.roc`*

```roc
		filter_with : Query(db, row), Code.Binds(Code((Sql.Scope(db), row -> Bool)), Sql.Bind) -> Query(db, row)
```

The witness never exists at run time. A dialect function is an **intrinsic** (S§1.2, S§4.8), so calling one outside a clause is already a compile error, and the translator simply drops the witness argument (**P:c_c**). The error a user sees (**P:n04**):

```text
── ✗ type mismatch ─────────────────────────── n04_plugin_not_enabled.roc:166:71

The first argument being passed to this function has the wrong type.

bad = |v| Sql.from(docs).filter_with(|db, d| Pgvector.cosine_distance(db, d.embedding, v) < 0.3).ready()
                                                                      ^^

This argument has the type:

    Sql.Scope(Plain)
```

The same report goes on to name the missing field, as **P:e_f** shows: `Hint: This record is missing the field: pgvector`.

**One capability lie remains.** A user can write `Postgres.Caps({ pgvector : {} })` without passing the plugin. **P:e_g** shows the translator then refuses at the call site, so it is still a compile error. `Schema.of` will also compare the record's fields with the plugin list using `Code.ty_of`, and stop the build at the declaration.

### 5.3 Kysely's pieces

| Kysely | Here | Verdict |
| --- | --- | --- |
| `Driver` | `Dialect.Driver` and `Dialect.Connection`: records of effectful functions | **Keep**, as values (S§5.3) |
| `QueryCompiler` | `Dialect.Compiler`: a record of functions with open recursion, since Roc has no subclassing | **Change** |
| `DialectAdapter` | Split: run-time facts in `Dialect.Adapter`, and compile-time facts in the capability record | **Change** |
| `DatabaseIntrospector` | `Spec.introspection` queries plus a pure parser into a schema snapshot | **Keep**, later phase |
| `KyselyPlugin.transformQuery` | `transform_stmt : Ast.Stmt -> Ast.Stmt` | **Keep**, pure, with no query id or async state |
| `KyselyPlugin.transformResult` | `transform_row : Row -> Row`, run before decoding | **Keep**, but rarely needed |
| `CamelCasePlugin` | `.column` and a schema-level naming function | **Drop** as a plugin: it changes types, which a row transform cannot express |
| `ParseJSONResultsPlugin` | `Sql.Json(a)` decodes by type | **Drop** |
| `WithSchemaPlugin` | A sample `transform_stmt` | **Keep** as an example |
| `sql` template tag | `Sql.Unchecked` | **Change**: visible at the call site (S§4.6) |
| `Generated`, `ColumnType` | `Table(db, row, new)` | **Change** |
| `ExpressionBuilder` | The lambda itself | **Drop** |
| `$if`, `$call` | `Clause` values, plain functions | **Drop** |

### 5.4 Exact interfaces

*Checked (types): `surface/Dialect.roc`*

```roc
	## Rendered SQL before placeholders are spelled. Text is only ever written by
	## a renderer. A run-time value can only be a `Param`, so it never joins text.
	Piece : [Text(Str), Param(U64)]

	RenderError : [NoForm({ dialect : Str, node : Str, hint : Str })]

	Rendered : Try(List(Dialect.Piece), Dialect.RenderError)

	## Kysely's query compiler, as a record of functions with open recursion:
	## an override receives the finished renderer as `self`.
	Compiler := {
		stmt : Dialect.Compiler, Ast.Stmt -> Dialect.Rendered,
		expr : Dialect.Compiler, Ast.Expr -> Dialect.Rendered,
		source : Dialect.Compiler, Ast.Source -> Dialect.Rendered,
		sql_type : Dialect.Compiler, Ast.SqlType -> Dialect.Rendered,
		ext : Dialect.Compiler, Ast.ExtNode -> Dialect.Rendered,
	}

	## Kysely's adapter: facts the core needs at run time.
	Adapter : {
		default_in_values : Bool,
		transactional_ddl : Bool,
		max_params : U64,
		migration_lock : [AdvisoryLock(I64), LockTable(Str), SingleWriter],
	}

	## The whole dialect value.
	Spec : {
		name : Str,
		quote_ident : Str -> Str,
		placeholder : U64 -> Str,
		literal : Ast.Literal -> Try(Str, Dialect.RenderError),
		compiler : Dialect.Compiler,
		adapter : Dialect.Adapter,
		classify : Dialect.ServerFailure -> Dialect.ServerError,
		introspection : List({ name : Str, sql : Str }),
	}
```

```roc
	## What a plugin function receives: structured arguments with their types.
	Lowering : { args : List(Ast.Expr), arg_types : List(Code.Ty), result : Code.Ty, evidence : List(Code.Evidence) }

	PluginFn : { prim : Code.PrimId, lower : Dialect.Lowering -> Try(Ast.Expr, Str) }

	## How one Roc type is stored: its column type, and how a bound value is written.
	PluginType : {
		type : Code.TypeId,
		sql_type : Ast.SqlType,
		to_param : List(U8) -> Try(Dialect.Param, Str),
	}

	PluginNode : { name : Str, render : Dialect.Compiler, Ast.ExtNode -> Dialect.Rendered }

	Plugin : {
		name : Str,
		capability : Str,
		functions : List(Dialect.PluginFn),
		types : List(Dialect.PluginType),
		nodes : List(Dialect.PluginNode),
		transform_stmt : List(Ast.Stmt -> Ast.Stmt),
		transform_row : List(Dialect.Row -> Dialect.Row),
	}

	Conflict : [
		SamePlugin(Str),
		SameFunction({ first : Str, second : Str }),
		SameType({ first : Str, second : Str }),
		SameNode({ first : Str, second : Str, node : Str }),
	]
```

The surrealdb extension's `render` receives arguments already turned into `Str`, which the survey flags as too weak for a dialect plugin (S§4.7, S§10.3). `Lowering` gives a plugin structured arguments, their types and the `where` evidence (Fork docs, "Evidence").

### 5.5 What a plugin registers

| To add | A plugin provides | Identity | Compile-time gate |
| --- | --- | --- | --- |
| A function | An intrinsic taking `Sql.Scope({ cap : {}, ..c })`, plus a `PluginFn` | `Code.prim(f)` (S§4.7, fact 11) | Witness |
| An operator | The same: a function that lowers to an `Ext` node or `Compare` | `Code.prim(f)` | Witness |
| A type | An opaque type, plus a `PluginType` | `Code.type_id(proxy)` (S§9.5). Opaque, because `Named` types have no id (S§8.1, G11) | Only that type's functions accept it |
| New syntax | An `Ext` node plus a `PluginNode` renderer | `plugin` + `name` strings | Reached only through the plugin's functions |
| A rewrite | A `transform_stmt` | Position in the plugin list | None |
| A result rewrite | A `transform_row` | Position in the plugin list | None |

A captured value of a plugin's opaque type crosses through `Code.Binds` with this package's `Sql.Bind` format (S§1.2, S§8.1 G22, **P:g_e**). Without `Binds`, the compiler refuses the capture (**P:g_f**), so **every clause parameter in the API is typed `Code.Binds(Code(..), Sql.Bind)`**.

**A worked plugin**, which needs only the public API:

*Checked (types): `surface/Pgvector.roc`*

```roc
	## `a <=> b`. Requires the `pgvector` capability.
	cosine_distance : Sql.Scope({ pgvector : {}, postgres : {}, ..c }), Vector, Vector -> F64
```

*Checked (types): `surface/Example.roc`*

```roc
nearest : Pgvector.Vector -> Sql.Prepared(Pg, List({ title : Str }))
nearest = |probe|
	Sql.from(posts)
		.filter_with(|db, p| Pgvector.cosine_distance(db, p.embedding, probe) < 0.3)
		.select(|p| { title: p.title })
		.ready()
```

**Extending SQLite** works the same way. `Sqlite.json_text` is a bundled example of a function with a `{ sqlite : {}, ..c }` witness, and **P:n03** shows it refused on Postgres.

**Adding a dialect.** A third party writes a `Spec`, a `Caps` alias and a driver. `Postgres.spec` and `Sqlite.spec` are public, so a near-relative overrides fields:

*Illustrative*

```roc
Libsql :: {}.{
	Caps(extra) : Sqlite.Caps({ libsql : {}, ..extra })

	spec : Dialect.Spec
	spec = { ..Sqlite.spec, name: "libsql", compiler: Libsql.compiler }
}
```

**Unverified:** whether nesting `Caps` aliases this way type-checks.

### 5.6 Conflicts

Plugins merge in `Sql.Schema.of`, inside a top-level constant, so a detected conflict is a **compile-time crash** naming both plugins (**P:e_h**).

| Conflict | Policy |
| --- | --- |
| The same plugin twice | Error |
| Two plugins lower one function (`PrimId`) | Error |
| Two plugins map one type (`TypeId`) | Error |
| Two plugins render one `Ext` node | Error |
| Two plugins use one capability name | Allowed by the types, so plugin authors should use a distinctive name. `Schema.of` reports two plugins declaring the same `capability` as an error |
| Transforms | Never conflict. They run in list order, and the docs say so |
| A plugin overriding a core function | Not allowed. A dialect's `Spec` is the place for that |

`Dialect.merged` in the checked file implements the first two rows, and **P:CoreCheck** tests it. Ids are not stable across builds (Fork docs), which is fine because merging happens in the same build.

Transforms must preserve slot numbering, since inputs are positional. Transforms may add literals freely, but a transform adding a run-time value is out of scope for now.

### 5.7 Rejected alternatives

| Alternative | Why not |
| --- | --- |
| Refusal only, with no witness | Works (**P:e_g**), but it is a translator message instead of a type error, and it needs a registry lookup per dialect |
| Nominal dialect types with capability methods (`d.has_returning()`) | A third party cannot add a method to someone else's type (Fork docs, "Extending a Translator"), so plugins would need wrapper dialects |
| A `Dialect(base, plugin)` type-level list | Needs type-level lookup that Roc lacks |
| Marking dialect columns in the row type (`Pg.Text`) | Clauses stop being plain records |
| Keeping witnesses on every lambda | Most clauses are portable, so plain `filter` stays the default |

---

## 6. Type mapping

### 6.1 Principles

1. The mapping is decided per dialect from `Code.ty_of` (S§3.1).
2. **A Roc type with no faithful form on a dialect is refused**, naming the alternative (S§10.1).
3. New SQLite tables are declared `STRICT` by default (verified to reject wrong types).

### 6.2 Scalars

| Roc | PostgreSQL | SQLite (`STRICT`) | Notes |
| --- | --- | --- | --- |
| `Bool` | `BOOLEAN` | `INTEGER CHECK (x IN (0, 1))` | `STRICT` rejects a `BOOLEAN` column (verified) |
| `I16` | `SMALLINT` | `INTEGER` + range `CHECK` | |
| `I32` | `INTEGER` | `INTEGER` + range `CHECK` | |
| `I64` | `BIGINT` | `INTEGER` | |
| `U8`, `U16` | `SMALLINT`, `INTEGER` + `CHECK` | `INTEGER` + `CHECK` | |
| `U32` | `BIGINT` + `CHECK` | `INTEGER` + `CHECK` | |
| `U64`, `I128`, `U128` | **Refused** | **Refused** | Does not fit `BIGINT` or SQLite's 64 bits. Use `I64` or `Sql.Numeric` |
| `F32` | `REAL` | `REAL` | |
| `F64` | `DOUBLE PRECISION` | `REAL` | SQLite stores NaN as `NULL` (verified), so binding NaN is an error |
| `Dec` | `NUMERIC(39, 18)` | **Refused by default** | See [§6.4](#64-decimals) |
| `Str` | `TEXT` | `TEXT` | |
| `List(U8)` | `BYTEA` | `BLOB` | |

### 6.3 Dates, times, UUID, JSON, arrays and unions

Roc has no date type, so this package supplies opaque ones.

| Roc | PostgreSQL | SQLite | Notes |
| --- | --- | --- | --- |
| `Sql.Date` | `DATE` | `TEXT` `YYYY-MM-DD` | |
| `Sql.Time` | `TIME` | `TEXT` | |
| `Sql.Timestamp` | `TIMESTAMP` | `TEXT`, fixed-width ISO-8601 | Sorts as text, and SQLite's date functions read it |
| `Postgres.Timestamptz` | `TIMESTAMPTZ` | Not available | Dialect type |
| `Sql.Uuid` | `UUID` | `TEXT`, lowercase canonical | |
| `Sql.Json(a)` | `JSONB` | `TEXT CHECK (json_valid(x))` | `a` decodes through `Encoding.Json`. Path access uses dialect functions |
| `Postgres.Json(a)` | `JSON` | Not available | Keeps key order and duplicates |
| `List(a)`, `a` not `U8` | `a[]` | **Refused**: use `Sql.Json(List(a))` | Multi-dimensional arrays refused at first |
| `[Red, Green]` (no payloads) | `TEXT` + `CHECK` | `TEXT` + `CHECK` | A native `ENUM` can come from a plugin |
| A tag union with payloads | **Refused** | **Refused** | Use `Sql.Json(a)` (S§10.2) |
| A nested record | **Refused** | **Refused** | Flat columns, or `Sql.Json(a)` |
| Nominal `:=` over a mapped type | As the backing | As the backing | |
| Plugin opaque type | From its `PluginType` | From its `PluginType` | |

### 6.4 Decimals

SQLite has no decimal type: `'0.1234567890123456789012'` in a `NUMERIC` column came back as the float `0.12345678901234568` (verified). A silent loss of money is the failure to avoid, so **`Dec` on SQLite needs an explicit storage choice**:

| Choice | Storage | SQL comparison and arithmetic |
| --- | --- | --- |
| `Sqlite.DecText` | Canonical `TEXT` | **Refused**, since text order is not numeric order. Equality on canonical text is allowed |
| `Sqlite.DecScaled(n)` | `INTEGER`, scaled by `10^n` | Exact, within 64 bits |
| `Sqlite.DecReal` | `REAL` | Allowed, and named so the loss of precision is visible |

`Sql.Numeric`, an opaque arbitrary-precision decimal stored as text, covers PostgreSQL values outside `Dec`'s range.

### 6.5 NULL

| Situation | Behaviour |
| --- | --- |
| Column declared `?:` | Nullable. `NULL` decodes as an absent field (**P:d_decode**) |
| Required column holding `NULL` | Decode error naming the column (**P:d_decode**) |
| Reading a nullable column in a clause | `.?field` is required (**P:n06**) |
| Comparing nullable values | Normal form leads to null-safe SQL (S§9.4) |
| Insert with an absent `?:` field | `DEFAULT` on Postgres. The column is omitted on SQLite, which may mean separate statements for rows of different shapes |
| `LEFT JOIN` right side | The row is `Try(b, [NoMatch])`, so a required column stays required ([§11](#11-first-pass-positions)) |

Because the type system forces `NULL` handling, **a clause is meant never to expose three-valued logic**: the translator must emit the null-safe form wherever a nullable value is compared. Which normal forms `.?field` produces is still to be confirmed (V11).

### 6.6 SQLite's type affinity

Outside `STRICT` tables, SQLite stores what it is given (verified):

| Inserted | Column | Stored as |
| --- | --- | --- |
| `'abc'` | `INTEGER` | `text` |
| `'12'` | `INTEGER` | `integer` |
| `1.5` | `NUMERIC` | `real` |
| `2.0` | `NUMERIC` | `integer` |

So a pre-existing database can return an unexpected storage class. The decoder allows only widenings that lose nothing:

| Target | Accepts | Rejects, with a `Decode` error |
| --- | --- | --- |
| `I64` and narrower | `Int` in range | `Real`, `Text` |
| `F64` | `Real`, `Int` | `Text` |
| `Bool` | `Int` 0 or 1 | Other integers |
| `Str` | `Text` | Everything else |
| `Dec` | Follows the declared storage | |

---

## 7. Decoding, errors and injection safety

### 7.1 Result decoding

The user writes no decoder. `ready` captures a reader for `out`, and the type flows to `run!` (S§2.8).

The package owns a small decoding **format**, so `out` needs only the derived `parser_for`, with no tie to a wire format (S§3.7). **P:d_decode** runs this:

*Checked (ran): `Rd.roc`*

```roc
	output.Readable : where [output.parser_for : Rd.Fmt -> (Rd.State -> Try({ value : output, rest : Rd.State }, Rd.Bad))]

	read_row : List({ name : Str, value : Rd.Val }) -> Try(output, Rd.Bad) where [output.Rd.Readable]
	read_row = |cols| {
		Output : output
		parse = Output.parser_for(Rd.Fmt.Row)
		parse(Rd.State.({ cols, at: Null, name: "" })).map_ok(|parsed| parsed.value)
	}
```

Its output on a good row, a `NULL` in a required column, and a wrong storage class:

```text
Ok({ age: 36, bio: <missing>, name: "Ada", score: 1.5 })
Err(Missing("name"))
Err(BadColumn("age: expected an integer, found TextV(\"old\")"))
```

Three properties follow:

- **Decoding is by name**, so Roc's alphabetical field order does not matter (S§0, fact 12).
- **A `NULL` column is skipped**, so it reads as an absent `?:` field.
- **A row decodes once.** The survey's double decoding (S§8.1, G17) came from wrapping `out` in a record with a generic field. This design never does that. A generic reader held inside the bound result compiles and runs (**P:i_a**).

A plugin type decodes through its own `parser_for`, using the format's `parse_str`, `parse_i64` and `parse_bytes`.

### 7.2 The error type

`Prepared` carries its failure inside, as the surrealdb package learned (S§7.5).

*Illustrative*

```roc
Sql.Error := [
	Unsupported(Str),                                # translation or rendering
	Server(Dialect.ServerError),                     # the database said no
	Decode({ column : Str, expected : Str, found : Str }),
	Bind({ slot : U64, message : Str }),
	Connection(Str),
	Timeout(Str),
	Protocol(Str),
	NotFound,
]
```

`Dialect.ServerError` is classified by each dialect from SQLSTATE or SQLite's extended codes (S§7.4):

*Illustrative*

```roc
match conn.run!(add_user(form)) {
	Ok(user) => created(user)
	Err(Server(Unique({ constraint: "users_email_key", .. }))) => email_taken
	Err(Server(ForeignKey(_))) => bad_reference
	Err(Connection(_)) => retry_later
	Err(other) => failed(Str.inspect(other))
}
```

### 7.3 Compile-time errors

| Mistake | Source | Evidence |
| --- | --- | --- |
| Misspelled column | Type checker, with suggestions | **P:n05** |
| Nullable column read as required | Type checker | **P:n06** |
| Insert missing a field, wrong type, unknown field | Type checker | **P:n07–n09** |
| Result type disagrees with annotation | Type checker | **P:n13** |
| Clause in the wrong order | Type checker | **P:n12** |
| Clause from another table | Type checker | **P:n10** |
| Feature absent from the dialect | Type checker | **P:n01**, **P:n14** |
| Dialect function on the wrong dialect | Type checker | **P:n02**, **P:n03** |
| Plugin not enabled | Type checker | **P:n04** |
| Statement run on the wrong connection | Type checker | **P:n11** |
| Clause with no SQL form | `refuse_at` at the user's line | **P:c_e**, **P:c_f** |
| Plugin conflict | Compile-time crash | **P:e_h** |
| Table and `new` disagree, or an unmappable column type | Compile-time crash | Mechanism from **P:e_h**. The check itself is unwritten |

An untranslatable clause reads like this (**P:c_e**):

```text
── ✗ translation refused ─────────────────────────── c_e_refuse_static.roc:33:35

A translator refused code that this expression built.

f = |s| Sq.from(items).filter(|i| i.name.starts_with(s)).ready()
                                  ^^^^^^^^^^^^^^^^^^^^^

The translator gave this reason:

    `Str.starts_with` has no SQL form on this dialect
```

`refuse_at` needs a node index, which `Code.Tree` does not carry (S§7.3, G10). The translator therefore **walks `row.nodes` directly**, as the prototype does. Fork change **F2** would allow using `to_tree` instead.

**The weakness.** `refuse_at` stops the build only when the compiler evaluates the call. Where the receiver depends on a run-time value, the translator runs at run time, and `refuse_at` crashes:

| Form | `roc check` | At run time | Probe |
| --- | --- | --- | --- |
| A whole static chain, even inside `if` on a run-time value | **Compile error** | | **P:g_b** |
| A `Clause`, even inside `if` on a run-time value | **Compile error** | | **P:g_a** |
| `base.filter(bad)` under a run-time `if`, with `base` a local builder | **Passes** | **Crash** when reached | **P:f_a** |
| `base.filter(bad)` where `base` itself depends on a run-time value | **Passes** | **Crash** when reached | **P:f_b** |

Translators cannot detect the regime, because no public API reports it (S§7.3). I checked the `Code` API at the pin and found none.

**Decision.** Use `refuse_at` everywhere. The failing forms are exactly what the API steers away from: branching on a static builder, when `Dynamic` is the documented path. `Dynamic` takes no lambdas, so it cannot reach this case. The alternative, returning `Err` from every clause, would give up compile errors on the main path in order to soften a rare one. Fork change **F1** removes the crash entirely.

### 7.4 Injection safety

| Route | Treatment |
| --- | --- |
| Captured or run-time value | Always a `Slot`, sent as a bound parameter, never in text |
| Compile-time literal in a clause | The dialect's `literal` quoting. It is developer-written and known at build time (S§4.6) |
| Identifier | From the schema, through `quote_ident`, always quoted |
| `LIMIT`/`OFFSET` from a run-time value | A slot |
| `Dynamic.limit(n)` | Typed `U64`, bound as a slot |
| Plugin renderer | Returns `Piece`s. A value can only be `Param(k)`, and a plugin never sees a run-time value |
| Raw SQL | Only `Sql.Unchecked.*`, visible in review (S§4.6, S§10.1) |

**P:t1** shows hostile input staying a value: `cheap(5, "o'neil; DROP")` renders `... ("name" = $2)` and binds `Str("o'neil; DROP")`.

`Sql.Unchecked.expr` takes **a list of pieces**, so the common raw case still binds values:

*Illustrative*

```roc
Sql.Unchecked.expr([Text("levenshtein("), Column(|u| u.name), Text(", "), Value(probe), Text(") < 3")])
```

---

## 8. Platform independence and the transport boundary

The core imports no platform (S§5.3). The app builds a `Driver` from its platform's calls:

*Checked (types): `surface/Dialect.roc`*

```roc
	## Every value a statement can bind.
	Param : [Null, Bool(Bool), Int(I64), BigInt(I128), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]

	## Every value a driver can return.
	Cell : [Null, Bool(Bool), Int(I64), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]

	Row : List({ name : Str, cell : Dialect.Cell })

	Request : { sql : Str, params : List(Dialect.Param), columns : List(Str), returns_rows : Bool }

	Reply : { rows : List(Dialect.Row), affected : U64 }

	DriverError : [Server(Dialect.ServerFailure), Connection(Str), Timeout(Str), Protocol(Str)]

	## Kysely's driver. One pinned connection: a transaction holds on to it.
	Connection : {
		execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
		release! : {} => {},
	}

	Driver : {
		acquire! : {} => Try(Dialect.Connection, Dialect.DriverError),
		shutdown! : {} => {},
	}
```

**`Request.columns`** exists because platform clients differ. basic-cli 0.25.0's SQLite API decodes each column by name through decoders such as `tagged_value`, so a driver must know the column names before it runs the query.

**Available transports.** The survey says the platforms have no native SQLite or Postgres client (S§5.3). That is wrong for SQLite:

| Platform | SQLite | PostgreSQL |
| --- | --- | --- |
| basic-cli 0.25.0 | `Sqlite` module, with named bindings | None. It has a `Tcp` module |
| basic-webserver 0.17.0 | `Sqlite` module with pooling and transactions, and rows decoded through `parser_for` | None. It has a `Tcp` module |

| Package | Purpose | Phase |
| --- | --- | --- |
| `roc-reify-sql-builder` | Core and the two dialects, with no platform dependency | 1–6 |
| `roc-sql-driver-basic-cli`, `roc-sql-driver-basic-webserver` | SQLite adapters | 5 |
| `roc-postgres-wire` | The PostgreSQL protocol in pure Roc over an injected byte stream | 7 |

**Unverified:** that these platform releases build against the fork, how TLS would work for Postgres, and how the basic-webserver adapter reads a column whose type is unknown.

**Pure parts stay testable.** `prepared.to_sql(Postgres.spec)` returns text and parameters with no connection, and replies can be decoded from recorded fixtures (S§5.3).

---

## 9. Package layout, surface, testing and distribution

### 9.1 Layout

The surrealdb package's 7,054-line module is an admitted cost (S§0, fact 19), so the split comes first.

| Module | Role | Public |
| --- | --- | --- |
| `src/main.roc` | `package [Sql, Ast, Dialect, Postgres, Sqlite]` | Header |
| `src/internal.roc` | Second header for tests (S§10.1) | Tests |
| `src/Sql.roc` | User API: tables, builders, `Prepared`, `Db` | Yes |
| `src/Ast.roc` | The AST | Yes, for plugins |
| `src/Dialect.roc` | `Spec`, `Compiler`, `Plugin`, `Driver` | Yes, for plugins |
| `src/Postgres.roc` | The dialect, caps, functions and types | Yes |
| `src/Sqlite.roc` | The same | Yes |
| `src/Translate.roc` | `Code.Graph` to AST | Internal |
| `src/Builtins.roc` | The table of builtin mappings, keyed by `Code.prim` | Internal |
| `src/Render.roc` | The default `Compiler` | Internal |
| `src/Schema.roc` | Table checks, and DDL | Internal |
| `src/Types.roc` | `Code.Ty` to `SqlType` | Internal |
| `src/Bind.roc` | `Sql.Bind` format, inputs to `Param` | Internal |
| `src/Decode.roc` | The row format | Internal |

`Postgres` and `Sqlite` use only the public plugin API, which proves the API is sufficient.

**Risk:** builder methods live in the `.{ }` block of their type (S§4.2), so the public builders cannot be spread across files as freely as the internals. `Sql.roc` will hold the builder signatures and delegate each body to internal modules, so it stays long but shallow. `code_primitives` cannot name a constant from another module (S§8.1, G20), so the cut list stays where it is used.

### 9.2 Public surface

| Area | Names |
| --- | --- |
| Schema | `Schema.of`, `schema.table`, `.identity`, `.primary_key`, `.default`, `.default_with`, `.computed`, `.unique`, `.check`, `.references`, `.column` |
| Static read | `Sql.from`, `.filter`, `.filter_with`, `.select`, `.select_with`, `.join`, `.order_by`, `.limit`, `.offset`, `.ready`, `.ready_one` |
| Writes | `.insert`, `.insert_many`, `.update`, `.clear`, `.delete`, `.on_conflict`, `.on_conflict_ignore`, `.returning` |
| Dynamic | `table.clause`, `table.clause_with`, `table.order`, `table.dynamic`, `table.dynamic_select`, `Clause.any_of`, `Clause.all_of`, `Clause.negated` |
| Running | `Db.open`, `conn.run!`, `prepared.to_sql`, `prepared.checked` |
| Escape hatch | `Sql.Unchecked.*` |

### 9.3 Testing

| Layer | What it proves | Tool |
| --- | --- | --- |
| Renderer unit tests | AST to text for each dialect, with no reify | `expect` |
| Translator unit tests | Lambda to AST | `expect`, with a `describe` helper (S§5.4) |
| Golden files | Whole generated scripts are stable | `diff` |
| Refactor safety | Renames and extracted helpers produce the same SQL (S§5.4) | A second source file, same golden |
| **Must-not-compile** | Every row of the error catalogue, with line and message (S§5.4) | A shell harness, from **P:n01–n14** |
| **Differential** | SQL gives the answers Roc gives | See below |
| Decoder fixtures | Recorded replies decode correctly | `expect` |
| Bundle test | The published artifact works | CI (S§5.5) |
| Third-party plugin test | A plugin outside this repository compiles against the public surface | CI |

**Differential testing against real databases** is the project's main defence (S§0, fact 20):

1. Each case is an ordinary named Roc function, such as `is_recent : Order -> Bool`.
2. Roc evaluates it on in-memory rows, writing the expected rows to a file.
3. The same function goes through `.filter(is_recent)`. The harness runs the SQL on real PostgreSQL and SQLite with the same data.
4. A comparator reports any difference.

Seed data deliberately includes empty strings, Unicode, boundary integers, negative division, and `NULL`s. Every builtin in the mapping table needs a case, and a builtin with no passing case is refused. Both engines run in CI, with PostgreSQL in a container and SQLite in process. Each harness step has a time limit, and every compile and test job runs under a memory cap.

### 9.4 Distribution

As in the surrealdb package (S§5.5): `.roc-version` pins the fork commit, `roc bundle` produces a content-hashed archive on a `X.Y.Z` tag, a follow-up job checks examples against the published URL, and `roc docs` publishes documentation.

---

## 10. Phased implementation plan

Each phase ends with its exit test passing. Phase 0 comes first because it can change the design.

| Phase | Scope | Exit test |
| --- | --- | --- |
| **0. Spike** | Resolve the "must verify" items in [§13.1](#131-must-verify-against-the-fork). Decide on F1 | Each item is confirmed or the design is amended |
| **1. AST and rendering** | `Ast`, `Dialect`, `Render`, both dialects, `to_sql` from hand-built ASTs | Rendered SQL runs on real PostgreSQL and SQLite |
| **2. Translator** | `Translate`, `Builtins`, static `select`/`filter`/`order`/`limit`, refusals | Golden and refactor tests. Must-not-compile tests for clauses |
| **3. Schema and DDL** | `Table(db, row, new)`, checks, `CREATE TABLE`, type mapping | Generated DDL creates working tables on both engines |
| **4. Decoding and drivers** | Row format, `Db`, `run!`, SQLite adapters | The first end-to-end query on SQLite |
| **5. Differential harness** | The comparator, and all mapped builtins | Every builtin passes on both engines, or is refused |
| **6. Writes** | Insert, update, delete, upsert, returning | Differential tests for writes |
| **7. Dynamic** | `Clause`, `Order`, `Dynamic` | A search example with optional filters |
| **8. Plugins** | Public plugin API, with `pgvector` and SQLite JSON as examples, kept out of the core | A plugin in a separate repository passes CI |
| **9. PostgreSQL driver** | `roc-postgres-wire` | The differential suite runs through it |
| **10. Depth** | Joins, aggregates, subqueries, CTEs, windows, transactions, migrations, introspection | Set by the follow-up design |
| **11. Release** | Docs, tested doc snippets (S§10.3), `0.1.0` | Bundle test against the published URL |

---

## 11. First-pass positions

The follow-up agent will work through these. The core abstractions leave room for each.

| Feature | Position | AST support |
| --- | --- | --- |
| **Joins** | Nested pairs from the fork's SQL example (S§9.1): `.join(posts, \|u, p\| ..)` gives `Query(db, (User, Post))` (**type-checked**). `left_join` gives `(a, Try(b, [NoMatch]))`. A table joined twice gets a generated alias | `Source.Join` |
| **Aggregates** | The surrealdb idea: the per-group function is list code, so `rows.map(f).sum()` becomes `SUM(f)` (S§2.3). Empty-group `NULL` needs care | `Aggregate`, `group_by`, `having` |
| **Subqueries** | A `Query` used inside a lambda needs care: a description cannot hold a `Code` (S§8.3). Likely form: a list read of another table inside the lambda, as `treats.edges_from(v)` does (S§2.7) | `Derived`, `Exists`, `Scalar`, `InQuery` |
| **CTEs** | `.with_query(q, \|cte\| ..)`, or `graph`-view rows becoming CTEs (Fork docs, "The Views") | `Select.ctes` |
| **Window functions** | Dialect-neutral functions through a witness: `Sql.Window.row_number(db, ..)` | `Window` |
| **Transactions** | `conn.transaction!(\|tx\| ..)`, pinned to one `Connection`. Savepoints for nesting | The driver's pinned connection |
| **Migrations** | The surrealdb flow: committed snapshot, reviewed files, checksummed history (S§6.2). The fork's "migrations as values" (S§9.3) is the alternative to weigh. SQLite's `ALTER TABLE` limits need table rebuilds | `Ddl`, `Adapter.migration_lock`, `transactional_ddl` |
| **Introspection** | `pragma_table_xinfo` (verified) and `information_schema`, parsed into the snapshot, first for drift detection | `Spec.introspection` |

---

## 12. Summary of rejected alternatives

Details are in each section's table.

| Rejected | Chosen instead | Section |
| --- | --- | --- |
| Parameter records | `Clause` values | [§3.5](#35-rejected-alternatives) |
| Text closures as the query form | A structured AST | [§4.5](#45-rejected-alternatives) |
| Compile-time rendering | Rendering at execution | [§4.2](#42-why-render-at-run-time) |
| Nominal dialect types | Capability records | [§5.7](#57-rejected-alternatives) |
| Translator-only dialect gating | The witness | [§5.7](#57-rejected-alternatives) |
| `Err` values for untranslatable clauses | `refuse_at` | [§7.3](#73-compile-time-errors) |
| Inferred insert types | `Table(db, row, new)` | [§2.5](#25-rejected-alternatives) |
| `Dec` on SQLite as `NUMERIC` | An explicit storage choice | [§6.4](#64-decimals) |

---

## 13. Open questions and unverified assumptions

### 13.1 Must verify against the fork

Ordered by how much the design depends on each.

| # | Assumption | Why it matters | How to verify |
| --- | --- | --- | --- |
| V1 | The prototype's mechanisms hold at full size. They are proven only on a small translator with `SELECT`, comparisons and `and` | D2, D6 | Build Phase 2 and repeat **P:i_a** with realistic queries |
| V2 | `Prepared` holding a full `Ast.Stmt` and a generic reader stays a valid bound result (R4, S§8.4). The prototype held a string and a reader | D6, D10 | Replace the string with the AST in **P:i_a** |
| V3 | Compile-time cost is acceptable. Translators rerun on every `roc check`, uncached (Fork docs, "Performance"), and a project may have hundreds of chains | DevX | Generate 500 queries and measure time and memory under the cap |
| V4 | `Code.Binds` works on **every** clause position together with witnesses, value places (`Code.Binds(Code(new), ..)`) and two-lambda calls. The stub type-checks these, but only `filter` ran | D5, §5.5 | Extend the prototype |
| V5 | `Sql.Bind` can encode every opaque type's `encoder_for`, and bytes can be self-describing (S§8.1, G22) | Plugin types | Implement for `Uuid`, `Timestamp`, `Vector` |
| V6 | `Schema.of` can read the `db` record with `Code.ty_of` inside a generic function and stop the build. **P:e_d** read it, but not generically | §5.2 | Probe |
| V7 | The row and `new` consistency check works in a chained top-level constant | D7 | Implement in Phase 3 |
| V8 | A patch diff works with `Code.Binds` and two lambdas, and detects updates to generated columns (S§2.5 covers the single-lambda form) | Writes | Probe |
| V9 | `on_conflict(\|u\| u.email, \|old, new\| ..)` translates, reading `new` as `excluded` | Upsert | Probe |
| V10 | Joined rows work with `Clause` values: a clause over `(User, Post)` needs a receiver that fixes the pair type | Dynamic joins | Probe `q.clause(..)` on a top-level joined query |
| V11 | `.?field` forms arrive in a form the translator can match, including `is_ok` | §3.4 | Print the graphs |
| V12 | A `Dynamic.limit(n : U64)` value and `Dynamic.ready` combine with static inputs correctly when both exist | Slots | Unit test |
| V13 | Nested `Caps` aliases type-check | §5.5 | Probe |
| V14 | basic-cli 0.25.0 and basic-webserver 0.17.0 build on the fork | §8 | Build a small app on each |
| V15 | PostgreSQL behaviour. **No PostgreSQL server was run for this draft.** Every PostgreSQL statement here comes from my knowledge of it | §3.4, §6 | Phase 1 and Phase 5 |
| V16 | Rendering at each execution is cheap enough | §4.2 | Benchmark |
| V17 | The type error for **P:n07** can be lived with: its hint lists optional fields as missing | Error UX | Review, and report upstream if it is a bug |

SQLite facts marked "verified" were run on SQLite 3.46.1 (**P:sqlite_facts**).

### 13.2 Open design questions

| # | Question | Current lean |
| --- | --- | --- |
| Q1 | Should `.default` take a plain value? | Try it in Phase 3 |
| Q2 | Should `Clause` values support projections (`select` on `Dynamic` after filters)? | No. `dynamic_select` fixes the projection first |
| Q3 | Should a `Dynamic` be convertible from a static `Query`? | Not at first |
| Q4 | Does `Sql.Timestamp` belong in the core, or in a companion time package with glue (S§9.5)? | Core for now |
| Q5 | Bind compile-time literals, for better plan reuse, or inline them, for partial-index matching? | Inline |
| Q6 | How should batch inserts split at `Adapter.max_params`? SQLite's default limit here is 250,000 (verified on this build), but it varies by build | Split into several statements in one transaction |

### 13.3 Proposed fork changes

**The design does not depend on any of these.** Each lists what happens without it.

| # | Change | Benefit | Without it |
| --- | --- | --- | --- |
| **F1** | `code.refuse_or(at, reason, fallback)`: a refusal while the compiler runs, and `fallback` at run time. Equivalent: a public way to ask which regime is running | Removes the run-time crash of [§7.3](#73-compile-time-errors) | The crash remains in forms the docs steer away from |
| **F2** | A node index on `Code.Tree` (S§7.3, G10) | The translator can use `to_tree` and still refuse at a line | The translator walks `row.nodes`, which repeats some tree-building logic |
| **F3** | Allow a capture of a name bound by a `match` pattern in a pure function (**P:i_c**, S§8.1 G7) | `Ok(n) => q.filter(users.clause(\|u\| u.x == n))` works inline | A helper function is needed, and the docs must say so |
| **F4** | A type id on `Code.Ty.Named` (S§8.1, G11) | Plugins can map `:=` types by identity | Plugin types must be opaque `::` types |

### 13.4 Corrections to the survey

| Survey claim | What I found |
| --- | --- |
| S§5.3: platforms have no native SQLite client | basic-cli 0.25.0 and basic-webserver 0.17.0 both have a `Sqlite` module |
| S§8.1 G7: limited to values matched from an effect's result | A value bound by `match` in a **pure** function is refused too (**P:i_c**) |
| S§1.6: "any other chain is translated when the program runs" | Finer than that: a chain the compiler can compute runs at compile time even when it sits in a run-time branch (**P:g_a**, **P:g_b**), and `refuse_at` fires there |
| S§2.9: run-time composition of capturing lambdas is impossible | True for lambdas passed to a builder. A **bound value per clause** composes freely (**P:i_a**, **P:i_d**) |

---

## Appendix A: Probe index

All files are under `.tmp/proto/`, which is git-ignored. Run one with `.tmp/proto/run.sh <check|run|test> <file>`. The compiler is the pinned Linux x86-64 release, downloaded to `.tmp/compiler/`.

`regress.py` reruns every probe below, one at a time under the memory cap, and compares each with the listed result. On the final state of these files it reported 0 failures. `verify_draft.py` confirms that every line of each block labelled "Checked" occurs in the file its label names.

| Probe | File | Shows | Result |
| --- | --- | --- | --- |
| t1 | `t1.roc` | Static chain with two captures. Clauses folded at run time | Runs |
| c_a, c_b | `c_a_lock_ok.roc`, `c_b_lock_lite.roc` | A statement capability gates a method | Accepted; type error |
| c_c, c_d | `c_c_witness_ok.roc`, `c_d_witness_lite.roc` | The witness gates an intrinsic | Runs; type error |
| c_e, c_f | `c_e_refuse_static.roc`, `c_f_refuse_clause.roc` | `refuse_at` at the user's line | Compile error |
| c_h | `c_h_generic_table_capture.roc` | Run-time table plus a capture | Compile error |
| c_i | `c_i_generic_table_nocapture.roc` | Run-time table, no capture | Runs |
| c_j | `c_j_generic_clause.roc` | Clause on a run-time table | Compile error |
| c_k | `c_k_alias_extend.roc` | `{ ..PgCaps, x : {} }` | Parse error |
| c_l, m_if | `c_l_clause_in_map.roc`, `c_m_if_clause.roc` | Clauses in `map` and `if` | Runs |
| c_n | `c_n_wrong_dialect_clause.roc` | A clause of the wrong dialect | Type error |
| d_decode | `d_decode.roc`, `Rd.roc` | Derived row decoding through our format | Runs |
| e_b | `e_b_portable_generic_constant.roc` | Generic top-level constant | Compile error |
| e_d | `e_d_caps_seen_by_translator.roc` | The translator reads the capability record | Runs |
| e_f, e_g | `e_f_plugin_missing.roc`, `e_g_cap_without_lowering.roc` | Plugin absent; capability claimed with no plugin | Type error; refusal |
| e_h | `e_h_plugin_conflict_constant.roc` | A conflict in a constant stops the build | Compile-time crash |
| f_a, f_b | `f_a_flag_refusal_local.roc`, `f_b_flag_refusal_receiver.roc` | Refusal in a run-time chain | **Passes check, crashes when reached** |
| f_e | `f_e_portable_clause.roc` | A portable clause on two dialects | Runs |
| f_g | `f_g_parameterized_caps.roc` | Parameterized capabilities with a plugin | Runs |
| f_h | `f_h_insert_whole_row.roc` | A whole-row capture, with `Absent` | Runs |
| g_a, g_b | `g_a_clause_runtime_branch_refused.roc`, `g_b_static_runtime_branch_refused.roc` | Refusal inside a run-time branch | Compile error |
| g_c | `g_c_portable_stmt.roc` | One statement rendered for two connections | Runs |
| g_d | `g_d_wrong_db.roc` | A statement on the wrong connection | Type error |
| g_e, g_f | `g_e_opaque_capture_binds.roc`, `g_f_opaque_capture_plain.roc` | Opaque capture with and without `Code.Binds` | Runs; compile error |
| i_a | `i_a_helpers.roc` | End to end with a fake driver: static, dynamic, decode | Runs |
| i_b, i_d, i_e | `i_b_inline_function_param.roc`, `i_d_inline_fold_param.roc`, `i_e_inline_map_param.roc` | Inline clause forms | Runs |
| i_c, i_i | `i_c_inline_match_bound.roc`, `i_i_inline_match_then_run.roc` | Inline capture of a `match`-bound name | Compile error |
| i_f, i_g, i_h | `i_f_inline_arg_of_plain_call.roc`, `i_g_inline_then_run.roc`, `i_h_named_clause_then_run.roc` | More inline forms | Runs |
| Example | `surface/Example.roc` | The whole proposed user surface | Passes `roc check` |
| n01–n14 | `surface/n01_*.roc` to `surface/n14_*.roc` | 14 wrong programs | Each is a compile error |
| p01 | `surface/p01_control_valid_addition.roc` | A valid control | Passes `roc check` |
| CoreCheck | `surface/CoreCheck.roc`, `surface/Ast.roc`, `surface/Dialect.roc` | The AST and interfaces compile. `merged` detects a duplicate | Passes `roc check` and `roc test` |
| sqlite_facts | `sqlite_facts.py` | The SQLite behaviour this draft relies on, on SQLite 3.46.1 | Run |
