# Control of tests/must-not-compile/insert_type_field_type.roc: the insert type with the column's type.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str, price : I64 }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { name : Str, price : I64 })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
