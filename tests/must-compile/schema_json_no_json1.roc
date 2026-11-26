# Control of tests/must-not-compile/schema_json_no_json1.roc: the same table on SQLite with `json1`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

LiteJson : Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))

Item : { id : I64, doc : Sql.JsonOf(List(I64)) }

items : Sql.Table(LiteJson, Item, { doc : Sql.JsonOf(List(I64)) })
items = Sql.table("items")

items_def : Sql.Defined(LiteJson)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
