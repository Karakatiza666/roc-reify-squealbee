# Control of tests/must-not-compile/insert_new_key_given.roc: the full-row `Sql.insert`, which takes the key.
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
q = |{}| Sql.insert(orders, { id: Sql.Key.of(7), customer: 1, qty: 2 }).ready()

main! = |_args| Ok({})
