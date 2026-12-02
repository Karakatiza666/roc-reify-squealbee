# Must not compile: a list column on SQL Server, which has no array type
# (03 R420; F2-11): store it as `Sql.JsonOf(List(a))`.
# Control: tests/must-compile/schema_array_mssql.roc (the same table on PostgreSQL, where it is an array).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Mssql

Pg : Postgres.Db({})

Ms : Mssql.Db({})

Item : { id : I64, tags : List(Str) }

items : Sql.Table(Ms, Item, { tags : List(Str) })
items = Sql.table("items")

items_def : Sql.Defined(Ms)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
