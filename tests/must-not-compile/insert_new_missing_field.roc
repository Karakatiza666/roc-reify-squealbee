# Must not compile: an `insert_new` whose record lacks a required field of the row less `id` (25 §6).
# Control: tests/must-compile/insert_new_missing_field.roc (every required field given).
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
q = |{}| Sql.insert_new(orders, { customer: 1 }).ready()

main! = |_args| Ok({})
