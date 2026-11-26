# Control of tests/must-not-compile/schema_type_payload_union.roc: a union without payloads.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, shape : [Circle, Square] }

items : Sql.Table(Pg, Item, { shape : [Circle, Square] })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
