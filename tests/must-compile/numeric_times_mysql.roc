# Control of tests/must-not-compile/numeric_times_mysql.roc: the same query
# with `+`, which MySQL computes exactly (03 R408).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Order : { id : I64, price : Sql.Numeric, count : Sql.Numeric }

orders : Sql.Table(My, Order, { price : Sql.Numeric, count : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(My, List(I64))
above = |least| Sql.from(orders).filter(|o| o.price + o.count > least).select(|o| o.id).ready()

main! = |_args| Ok({})
