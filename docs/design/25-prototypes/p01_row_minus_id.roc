# P01: `insert_new` on a nominal table type with a database parameter.
# The row minus `id` is inferred by unification (rule B), and `Code.proxy`
# of the inferred `new` reflects the record without `id`.
# Expected: builds; prints the reflected fields of `new` for each call.

Table(db, row) :: { name : Str }.{
	## The full row: every column, the key too.
	insert : Table(db, row), Code(row) -> Str
	insert = |Table.(t), _code| {
		p : Code.Proxy(row)
		p = Code.proxy()
		"${t.name} insert: ${fields_of(Code.ty_of(p))}"
	}

	## The row minus its key `id`.
	insert_new : Table(db, { id : k, ..new }), Code(new) -> Str
	insert_new = |Table.(t), _code| {
		p : Code.Proxy(new)
		p = Code.proxy()
		"${t.name} insert_new: ${fields_of(Code.ty_of(p))}"
	}
}

fields_of : Code.Ty -> Str
fields_of = |ty| match ty {
	Record(fs) => Str.join_with(fs.map(|f| match f.presence {
		Optional => "${f.name}?"
		_ => f.name
	}), ", ")
	Named(_, _, backing) => fields_of(backing)
	_ => "not a record"
}

Pg := [Pg]

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

a : Str
a = orders.insert_new({ customer: 1, qty: 2 })

b : Str
b = orders.insert_new({ customer: 1, qty: 2, note: "x" })

c : Str
c = orders.insert({ id: 7, customer: 1, qty: 2 })

main! = |_| {
	echo!("${a}\n${b}\n${c}\n")
	Ok({})
}
