# Must not compile: the insert type leaves out a NOT NULL column with no default (05 §4.2, check 3).
# Control: tests/must-compile/schema_missing_column.roc (the same column with a default).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str, active : Bool }

items : Sql.Table(Pg, Item, { name : Str })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
