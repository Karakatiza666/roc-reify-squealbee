# Control of tests/must-not-compile/varchar_not_text.roc: the length is on a `Str` column.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, count : I64, code : Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).varchar(|o| o.code, 12).done()

main! = |_args| Ok({})
