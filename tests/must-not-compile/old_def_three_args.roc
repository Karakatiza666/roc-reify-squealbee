# Must not compile: the 0.0.3 definition type with an insert type, `Sql.Def(Pg, Order, NewOrder)` (25 §7.2): the definition type has two parameters.
# Control: tests/must-compile/old_def_three_args.roc (the definition type of 0.0.4).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

NewOrder : { customer : I64, qty : I64, note ?: Str }

keyed : Sql.Def(Pg, Order, NewOrder) -> Sql.Def(Pg, Order, NewOrder)
keyed = |d| d.identity(|o| o.id)

main! = |_args| Ok({})
