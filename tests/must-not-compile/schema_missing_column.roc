# Must not compile: the insert type of a target leaves out a NOT NULL column with no default (05 §4.2, check 3; 25 §4.3).
# Control: tests/must-compile/schema_missing_column.roc (the same column with a default).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str, active : Bool }

items : Sql.Table(Pg, Item)
items = Sql.table("items")

item_new : Sql.Into(Pg, Item, { name : Str })
item_new = items.into()

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).insert_type(item_new).done()

main! = |_args| Ok({})
