# Control of tests/must-not-compile/mssql_timestamptz.roc: the table with a `Sql.Timestamp`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql
import sql.Postgres

Ms : Mssql.Db({})

Item : { id : I64, at : Sql.Timestamp }

items : Sql.Table(Ms, Item, { at : Sql.Timestamp })
items = Sql.table("items")

items_def : Sql.Defined(Ms)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
