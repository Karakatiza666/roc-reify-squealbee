# Must not compile: `+` of two `Sql.Numeric` values in a lambda on SQL
# Server. Above precision 38 the engine cuts the scale of the sum, so the
# dialect refuses the operation (`Mssql.refused_prims`, 03 R408).
# Control: tests/must-compile/numeric_plus_mssql.roc (a comparison, which stays).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Order : { id : I64, price : Sql.Numeric, fee : Sql.Numeric }

orders : Sql.Table(Ms, Order, { price : Sql.Numeric, fee : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(Ms, List(I64))
above = |least| Sql.from(orders).filter(|o| o.price + o.fee > least).select(|o| o.id).ready()

main! = |_args| Ok({})
