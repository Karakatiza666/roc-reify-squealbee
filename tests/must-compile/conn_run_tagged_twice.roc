# Control of tests/must-not-compile/conn_run_tagged_twice.roc (03 R488,
# R495): the same match on the error of `conn.run!` as it comes, tagged once,
# compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note)
notes = Sql.table("notes")

add : Str -> Sql.Prepared(Lite, Sql.Written)
add = |text| notes_new.insert({ body: text }).ready()

added! : Sql.Conn(Lite), Str => Str
added! = |conn, text| match conn.run!(add(text)) {
	Ok(_) => "added"
	Err(Db(Server(Unique(_)))) => "taken"
	Err(Db(e)) => Sql.error_text(e)
}

main! = |_args| Ok({})

notes_new = notes.without(|{ id: _, ..r }| r)
