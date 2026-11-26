# Must not compile: a Dec column on SQLite (03 R5, 05 §8.2) (05 §4.2, check 5).
# Control: tests/must-compile/schema_dec_sqlite.roc (the same table on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, price : Dec }

items : Sql.Table(Lite, Item, { price : Dec })
items = Sql.table("items")

items_def : Sql.Defined(Lite)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
