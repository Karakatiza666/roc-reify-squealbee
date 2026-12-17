# Writes

A table has one row type: its columns, the key too. `Sql.insert` takes that whole row; `Sql.insert_new` takes it less its key `id`, which the database makes. The key's type says so: `Sql.Key(User)` ([typed keys](keys.md)). A row with a plain `id : I64` inserts through a target of `without` ([below](#keys-and-columns-that-the-database-makes)).

<!-- snippet: guide/snippets/writes.roc#table -->
```roc
## One row type per table: the columns, the key `id` too. `Sql.Key(User)` is a
## key that the database makes ([keys](keys.md)).
User := { id : Sql.Key(User), email : Str, name : Str, bio ?: Str }.{
	parser_for : _
}

users : Sql.Table(Pg, User)
users = Sql.table("users")

## A user before the database makes its `id`: the row less `id`. Naming it is
## optional; `Sql.insert_new` takes any record of that type.
NewUser : { email : Str, name : Str, bio ?: Str }

```

<!-- snippet: guide/snippets/writes.roc#writes -->
```roc
## One row; the database makes its `id`, and a `?:` field that is absent gets
## the column's default.
add : NewUser -> Sql.Prepared(Pg, Sql.Written)
add = |u| Sql.insert_new(users, u).ready()

## Many rows with no `id`, in statements of one transaction when they are
## many: through a target whose insert type is the row less `id`.
user_new = users.without(|{ id: _, ..r }| r)

add_all : List(NewUser) -> Sql.Prepared(Pg, Sql.Written)
add_all = |list| user_new.insert_many(list).ready()

## Insert, or change the name of the row that has the same email.
upsert : NewUser -> Sql.Prepared(Pg, Sql.Written)
upsert = |u| Sql.insert_new(users, u).on_conflict(|r| r.email, |old, new| { ..old, name: new.name }).ready()

## Only the changed fields are written.
rename : Sql.Key(User), Str -> Sql.Prepared(Pg, Sql.Written)
rename = |id, name| Sql.update(users, |u| u.id == id, |u| { ..u, name: name }).ready()

## `returning` needs the capability `returning` (PostgreSQL has it).
remove : Str -> Sql.Prepared(Pg, List(Sql.Key(User)))
remove = |email| Sql.delete(users, |u| u.email == email).returning(|u| u.id).ready()

```

| Call | SQL |
| --- | --- |
| `Sql.insert(table, row)`, `Sql.insert_many(table, rows)` | `INSERT` of whole rows, the key too: for a table with no generated key and for a composite key. An absent `?:` field is left to the database |
| `Sql.insert_new(table, row)` | `INSERT` of the row less its key `id`, which the database makes. A table whose `id` is not a `Sql.Key(Row)` (a key that the app gives, a plain `I64`), or with no field `id`, is a type error here |
| `Sql.insert_from(table, query)` | `INSERT .. SELECT`; the query's result is the row type |
| `target.insert(row)`, `target.insert_many(rows)`, `target.insert_from(query)` | The same, with the insert type of a target (`Sql.Into`, below): many rows with no key, a key with another name, columns that the database fills |
| `.on_conflict(\|r\| key, \|old, new\| patch)`, `.on_conflict_ignore(\|r\| key)` | `ON CONFLICT .. DO UPDATE`, `DO NOTHING`, on a database type with the capability `on_conflict` (PostgreSQL, SQLite, DuckDB and SQL Server have it; MySQL has `on_duplicate_key`, [MySQL](mysql.md)). `new` is the row that the insert wanted to write (`excluded`). Two rows with one key fail, as on PostgreSQL: one statement fails on the engine (on SQLite with `integer overflow`); captured rows on SQLite and DuckDB, and captured rows sent as more than one statement, get `Err(Db(Unsupported(..)))` before anything is sent ([Errors](errors.md)) |
| `Sql.update(table, \|r\| test, \|r\| { ..r, field: value })` | `UPDATE`; only the changed fields |
| `Sql.update_from(table, other, \|r, o\| test, \|r, o\| patch)` | `UPDATE .. FROM` |
| `Sql.delete(table, \|r\| test)`, `Sql.delete_using(table, other, \|r, o\| test)` | `DELETE` |
| `.returning(\|r\| ..)` | `RETURNING`, on a database type with the capability `returning`. The result is the list of values. The rows of an insert or upsert of given rows (`insert`, `insert_many`) come back in input order on every engine. The rows of `insert_from` come from a query, so they have no order on any engine: sort them in Roc, or return a key |

`ready()` gives `Sql.Prepared(db, Sql.Written)` (`{ affected }`), or the list of `returning` values.

## One row in, one value out: `returning_one`

