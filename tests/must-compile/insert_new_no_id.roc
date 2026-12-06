# Control of tests/must-not-compile/insert_new_no_id.roc: the full-row `Sql.insert`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

Line : { order : I64, line : I64, qty : I64 }

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert(lines, { order: 1, line: 1, qty: 2 }).ready()

main! = |_args| Ok({})
