# Control of tests/must-not-compile/insert_new_key_of_another_row.roc: the full-row `Sql.insert`, which takes the key.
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

profiles : Sql.Table(Pg, Profile)
profiles = Sql.table("profiles")

add : Sql.Prepared(Pg, Sql.Written)
add = Sql.insert(profiles, { id: Sql.Key.of(1), bio: "hi" }).ready()

main! = |_args| Ok({})
