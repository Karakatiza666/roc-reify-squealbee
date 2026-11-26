# Must not compile: a U64 column (05 §8.2) (05 §4.2, check 5).
# Control: tests/must-compile/schema_type_u64.roc (the column as I64).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, count : U64 }

items : Sql.Table(Pg, Item, { count : U64 })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
