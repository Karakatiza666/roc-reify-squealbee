# Control of tests/must-not-compile/key_generated_primary_key.roc: a key of another row (`Sql.Key(User)` in `Profile`) as the primary key, which references that row.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User := { id : Sql.Key(User), name : Str }.{
	parser_for : _
}

Profile := { id : Sql.Key(User), bio : Str }.{
	parser_for : _
}

users : Sql.Table(Pg, User)
users = Sql.table("users")

profiles : Sql.Table(Pg, Profile)
profiles = Sql.table("profiles")

schema : List(Sql.Defined(Pg))
schema = [
	users.define().identity(|u| u.id).done(),
	profiles.define().primary_key(|p| p.id).references(|p| p.id, users, |u| u.id, Cascade).done(),
]

main! = |_args| Ok({})
