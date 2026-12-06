# Must not compile: a field of the insert type of a target is not a column of the row type (05 §4.2, check 1; 25 §4.3); `into()` checks it.
# Control: tests/must-compile/insert_type_not_in_row.roc (the insert type without the extra field).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { name : Str, nick : Str })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
