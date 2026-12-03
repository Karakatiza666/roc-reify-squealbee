# Must compile (03 R490): how code matches the tagged error of `conn.run!`.
# `Err(Db(Server(Unique(u))))` and `Err(Db(e))` are exhaustive over a
# result of `conn.run!`; `.map_err(|Db(e)| e)` passes it to a function that
# takes a bare `Sql.Error` (24 C2, C10). The expects check that the text of an
# error is the text it had before the tag.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note, { body : Str })
notes = Sql.table("notes")

add : Str -> Sql.Prepared(Lite, Sql.Written)
add = |text| Sql.insert(notes, { body: text }).ready()

## A match on the result of `conn.run!`: these two arms are all it needs.
added! : Sql.Conn(Lite), Str => Str
added! = |conn, text| match conn.run!(add(text)) {
	Ok(w) => "added ${w.affected.to_str()}"
	Err(Db(Server(Unique({ constraint, .. })))) => "taken: ${constraint}"
	Err(Db(e)) => e.to_str()
}

## A function of the bare error, as an app's own `failed!` is.
answer : Try(a, Sql.Error) -> Str
answer = |r| match r {
	Ok(_) => "ok"
	Err(e) => e.to_str()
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

# The text of 0.0.2, before the tag.
expect bad_migration.map_ok(|_| {}).map_err(|Db(e)| e.to_str()) == Err("migration x: the first line is not `-- reify-sql migration x dialect <dialect> from <hash>`")
expect
	match bad_migration {
		Err(Db(Migration({ name: "x", .. }))) => Bool.True
		_ => Bool.False
	}
expect Str.inspect(rolled) == "Db(RolledBack)"
expect fake_run("").map_err(|Db(e)| e.to_str()) == Err("timeout: slow")
expect fake_run("") != Err(Db(RolledBack))

main! = |_args| Ok({})
