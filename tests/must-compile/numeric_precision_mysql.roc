# Control of tests/must-not-compile/numeric_precision_mysql.roc:
# `DECIMAL(65, 30)`, the widest form MySQL has.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Order : { id : I64, price : Sql.Numeric }

orders : Sql.Table(My, Order, { price : Sql.Numeric })
orders = Sql.table("orders")

orders_def : Sql.Defined(My)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.price, 65, 30).done()

main! = |_args| Ok({})
