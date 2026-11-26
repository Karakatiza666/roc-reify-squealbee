# Control of tests/must-not-compile/schema_type_record.roc: the record as Sql.JsonOf.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, size : Sql.JsonOf({ w : I64, h : I64 }) }

items : Sql.Table(Pg, Item, { size : Sql.JsonOf({ w : I64, h : I64 }) })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
