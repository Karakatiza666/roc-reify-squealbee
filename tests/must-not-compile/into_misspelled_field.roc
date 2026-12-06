# Must not compile: an insert through a target of `into()` whose record misspells a field of the insert type (25 §6).
# Control: tests/must-compile/into_misspelled_field.roc (the field spelled as in the insert type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

order_new : Sql.Into(Pg, Order, { customer : I64, qty : I64 })
order_new = orders.into()

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| order_new.insert({ customer: 1, qtty: 2 }).ready()

main! = |_args| Ok({})
