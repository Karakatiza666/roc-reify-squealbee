# Control of tests/must-not-compile/capture_unmapped_opaque.roc: the same program
# without the mistake (a captured column type of the package instead).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Cents :: { n : I64 }.{
	encoder_for : _

	parser_for : _

	of : I64 -> Cents
	of = |n| Cents.({ n: n })
}

Order : { id : I64, total : I64 }

orders : Sql.Table(Pg, Order, Order)
orders = Sql.table("orders")

q : Sql.Date -> Sql.Prepared(Pg, List({ id : I64, least : Sql.Date }))
q = |least| Sql.from(orders).select(|o| { id: o.id, least }).ready()

main! = |_args| Ok({})
