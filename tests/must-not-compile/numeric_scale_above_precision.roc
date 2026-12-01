# Must not compile: `numeric` with a scale above its precision (03 R298).
# Control: tests/must-compile/numeric_scale_above_precision.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(Pg, Order, { total : Sql.Numeric })
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).numeric(|o| o.total, 2, 12).done()

main! = |_args| Ok({})
