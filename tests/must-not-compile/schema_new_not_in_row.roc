# Must not compile: a field of the insert type is not a column of the row type (05 §4.2, check 1).
# Control: tests/must-compile/schema_new_not_in_row.roc (the insert type without the extra field).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item, { name : Str, nick : Str })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