`Sql.insert_new(table, row).returning_one(|r| ..)` is `RETURNING` for an insert of one row: `ready()` gives the value itself, not a list of one. For the new key alone, `returning_key()` does the same on every dialect ([below](#the-new-key-on-every-dialect-returning_key)).

<!-- snippet: guide/snippets/writes.roc#returning_one -->
```roc
## One row in, its generated key out: `Sql.Prepared(Pg, Sql.Key(User))`, with
## no list.
create : NewUser -> Sql.Prepared(Pg, Sql.Key(User))
create = |u| Sql.insert_new(users, u).returning_one(|r| r.id).ready()

```

It needs the capability `returning`, as `returning` does. The build stops at the lambda when the insert can write another number of rows than one: `insert_many` of a list the program has when it runs, `insert_from`, and `on_conflict_ignore`, which writes no row on a conflict ([errors](errors.md)). An upsert with `on_conflict` writes one row either way, so `returning_one` is allowed there. For an `update` or a `delete`, which can change any number of rows, use `returning(..).ready()`.

## The new key on every dialect: `returning_key`

`Sql.insert_new(table, row).returning_key()` gives the key that the database made for the row, typed (a `Sql.Key(User)`), on every dialect and with no capability. `returning_one(|r| r.id)` needs the capability `returning`, which MySQL does not have.

<!-- snippet: guide/snippets/writes.roc#returning_key -->
```roc
## The key of a new row, on any dialect. On PostgreSQL the statement is
## `INSERT .. RETURNING "id"`, on SQL Server `OUTPUT INSERTED."id"`.
add_key : NewUser -> Sql.Prepared(Pg, Sql.Key(User))
add_key = |u| Sql.insert_new(users, u).returning_key().ready()

## On MySQL the same call is two steps of one statement: the `INSERT`, then
## `SELECT LAST_INSERT_ID()` on the same session.
my_users : Sql.Table(My, User)
my_users = Sql.table("users")

add_key_my : NewUser -> Sql.Prepared(My, Sql.Key(User))
add_key_my = |u| Sql.insert_new(my_users, u).returning_key().ready()

```

On MySQL the build stops, at the definition, for an insert that `LAST_INSERT_ID()` cannot answer for: an insert that gives its own `id` (a given key does not set it; use `insert_new`), an upsert with `on_duplicate_key` (the key of a row that it updates is not the session's), and a key that is not stored as an integer. On every dialect it stops for an insert of other than one row (`insert_many` of a list, `insert_from`, `on_conflict_ignore`), as `returning_one` does ([errors](errors.md)). The two MySQL steps are not one transaction: run the statement inside `conn.transaction!` or `.atomic()` when the insert and the read must stand or fall together.

## Keys and columns that the database makes

`Sql.insert_new` is for the common case, a generated key `id : Sql.Key(Row)`. For other cases an insert target, `Sql.Into(db, row, new)`, gives the inserts another record type, `new`; its methods `insert`, `insert_many` and `insert_from` are those of `Sql.insert`, `insert_many` and `insert_from`.

<!-- snippet: guide/snippets/writes.roc#targets -->
```roc
## A key with another name, and a column the database always fills: a target
## whose insert type is the row less what the remover lambda takes out.
Shipment : { shipment_id : I64, order : I64, sent_at : Sql.Timestamp }

shipments : Sql.Table(Pg, Shipment)
shipments = Sql.table("shipments")

shipment_new = shipments.without(|{ shipment_id: _, sent_at: _, ..r }| r)

ship : I64 -> Sql.Prepared(Pg, Sql.Written)
ship = |order| shipment_new.insert({ order: order }).ready()

## A column with a default that an insert leaves out only sometimes: an
## explicit insert type, with `?:` on that column.
Member : { id : I64, name : Str, active : Bool }

members : Sql.Table(Pg, Member)
members = Sql.table("members")

member_new : Sql.Into(Pg, Member, { name : Str, active ?: Bool })
member_new = members.into()

join : Str -> Sql.Prepared(Pg, Sql.Written)
join = |name| member_new.insert({ name: name }).ready()

## The definition checks the insert type against the row: `active` may be
## left out because it has a default.
members_def : Sql.Defined(Pg)
members_def = members.define().identity(|m| m.id).default(|m| m.active, Bool.True).insert_type(member_new).done()

```

| Target | Insert type | Use |
| --- | --- | --- |
| `table.without(\|{ id: _, ..r }\| r)` | The row less the fields that the remover lambda takes out | Many rows with no key, a plain key `id : I64`, a key with another name (`order_id`), a column that the database always fills (`created_at` with `default_now`) |
| `table.into()`, annotated `Sql.Into(Pg, Row, { .. })` | The record of the annotation; `?:` on a column means an insert may leave it to its default | A NOT NULL column with a default that inserts leave out only sometimes |

Put a target in a top-level constant. A remover lambda written at the call fixes the insert type from the record literal first, so a literal that leaves out a `?:` field is a type error there. Each field of an `into()` insert type must be a column of the row with the same type, or the build stops at the target. `.insert_type(target)` in the table's definition checks the rest when `done()` runs: a required field is not the identity, and each column that the insert type leaves out, or makes `?:`, is nullable, the identity or has a default ([errors](errors.md)). A NOT NULL column with a default that inserts give most of the time needs no target: give the value with `insert_new`.

Rows known only at run time: on SQLite a column left out is left out of the statement, so rows of other shapes go in other statements. Rows above the dialect's parameter limit (and on SQL Server above 1,000 rows) are split into statements of one transaction.

Refused at the build: a patch that changes nothing, a conflict target that is not columns, a value with no SQL form, `Dec` on SQLite (see [errors](errors.md)).
