# Must not compile: a 0.0.3 insert of a row with no key, `Sql.insert(orders, { customer: 1, qty: 2 })` (25 §7.2): `Sql.insert` takes the whole row; a row with no `id` goes through a target of `without`, or `Sql.insert_new` for a generated key.
# Control: tests/must-compile/old_insert_without_key.roc (a target of `without`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert(orders, { customer: 1, qty: 2 }).ready()

main! = |_args| Ok({})
