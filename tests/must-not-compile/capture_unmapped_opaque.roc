# Must not compile: a captured value of an opaque type that no column type
# maps (neither the package, the dialect nor a plugin), although the type has
# an encoder in the package's bind format (`Code.Binds`): it has no SQL type.
# Control: tests/must-compile/capture_unmapped_opaque.roc.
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

q : Cents -> Sql.Prepared(Pg, List({ id : I64, least : Cents }))
q = |least| Sql.from(orders).select(|o| { id: o.id, least }).ready()

main! = |_args| Ok({})
