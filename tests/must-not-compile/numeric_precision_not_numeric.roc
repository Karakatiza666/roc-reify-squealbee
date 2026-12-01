# Must not compile: `numeric` on a column that is not a `Sql.Numeric` (03 R298).
# Control: tests/must-compile/numeric_precision_not_numeric.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, total : Sql.Numeric, rate : Dec }

orders : Sql.Table(Pg, Order, { total : Sql.Numeric, rate : Dec })
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.rate, 12, 2).done()

main! = |_args| Ok({})
