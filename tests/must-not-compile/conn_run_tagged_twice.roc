# Must not compile (03 R488, R495): code written for 0.0.1 that still tags
# the error of `conn.run!` itself. `conn.run!` gives `[Db(Sql.Error)]` since
# 0.0.2, so `.map_err(|e| Db(e))` makes `Db(Db(..))`. `Sql.Error` is a plain
# tag union (R495), so the leftover compiles while the error is only passed
# on or printed; it is a type error where the code reads the error as a
# `Sql.Error`, here `Sql.error_text(e)` (24 M6c).
# Control: tests/must-compile/conn_run_tagged_twice.roc.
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
added! = |conn, text| match conn.run!(add(text)).map_err(|e| Db(e)) {
	Ok(_) => "added"
	Err(Db(Server(Unique(_)))) => "taken"
	Err(Db(e)) => Sql.error_text(e)
}

main! = |_args| Ok({})

notes_new = notes.without(|{ id: _, ..r }| r)
