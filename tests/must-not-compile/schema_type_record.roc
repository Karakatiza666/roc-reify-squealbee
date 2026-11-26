# Must not compile: a nested record column (05 §8.3) (05 §4.2, check 5).
# Control: tests/must-compile/schema_type_record.roc (the record as Sql.JsonOf).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, size : { w : I64, h : I64 } }

items : Sql.Table(Pg, Item, { size : { w : I64, h : I64 } })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
