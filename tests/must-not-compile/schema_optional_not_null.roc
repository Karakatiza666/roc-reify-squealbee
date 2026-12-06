# Must not compile: a `?:` field of the insert type of a target is NOT NULL with no default (05 §4.2, check 4; 25 §4.3).
# Control: tests/must-compile/schema_optional_not_null.roc (the same field nullable in the row type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str, note : Str }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { name : Str, note ?: Str })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
