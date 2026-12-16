# Must not compile: an `insert_new` whose record gives the key `id`, which the database makes (25 §6); `Sql.insert` takes the whole row.
# Control: tests/must-compile/insert_new_key_given.roc (the full-row `Sql.insert`, which takes the key).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order := { id : Sql.Key(Order), customer : I64, qty : I64, note ?: Str }.{
	parser_for : _
}

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert_new(orders, { id: 7, customer: 1, qty: 2 }).ready()

main! = |_args| Ok({})
