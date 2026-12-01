# Must not compile: `/` of two `Sql.Numeric` values: the type has no
# `div_by`, because PostgreSQL chooses the scale of a quotient by a rule of
# its own (03 R299).
# Control: tests/must-compile/numeric_division.roc (`*`, which it has).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, total : Sql.Numeric, parts : Sql.Numeric }

orders : Sql.Table(Pg, Order, Order)
orders = Sql.table("orders")

each : Sql.Prepared(Pg, List(Sql.Numeric))
each = Sql.from(orders).select(|o| o.total / o.parts).ready()

main! = |_args| Ok({})
