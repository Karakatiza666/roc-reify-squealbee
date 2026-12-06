# Control of tests/must-not-compile/old_def_three_args.roc: the definition type of 0.0.4.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

keyed : Sql.Def(Pg, Order) -> Sql.Def(Pg, Order)
keyed = |d| d.identity(|o| o.id)

main! = |_args| Ok({})
