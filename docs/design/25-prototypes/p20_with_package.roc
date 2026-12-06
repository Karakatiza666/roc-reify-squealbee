# P20 (positive, imports the package; heavy job): `insert_new` written on top
# of release 0.0.3's `Sql.insert`, with rule B. The table keeps its 0.0.3
# type (`Sql.Table(Pg, Order, x)`, the third parameter unused); the wrapper
# makes a handle whose insert type is the row minus `id`. Shows that the
# translator, `Code.Binds` and a captured record work with an inferred `new`:
# a literal row, a literal with a capture, a captured record of a named type,
# `insert_many` of captured rows, and `returning_one` of the generated key.
# Run: roc p20_with_package.roc (prints the PostgreSQL text of each).
app [main!] { sql: "../../../src/internal.roc" }

import sql.Bind
import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Sql.Table(Pg, Order, {})
orders = Sql.table("orders")

## The proposed `Sql.insert_new`, as user code on 0.0.3.
insert_new : Sql.Table(Sql.Db(d, c), { id : k, ..new }, x), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(Sql.Db(d, c), { id : k, ..new }) where [d.Sql.Dialect]
insert_new = |t, code| {
	same : Sql.Table(Sql.Db(d, c), { id : k, ..new }, new)
	same = Sql.table(t.name())
	Sql.insert(same, code)
}

insert_many_new : Sql.Table(Sql.Db(d, c), { id : k, ..new }, x), Code.Binds(Code(List(new)), Bind.Format) -> Sql.Insert(Sql.Db(d, c), { id : k, ..new }) where [d.Sql.Dialect]
insert_many_new = |t, code| {
	same : Sql.Table(Sql.Db(d, c), { id : k, ..new }, new)
	same = Sql.table(t.name())
	Sql.insert_many(same, code)
}

NewOrder : { customer : I64, qty : I64, note ?: Str }

literal : {} -> Sql.Prepared(Pg, Sql.Written)
literal = |{}| insert_new(orders, { customer: 1, qty: 2 }).ready()

with_capture : I64 -> Sql.Prepared(Pg, Sql.Written)
with_capture = |c| insert_new(orders, { customer: c, qty: 2, note: "n" }).ready()

from_form : NewOrder -> Sql.Prepared(Pg, I64)
from_form = |form| insert_new(orders, form).returning_one(|o| o.id).ready()

many : List(NewOrder) -> Sql.Prepared(Pg, Sql.Written)
many = |rows| insert_many_new(orders, rows).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(_) => "error"
}

main! = |_args| {
	echo!("${text(literal({}))}\n")
	echo!("${text(with_capture(5))}\n")
	echo!("${text(from_form({ customer: 1, qty: 2 }))}\n")
	echo!("${text(many([{ customer: 1, qty: 2 }]))}\n")
	Ok({})
}
