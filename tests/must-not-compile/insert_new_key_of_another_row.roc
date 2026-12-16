# Must not compile: `insert_new` on a row whose key `id` is a key of another row (`Sql.Key(User)` in `Profile`): the app gives that key here (27 R535).
# Control: tests/must-compile/insert_new_key_of_another_row.roc (the full-row `Sql.insert`, which takes the key).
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
add = Sql.insert_new(profiles, { bio: "hi" }).ready()

main! = |_args| Ok({})
