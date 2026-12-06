# 25. One row type per table

Status: built for release 0.0.4 (option O4 with the answers of §10.1; decisions 03 R501 to R510; implementation findings in §12). The prototypes are in `docs/design/25-prototypes/` (§11).

## 1. Goal and summary

Today a table has two record types: `orders : Sql.Table(Pg, Order, NewOrder)`. The row type and the insert type repeat the shared columns. This design changes the table type to `Sql.Table(db, row)`, with typed inserts, and follows roc-reify-surrealdb 0.0.9 (`create_new`, `insert_new`, README "Keys that the server makes").

| Item | Recommendation |
| --- | --- |
| Table type | `Sql.Table(db, row)`. The third parameter goes away from every signature (§3.2) |
| Full row | `Sql.insert`, `Sql.insert_many`, `Sql.insert_from` take the row type. Use them for tables with no generated key and for composite keys |
| Generated key `id` | `Sql.insert_new`, `Sql.insert_many_new`, `Sql.insert_from_new` take the row minus `id`. The compiler infers that type by rule B (roc-lang/roc#13680) |
| Other columns that the database makes | An insert target `Sql.Into(db, row, new)`. Make it with a remover lambda, `orders.without(\|{ order_id: _, ..r }\| r)` (no second type), or with an explicit insert type, `users.into()` with an annotation (`?:` for a column that an insert may leave to its default) |
| Checks | The definition checks an insert target with `.insert_type(target)` (today's rules 3 and 4 of 05 §4.2) |
| Compiler finding | `Code.proxy` of the rule-B `new` reflects the whole row when the function is called as a function (F-25.3). `Sql.insert_new` must reflect the row and drop `id` itself |

## 2. What the pinned compiler accepts

All results are from the compiler `nightly-reify-2026-11-30-dcc7c46` (the 0.0.3 pin). Each prototype is a standalone app on the Echo platform with a stand-in `Table(db, row)`, except p20, which imports the package.

| # | Finding | Prototype |
| --- | --- | --- |
| F-25.1 | A method `insert_new : Table(db, { id : k, ..new }), Code(new) -> ..` on a nominal `Table(db, row)` type-checks. A record literal is reified as `Code(new)`. A `?:` field may be left out. Number literals get the column type (`I64`), not `Dec`. A record of a named type (`NewOrder`) and of the fallback pattern (`ItemOf({})`) unify with `new`. A helper with no annotation stays generic | p01, p02 |
| F-25.2 | Missing field, misspelled field, the key given, and a table with no `id` are type errors at the call (§6) | p03, p04, p05, p06, p28, p29 |
| F-25.3 | `Code.ty_of` of a `Code.Proxy(new)`, where `new` is the rest of `{ id : k, ..new }`, reflects the whole row (with `id`) when the function is called as a function or as `Table.insert_new(..)`. It reflects the row minus `id` only when the function is a method called with method syntax. The value of `new` is correct in all forms; only the reflection is wrong. A proxy of the closed row `{ id : k, ..new }`, less the field `id`, is correct in all forms | p24, p25, p26, p30 |
| F-25.4 | In the package, F-25.3 makes `Sql.insert` (called from a rule-B wrapper) write `id` as `DEFAULT` for a literal row: `INSERT INTO "orders" AS "t1" ("customer", "id", "note", "qty") VALUES (1, DEFAULT, DEFAULT, 2)`. The SQL is valid, but the column list is wrong. Captured rows, `insert_many` and `returning_one(\|o\| o.id)` give the correct text, because they read the type of the capture | p20 |
| F-25.5 | A remover lambda `\|{ order_id: _, ..r }\| r` passed as `row -> new` makes `new` the row minus `order_id`. It works at the call, and in a handle (`keyed`) with no annotation or with `_` in the annotation. It can take out more than one field. Its reflection is correct in the method form and in the function form | p07, p27 |
| F-25.6 | With the remover at the call and a literal that leaves out a `?:` field, the literal fixes `new` first and the call is a type error. The remover in a handle has no such problem | p15, p07 |
| F-25.7 | A handle with an insert type in its annotation (`Into(Pg, User, NewUser)`) types its literals from the annotation. An insert type that nothing ties to the row lets a number literal be a `Dec` and accepts a misspelled field | p10, p16 |
| F-25.8 | A record type field with no name (`{ _ : Key(k), ..new }`) is refused: "Unnamed fields ... are only allowed in nominal record type declarations". So a signature cannot take out a field by its type | p11 |
| F-25.9 | A record type with two extensions (`{ ..key, ..new }`) is a parse error. So a key-name parameter cannot say "the row is the key plus the rest" | p13 |
| F-25.10 | A fixed-name signature can take a field out and put it back as `?:`: `Table(db, { id : k, active : a, ..new }), { active ?: a, ..new }`. Both forms of the call build | p12 |
| F-25.11 | `insert_many_new` of rows of one shape, and `insert_from_new` with a query result with or without the `?:` field, type-check. Literal rows that leave out different `?:` fields are a list error ("The two elements in this list have incompatible types"), the same as today's shape (p18). An annotated list of a named type works today and stays so | p17, p18, p19 |

F-25.3 is a defect of the reflection in the fork (a candidate issue for the fork, not filed). It does not block the design: `Sql.insert_new` reflects `{ id : k, ..new }` (closed, correct) and drops `id` (p24, `outer_row`).

## 3. API shape

### 3.1 The insert functions

| Function | Type (with `D = Sql.Db(d, c)` and `where [d.Sql.Dialect]` as today) |
| --- | --- |
| `Sql.insert` | `Sql.Table(D, row), Code.Binds(Code(row), Bind.Format) -> Sql.Insert(D, row)` |
| `Sql.insert_many` | `Sql.Table(D, row), Code.Binds(Code(List(row)), Bind.Format) -> Sql.Insert(D, row)` |
| `Sql.insert_from` | `Sql.Table(db, row), Sql.Selected(db, row) -> Sql.Insert(db, row)` |
| `Sql.insert_new` (new) | `Sql.Table(D, { id : k, ..new }), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(D, { id : k, ..new })` |
| `Sql.insert_many_new` (new) | `Sql.Table(D, { id : k, ..new }), Code.Binds(Code(List(new)), Bind.Format) -> Sql.Insert(D, { id : k, ..new })` |
| `Sql.insert_from_new` (new) | `Sql.Table(db, { id : k, ..new }), Sql.Selected(db, new) -> Sql.Insert(db, { id : k, ..new })` |
| `Sql.Into(db, row, new)` (new type) | An insert target: the table and an insert type. Methods `insert`, `insert_many`, `insert_from`, with the types of the three rows above and `new` in place of the row |
| `Table.without` (new) | `Sql.Table(db, row), (row -> new) -> Sql.Into(db, row, new)`. The lambda is never called; only its type is used |
| `Table.into` (new) | `Sql.Table(db, row) -> Sql.Into(db, row, new)`. `new` comes from the annotation of the constant |
| `Def.insert_type` (new) | `Sql.Def(db, row), Sql.Into(db, row, new) -> Sql.Def(db, row)`. Optional. `done()` runs rules 1 to 4 of 05 §4.2 on that insert type |

Rules of the insert functions:

| Rule | Detail |
| --- | --- |
| Columns of a literal row | `Sql.insert_new` takes the columns from the reflected row less `id` (F-25.3), not from a proxy of `new`. `Into` takes them from its `new` (F-25.5, F-25.7 show that reflection is correct) |
| `?:` fields | A `?:` field (a nullable column) may be left out. It gets the column's default (`DEFAULT`, or the column left out on SQLite), as today |
| `insert_new` on a table with no `id` | A type error at the call (p06, p28). Composite-key tables and tables with no generated key use the full-row `Sql.insert` (p07, `lines`) |
| `insert` with the key | Allowed, as today with `id ?:` in an insert type: the canonical identity is `GENERATED BY DEFAULT AS IDENTITY` (`src/Dialect.roc`, `Identity`), which takes a given value. On PostgreSQL a given key does not move the sequence, so the guide says to use `insert_new` for new rows |
| The result | `Sql.Insert(db, row)`, as today. So `on_conflict`, `on_conflict_ignore`, `on_duplicate_key`, `returning`, `returning_one` and `ready` do not change |
| Upserts | `on_conflict(\|r\| key, \|old, new\| patch)` keeps `row` for both sides. For `insert_new`, `new.id` in the patch is the key that the database made for the proposed row (`excluded.id`) |
| The generated key | `Sql.insert_new(orders, x).returning_one(\|o\| o.id)` gives `Sql.Prepared(Pg, I64)` (p20: `RETURNING "id" AS "value"`). No new function: one way to do each thing (05 §2.3) |

Example of the three kinds of table:

```roc
Order : { id : I64, customer : I64, qty : I64, note ?: Str }
orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

add : I64, I64 -> Sql.Prepared(Pg, I64)
add = |c, q| Sql.insert_new(orders, { customer: c, qty: q }).returning_one(|o| o.id).ready()

## A key with another name: a target with no second type.
Shipment : { shipment_id : I64, order : I64, sent_at : Sql.Timestamp }
shipments : Sql.Table(Pg, Shipment)
shipments = Sql.table("shipments")
shipment_new = shipments.without(|{ shipment_id: _, sent_at: _, ..r }| r)

ship : I64 -> Sql.Prepared(Pg, Sql.Written)
ship = |o| shipment_new.insert({ order: o }).ready()

## A composite key: the full row.
Line : { order : I64, line : I64, qty : I64 }
lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")
```

### 3.2 Every public signature that changes

| Place | Change |
| --- | --- |
| `src/Sql.roc`, type `Table` | `Table(db, row, new) ::` becomes `Table(db, row) ::`. Its methods `name`, `schema`, `clause`, `clause_with`, `order`, `order_nulls`, `dynamic`, `rows`, `define` drop `new` |
| `src/Sql.roc`, handles | `table : Str -> Sql.Table(db, row)`, `table_in : Str, Str -> Sql.Table(Sql.Db(d, { schemas : {}, ..c }), row)` |
| `src/Sql.roc`, reads | `from`, `with_cte`, `with_recursive`, `With.and_cte`, `With.then_from`, `join`, `left_join`, `right_join`, `full_join`, `cross_join` drop `new` (and `other_new`) |
| `src/Sql.roc`, writes | `insert`, `insert_many`, `insert_from` take the row (§3.1). `update`, `update_with`, `update_from`, `delete`, `delete_using` drop `new` and `other_new` |
| `src/Sql.roc`, new | `insert_new`, `insert_many_new`, `insert_from_new`, `Into` and its three methods, `Table.without`, `Table.into`, `Def.insert_type` |
| `src/Sql.roc`, schema | `Def(db, row, new)` and `SqlDef(db, row, new)` become `Def(db, row)`. The clauses `identity`, `primary_key`, `unique`, `unique_index`, `index`, `default`, `default_now`, `numeric`, `check`, `references` (and its `other_new`), `done` drop `new` |
| `src/Sql.roc`, other | `shape : Sql.Table(db, row) -> Dialect.TableShape`, `config_of : Sql.Table(Sql.Db(d, c), row) -> Sql.Config` |
| `src/Schema.roc` (internal) | `draft` drops the insert type; rules 1 to 4 run only for an insert type given by `Def.insert_type`. Rule 5 and the other checks do not change |
| `src/Dialect.roc` | None. It has no table handle type |
| `src/Migrate.roc`, snapshots, migration files | None. A snapshot and `Sql.Defined(db)` hold no insert type, so snapshot text and generated migrations do not change |
| `Sql.create`, `Sql.schema_text` | None. They take `List(Sql.Defined(db))` |
| `adapters/` | Drivers: none. `adapters/basic-cli/Import.roc` writes `Sql.Table(Db, Row)`, no `NewRow` for a table whose only made column is an identity named `id`, and for other tables an insert type, `x_new = x.into()` and `.insert_type(x_new)` (§4.4) |
| `external/` | `external/src` has no table handle type: no change. The plugin tests change their annotations (mechanical) |

## 4. Columns with values from the database

The problem: in `User : { id : I64, email : Str, name : Str, bio ?: Str, active : Bool, created_at : Sql.Timestamp }` (05 §3.1), `active` has a default and `created_at` has `default_now`. Today `NewUser : { email : Str, name : Str, bio ?: Str, active ?: Bool }` leaves them to the database. With `insert_new`, the row minus `id` asks for both. `?:` in the row means a nullable column, so it cannot also mean "has a default".

### 4.1 Options

| Option | How | Typed literals | Second type | Can leave a default out sometimes | Result |
| --- | --- | --- | --- | --- | --- |
| (a) Explicit insert type, opt-in | Roc has no alias arity overloading, so a third parameter of `Sql.Table` cannot be optional. The insert type goes in another type, `Sql.Into(db, row, new)`, made by `users.into()` with an annotation | Yes (p10) | Yes, for that table only | Yes, with `?:` | Kept, for the "sometimes" case |
| (b) Check at build from the reflected `Code.Ty` | `insert` takes any `new` and the translator compares it with the row's `Code.Ty` | No: a number literal is `Dec`, a misspelled field is no type error (p10) | No | Yes | Refused as the main path. The handle has no definition, so the translator cannot see defaults at an insert; rule 3 (a left-out NOT NULL column has a default) would become a run-time error |
| (c1) Remover lambda | `users.without(\|{ id: _, created_at: _, ..r }\| r)` | Yes (p07) | No | No: a removed column is never given through that target | Recommended for columns that the database always makes |
| (c2) Fixed-name signatures | `{ active ?: a, ..new }` in a signature (p12) | Yes | No | Yes, for the names in the signature only | Refused: it works for fixed names only |
| (c3) Wrapper type on the field | `active : Sql.Defaulted(Bool)` | Yes | No | Yes | Refused: every read of the column changes type (`u.active and ..` fails), and a signature cannot take out a field by its type (p11) |
| (c4) A marker value `Sql.default()` in the literal | A function of any type whose body is `crash`, rendered as `DEFAULT` | Yes | No | Yes | Refused (not prototyped): a captured record, made when the program runs, cannot hold it; its evaluation crashes |
| (c5) Give the value | The insert gives `active: Bool.True`; the default stays for other writers | Yes | No | No | The default with `insert_new`: honest and needs nothing |

### 4.2 Recommendation

| Column | Use |
| --- | --- |
| A column that the database always makes (`created_at` with `default_now`, a stored generated column, an identity with another name) | `table.without(\|{ id: _, created_at: _, ..r }\| r)`. No second type |
| A NOT NULL column with a default that inserts give most of the time | `insert_new` and give the value |
| A column with a default that inserts leave out only sometimes | `Sql.Into` with an explicit insert type (`?:` on that column), and `.insert_type(target)` in the definition |

The users table of 05 §3.1 becomes:

```roc
User : { id : I64, email : Str, name : Str, bio ?: Str, active : Bool, created_at : Sql.Timestamp }
users : Sql.Table(Pg, User)
users = Sql.table("users")

## The database makes id and created_at; active is given.
user_new = users.without(|{ id: _, created_at: _, ..r }| r)

users_def =
	users.define()
		.identity(|u| u.id)
		.default(|u| u.active, Bool.True)
		.default_now(|u| u.created_at)
		.insert_type(user_new)
		.done()
```

### 4.3 What the definition checks

| Check (05 §4.2) | Today | After |
| --- | --- | --- |
| 1. Each field of `new` is a column with the same type | `done()`, always | By construction for `insert_new` and `without`. For `into()`, when `Table.into` runs (a top-level constant, so a crash stops the build) |
| 2. A required field of `new` is not the identity | `done()` | By construction for `insert_new` (`id` is out). For a target, at `done()` when `insert_type` gives it |
| 3. A left-out column is nullable, the identity, or has a default | `done()` | At `done()` for each target that `insert_type` gives. For `insert_new` of a table with no definition clause: not checked; an `id` with no identity fails when the statement runs (NOT NULL) |
| 4. A `?:` field of `new` is nullable, the identity, or has a default | `done()` | As check 3 |

### 4.4 The import tool

`tools/migrate.roc import` writes today a row type and an insert type per table (`docs/guide/migrations.md`). After the change it writes the row type and `Sql.Table(Db, Row)`. Only for a table with a made column other than an identity named `id` does it also write an insert type (`?:` for each made column), the target `x_new = x.into()` and `.insert_type(x_new)`. The import stays lossless.

## 5. Key names other than `id`

Should the key have another name? Yes. Catalogs that `import` reads use `order_id`, `user_id` and natural keys such as `sku`. A natural key is not generated, so its table uses the full-row `insert`. The question is a generated key with another name.

| Candidate | Result on dcc7c46 | Prototype |
| --- | --- | --- |
| A key-name type parameter: `Sql.Table(db, row, key)` with "row = key plus rest" | Not expressible: a record type has one extension (`{ ..key, ..new }` is a parse error), and the closed extension of an alias is a parse error (already known) | p13 |
| A nominal key type on the field, `order_id : Sql.Key(I64)`, taken out by its type | Not expressible: a structural record type field needs a name. Also every comparison with a plain `I64` column (a foreign key) would fail | p11 |
| A per-table remover lambda, `\|{ order_id: _, ..r }\| r` | Works, in every call form, with more than one field, with correct reflection; the translator finds the key columns as the row's fields less `new`'s (p07 prints `key: order_id`) | p07, p08, p09, p14, p27 |
| A per-table accessor lambda, `\|o\| o.order_id` | Its type is `{ order_id : a, ..r } -> a`: the rest `r` does not appear in the result, so no signature can bind `new` to it. Use the remover, which returns `r` | (follows from p07) |
| A fixed set of methods (`insert_new` for `id` only, or more names) | Works for the names in the signature (F-25.1, F-25.10). Other names need the remover | p01, p12 |
| A column name map (Roc `id`, SQL `order_id`) | Not prototyped. Refused: every translation and every DDL would map names, and the SQL would differ from the Roc ("honest SQL", 05 §2.3) | none |

Recommendation: `insert_new` for `id` (the common case, and the surrealdb shape), and `table.without(remover)` for every other name. Put the remover in a top-level constant, not at the call: at the call, a literal that leaves out a `?:` field is a type error (F-25.6).

Hard constraints:

| Constraint | Met by |
| --- | --- |
| Composite primary keys with no `id` are not changed | They use `Sql.insert(t, row)`; `insert_new` on them is a type error (p06, p28) |
| Tables with no generated key keep a plain full-row insert | `Sql.insert` takes the row (p01, p02, p07) |

## 6. Error messages

Today's texts are from the stand-in of today's shape (`Table3(db, row, new)`, p21 to p23); the new texts are from p03 to p09, p16, p28, p29. The checker gives the same kind of error in both.

| Mistake | Today (0.0.3) | After |
| --- | --- | --- |
| Missing field | `insert3 needs the second argument to be: NewOrder`, `Hint: This record is missing these fields: - note - qty` | `insert_new_fn needs the second argument to be: { customer: I64, note ?: Str, qty: I64 }`, the same hint (p29) |
| Misspelled field | `NewOrder`, `Hint: Maybe qtty should be qty?` | The record spelled out, the same hint (p04) |
| The key given | `NewOrder`, no hint | The record spelled out, no hint (p05). The record shows that `id` is not in it |
| `insert_new` on a table with no `id` | (no such call) | `needs the first argument to be: Table(Pg, { id: _k, .._new })`, `Hint: This record is missing the field: id` (p28) |
| The remover names a missing key | (no such call) | A type error at the lambda: its type shows `orderid: _field` beside `order_id` (p09). No "maybe" hint |
| A target's misspelled field | (no such call) | As today: `needs the first argument to be: NewUser`, `Hint: Maybe emial should be email?` (p16) |

Notes:

| Note | Detail |
| --- | --- |
| The `?:` field in "missing" hints | The checker lists a `?:` field (`note`) as missing, today and after. It is a quirk of the checker, not of this design |
| The name of the type | After the change, the expected type is the record, not the alias `NewOrder`. It is longer but shows every field |
| Argument number | A method call counts the receiver out ("first argument" in p03); `Sql.insert_new(t, x)` says "second argument" (p29) |
| must-not-compile cases | `write_insert_missing_field` keeps its fragments. `schema_identity_in_new`, `schema_new_not_in_row` and `schema_new_type` move to `insert_type` (same texts, new names). New cases: `insert_new` on a composite key, a remover with a missing key, a target with a misspelled field |

## 7. Cost

### 7.1 Build time and binary size

| Item | Expectation | Gate |
| --- | --- | --- |
| Type check | One record unification per `insert_new` call. The prototypes check in 7 to 30 ms each | The budget programs (`scripts/build_budget.sh`, 05 §14.3) use `Sql.Table(Pg, User, User)`: only their annotations change |
| Code of an insert | The same as today: `Code.ty_of` runs while the compiler runs, and `Sql.Insert(db, row)` does not change | `scripts/budget_pair.sh bytes` (03 R175: `.text + .rodata + .data.rel.ro`) within 0.5 % of main, as R491 |
| Schema checks | Rules 1 to 4 run only for an `insert_type`. A definition is a top-level constant, so the checks run in the compiler | The same `bytes` row for the shop example, which holds `verify!` only in its tool (R499) |

Not measured: the change is not built. The gates above are the exit test of the package that builds it.

### 7.2 Migration work

| Item | Count in this repository (grep, `*.roc`) |
| --- | --- |
| `Sql.Table(..)` annotations with three parameters | 571: 274 with the row as the insert type (drop the third parameter), 297 with a separate insert type |
| `Sql.insert`, `insert_many`, `insert_from` calls | 189, of which 20 in `docs/guide/snippets/` and `examples/` |

| A user's change for 0.0.4 | Found by |
| --- | --- |
| `Sql.Table(Pg, User, User)` becomes `Sql.Table(Pg, User)` | The compiler (wrong number of type arguments) |
| `Sql.Table(Pg, Order, NewOrder)` becomes `Sql.Table(Pg, Order)`; inserts without `id` use `Sql.insert_new` | The compiler: `Sql.insert` now asks for the whole row, so each old call is a type error at its line |
| An insert type with `?:` on a defaulted column | Use `without` or `into()` (§4.2) |
| `Def(db, row, new)` in a user's annotation | Becomes `Def(db, row)` |
| A user's generated `db/Schema.roc` | Run `import` again, or edit as above |

No change of behaviour is silent: each old form is a type error at its line. The release notes list R501 to R510.

## 8. Decision table

| Option | One row type | Typed literals | Key names other than `id` | Defaults left out sometimes | Composite keys unchanged | Size of the break | Risk |
| --- | --- | --- | --- | --- | --- | --- | --- |
| O1. Keep 0.0.3 | No | Yes | Yes (any insert type) | Yes | Yes | None | None |
| O2. No library change: the fallback `OrderOf(k)` in the guide | Shared columns once, two aliases | Yes | Yes | Yes | Yes | None | None; the user writes a parameterized alias per table |
| O3. `Sql.Table(db, row)` and `insert_new` only | Yes | Yes | No | No | Yes | All annotations | F-25.3 (handled) |
| O4. O3 plus `Sql.Into` (`without`, `into`) and `insert_type` | Yes; a second type only where a default is left out sometimes | Yes | Yes (remover) | Yes (`into`) | Yes | All annotations | F-25.3 (handled) |
| O5. `Sql.Table(db, row)` and an insert type that nothing ties (check at build) | Yes | No (`Dec`, misspellings pass, p10) | Yes | Yes | Yes | All annotations | Rule 3 becomes a run-time error |
| O6. A key wrapper type on the field | Yes | Yes | Not expressible (p11) | No | Yes | All annotations and every read of a key | Not buildable |

Recommendation: O4. O2 stays in the guide as the pattern for a user who wants one named insert type for many tables.

## 9. Proposed decisions

| # | Question | Decision | Reason |
| --- | --- | --- | --- |
| R501 | One row type per table? | Yes: `Sql.Table(db, row)`, release 0.0.4, a break of 0.0.3 | The shared columns are written once (§1). Each old form is a type error at its line (§7.2) |
| R502 | The insert of a row with a generated key `id` | `Sql.insert_new`, `insert_many_new`, `insert_from_new`, typed by rule B | F-25.1, F-25.2; the surrealdb shape |
| R503 | The columns of a literal row of `insert_new` | The reflected row less `id`, not a proxy of `new` | F-25.3, F-25.4 |
| R504 | The full-row insert | `Sql.insert`, `insert_many`, `insert_from` take the row; composite keys and tables with no generated key use them | §5, hard constraints |
| R505 | Keys with other names, and columns that the database always makes | `Table.without(remover) -> Sql.Into(db, row, new)`, in a top-level constant | F-25.5, F-25.6; §5 table |
| R506 | Defaults that an insert leaves out only sometimes | `Table.into()` with an explicit insert type in the annotation; `?:` there means "may be left to the default" | §4.1 (a); Roc has no alias arity overloading |
| R507 | The checks of 05 §4.2 rules 1 to 4 | Run for a target given by `Def.insert_type`; rule 1 also in `Table.into` | §4.3 |
| R508 | The generated key in the result | No new function: `returning_one(\|r\| r.id)` | p20; 05 §2.3 |
| R509 | The import tool | Writes an insert type and a target only for tables with made columns other than an identity `id` | §4.4 |
| R510 | F-25.3 | A finding for the fork, with p25 as the reproduction. Filing it is the user's decision | It does not block R503 |

## 10. Open questions for the user

| # | Question | Default if no answer |
| --- | --- | --- |
| Q-25.1 | Is it acceptable that `insert_new` asks for a NOT NULL column that has a default (`active`), with `without` or `into()` for the other cases? | Yes |
| Q-25.2 | The names: `insert_new` (as surrealdb), `Sql.Into`, `without`, `into`, `insert_type` | As written |
| Q-25.3 | `insert_new` and `without(\|{ id: _, ..r }\| r).insert(..)` are two ways to do one thing (05 §2.3). Keep both? | Keep both: `insert_new` is the common case |
| Q-25.4 | Keep `insert_from_new` and `insert_many_new`, or only the methods of `Into`? | Keep them, for symmetry with `insert_new` |
| Q-25.5 | File F-25.3 in the fork (reify branch)? | Not filed; R503 does not need a fix |

### 10.1 Answers of the user (2026-12-06)

| # | Answer |
| --- | --- |
| Q-25.1 | Yes |
| Q-25.2 | Yes: the names as written |
| Q-25.3 | Keep `insert_new` only as the shortcut for the key `id`. `without` stays because it does more: a key with another name, and columns that the database always fills (`created_at`). The guide shows `insert_new` for `id` and `without` for the other cases |
| Q-25.4 | Drop `insert_many_new` and `insert_from_new`: use the methods of `Into` (`t.without(..)`) for many rows and for an insert from a query |
| Q-25.5 | File F-25.3 in the fork with a minimal repro. The library works around it (R503) when the workaround changes no user-facing type or API |

## 11. Prototypes

`docs/design/25-prototypes/gen.py` writes `p02` to `p30` from one prelude (a stand-in `Table(db, row)` with the candidate functions). `run_all.sh` runs `roc check` on each and runs the ones that pass, each step with a limit of 120 s; run it in one capped job. `p01` and `p20` are written by hand; `p20` imports the package through `src/internal.roc` and runs in a heavy job.

| File | Kind | Result |
| --- | --- | --- |
| p01_row_minus_id | positive | Builds; prints `customer, note?, qty` |
| p02_insert_new_basics | positive | Builds; literals `I64`; named type, `ItemOf({})`, generic helper |
| p03_missing_field, p04_extra_field, p05_key_given, p06_no_id_column | negative | Type errors (§6) |
| p07_remover | positive | Builds; `key: order_id`; two fields out; composite key with `insert` |
| p08_remover_missing, p09_remover_misspelled_key, p14_remover_extra | negative | Type errors |
| p10_into_and_free | positive | `into` typed; the free type shows `Dec` and accepts `emial` |
| p11_key_by_type | negative | "unnamed field not allowed in structural record" |
| p12_optional_back | positive | Builds |
| p13_key_param | negative | Parse error |
| p15_remover_at_call_optional | negative | F-25.6 |
| p16_into_errors | negative | Type error with the "maybe" hint |
| p17_many_and_from, p18_many_today | negative | The list error, the same in both shapes |
| p19_many_one_shape | positive | Builds (and shows F-25.3 in the function form) |
| p20_with_package | positive, package | The four PostgreSQL texts of F-25.4 |
| p21_today_missing, p22_today_misspelled, p23_today_key_given | negative | Today's texts (§6) |
| p24_nested_reflection, p25_reflection_method_or_function, p26_reflection_function_only | positive | F-25.3 |
| p27_remover_reflection_forms | positive | Correct reflection in all forms |
| p28_no_id_function_form, p29_missing_function_form | negative | Type errors (§6) |
| p30_value_of_new | positive | The value of `new` is correct; only the reflection is wrong |

## 12. Implementation findings

Built on the pin `nightly-reify-2026-11-30-dcc7c46`, on main at `476b721`. The API is that of §3.1 with the answers of §10.1: `Sql.insert_new` is the only `*_new` function; many rows and a query with no key go through a target (03 R502).

### 12.1 What was built

| Item | Where |
| --- | --- |
| `Sql.Table(db, row)`, `Sql.Def(db, row)` | `src/Sql.roc`: the third parameter is gone from every signature of §3.2 (64 places in `Sql`, 8 table annotations in the dialects' expects) |
| `Sql.insert`, `insert_many`, `insert_from` | Take the row; `insert_from`'s query result is the row type. The body of `insert_from` is shared with the target's (`inserted_from`) |
| `Sql.insert_new` | `Sql.Table(D, { id : k, ..new }), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(D, { id : k, ..new })`. Its columns are `without_field(ty_of(Proxy({ id : k, ..new })), "id")` (R503) |
| `Sql.Into(db, row, new)` | An alias of `SqlInto`, declared outside `Sql` as `SqlDef` is: its methods `insert`, `insert_many` and `insert_from` have the names of items of `Sql`, which a type inside `Sql` cannot have (09 F-2.6). It holds the schema and the name only |
| `Table.without(remover)`, `Table.into()` | `into()` checks rule 1 of 05 §4.2 in `into_target`, a function of its own (F-25.13) |
| `Def.insert_type(target)` | Appends the target's reflected insert type to `Schema.Draft.inserts`; `Schema.table` runs rules 1 to 4 for each (`Schema.insert_fields` is rule 1, shared with `into()`) |
| The import tool | `adapters/basic-cli/Import.roc`, R509; the five golden modules of `tests/import/` follow |

### 12.2 Findings

| # | Finding |
| --- | --- |
| F-25.12 | The workaround R503 works in every form the repository uses: a literal of `Sql.insert_new` writes no `id` column (`INSERT INTO "orders" AS "t1" ("customer", "note", "qty") VALUES (1, DEFAULT, 2)`, the case of F-25.4), and a captured record, a named type (`NewProduct`) and `returning_one(\|o\| o.id)` give the texts of 0.0.3. No user-facing type changes, so the user's condition of Q-25.5 holds |
| F-25.13 | A `match` on `Schema.insert_fields(ty_of(..), ty_of(..))` in the body of `into` is a warning, "unconditional condition" (the reflected types are known while the compiler runs), and `roc check` of the package then fails. The same check in a function that takes the two types as arguments (`into_target`) gives none |
| F-25.14 | A type error after `insert_new` names the row as a structural record, not its alias: `Sql.Insert(.., { id: I64, name: Str })` in place of `Sql.Insert(.., Person)` (`no_on_conflict`), because the result type is `Sql.Insert(D, { id : k, ..new })`. Only the text of such errors changes |
| F-25.15 | Each 0.0.3 form is a type error at its line (§7.2): `Sql.Table(Pg, Order, NewOrder)` gives `The type Sql.Table expects 2 arguments, but got 3 instead.`, the same for `Sql.Def`, and a 0.0.3 `Sql.insert(orders, { customer: 1, qty: 2 })` gives `This record is missing these fields:` with `- id`. The import tests showed the same on their first check, before their migration: `Sql.insert(LiteSchema.people, ..)` against `LiteSchema.People` |
| F-25.16 | The texts of §6 hold on the package: missing field, misspelled field (`Maybe qtty should be qty?`), the key given and an extra field (the record that `insert_new` takes, spelled out), `insert_new` on a table with no `id` (`This record is missing the field: id`), a remover that names a missing key (`order_id: _field` beside the row's fields) and a target's misspelled field |
| F-25.17 | Without `insert_type`, a definition runs no insert check. Five must-not-compile cases checked rules 1 to 4 through the third type parameter; they now give a target to `insert_type` (`insert_type_identity`, `schema_missing_column`, `schema_optional_not_null`) or fail in `into()` (`insert_type_not_in_row`, `insert_type_field_type`, with the message `Sql.Table.into: the table `items`: ..`). The tests' definitions of tables that kept their 0.0.3 insert type through `into()` give it to `insert_type`, so `done()` checks what it checked in 0.0.3 |
| F-25.18 | A single-field record shorthand as an argument, `shipment_new.insert({ order })`, is read as a block whose value is `order`; the guide writes `{ order: order }`. Not new; met while writing the guide |
| F-25.19 | The import tool: of the twelve tables of the five golden modules, the eight with a default get an insert type and a target; the four with none (a composite key, or nullable columns only) get the row type alone. The imports on PostgreSQL, SQLite and the three relay engines find the module equal to the golden file and `verify!` finds no drift |

### 12.3 Migration in the repository

| Item | Count |
| --- | --- |
| Files changed against `476b721` (all kinds) | 421 |
| `Sql.Table(..)` annotations with three parameters | 663 rewritten outside `src/` (a script that drops the third argument), 72 in `src/` |
| Calls rewritten | `Sql.insert` to `Sql.insert_new` where the insert type was the row less `id`; `insert_many` and `insert_from` of such tables, and every insert of a table whose insert type was another record, through a target: 26 `without(..)` and 43 `into()` (tests, examples, the guide, the import goldens) |
| Insert types removed | 95 `New..` aliases that nothing used any more |
| New must-not-compile cases (with controls) | 13: `insert_new_missing_field`, `insert_new_extra_field`, `insert_new_misspelled_field`, `insert_new_key_given`, `insert_new_no_id`, `remover_missing_key`, `into_misspelled_field`, `old_table_three_args`, `old_def_three_args`, `old_insert_without_key`, and the three renamed `insert_type_*` cases; 304 cases in all pass |
| Examples | `shop` uses `insert_new` for its three tables (its `New..` types stay as the request bodies); `tasks` uses `insert_new` for projects and an `into()` target with `insert_type` for tasks (`done ?:` and `priority ?:` have defaults); `examples/main.roc` a `without` target for `insert_many` |

### 12.4 Gates

| Gate | Result |
| --- | --- |
| `scripts/all_tests.sh` | Every part passes: core, apps, mnc (304 cases), drivers (with external: 17 cases), e2e, e2e-server, e2e-uniques, e2e-dialects, docs-snippets, docs-snapshot, docs-migrate-tool |
| Engine suites | PostgreSQL 15 (data, the e2e parts cli, server, http, race, numeric, arrays, rows, import, the examples, the wire driver), pgvector, SQLite 3.37.2 and the system SQLite (data, e2e, the examples), DuckDB 2.0.1 (smoke, differential, schema and writes, e2e), MySQL 8.4 and SQL Server 2022 (smoke, differential, schema, writes, e2e), the bundle parts (external and wire, cli, cli-pg, server examples docs): all pass, each in one job of at most 600 s; no job reached its cap |
| Build budget (05 §14.3) | Within the limits: static_speed 9.3 s, dynamic_speed 32.1 s, dynamic_dev 7.0 s, runtime_one 8.5 s (load 2 to 3) |
| `budget_pair.sh bytes` against main (R491) | `.text + .rodata + .data.rel.ro`: static_speed 0, dynamic_speed -224 (`.data.rel.ro`), runtime_one 0; dynamic_dev's `.text.roc` and `.data.roc` equal (file +2,432 bytes, 0.02 %). Within 0.5 % |

