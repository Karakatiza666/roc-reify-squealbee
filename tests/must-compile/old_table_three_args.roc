# Control of tests/must-not-compile/old_table_three_args.roc: the table type of 0.0.4.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

old_orders : Sql.Table(Pg, Order)
old_orders = Sql.table("orders")

main! = |_args| Ok({})
