# Must compile (03 R488): every public function whose error is a `Sql.Error`
# returns it tagged, `[Db(Sql.Error)]`, so `?` merges it with the other errors
# of one function, with no `map_err`: the 16 functions, `transaction!`, a
# local effect with a platform's error shape, and an app's own `Timeout` and
# `NotFound` without payloads (24 C1, C3).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite
import sql.Dialect

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note)
notes = Sql.table("notes")

schema : List(Sql.Defined(Lite))
schema = [notes.define().identity(|n| n.id).done()]

bodies : Sql.Prepared(Lite, List(Str))
bodies = Sql.from(notes).select(|n| n.body).ready()

add : Str -> Sql.Prepared(Lite, Sql.Written)
add = |text| notes_new.insert({ body: text }).ready()

## An effect with the shape of a platform's error (basic-cli's `Stdout.line!`).
say! : Str => Try({}, [Interrupted, StdoutErr(Str)])
say! = |text| if (text == "") Err(StdoutErr("nothing to say")) else Ok({})

## An app's own errors, with tags that `Sql.Error` also has, without payloads.
fetch! : Str => Try(Str, [Timeout, NotFound])
fetch! = |key| if (key == "") Err(NotFound) else Ok(key)

merged! : Dialect.Driver => Try(U64, [Db(Sql.Error), App({}), TooManyRetries(Sql.Error), Interrupted, StdoutErr(Str), Timeout, NotFound])
merged! = |driver| {
	conn : Sql.Conn(Lite)
	conn = Sql.connect!(driver)?
	conn.ping!()?
	plan = Sql.plan("", schema)?
	renamed = plan.renaming_table("notes", "notes")?.renaming("notes", "body", "body")?
	file = Sql.migration("0001_init", renamed.to_file("0001_init", KeepData))?
	_ = Sql.check(renamed.snapshot(KeepData), schema)?
	_ = conn.migrate!([file])?
	conn.adopt!(file)?
	_ = conn.verify!(schema)?
	named = conn.prepare!(bodies)?
	_ = named.run!(add("x"))?
	_ = bodies.to_sql()?
	_ = bodies.checked()?
	_ = bodies.params()?
	_ = bodies.params_with([])?
	_ = conn.transaction!({}, |tx| tx.run!(add("in tx")))?
	key = fetch!("k")?
	say!(key)?
	found = conn.run!(bodies)?
	Ok(found.len())
}

main! = |_args| Ok({})

notes_new = notes.without(|{ id: _, ..r }| r)
