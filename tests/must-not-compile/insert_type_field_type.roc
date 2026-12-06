# Must not compile: a field of the insert type of a target has another type than its column (05 §4.2, check 1; 25 §4.3); `into()` checks it.
# Control: tests/must-compile/insert_type_field_type.roc (the insert type with the column's type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str, price : I64 }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { name : Str, price : I32 })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
