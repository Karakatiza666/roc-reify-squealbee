# Must not compile: `Def.numeric(c, 40, 2)` on SQL Server, whose widest
# DECIMAL has 38 digits. The column is refused, never cut (03 R406).
# Control: tests/must-compile/numeric_precision_mssql.roc (precision 38).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(Ms, Order, { total : Sql.Numeric })
orders = Sql.table("orders")

orders_def : Sql.Defined(Ms)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.total, 40, 2).done()

main! = |_args| Ok({})
