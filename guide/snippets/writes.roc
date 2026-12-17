# Writes. Run: roc guide/snippets/writes.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres
import sql.Mysql

Pg : Postgres.Db({})

My : Mysql.Db({})

# snippet: table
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

# snippet end: table

# snippet: writes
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

# snippet end: writes

# snippet: returning_one
## One row in, its generated key out: `Sql.Prepared(Pg, Sql.Key(User))`, with
## no list.
create : NewUser -> Sql.Prepared(Pg, Sql.Key(User))
create = |u| Sql.insert_new(users, u).returning_one(|r| r.id).ready()

# snippet end: returning_one

# snippet: returning_key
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

# snippet end: returning_key

# snippet: targets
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

# snippet end: targets

main! = |_args| {
	echo!(Str.inspect(add({ email: "a@example.com", name: "ann" }).to_sql()))
	echo!(Str.inspect(add_all([]).to_sql()))
	echo!(Str.inspect(upsert({ email: "a@example.com", name: "ann" }).to_sql()))
	echo!(Str.inspect(rename(Sql.Key.of(1), "bob").to_sql()))
	echo!(Str.inspect(remove("a@example.com").to_sql()))
	echo!(Str.inspect(create({ email: "a@example.com", name: "ann" }).to_sql()))
	echo!(Str.inspect(ship(1).to_sql()))
	echo!(Str.inspect(join("ann").to_sql()))
	echo!(Str.inspect(Sql.schema_text([members_def])))
	Ok({})
}
