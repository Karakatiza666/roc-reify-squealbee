# Must not compile: a `Postgres.Timestamptz` column on SQL Server (19 §2.5, 03 R123): `DATETIMEOFFSET` keeps the offset (03 R123).
# Control: tests/must-compile/mssql_timestamptz.roc (the table with a `Sql.Timestamp`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql
import sql.Postgres

Ms : Mssql.Db({})

Item : { id : I64, at : Postgres.Timestamptz }

items : Sql.Table(Ms, Item, { at : Postgres.Timestamptz })
items = Sql.table("items")

items_def : Sql.Defined(Ms)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
