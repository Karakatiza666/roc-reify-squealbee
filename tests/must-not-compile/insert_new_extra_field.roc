# Must not compile: an `insert_new` whose record has a field that is not a column (25 §6).
# Control: tests/must-compile/insert_new_extra_field.roc (the record without the extra field).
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
q = |{}| Sql.insert_new(orders, { customer: 1, qty: 2, price: 3 }).ready()

main! = |_args| Ok({})
