# Must not compile: a Sql.JsonOf column on SQLite without `json1` (03 P1, 05 §8.3) (05 §4.2, check 5).
# Control: tests/must-compile/schema_json_no_json1.roc (the same table on SQLite with `json1`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, doc : Sql.JsonOf(List(I64)) }

items : Sql.Table(Lite, Item, { doc : Sql.JsonOf(List(I64)) })
items = Sql.table("items")

items_def : Sql.Defined(Lite)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
