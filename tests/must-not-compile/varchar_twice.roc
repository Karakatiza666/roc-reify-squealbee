# Must not compile: `varchar` twice on one column (K2).
# Control: tests/must-compile/varchar_twice.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, code : Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).varchar(|o| o.code, 12).varchar(|o| o.code, 20).done()

main! = |_args| Ok({})
