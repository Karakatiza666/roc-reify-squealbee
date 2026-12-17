# Control of tests/must-not-compile/varchar_length_mssql.roc: `NVARCHAR(4000)`, the longest.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, code : Str }

orders : Sql.Table(Ms, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Ms)
orders_def = orders.define().identity(|o| o.id).varchar(|o| o.code, 4000).done()

main! = |_args| Ok({})
