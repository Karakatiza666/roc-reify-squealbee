# Must not compile: `*` of two `Sql.Numeric` values in a lambda on MySQL
# (03 R408): MySQL caps the scale of a product at 30 places and can give a
# wrong product with no error, so the translator refuses it.
# Control: tests/must-compile/numeric_times_mysql.roc (the same query with `+`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Order : { id : I64, price : Sql.Numeric, count : Sql.Numeric }

orders : Sql.Table(My, Order, { price : Sql.Numeric, count : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(My, List(I64))
above = |least| Sql.from(orders).filter(|o| o.price * o.count > least).select(|o| o.id).ready()

main! = |_args| Ok({})
