# Control of tests/must-not-compile/insert_new_misspelled_field.roc: the field spelled as the column.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert_new(orders, { customer: 1, qty: 2 }).ready()

main! = |_args| Ok({})
