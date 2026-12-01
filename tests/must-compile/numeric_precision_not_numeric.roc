# Control of tests/must-not-compile/numeric_precision_not_numeric.roc: the
# precision is on the `Sql.Numeric` column, which may be nullable.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, total : Sql.Numeric, rate : Dec, tip : Try(Sql.Numeric, [Null]) }

orders : Sql.Table(Pg, Order, { total : Sql.Numeric, rate : Dec, tip : Try(Sql.Numeric, [Null]) })
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.total, 12, 2).numeric(|o| o.tip, 1000, 1000).done()

main! = |_args| Ok({})
