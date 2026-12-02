# Control of tests/must-not-compile/numeric_plus_mssql.roc: on SQL Server a
# lambda compares `Sql.Numeric` values, and negates one (unary `-` keeps its
# operand's type); a captured value is a `DECIMAL(38, 18)` (03 R407, R408).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, price : Sql.Numeric, fee : Sql.Numeric }

orders : Sql.Table(Ms, Order, { price : Sql.Numeric, fee : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(Ms, List(I64))
above = |least| Sql.from(orders).filter(|o| o.price > least and -o.fee < least).select(|o| o.id).ready()

main! = |_args| Ok({})
