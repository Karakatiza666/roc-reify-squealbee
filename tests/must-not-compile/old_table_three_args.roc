# Must not compile: the 0.0.3 table type with an insert type, `Sql.Table(Pg, Order, NewOrder)` (25 §7.2): the table type has two parameters.
# Control: tests/must-compile/old_table_three_args.roc (the table type of 0.0.4).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

NewOrder : { customer : I64, qty : I64, note ?: Str }

old_orders : Sql.Table(Pg, Order, NewOrder)
old_orders = Sql.table("orders")

main! = |_args| Ok({})
