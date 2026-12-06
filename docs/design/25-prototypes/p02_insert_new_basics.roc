# P02 (positive): `insert_new` with rule B on a nominal `Table(db, row)`.
# Shows: `new` is the row minus `id`; a `?:` field may be left out; number
# literals take the column type (I64), not Dec; a record of a named type
# unifies; the fallback pattern `ItemOf(k)` works with it; a helper with no
# annotation stays generic; the full-row `insert`. A captured value needs
# `Code.Binds` and a `Code.Bound` result, which the stand-in does not have,
# so the cases with a captured record use `insert_new_value` (plain `new`).
# Expected: builds and prints the reflected types.

# ---- prelude (the same in every p*.roc of 25; written by gen.py) ----

Table(db, row) :: { name : Str }.{
	## The full row: every column, the key too.
	insert : Table(db, row), Code(row) -> Str
	insert = |Table.(t), _code| {
		p : Code.Proxy(row)
		p = Code.proxy()
		"${t.name} insert: ${shown(Code.ty_of(p))}"
	}

	## The row minus its key `id` (rule B infers `new`).
	insert_new : Table(db, { id : k, ..new }), Code(new) -> Str
	insert_new = |Table.(t), _code| {
		p : Code.Proxy(new)
		p = Code.proxy()
		"${t.name} insert_new: ${shown(Code.ty_of(p))}"
	}

	## As `insert_new`, with a plain value in place of reified code: for
	## the cases that pass a captured record (types only).
	insert_new_value : Table(db, { id : k, ..new }), new -> Str
	insert_new_value = |Table.(t), _value| "${t.name} insert_new_value"

	## The row minus the fields that a remover lambda takes out:
	## `|{ order_id: _, ..r }| r`. Only the type of the lambda is used.
	insert_without : Table(db, row), (row -> new), Code(new) -> Str
	insert_without = |Table.(t), _remove, _code| {
		rp : Code.Proxy(row)
		rp = Code.proxy()
		np : Code.Proxy(new)
		np = Code.proxy()
		r = Code.ty_of(rp)
		n = Code.ty_of(np)
		"${t.name} insert_without: ${shown(n)}; key: ${Str.join_with(left_out(r, n), ", ")}"
	}

	## A handle that keeps the remover's result type.
	keyed : Table(db, row), (row -> new) -> Keyed(db, row, new)
	keyed = |Table.(t), _remove| Keyed.({ name: t.name })

	## A handle with an insert type that the user names in its annotation.
	into : Table(db, row) -> Into(db, row, new)
	into = |Table.(t)| Into.({ name: t.name })

	## An insert type that nothing ties to the row (the build checks it).
	insert_free : Table(db, row), Code(new) -> Str
	insert_free = |Table.(t), _code| {
		p : Code.Proxy(new)
		p = Code.proxy()
		"${t.name} insert_free: ${shown(Code.ty_of(p))}"
	}
}

Keyed(db, row, new) :: { name : Str }.{
	insert : Keyed(db, row, new), Code(new) -> Str
	insert = |Keyed.(t), _code| {
		p : Code.Proxy(new)
		p = Code.proxy()
		"${t.name} keyed insert: ${shown(Code.ty_of(p))}"
	}
}

Into(db, row, new) :: { name : Str }.{
	insert : Into(db, row, new), Code(new) -> Str
	insert = |Into.(t), _code| {
		p : Code.Proxy(new)
		p = Code.proxy()
		"${t.name} into insert: ${shown(Code.ty_of(p))}"
	}
}

fields : Code.Ty -> List({ name : Str, shown : Str })
fields = |ty| match ty {
	Record(fs) => fs.map(|f| {
		name: f.name,
		shown: match f.presence {
			Optional => "${f.name} ?: ${ty_name(f.ty)}"
			_ => "${f.name} : ${ty_name(f.ty)}"
		},
	})
	Named(_, _, backing) => fields(backing)
	_ => []
}

ty_name : Code.Ty -> Str
ty_name = |ty| match ty {
	Named(n, _, _) => n
	Record(_) => "record"
	_ => Str.inspect(ty)
}

shown : Code.Ty -> Str
shown = |ty| "{ ${Str.join_with(fields(ty).map(|f| f.shown), ", ")} }"

left_out : Code.Ty, Code.Ty -> List(Str)
left_out = |row, new| {
	have = fields(new).map(|f| f.name)
	fields(row).map(|f| f.name).drop_if(|n| have.contains(n))
}

Pg := [Pg]

# ---- end of prelude ----

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

NewOrder : { customer : I64, qty : I64, note ?: Str }

from_form : NewOrder -> Str
from_form = |form| orders.insert_new_value(form)

with_capture : I64 -> Str
with_capture = |c| orders.insert_new_value({ customer: c, qty: 2 })

## A generic helper, no annotation.
add_new = |t, x| t.insert_new_value(x)

ItemOf(k) : { name : Str, price : I64, ..k }
Item : ItemOf({ id : I64 })
NewItem : ItemOf({})

items : Table(Pg, Item)
items = Table.({ name: "items" })

new_item : NewItem -> Str
new_item = |x| items.insert_new_value(x)

main! = |_| {
	echo!("${orders.insert_new({ customer: 1, qty: 2 })}\n")
	echo!("${orders.insert_new({ customer: 1, qty: 2, note: "x" })}\n")
	echo!("${from_form({ customer: 1, qty: 2 })}\n")
	echo!("${with_capture(5)}\n")
	echo!("${add_new(orders, { customer: 1, qty: 3 })}\n")
	echo!("${new_item({ name: "pen", price: 3 })}\n")
	echo!("${orders.insert({ id: 1, customer: 1, qty: 2 })}\n")
	Ok({})
}
