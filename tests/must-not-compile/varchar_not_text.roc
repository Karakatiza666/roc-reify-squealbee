# Must not compile: `varchar` on a column that is not stored as text (K2).
# Control: tests/must-compile/varchar_not_text.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, count : I64, code : Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).varchar(|o| o.count, 12).done()

main! = |_args| Ok({})
