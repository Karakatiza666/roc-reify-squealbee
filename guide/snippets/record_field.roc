# This compiler reads `{ name }` (a record with one field, written with the
# field's name only) as a block that returns `name`, not as a record.
# Write the field and its value: `{ name: name }` (Karakatiza666/roc#14).
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Visit := { id : Sql.Key(Visit), owner : Str }.{
	parser_for : _
}

visits : Sql.Table(Pg, Visit)
visits = Sql.table("visits")

# snippet: field
add : Str -> Sql.Prepared(Pg, Sql.Written)
add = |owner| Sql.insert_new(visits, { owner: owner }).ready()

# snippet end: field

main! = |_args| {
	echo!(Str.inspect(add("ann").to_sql()))
	Ok({})
}
