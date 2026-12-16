# Must compile (03 R490): how code matches the tagged error of `conn.run!`.
# `Err(Db(Server(Unique(u))))` and `Err(Db(e))` are exhaustive over a
# result of `conn.run!`; `.map_err(|Db(e)| e)` passes it to a function that
# takes a bare `Sql.Error` (24 C2, C10). The expects check that the text of an
# error (`Sql.error_text`, 03 R496) is the text it had before the tag.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note)
notes = Sql.table("notes")

add : Str -> Sql.Prepared(Lite, Sql.Written)
add = |text| notes_new.insert({ body: text }).ready()

## A match on the result of `conn.run!`: these two arms are all it needs.
added! : Sql.Conn(Lite), Str => Str
added! = |conn, text| match conn.run!(add(text)) {
	Ok(w) => "added ${w.affected.to_str()}"
	Err(Db(Server(Unique({ constraint, .. })))) => "taken: ${constraint}"
	Err(Db(e)) => Sql.error_text(e)
}

## A function of the bare error, as an app's own `failed!` is.
answer : Try(a, Sql.Error) -> Str
answer = |r| match r {
	Ok(_) => "ok"
	Err(e) => Sql.error_text(e)
}

answered! : Sql.Conn(Lite), Str => Str
answered! = |conn, text| answer(conn.run!(add(text)).map_err(|Db(e)| e))

## A test's own error of the same shape: no structural type is needed.
fake_run : Str -> Try(I64, [Db(Sql.Error)])
fake_run = |text| if (text == "") Err(Db(Timeout("slow"))) else Ok(1)

rolled : [Db(Sql.Error)]
rolled = Db(RolledBack)

bad_migration : Try(Sql.Migration, [Db(Sql.Error)])
bad_migration = Sql.migration("x", "bad")

# The text from before the tag (0.0.1).
expect bad_migration.map_ok(|_| {}).map_err(|Db(e)| Sql.error_text(e)) == Err("migration x: the first line is not `-- reify-sql migration x dialect <dialect> from <hash>`")
expect
	match bad_migration {
		Err(Db(Migration({ name: "x", .. }))) => Bool.True
		_ => Bool.False
	}
expect Str.inspect(rolled) == "Db(RolledBack)"
expect fake_run("").map_err(|Db(e)| Sql.error_text(e)) == Err("timeout: slow")
expect fake_run("") != Err(Db(RolledBack))

## What the server said: `s.info()` on the `s` of `Server(s)` (03 R497).
code_of : Sql.Error -> Str
code_of = |e| match e {
	Server(s) => s.info().code
	_ => "-"
}

expect code_of(Server(Other({ code: "XX000", message: "m", detail: "", hint: "", position: 0, context: "", schema: "", table: "", column: "", data_type: "", constraint: "" }))) == "XX000"
expect code_of(Timeout("slow")) == "-"

main! = |_args| Ok({})

notes_new = notes.without(|{ id: _, ..r }| r)
