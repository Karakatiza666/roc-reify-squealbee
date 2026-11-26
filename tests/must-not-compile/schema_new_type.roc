# Must not compile: a field of the insert type has another type than its column (05 §4.2, check 1).
# Control: tests/must-compile/schema_new_type.roc (the insert type with the column's type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str, price : I64 }

items : Sql.Table(Pg, Item, { name : Str, price : I32 })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
