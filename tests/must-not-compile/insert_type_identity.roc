# Must not compile: the insert type of a target requires the identity column (05 §4.2, check 2; 25 §4.3).
# Control: tests/must-compile/insert_type_identity.roc (the identity column `?:` in the insert type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { id : I64, name : Str })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
