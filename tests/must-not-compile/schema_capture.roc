# Must not compile: a check that reads a run-time value (a definition is stored in the database).
# Control: tests/must-compile/schema_capture.roc (the check with a literal).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, n : I64 }

items : Sql.Table(Pg, Item, { n : I64 })
items = Sql.table("items")

items_def : I64 -> Sql.Defined(Pg)
items_def = |least| items.define().identity(|i| i.id).check("big", |i| i.n > least).done()

main! = |args| {
	_ = items_def(args.len().to_i64_wrap())
	Ok({})
}
