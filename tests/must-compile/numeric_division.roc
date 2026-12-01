# Control of tests/must-not-compile/numeric_division.roc: `*` of two
# `Sql.Numeric` values, which the type has.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, total : Sql.Numeric, parts : Sql.Numeric }

orders : Sql.Table(Pg, Order, Order)
orders = Sql.table("orders")

each : Sql.Prepared(Pg, List(Sql.Numeric))
each = Sql.from(orders).select(|o| o.total * o.parts).ready()

main! = |_args| Ok({})
