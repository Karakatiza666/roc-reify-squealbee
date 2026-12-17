# Must not compile: `varchar(c, 4001)` on SQL Server (K2): `NVARCHAR(n)` has n up to 4000; a longer
# text is `NVARCHAR(MAX)`, which is the column without `varchar`.
# Control: tests/must-compile/varchar_length_mssql.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, code : Str }

orders : Sql.Table(Ms, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Ms)
orders_def = orders.define().identity(|o| o.id).varchar(|o| o.code, 4001).done()

main! = |_args| Ok({})
