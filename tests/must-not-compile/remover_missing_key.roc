# Must not compile: a remover lambda of `without` that names a field the row does not have (25 §6).
# Control: tests/must-compile/remover_missing_key.roc (the remover names the key `id`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

order_new = orders.without(|{ order_id: _, ..r }| r)

main! = |_args| Ok({})
