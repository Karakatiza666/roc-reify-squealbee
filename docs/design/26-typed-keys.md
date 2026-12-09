# 26. Typed keys and foreign keys

Status: design, written by the design agent on 2026-12-09 at `3af56b0` (release 0.0.4). Not built. Decisions R511 to R520 are proposed in §9. The prototypes are in `docs/design/26-prototypes/` (§11). Second round the same day (§12): a key named after the row, `Sql.Key(Author)`, at the user's request. §12.7 changes the recommendation: nominal rows with `Sql.Key(Row)`, R521 to R527; they amend R511, R512 and R518.

Binding input: the user's question. "I am not sure if reading rows with a Link abstraction is a clean solution or trying to shoehorn SurrealDB capability into other dialects, but I would like stronger typing and everything that comes with it."

Read with: 05 §15 Later (gap G15), 22 §6 (G15), 25 (one row type per table; R501 to R510 are fixed and not reopened here), 00 §2.7 and §3.5 (SurrealDB's `Id`, `Link`, `Linked`).

## How to read this document

| Label | Meaning |
| --- | --- |
| [kNN] | A standalone prototype on the Echo platform, with stand-in types. `roc check`, then run |
| [kpNN] | A prototype that imports the package (`src/internal.roc`) and prints the SQL of each statement |
| [source: file:line] | Read in this repository at `3af56b0` |
| [unverified] | Not run. The reason is given |

All prototypes ran on the pin `nightly-reify-2026-11-30-dcc7c46`, each in a capped job (§11).

## 1. The answer

| Question | Answer |
| --- | --- |
| 1. A typed key | Yes. `Sql.Key(t, k)`: a nominal type over the storage type `k`, with a phantom marker `t`, one empty nominal type per table (`Users := []`). It works today in user code with no change to the package (kp01, kp02): the SQL is the same text as with plain columns. The package adds the type, three small fixes and the guide (§3, §7) |
| What it catches | A compare with the wrong table's key, an insert value from the wrong table, a captured key of the wrong table, a typed key against a plain column, `identity` on a key: type errors at the line (kp03). A `references` to the wrong table: a build stop at `done()`, with the two types named, from a check that 0.0.4 already has (kp04) |
| What it cannot be | The row itself as the phantom (`id : Key(User)` in `User`): a recursive alias (k01). A tag as the marker (`Key([Users])`): the tag union opens where the result has no annotation, so a wrong-table join compiles (k13) |
| 2. `references` from the type | No. The table can come from the type only through a method on each marker (k07), which costs a line per table to save one argument. The target column cannot be typed for a nullable foreign key (k10). Keep `references` as it is: its check at `done()` already refuses a key of another table (kp04) |
| 3. Join helpers | None. A typed `join` that infers `ON` cannot be written in user code (kp08) and saves one comparison that the type checker now checks anyway. `rows(s).keep_if(..)` is already typed through the key |
| 4. `.get()` and read rows | Recommended against. `.get()` as a subquery writes one correlated subquery per field read (kp07, kp09); as a generated join it makes the package choose join kinds, aliases and duplicates behind the user's back. Read rows repeat what `select` and `rows(s)` already give. Both are SurrealDB's record-link model, not SQL (§6) |
| 5. Breaks | None for code that does not use `Sql.Key`. The import tool's output changes (typed keys by default). A user who adopts keys rewrites the compares of each table and its foreign keys together (§8) |

Before and after (the README example):

```roc
# 0.0.4
Author : { id : I64, name : Str }
Post : { id : I64, author : I64, title : Str, score : I32 }

# After (proposed): one marker per table, the key and the foreign key typed.
Authors := []
Posts := []
Author : { id : Sql.Key(Authors, I64), name : Str }
Post : { id : Sql.Key(Posts, I64), author : Sql.Key(Authors, I64), title : Str, score : I32 }

# The queries do not change:
#   .join(authors, |p, a| p.author == a.id)          compiles
#   .join(authors, |p, a| p.id == a.id)              type error: Key(Posts, I64) is not Key(Authors, I64)
post : Sql.Key(Posts, I64) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()
```

## 2. The probes in one table

| # | Finding | Prototype |
| --- | --- | --- |
| F-26.1 | A row alias cannot name itself in a field type, even as a phantom parameter: `User : { id : Key(User), .. }` is "recursive alias" | k01 |
| F-26.2 | A phantom key whose parameter is another table's row works for a foreign key column (`author : Key(User)`), but then the key of `User` is still a plain `I64`, and `p.author == u.id` is a type error (`Key([Users])` against `I64`). Typing only foreign keys does not work: both sides must have one type | k02, k06 |
| F-26.3 | `Key(t, k) := k` with a derived `is_eq` is refused: "type does not support equality". With `is_eq` written by hand and `where [k.is_eq : k, k -> Bool]` it works, over `I64`, `Str` and a nominal | k03, k03b |
| F-26.4 | A structural tag as the marker (`Key([Users])`) gives a type error where both sides come from annotated parameters (k05), but not where a table constant is used and the result has no annotation: the marker union opens ("A tag union in an output position is open for the callers"), and a join of `p.author` (`[Users]`) with `t.id` (`[Topics]`) compiles. With an annotation the error is "produces the tag Topics", with the types hidden ("not visible in this display") | k10, k13 |
| F-26.5 | A nominal marker (`Users := []`) holds in every case of k13: the wrong-table join, annotated or not, and `references`, are type errors that name `Key(Topics)` and `Key(Users)` | k13b |
| F-26.6 | A derived `is_eq` on `Key(t)` needs `is_eq` on the marker `t` (k13b: "type does not support equality: Key(Users)" for a marker with no methods). The hand-written `is_eq` of F-26.3 does not | k13b, kp01 |
| F-26.7 | A self-referencing foreign key (`boss : Try(Key(Employees), [Null])` in `Employee`) needs no recursion with a marker. Both nullable forms (`Try(Key(..), [Null])`, `?:`) compare with a key and with `Ok(key)` | k08 |
| F-26.8 | A `Key` in user code works on 0.0.4 with no package change: a join, a filter on a captured key (`$1::BIGINT`), a key made in the lambda (`Key.of(1)` gives the literal `1`), a nullable foreign key in an `ON`, a group key, `rows(s)`, `insert_new` with a captured key and `returning_one(\|p\| p.id)` typed `Key(Posts, I64)`. Each SQL text is the text of the plain-column form | kp01 |
| F-26.9 | The schema and the edges: `primary_key` on a key, `references` both ways, the DDL (`BIGINT`, the constraints unchanged), decode of replies with keys (`10 by 1 ed Err(Null)`), `>` on a key for keyset pages (written by hand), `on_conflict(\|r\| r.id, ..)`, `update`, `delete`, `Sql.group_children` keyed by a key (`to_hash` by hand) | kp02 |
| F-26.10 | A nested list of keys (`rows(s).map(\|p\| p.id)`) is refused: "the column type Key in a nested list has no form yet" (`Translate.element_ok` refuses a `Named` over a scalar). `p.id.value()` passes | kp02 |
| F-26.11 | The six mistakes of §4.1 are type errors at their line; the wrong-table join is reported at the table argument of `join` ("join needs the first argument to be: Sql.Table(.., { id: Key(Users, I64), title: Str })"), not at the comparison | kp03 |
| F-26.12 | `identity : Code(row -> I64)` refuses a key column: "identity needs the first argument to be: User -> I64" | kp03 |
| F-26.13 | 0.0.4's `references` already compares the reflected types of both sides at `done()` [source: src/Schema.roc:331]. A key of another table stops the build: "the foreign key column `author` has the type Key(Users, I64), and the column `id` of `topics` it references has the type Key(Topics, I64)" | kp04 |
| F-26.14 | A typed `references_id` written over today's `references` works in user code, with `\|o\| o.id` on an open record; its DDL is correct. It refuses a nullable foreign key: `Post -> Try(Key([Users]), [Null])` is not `Post -> Key(_t)` | kp02, k10 |
| F-26.15 | A number literal as a key through `from_numeral` is refused in a lambda (``Num.I64.from_numeral` has no SQL form``) and in an insert literal ("cannot compute this value") | kp06 |
| F-26.16 | Keys over `Str` and `Sql.Uuid`: joins, DDL (`TEXT`, `UUID`) and foreign keys work. A captured `Key(.., Sql.Uuid)` alone is refused by the compiler: "The site cannot bind: a value of an opaque type inside a captured nominal value". The `Sql.Uuid` captured and wrapped in the lambda (`s.id == Key.of(raw)`) binds `$1::UUID`; a captured whole row with a UUID key binds too | kp05, kp06, kp10 |
| F-26.17 | A join helper that infers `ON` cannot be written over `join`: the column lambda is a captured value of the inner lambda ("reified function captures a value") | kp08 |
| F-26.18 | The SQL of a navigation: two fields of the author through one join, or the same two as two correlated scalar subqueries on the same row; on the five dialects the subqueries are the same shape with each dialect's quoting | kp07, kp09 |
| F-26.19 | A marker can carry a static method that the library reaches through `where [t.target : {} -> Str]` (as `Sql` reaches `sql_config`): `references(\|p\| p.author, Cascade)` with no table argument builds | k07 |
| F-26.20 | A nominal row can name itself (`User := { id : Key(User), .. }`), field reads work, and the stand-in `insert_new` of rule B accepts it | k12 |

## 3. The type

### 3.1 Candidates

| Candidate | Own key | Foreign key | Result |
| --- | --- | --- | --- |
| `Sql.Key(row)`, the row as phantom | `id : Sql.Key(User)` in `User` | `author : Sql.Key(User)` | Refused: recursive alias (F-26.1) |
| `Sql.Ref(row)` on foreign keys only | Plain `I64` | `author : Sql.Ref(User)` | Refused: the compare with the plain key fails (F-26.2); it needs a helper, `p.author.is(u)`, for every join |
| SurrealDB's `Link(row)` (an id and a fetched row) | Needs `Id(row)` on the row: recursive alias | Holds a row that SQL never fills | Refused: F-26.1, and the `fetched` state has no meaning in SQL (§6) |
| A nominal wrapper per table, `UserId := I64` | `id : UserId` | `author : UserId` | Works for types (the stand-in of k03b is such a wrapper with one more parameter). But each needs a hand-written `is_eq`, `encoder_for`, `parser_for`, `to_hash`, order methods; the derived `is_eq` has no SQL form [source: src/Translate.roc:591]; and the package cannot tell a key from any other nominal |
| A tag marker, `Sql.Key([Users], I64)` | Yes | Yes | Refused: the marker opens (F-26.4) |
| A nominal row, `User := { id : Sql.Key(User, I64), .. }` | Yes | Yes | Type-checks (F-26.20). Refused: every row then opts in to `parser_for`, `encoder_for` and `is_eq`, and the package's row handling (patches, `{ ..r }`, read rows, record literals at `Code` positions) is untested with nominal rows [unverified] |
| **`Sql.Key(t, k)` with a nominal marker `t`** | `id : Sql.Key(Users, I64)` | `author : Sql.Key(Users, I64)` | **Recommended**: F-26.5, F-26.8, F-26.9 |

### 3.2 The recommended type

```roc
## In `Sql` (a sketch; the bodies are those of kp02).
Key(table, k) := k.{
	is_eq : Sql.Key(t, k), Sql.Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_lt, is_lte, is_gt, is_gte  # with `where [k.is_lt ..]`, for keyset pages
	to_hash : Sql.Key(t, k), Hasher -> Hasher where [k.to_hash : k, Hasher -> Hasher]
	to_inspect : Sql.Key(t, k) -> Str   # the storage value's text
	encoder_for : _
	parser_for : _
	of : k -> Sql.Key(t, k)
	value : Sql.Key(t, k) -> k
}
```

| Item | Detail |
| --- | --- |
| Marker | One line per table, an empty nominal type: `Users := []`. It holds no value and needs no method (F-26.6, with the hand-written `is_eq`) |
| Storage | Any column type: `I64`, `I32`, `Str`, `Sql.Uuid` (kp05). The DDL is the storage type's (kp02, kp05) |
| `:=`, not `::` | The backing stays visible, so the translator and the schema read a key as its storage type with no table of types (`Translate.sql_type` and `sql_type_in` fall through a `Named` to its backing [source: src/Translate.roc:253, 270]). An opaque key would be an `Opaque` type, which needs an entry in `column_types` and is refused in nested lists |
| `==` in a lambda | The hand-written `is_eq` is an ordinary function, which the translator inlines (`Call(r)`), and the wrap is transparent (`Unwrap`, `Wrap`) [source: src/Translate.roc:549, 582]. kp01 shows the result: `"t1"."author" = "t2"."id"`. No entry in `Sql.cut` or in `column_type_prims` is needed |
| An alias per table | Optional, in the guide: `UserId : Sql.Key(Users, I64)`, then `id : UserId`, `author : UserId` |
| Opt-in | Plain columns keep working everywhere. A table and every foreign key to it change together (§8) |

### 3.3 Literals and run-time values

| Where | How | Evidence |
| --- | --- | --- |
| A literal in a lambda | `p.author == Sql.Key.of(1)`: the literal `1` | kp01 |
| A number literal alone (`p.author == 1`) | Refused: no `from_numeral` on `Sql.Key` (F-26.15). A key is not a number; `Key.of(1)` says which table at the type | kp06 |
| A captured key | Bound as its storage type: `$1::BIGINT` (PostgreSQL) | kp01 |
| A captured key over `Sql.Uuid` | Refused by the compiler (F-26.16). Capture the `Sql.Uuid` and write `Sql.Key.of(raw)` in the lambda, or capture the whole row | kp05, kp10 |
| A key from outside (an HTTP path) | `Sql.Key.of(n)` after parsing `n`; JSON request bodies parse through the derived `parser_for` [unverified for `Encoding.Json`: only the row format was run] | kp02 |
| A key in a result | Decoded through `parser_for` of the row format | kp02 |
| `Code.ty_of` | `Named(.., [marker, k], backing)`. The schema check of foreign keys compares the two `Named` types, markers included (F-26.13) | kp04 |

## 4. What it catches and what it touches

### 4.1 Mistakes

| Mistake | 0.0.4 | With `Sql.Key` | Evidence |
| --- | --- | --- | --- |
| `p.author == t.id`, `t` of the wrong table, in a join or filter | Compiles; wrong rows at run time | Type error at the line (at the table argument of `join`) | kp03 e1 |
| An insert value from the wrong table (`author: other_post.id`) | Compiles | Type error: `{ author: Key(Posts, I64), .. }` against `{ author: Key(Users, I64), .. }` | kp03 e2 |
| A captured key of the wrong table | Compiles | Type error at the capture | kp03 e3 |
| `references` to the wrong table | Compiles if the storage types agree | Build stop at `done()`, the two key types named (no change to `references`) | kp04 |
| A key against a plain column (one table migrated, not the other) | (n/a) | Type error | kp03 e6, k06 |
| `identity` on a key | (n/a) | Type error today; R515 relaxes it | kp03 e5 |

What it does not catch: two foreign keys of one row to the same table swapped (`p.author` for `p.editor`), and a key of the right table with the wrong value. Those are the same type.

### 4.2 Interactions

| Part | Result | Evidence |
| --- | --- | --- |
| Rule B, `insert_new` | Unchanged: `{ id : k, ..new }` takes any `k`. `returning_one(\|p\| p.id)` gives `Sql.Prepared(Pg, Sql.Key(Posts, I64))` | kp01, k11 |
| `Sql.Into` (`without`, `into`) | Unchanged: the remover names fields, not types [unverified: not run with a key; the types are those of F-25.5] | 25 p07 |
| Upserts | `on_conflict(\|r\| r.id, ..)` unchanged | kp02 |
| `returning`, `rows(s)`, `update`, `delete` | Unchanged | kp01, kp02 |
| Aggregates and group keys | `group_by(\|p\| p.author)` gives a key typed `Sql.Key(Users, I64)` | kp01 |
| Nested lists | A list of keys is refused today (F-26.10); R514 allows a `Sql.Key` whose storage type is allowed | kp02 |
| Nullable foreign keys | `Try(Sql.Key(..), [Null])` and `?:`: compare with `Ok(u.id)`, `left_join`, decode of `NULL` | k08, kp01, kp02, kp07 |
| Keyset pages | `p.id > after` with `is_gt` on `Sql.Key` | kp02 |
| `Sql.group_children` | Needs `to_hash`; `Sql.Key` has it | kp02 |
| Composite keys | No composite key type. `primary_key(\|l\| (l.order, l.line))` stays; each column may be a `Sql.Key` of its own parent (`order : Sql.Key(Orders, I64)`), and `references(\|l\| l.order, orders, \|o\| o.id, ..)` is typed per column by the check of F-26.13 [unverified with a composite key; the check is per column] | (source: src/Schema.roc:335) |
| Dialects | The SQL text is the same as with plain columns on all five (kp09); DDL types are the storage types (kp02, kp05) | kp09 |
| Snapshots, migration plans, `verify!` | No change: they hold SQL types, and the SQL type of a key is its storage type [unverified: no snapshot was written in a prototype; follows from F-26.9's DDL] | kp02 |
| The import tool | Writes markers and keys by default (R518, §5.2) | (design) |
| Build time and size | Each `==` on a key is one more inlined call while the compiler runs. No change in the program's code [unverified: no budget run; the gate is R491's] | (none) |

### 4.3 Cost in user-facing noise

| Item | Cost |
| --- | --- |
| Per table | One marker line (`Users := []`) |
| Per key and foreign key field | `Sql.Key(Users, I64)` in place of `I64` (or an alias per table, one more line) |
| Queries | None: the lambdas do not change |
| Values from outside | `Sql.Key.of(n)` in, `k.value()` out (HTTP paths, logs, tests) |
| Literals in lambdas | `Sql.Key.of(1)` in place of `1` |
| Tests and seed rows | Each key literal in a record is `Sql.Key.of(..)` |

## 5. `references`, `identity` and the import tool

### 5.1 `references`

| Option | Result |
| --- | --- |
| (a) Keep it, typed by today's check at `done()` | Recommended. No break; a wrong table stops the build with both types named (F-26.13) |
| (b) One type `k` for both lambdas | Breaks every nullable foreign key: `Try(Key(..), [Null])` against `Key(..)` (F-26.14). A build-time check gives the same safety with no break |
| (c) A short form with the target column from the type, `references_key(\|p\| p.author, users, Cascade)` | Works for keys named `id` that are not nullable (F-26.14). Refused: a second way to write a foreign key (05 §2.3) that fails on nullable columns |
| (d) The table from the type: a method on each marker (`Users := [].{ target = \|{}\| users }`) | Works (F-26.19). Refused: each marker grows from one line to three to save one argument, and the marker then depends on the table constant |

So the answer to point 2 is no: the type can check the target, and does, but cannot name it without a method per marker.

### 5.2 `identity`

`identity : Sql.Def(db, row), Code(row -> I64)` refuses a key (F-26.12). R515: `Code(row -> k)`, with the check at `done()` that the column is `I64` or a `Sql.Key` over `I64` (the reflected type, as the foreign key check). A non-integer `identity` moves from a type error to a build stop that names the column.

### 5.3 The import tool

`MigrateCli import` writes `db/Schema.roc` (25 §4.4, R509). After R518 it writes, for each table with a single-column primary key:

| Item | Written |
| --- | --- |
| A marker | `PeopleTable := []` (the row alias is already `People`, named after the table, so the marker takes the suffix `Table`) |
| The key column | `id : Sql.Key(Schema.PeopleTable, I64)` |
| Each foreign key column to it | `owner : Sql.Key(Schema.PeopleTable, I64)`, nullable as before (`Try(.., [Null])`) |
| Composite keys, and foreign keys to a composite or a unique key | Plain, as today |
| `--plain-keys` | Writes 0.0.4's output |

The five golden modules of `tests/import/` change; `verify!` finds no drift, since the SQL types do not change [unverified: not built].

## 6. Navigation and read rows (point 4)

### 6.1 What they are in SurrealDB

A `Link(r)` holds a record id; `p.owner.get().name` in a clause is the path `owner.name`, which SurrealDB follows natively, record by record (00 §2.7). `Linked(r)` in a read row is a fetch plan: the result holds the linked row. Both rest on record ids that the engine dereferences. SQL has no such thing: a foreign key is a constraint, and reading through it is a join or a subquery that someone writes.

### 6.2 `.get()` in SQL

| Form | SQL | Problem |
| --- | --- | --- |
| A correlated scalar subquery per read | `(SELECT "s1"."karma" FROM "users" AS "s1" WHERE "s1"."id" = "t1"."author")`, once for each field read through the key (kp07, kp09) | Two reads, two subqueries on the same row. The engines may or may not merge them [unverified for each planner]; the user cannot see the cost in the code. In a filter, it is a subquery per row. It is the N+1 shape inside one statement |
| A generated join, one per distinct path | `JOIN "users" AS "t2" ON ..` added by the package | The package must choose `JOIN` or `LEFT JOIN` from nullability (kp07: a nullable key needs `LEFT JOIN`), merge two reads of the same path into one alias, and keep the reads of two different keys to the same table apart. A `filter` that reads through a nullable key changes which rows exist. This is an ORM's implicit join |
| On the five dialects | The same text with each dialect's quoting (kp09) | No dialect has a native path syntax for a foreign key; each form is ordinary SQL that the user can write today |
| Outside a lambda | SurrealDB's `get()` crashes on a link that was not fetched (00 §2.7) | A crash in a total-looking method |
| The table of a key | The marker would need a method that names its table (F-26.19) | Three lines per marker |

### 6.3 Read rows in SQL

| What `Linked(r)` gives | What the package has |
| --- | --- |
| The linked row inside the result | `select(\|(p, u)\| { title: p.title, by: u })` after a `join` |
| A list of related rows | `other.rows(s).keep_if(..).map(..)` in `select_with`, one statement with a JSON array (05, guide "Related rows as a list") |
| A second row type per table | Not needed: a result type is any record that `select` builds |

### 6.4 Verdict

Against both. The user's suspicion holds: they are SurrealDB's record links, which the engine follows; on SQL they would be implicit joins or hidden subqueries, which is the one thing a typed SQL builder should not hide. Typed keys give the safety that `Link` gives (a key of one table cannot stand for another), and the explicit `join` stays the one way to read through a key. `.get()` and `Linked` stay in the "do not transfer" list (00 §10.2).

## 7. Join helpers (point 3)

| Helper | Result |
| --- | --- |
| `join_on(users, \|p\| p.author)` with `ON p.author = users.id` inferred | Not writable in user code (F-26.17). In the package it would lower the column lambda and add the comparison itself [unverified]. Refused: it saves `\|p, u\| .. == u.id`, which is now type-checked, and it works only for keys named `id`; SQL's `ON` stays visible |
| `natural`-style joins from the schema | Refused: the table handle has no definition (25 §4.1 (b)); it would need the schema at every query |
| A typed `rows(s)` filter (`posts.rows_of(s, u.id)`) | Refused: `posts.rows(s).keep_if(\|p\| p.author == u.id)` is already typed by the key (kp01) |

## 8. Breaks and the plan

### 8.1 Breaks

| Change | Who | Found by |
| --- | --- | --- |
| None in the package API for code that does not use `Sql.Key` | (no one) | (none) |
| `identity` takes `Code(row -> k)` (R515) | A misuse (a non-integer) moves from a type error to a build stop | `done()` |
| `db/Schema.roc` from `import` has markers and keys (R518) | Users who run `import` again | The compiler: each plain compare or literal against a key is a type error at its line |
| Adopting keys in a schema | The user's own choice, per table | The compiler: the compares with plain columns (k06), the literals (`Sql.Key.of`), the HTTP parsing (`Sql.Key.of(n)`) |

A table and the foreign keys to it change together: a typed key against a plain column is a type error (kp03 e6). The guide says to change one table and its foreign keys at a time, starting from the tables that nothing references.

### 8.2 Stages

| Stage | Content | Size |
| --- | --- | --- |
| K1 | `Sql.Key(t, k)` in `Sql` (§3.2): `is_eq`, the order methods, `to_hash`, `to_inspect`, `encoder_for`, `parser_for`, `of`, `value`. `Translate.element_ok` allows a `Named` of `Sql.Key` whose backing is allowed (R514). `identity` relaxed with its check (R515). Must-not-compile cases: the six of kp03, the `from_numeral` literal (kp06 n1), and the wrong-table `references` (kp04). The differential suite: one join and one filter on a key on all five engines | S to M |
| K2 | The guide: a section "Typed keys" in `queries.md` and `types.md`, the README example (§1), the UUID capture rule (F-26.16), `Sql.Key.of` at the edges | S |
| K3 | The import tool (R518): markers and keys, `--plain-keys`, the five golden modules, the engine suites of 25 §12.4 | M |
| K4 | The examples `shop` and `tasks` move to keys; their HTTP handlers use `Sql.Key.of` | S |

## 9. Proposed decisions

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| R511 | The typed key | `Sql.Key(t, k) := k`, `t` a nominal marker per table (`Users := []`), `k` the storage type. Opt-in per table | F-26.5, F-26.8, F-26.9; the other candidates fail (§3.1) |
| R512 | Its methods | Hand-written `is_eq`, `is_lt`, `is_lte`, `is_gt`, `is_gte`, `to_hash` with `where` on `k`; `to_inspect`; derived `encoder_for`, `parser_for`; `of`, `value`. No `from_numeral` | F-26.3, F-26.6, F-26.15 |
| R513 | Nominal, not opaque | `:=`: the translator and the schema read it as its storage type with no registration | §3.2 |
| R514 | Nested lists | A `Sql.Key` is an element when its storage type is | F-26.10 |
| R515 | `identity` | `Code(row -> k)`, and `done()` checks `I64` or `Sql.Key(_, I64)` | F-26.12 |
| R516 | `references` | No change. Its check at `done()` compares the key types; its message names both | F-26.13, §5.1 |
| R517 | `.get()`, `Link`, read rows, join helpers | Not built. Explicit `join` and `rows(s)` stay the one way | §6, §7 |
| R518 | The import tool | Writes a marker `<Row>Table` and keys for single-column primary keys and the foreign keys to them; `--plain-keys` writes 0.0.4's output | §5.3 |
| R519 | Composite keys | No composite key type; the plain form stays; a column of a composite key may be a `Sql.Key` of its parent | §4.2 |
| R520 | A captured key over an opaque type (F-26.16) | The guide's rule: capture the storage value and wrap it in the lambda. A fork issue only if the user wants the capture to work | F-26.16 |

## 10. Open questions for the user

Updated after the second round (§12).

| # | Question | Recommendation |
| --- | --- | --- |
| Q-26.1 | Build `Sql.Key(Row)` over nominal rows (R521 to R523), with navigation and read rows left out (R517)? | Yes. It is the user's spelling with the full safety; navigation is SurrealDB's model |
| Q-26.2 | Accept nominal rows (`Author := { .. }.{ parser_for : _ }`) as the guide's form, in place of markers (§3)? | Yes. The cost is one opt-in line per row, the same as a marker line; the own key is typed and self references work (§12.6) |
| Q-26.3 | Should the import tool write nominal rows and typed keys by default (R526), or only with a flag? | By default, with `--plain-keys`. (The marker naming question of the first round goes away) |
| Q-26.4 | Ask the fork to bind a captured nominal over an opaque value (F-26.16)? | Not now: the workaround is one call in the lambda, and a captured row works |

### 10.1 The user's answers (2026-12-09)

The user accepted the design with the recommendation of each question: Q-26.1 yes, Q-26.2 yes, Q-26.3 yes (by default, `--plain-keys` to opt out), Q-26.4 not now. R511 to R527 stand as amended by §12.8.

Two follow-ups from the same answer, for stage K1:

- Composite foreign keys get no key type of their own (R519 stands). A key column is one field, and a composite key is several fields, so a type that names the whole key would need a column that spans fields, which the package does not have. Each column of a composite key that is also a single-column key of its parent is a `Sql.Key` of that parent, and `references` checks the columns pair by pair (F-26.13). K1 adds a positive case of a composite foreign key (`(l.order, l.line)` to `(o.order, o.line)`, the first column a `Sql.Key(Order)`) and a must-not-compile case with the columns of the wrong parent, since §4.2 marked this [unverified].
- K1 also probes a reusable fragment over an open record (`{ score : I32, ..r } -> Bool`, as in 00 §3.6) applied to a nominal row. If a nominal row does not fit an open record, the guide says so and shows the fragment written for the row type.

## 11. Prototypes

`run_all.sh` runs `roc check` on each file and runs the ones that pass, each step with a limit of 120 s; give names or prefixes to run some. Run it in one capped job (the machine's `job.sh`; medium is enough: the largest peak was 138 MB).

| File | Kind | Result |
| --- | --- | --- |
| k01_key_of_own_row | negative | Recursive alias |
| k02_key_of_other_row | positive | Builds; a foreign key only |
| k03_key_generic_backing | negative | Derived `is_eq` refused over a type variable |
| k03b_key_generic_backing_eq | positive | Hand-written `is_eq`: `I64`, `Str`, a nominal |
| k04_tag_marker | positive | Tag marker: compare, `Dict`, `of`, `value` |
| k05_tag_marker_wrong_table | negative | Type error (annotated parameters) |
| k06_key_vs_plain | negative | Key against `I64` |
| k07_marker_names_table | positive | `references` with the table from the marker's method |
| k08_self_and_nullable | positive | Self reference; `Try` and `?:` foreign keys |
| k09_references_typed | positive | Typed `references` and the short form |
| k10_references_negative | negative | Wrong table (tag markers: "produces the tag Topics"), nullable to the short form; today's shape passes |
| k11_insert_with_keys | negative | A stand-in limit (no `Code.Bound`), and `from_numeral` at a `Code` position |
| k12_nominal_row | positive | A nominal row with rule B |
| k13_tag_marker_opens | mixed | The unannotated join and `references` with tag markers compile (the leak); the annotated join is an error |
| k13b_nominal_marker_holds | negative | All three cases refused with nominal markers |
| kp01_user_key_today | positive, package | Seven statements, F-26.8 |
| kp02_key_schema_decode | positive, package | DDL, typed `references_id`, pages, upsert, nested list of `value()`, update, delete, decode, `group_children` |
| kp03_key_mistakes | negative, package | The six type errors of §4.1 |
| kp04_references_check | negative, package | The build stop of F-26.13 |
| kp05_literals_and_storage | positive, package | `Str` and `Sql.Uuid` keys, DDL |
| kp06_literal_and_uuid_refused | negative, package | `from_numeral` in a lambda and a literal; a captured UUID key |
| kp07_navigation_shapes | positive, package | Join, scalar subqueries, `LEFT JOIN` |
| kp08_join_helper_user_land | negative, package | Captured column lambda |
| kp09_five_dialects | positive, package | Join and subqueries on the five dialects |
| kp10_captured_row_uuid_key | positive, package | A captured row with a UUID key binds |

## 12. Second round: a key named after the row

The user's question: "Can't we derive identity like `Post : { id : Sql.Key(Author)` ? I think the API was nicer in surrealdb?" The wish: `Sql.Key(Author)`, one parameter, the row type itself, no marker and no storage parameter. This section finds the closest form that keeps the safety of §4.1.

### 12.1 Findings

| # | Finding | Prototype |
| --- | --- | --- |
| F-26.21 | SurrealDB's shape in SQL: own `id : I64` plain, a foreign key `author : Key(Author)` with the row alias as the phantom. `p.author.is(a)` (the key against a whole row, `Key({ id : I64, ..r }), { id : I64, ..r } -> Bool`) is typed: `p.author.is(t)` with a topic is a type error. In a lambda it inlines to `"t1"."author" = "t2"."id"` | k14, k14n, kp13 |
| F-26.22 | The holes of that shape compile: `p.author == authors.key(t.id)` (a topic's id through the author table's helper; kp13 writes `JOIN "topics" .. ON "t1"."author" = "t2"."id"`), `a.id == t.id` (two own ids of different tables), and `p.author == Key.of(t.id)` | k14n, kp13 |
| F-26.23 | With the row alias as the phantom, a foreign key to the row's own table is a recursive alias: `boss : Try(Key(Employee), [Null])` in `Employee` | k15 |
| F-26.24 | No alias trick gives the own id its row. `Author : AuthorOf(Key(Author))` is a recursive alias (k16b). The row less its id as the phantom (`Key(AuthorData)`, `AuthorData : { name : Str }`) builds, but the phantom is structural: a tag table whose other field is also `name : Str` has the same key type, and `p.author == t.id` compiles (k16 t4). A nominal over the alias (`AuthorRow := Author`, `id : Key(AuthorRow)`) builds: it is a marker with the row inside | k16, k16b |
| F-26.25 | Nominal rows through the package on 0.0.4: `from`, `filter` on a captured `Key(Author)`, a join, `select` of the whole other row, `insert_new` (rule B) with `returning_one(\|p\| p.id)` typed `Key(Post)`, `Sql.Into` through the remover `\|{ id: _, ..r }\| r`, `update` with `{ ..p, title: t }`, `rows(s)`, decode, and the DDL of primary keys all build, and each SQL text is the plain-column text | kp11b |
| F-26.26 | The one failure: `references` between nominal rows stops the build: "the foreign key column `author` has the type Key(Author), and the column `id` of `authors` it references has the type Key(Author)". The reflection cuts the cycle at different places: inside `Author`, its own `id` is `Named("Key", [Recursive("Author")], I64)`; from `Post`, `author` is `Named("Key", [Named("Author", [], Record(..))], I64)`. Both are right; `==` on `Code.Ty` sees them differ | kp11, k18 |
| F-26.27 | A comparison that reads `Recursive(n)` as the `Named(n, ..)` it stands for (the head name of each type argument) finds the two equal, and still tells `Key(Post)` from `Key(Author)` | k19 |
| F-26.28 | The opt-ins a nominal row needs: `parser_for : _` for every read that returns the row (without it, "A where clause requires the parser_for method"). Not `encoder_for`: a captured whole row binds field by field (kp12b l1). `is_eq : _` only where the program compares rows (tests) [unverified: no prototype needed it] | kp11c, kp12b |
| F-26.29 | Nominal rows keep the mistakes of §4.1 as type errors: the wrong-table join, an insert value of the wrong table. A plain record is never the row ("A plain record is never the same as a nominal type like Author, even when it has exactly its fields"); a record literal still becomes the row where the type is known (kp12b l1) | kp12, kp12b |
| F-26.30 | A self-referencing foreign key needs nothing more with nominal rows: `Employee := { .., boss : Try(Key(Employee), [Null]) }`, and a join of `employees` with itself on `e.boss == Ok(b.id)` | kp12b |
| F-26.31 | One parameter with a default storage type: `Key(row) : KeyOf(row, I64)` over `KeyOf(row, k) := k`. Both forms mix in one schema (`KeyOf(Country, Str)` beside `Key(Author)`), with markers (k17) and with nominal rows (k19) | k17, k19 |

### 12.2 Option S: SurrealDB's shape (own id plain, `Sql.Key(Author)` on foreign keys)

This is what the SurrealDB package does: its rows keep `id : Str`, its foreign keys are `Link(Owner)`, and a typed `Id(row)` comes from the table (`customers.id(..)`).

| Question | Answer |
| --- | --- |
| A join | `p.author.is(a)`, the whole row as the argument (F-26.21). `p.author == a.id` is a type error (F-26.2); `p.author == authors.key(a.id)` compiles but is not checked (F-26.22) |
| Mistakes still compiled | A key built from another table's id (`authors.key(t.id)`), own ids of two tables compared, `Key.of(..)` of any number (F-26.22). Two tables with structurally equal rows (the phantom is an alias) |
| Self reference | Impossible: recursive alias (F-26.23). SurrealDB has the same rule: "A link to the table of its own row needs a nominal row" |
| `insert_new`, `returning` | The new row's key is a plain `I64`; a typed one needs `returning_one(\|p\| posts.key(p.id))` (kp13 i1), a call the user must remember |
| Keys not named `id` | `is` reads `id`. Another name needs a second helper, or the table's `key` with its holes |
| Noise | None on the rows; `.is(a)` in joins; `table.key(n)` wherever a typed key is made |
| Verdict | Refused. It types the foreign key but not the key it points at, so a join compares a typed value with an untyped one, and each way to make a key from an id is a hole. SurrealDB can do it because its record ids carry the table at run time (`Id(row) := { table : Str, key : Str }`); an SQL key does not |

### 12.3 Option N: nominal rows, `Sql.Key(Row)`

```roc
Author := { id : Sql.Key(Author), name : Str }.{ parser_for : _ }
Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str }.{ parser_for : _ }
```

| Question | Answer |
| --- | --- |
| What works today | Every statement kind of kp11b (F-26.25), the mistakes as type errors (F-26.29), self reference (F-26.30) |
| What breaks | `references` (F-26.26). Fix in the package: compare key types by the head names of their arguments (F-26.27), in `Schema.table`'s foreign key check [source: src/Schema.roc:331]. Size S |
| The rest of the package change | As §8.2 K1: the type, nested lists of keys (F-26.10), `identity` relaxed (F-26.12). Nothing else for nominal rows |
| Not run | `Table.into()` with an annotated insert type over a nominal row, `ready_paged`, `dynamic`, aggregates of whole rows, and the import tool's nested types (`Schema.People := ..` inside `Schema :: [].{..}`) [unverified] |
| Cost for the user | `:=` in place of `:`; `.{ parser_for : _ }` on each row; `is_eq : _` too for rows compared in tests; a function annotated with the row's record type must name the row instead (F-26.29) |
| Mistakes | All of §4.1, plus own ids of two tables (`a.id == t.id` is a type error: `Key(Author)` against `Key(Topic)`) |
| Error texts | Name the rows: `{ author: Key(Post), .. }` against `{ author: Key(Author), .. }` (kp12 e2) |

### 12.4 The storage type

| Option | Result |
| --- | --- |
| Read it from the row's `id` field at build time | Not possible for the run-time value: `Key(row) := I64` holds an `I64`. A key that holds any storage (`[Int(I64), Text(Str), ..]`) would let `Key.of` of the wrong kind compile, and would need the package to unwrap it in the translator, the binder and the decoder. Refused |
| A default plus a general form | `Sql.Key(row) : Sql.KeyOf(row, I64)` and `Sql.KeyOf(row, k) := k` (F-26.31). A text key writes `Sql.KeyOf(Country, Str)` on both sides; a mismatch is a type error. Recommended |
| `I64` only | Natural keys and UUIDs stay plain. Refused: they are common in imported schemas |

### 12.5 The own id of an alias row

| Trick | Result |
| --- | --- |
| A row parameterized by its key type | Recursive alias (F-26.24, k16b) |
| The row less its id as the phantom | Builds, but structural and unsafe (F-26.24 t4) |
| The table supplies the key | Not possible: a field's type is the row's; a lambda reads `a.id` from the row, not from the table |
| The marker hidden behind the table | The marker must be a type that the row can name. A nominal over the row (`AuthorRow := Author`) is a marker with more text (F-26.24 t3) |
| Verdict | An alias row cannot name itself. The choice is a marker (§3) or a nominal row (§12.3) |

### 12.6 The options side by side

| | Markers (§3) | SurrealDB's shape (§12.2) | Nominal rows (§12.3) |
| --- | --- | --- | --- |
| Row declaration | `Post : { .. }` and `Posts := []` | `Post : { .. }` | `Post := { .. }.{ parser_for : _ }` |
| Key field | `Sql.Key(Posts)` (with the default of F-26.31) | `id : I64` | `Sql.Key(Post)` |
| Foreign key field | `Sql.Key(Authors)` | `Sql.Key(Author)` | `Sql.Key(Author)` |
| Join | `p.author == a.id` | `p.author.is(a)` | `p.author == a.id` |
| Wrong-table compare | Type error | Type error through `is`; compiles through `table.key(..)` | Type error |
| Own ids of two tables | Type error | Compiles | Type error |
| Self reference | Yes | No (recursive alias) | Yes |
| Typed key from an insert | `returning_one(\|p\| p.id)` | Needs `posts.key(p.id)` | `returning_one(\|p\| p.id)` |
| Package changes | K1 of §8.2 | K1, `is`, `Table.key` | K1 and the key compare of F-26.27 |
| Runs on 0.0.4 in user code | Yes (kp01) | Yes (kp13) | Yes, except `references` (kp11) |

### 12.7 Recommendation

Nominal rows with `Sql.Key(Row)`. They give the user's spelling, `author : Sql.Key(Author)`, with no marker and no storage parameter, and they keep every safety of the marker design; the own key is typed as well, and self references work. SurrealDB's own shape is refused: it is not safe in SQL (F-26.22), and SurrealDB itself needs nominal rows for a link to its own table. The cost moves from a marker line per table to `:=` and `.{ parser_for : _ }` on each row. The marker form stays possible with the same type (`Sql.Key(t)` takes any `t`), for a user who keeps alias rows; the guide shows nominal rows.

Before (0.0.4) and after:

```roc
# 0.0.4
Author : { id : I64, name : Str }
Post : { id : I64, author : I64, title : Str }

# After (proposed)
Author := { id : Sql.Key(Author), name : Str }.{ parser_for : _ }
Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str }.{ parser_for : _ }
Country := { code : Sql.KeyOf(Country, Str), name : Str }.{ parser_for : _ }

# Queries do not change; `p.author == a.id` is checked:
post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

add : Sql.Key(Author), Str -> Sql.Prepared(Pg, Sql.Key(Post))
add = |who, t| Sql.insert_new(posts, { author: who, title: t }).returning_one(|p| p.id).ready()
```

### 12.8 Decisions of the second round

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| R521 | The key type (amends R511) | `Sql.KeyOf(t, k) := k` and `Sql.Key(t) : Sql.KeyOf(t, I64)`. `t` is the row's nominal type (the guide's form) or any marker | F-26.25, F-26.31 |
| R522 | Rows in the guide | Nominal: `Author := { .. }.{ parser_for : _ }`. Aliases stay valid for tables with no typed key | §12.3, §12.7 |
| R523 | The foreign key check with nominal rows | `Schema.table` compares key types by name and by the head names of their arguments (`Recursive(n)` is `Named(n, ..)`) | F-26.26, F-26.27 |
| R524 | SurrealDB's shape (`is`, `Table.key`, own id plain) | Not built | F-26.22, F-26.23 |
| R525 | A storage type read from the row at build time | Not built: the default `I64`, and `KeyOf` for others | §12.4 |
| R526 | The import tool (amends R518) | Writes nominal rows with `parser_for : _`, `Sql.Key(Row)` for single-column `I64` keys and `Sql.KeyOf(Row, k)` for others, and the foreign keys to them; `--plain-keys` writes 0.0.4's output | §12.7 |
| R527 | Stage K1 (amends §8.2) | Adds R523, and prototypes of nominal rows for the parts of §12.3 not run (`into()`, `ready_paged`, `dynamic`, whole rows in aggregates, the import tool's nested types) | §12.3 |

### 12.9 Prototypes of the second round

| File | Kind | Result |
| --- | --- | --- |
| k14_ref_row_phantom | positive | SurrealDB's shape: `is`, `table.key` |
| k14n_ref_row_phantom_holes | mixed | `is` with the wrong row and a key against an own id refused; the three holes compile |
| k15_self_ref_row_phantom | negative | Recursive alias |
| k16_alias_tricks, k16b_alias_param | mixed | The structural phantom builds and leaks (t4); the nominal over the alias builds; the parameterized row is a recursive alias |
| k17_storage_default | positive | `Key(t) : KeyOf(t, I64)` with markers |
| k18_reflect_recursive_nominal | positive | The two reflections of `Key(Author)` (F-26.26) |
| k19_nominal_rows_storage_and_compare | positive | The default storage with nominal rows; the key compare of F-26.27 |
| kp11_nominal_rows | negative, package | The `references` stop |
| kp11b_nominal_rows_no_fk | positive, package | Every statement of F-26.25 |
| kp11c_nominal_rows_no_opt_ins | negative, package | `parser_for` needed for reads |
| kp12_nominal_rows_mistakes | negative, package | The three expected type errors |
| kp12b_nominal_rows_positive | positive, package | Self reference; a whole row from a literal with no `encoder_for` |
| kp13_surreal_shape | positive, package | The join through `is`, the hole through `key_of`, the typed key from `returning_one` |

## 13. Implementation findings

Built on the pin `nightly-reify-2026-11-30-dcc7c46`, on main at `c07f3db`, with the answers of §10.1: R511 to R527 as amended by §12.8, and R528 to R532 from what the build found (03).

### 13.1 What was built

| Stage | Item | Where |
| --- | --- | --- |
| K1 | `Sql.KeyOf(t, k) := k` and `Sql.Key(t) : Sql.KeyOf(t, I64)`, with `of`, `value`, `is_eq`, `is_lt`, `is_lte`, `is_gt`, `is_gte`, `order_relative_to`, `to_hash`, `to_inspect`, derived `encoder_for` and `parser_for` | `src/Sql.roc` |
| K1 | A key in a nested list is its stored value (R514) | `Translate.element_ok` |
| K1 | `identity : Sql.Def(db, row), Code(row -> k)`, and its check at `done()`: an `I64` or a `Sql.KeyOf(_, I64)`, not nullable (R515) | `src/Sql.roc`, `Schema.table` |
| K1 | The type compare by name and head names of the type arguments (R523), for foreign keys and for insert types (R529); messages write `Sql.Key(Author)` for a key stored as an `I64` | `Schema.same_column_type`, `Schema.shown_type` |
| K1 | 11 must-not-compile cases with their controls, and 2 controls of their own (`key_nested_list`, `key_nominal_rows_references`) | `tests/must-not-compile/key_*`, `tests/must-compile/key_*` |
| K1 | 5 differential cases on the five engines: a join on a nullable foreign key, a captured key, a literal key with `>`, a nested list of keys, a group keyed by a key; over nominal rows that reference each other (`KeyPerson`, `KeyTeam`) | `tests/differential/Translated.roc` |
| K1 | The prototypes of R527 and §10.1 | `docs/design/26-prototypes/kp14_package_keys.roc` (with `KpSchema.roc`), `kp15_open_record_fragment.roc` |
| K2 | The guide: "Typed keys" with "Composite keys" and "When an alias row is fine" in `types.md`; the rows of `queries.md` and its snippet as nominal rows with keys; the README example; 9 rows of the error catalogue; the import tool's keys in `migrations.md`; fork issue 18 in `setup.md` | `docs/guide/`, `docs/guide/snippets/keys.roc` |
| K3 | The import tool writes nominal rows and typed keys (R526, R530); `--plain-keys`; the five golden modules and the import apps | `adapters/basic-cli/Import.roc`, `MigrateCli.roc`, `tests/import/` |
| K4 | `shop` (customers, products and orders nominal; order lines an alias with typed keys; `Sql.Key.of` on the HTTP path), `tasks` (projects and tasks nominal; tags an alias; `Sql.Key.of` on the command line), `examples/main.roc` | `examples/` |

### 13.2 Findings

| # | Finding |
| --- | --- |
| F-26.32 | `List.sort_by` needs `order_relative_to` on its key, and so does the `sort_by` of a nested list (`rows(s).sort_by(\|p\| p.id)`): "A where clause requires the order_relative_to method". R512 did not list it; `Sql.KeyOf` has it (R528) |
| F-26.33 | R523 named only the foreign key check, but `Schema.insert_fields` compares types too (rule 1 of 05 §4.2, in `into()` and `insert_type`). An insert type with a key of the row's own table (`mentor ?: Sql.Key(People)` in `NewPeople`) stopped `into()`: "the field `mentor` has the type Sql.KeyOf(KpSchema.People, I64) in the row type and Sql.KeyOf(KpSchema.People, I64) in the insert type". The same compare fixes it (R529) |
| F-26.34 | A compiler crash (SIGSEGV in `post-check boxy_lowering`, fork issue Karakatiza666/roc#18): a statement that captures a key of a nominal row whose own key names it, with a `select`, ended in `ready_one()` (or `ready()` in a larger program), crashes `roc check` when the program calls `checked()` or `Str.inspect(q.to_sql())` on it. It depends on the rest of the program (an unused function changes it) and on the cache (a cached pass hides it), so it looks intermittent. `conn.run!` of the same statement compiles and runs; so do the differential suite, the examples and the e2e apps. A package with no key type reproduces it with a key of its own (the repro uses release 0.0.4), so the package cannot work around it. The guide's snippets read `to_sql()` in a `match`, and `setup.md` names it (R531) |
| F-26.35 | `Code.ty_of` reflects a key as `Named("Sql.KeyOf", [t, I64], I64)`. Its phantom `t` is `Recursive("Author")` inside the nominal row it names and `Named("Author", [], ..)` from any other row, so the same key type reflects two ways in one schema. That is why R523 compares the arguments by head name and treats `Recursive(n)` as `Named(n, ..)` |
| F-26.36 | The import tool (R530): a table is nominal only where its own key names it. A primary key that is also a one-column foreign key (a one-to-one table) would have two key types; it takes the referenced key's, and its row stays an alias. Foreign keys through a composite key (`refunds (order, line)` to `lines (order, line)`, whose `order` is a key of `orders`) take the type to a fixed point |
| F-26.37 | An open-record fragment (`{ score : I32, ..r } -> Bool`) applies to a nominal row whose record has its fields: passed as the `filter` lambda, called inside one, and called in Roc (kp15, and the positive case `tests/must-compile/key_open_record_fragment.roc`, whose expects compare its SQL with the alias row's). The user confirmed the intent (26 §10.1). A fragment annotated with the row's closed record type does not: it names the row instead (F-26.29). The guide says so |
| F-26.38 | Nominal rows through the package (kp14): `Table.into()` with an annotated insert type and `insert_type`, `ready_paged`, a `Dynamic` statement with a clause and a sort key, a group keyed by a text key with aggregates over the group's nominal rows, a join whose result holds the whole other row, a nested list of keys sorted by the key (decoded back from the reply), and a key in JSON both ways (`{"code":"fr","id":7}`): each builds, and each SQL text is the plain-column text |
| F-26.39 | The composite foreign key of §10.1: `(r.order, r.line)` to `(l.order, l.line)` with `order` a `Sql.Key(Order)` on both sides builds; with the refund's `order` a `Sql.Key(Author)`, `done()` stops: "the foreign key column `order` has the type Sql.Key(Author), and the column `order` of `lines` it references has the type Sql.Key(Order)" |
| F-26.40 | `p.id > Sql.Key.of(3)` is written `(3 < "t1"."id")`: the translator puts the literal first, as for plain columns. A number literal against a key is the type error "This number is being used where a non-number type is needed" |
| F-26.41 | `roc build` crashed (SIGSEGV in `post-check monotype`) on every example app after K4: the derived `parser_for` of a nominal row whose own key names it and that has a key of another row (`Task := { id : Sql.Key(Task), project : Sql.Key(Project), .. }`) breaks the build of any app that reads that row whole. `roc check` and `roc test` pass, so the checks of all_tests did not see it; the migration tool's build in the docs-migrate-tool part did. A package-free repro is fork issue Karakatiza666/roc#19. With `parser_for` of `Sql.KeyOf` written by hand (the stored value's parser, wrapped) every probe and the four example apps build (R532). Fork issue 18 (`checked()`, `boxy_lowering`) is not fixed by it |

### 13.3 Revert checks

Each package change was taken back in a copy of `src/` (`.tmp/mutant26/`), and the case that guards it checked against the copy:

| Change taken back | Case | Result |
| --- | --- | --- |
| R523: `ours != theirs` in the foreign key check | `tests/must-compile/key_nominal_rows_references.roc` | Fails: the build stop of F-26.26 |
| R529: `row_col.ty != new_col.ty` in `insert_fields` | The same control (`employees_new = employees.into()`) | Fails in `into()` |
| R515: `identity` takes `Code(row -> I64)` again | The same control | Type errors at each `identity` on a key |
| R515: the check of the identity's type made `and` (no refusal of a text key) | `tests/must-not-compile/key_identity_text.roc` | Compiles: the harness fails it |
| R514: the `Sql.KeyOf` arm of `element_ok` | `tests/must-compile/key_nested_list.roc` | Fails: "the column type Sql.KeyOf in a nested list has no form yet" |

### 13.4 Gates

On the last commit of the code (the parser of R532), on this machine, each job capped.

| Gate | Result |
| --- | --- |
| `scripts/all_tests.sh` | Every part passes, one job each: core, apps, mnc (329 cases), drivers, e2e, e2e-server, e2e-uniques, e2e-dialects, docs-snippets, docs-snapshot, docs-migrate-tool. Before R532 docs-migrate-tool failed (F-26.41) |
| Data suites | PostgreSQL 15.18: smoke, differential 293 checks, schema 38, writes 51, external plugins 12. SQLite 3.37.2: differential 266, schema 33, writes 48, plugins 17. System SQLite 3.46.1: differential 266, schema 33, writes 48, plugins 17. DuckDB 2.0.1: smoke in both modes, differential 284, schema 35, writes 50. MySQL 8.4.13: smoke, differential 273, schema 39, writes 28. SQL Server 2022: smoke, differential 268, schema 37, writes 43. 0 failed |
| End-to-end | `scripts/e2e.sh` on SQLite 3.37.2, the system SQLite, PostgreSQL 15 (cli, server, http, race, numeric, arrays, rows, import), DuckDB, MySQL and SQL Server (transactions, migrations, uniques, nested lists, dialects, rows, import), and the SQLite import with `--plain-keys`: all pass. Each app built in a job of its own; the longest, `tests/e2e/dialects_ms.roc`, took 437 s with four builds at once |
| Examples (`scripts/examples.sh`) | `examples/tasks` on SQLite: all 18 checks. `examples/shop` on PostgreSQL over HTTP: all checks |
| Bundle test (`scripts/bundle_test.sh`) | The steps external, wire, cli, cli-pg, server, examples and docs, one job each with PostgreSQL: all pass |
| Build budget (05 §14.3) | Within the limits: static_speed 11.8 s, dynamic_speed 38.8 s, dynamic_dev 7.9 s, runtime_one 10.2 s (load 8 to 10) |
| `budget_pair.sh bytes` against main (`c07f3db`) | `.text + .rodata + .data.rel.ro`: static_speed 0, dynamic_speed +80 (`.text`), runtime_one 0; dynamic_dev's file +2,128 bytes (0.02 %). Within 0.5 % |

### 13.5 Left open

- Fork issue 18 (`checked()` or `Str.inspect(q.to_sql())` of a statement that captures a key of a nominal row crashes `roc check`) still reproduces with the hand-written parser of R532; the guide's note in `setup.md` stays.
- Fork issue 19: when the compiler is fixed, `parser_for` of `Sql.KeyOf` may be derived again (R532).
