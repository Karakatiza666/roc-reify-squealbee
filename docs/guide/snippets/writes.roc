# Writes. Run: roc docs/guide/snippets/writes.roc
app [] { sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, name : Str, bio ?: Str }

NewUser : { email : Str, name : Str, bio ?: Str }

users : Sql.Table(Pg, User, NewUser)
users = Sql.table("users")

# snippet: writes
## One row; a `?:` field that is absent gets the column's default.
add : NewUser -> Sql.Prepared(Pg, Sql.Written)
add = |u| Sql.insert(users, u).ready()

## Many rows, in statements of one transaction when they are many.
add_all : List(NewUser) -> Sql.Prepared(Pg, Sql.Written)
add_all = |list| Sql.insert_many(users, list).ready()

## Insert, or change the name of the row that has the same email.
upsert : NewUser -> Sql.Prepared(Pg, Sql.Written)
upsert = |u| Sql.insert(users, u).on_conflict(|r| r.email, |old, new| { ..old, name: new.name }).ready()

## Only the changed fields are written.
rename : I64, Str -> Sql.Prepared(Pg, Sql.Written)
rename = |id, name| Sql.update(users, |u| u.id == id, |u| { ..u, name: name }).ready()

## `returning` needs the capability `returning` (PostgreSQL has it).
remove : Str -> Sql.Prepared(Pg, List(I64))
remove = |email| Sql.delete(users, |u| u.email == email).returning(|u| u.id).ready()

# snippet end: writes

# snippet: returning_one
## One row in, its generated id out: `Sql.Prepared(Pg, I64)`, with no list.
create : NewUser -> Sql.Prepared(Pg, I64)
create = |u| Sql.insert(users, u).returning_one(|r| r.id).ready()

# snippet end: returning_one

main! = |_args| {
	echo!(Str.inspect(add({ email: "a@example.com", name: "ann" }).to_sql()))
	echo!(Str.inspect(add_all([]).to_sql()))
	echo!(Str.inspect(upsert({ email: "a@example.com", name: "ann" }).to_sql()))
	echo!(Str.inspect(rename(1, "bob").to_sql()))
	echo!(Str.inspect(remove("a@example.com").to_sql()))
	echo!(Str.inspect(create({ email: "a@example.com", name: "ann" }).to_sql()))
	Ok({})
}
