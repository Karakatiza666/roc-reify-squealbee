# Control of tests/must-not-compile/numeric_precision_mssql.roc: the same
# column with precision 38, SQL Server's widest DECIMAL.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(Ms, Order, { total : Sql.Numeric })
orders = Sql.table("orders")

orders_def : Sql.Defined(Ms)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.total, 38, 2).done()

main! = |_args| Ok({})
