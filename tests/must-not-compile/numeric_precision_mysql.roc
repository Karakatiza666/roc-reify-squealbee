# Must not compile: `Def.numeric(c, 66, 2)` on MySQL (03 R406): MySQL allows
# a precision of 65 and a scale of 30 at most, and the package refuses the
# column rather than clamp it.
# Control: tests/must-compile/numeric_precision_mysql.roc (`DECIMAL(65, 30)`, the widest).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Order : { id : I64, price : Sql.Numeric }

orders : Sql.Table(My, Order, { price : Sql.Numeric })
orders = Sql.table("orders")

orders_def : Sql.Defined(My)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.price, 66, 2).done()

main! = |_args| Ok({})
