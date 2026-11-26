# Must not compile: a list column on SQLite (05 §8.3) (05 §4.2, check 5).
# Control: tests/must-compile/schema_array_sqlite.roc (the same table on PostgreSQL, where it is an array).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, tags : List(Str) }

items : Sql.Table(Lite, Item, { tags : List(Str) })
items = Sql.table("items")

items_def : Sql.Defined(Lite)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
