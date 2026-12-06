#!/usr/bin/env python3
"""Writes the prototype files of 25 from one prelude and the bodies below.

Each prototype is a standalone app on the built-in Echo platform with no
import: a stand-in `Table(db, row)` with the candidate insert functions.
Usage: python3 -I gen.py  (in this directory)
"""

PRELUDE = '''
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
'''

CASES = {
    'p02_insert_new_basics': ('''# P02 (positive): `insert_new` with rule B on a nominal `Table(db, row)`.
# Shows: `new` is the row minus `id`; a `?:` field may be left out; number
# literals take the column type (I64), not Dec; a record of a named type
# unifies; the fallback pattern `ItemOf(k)` works with it; a helper with no
# annotation stays generic; the full-row `insert`. A captured value needs
# `Code.Binds` and a `Code.Bound` result, which the stand-in does not have,
# so the cases with a captured record use `insert_new_value` (plain `new`).
# Expected: builds and prints the reflected types.''', '''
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
	echo!("${orders.insert_new({ customer: 1, qty: 2 })}\\n")
	echo!("${orders.insert_new({ customer: 1, qty: 2, note: "x" })}\\n")
	echo!("${from_form({ customer: 1, qty: 2 })}\\n")
	echo!("${with_capture(5)}\\n")
	echo!("${add_new(orders, { customer: 1, qty: 3 })}\\n")
	echo!("${new_item({ name: "pen", price: 3 })}\\n")
	echo!("${orders.insert({ id: 1, customer: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p03_missing_field': ('''# P03 (negative): `insert_new` without the required field `qty`.
# Expected: a type error at the record.''', '''
Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(orders.insert_new({ customer: 1 }))
	Ok({})
}
'''),
    'p04_extra_field': ('''# P04 (negative): `insert_new` with a misspelled field `qtty`.
# Expected: a type error at the record.''', '''
Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(orders.insert_new({ customer: 1, qtty: 2 }))
	Ok({})
}
'''),
    'p05_key_given': ('''# P05 (negative): `insert_new` with the key `id` given.
# Expected: a type error at the record.''', '''
Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(orders.insert_new({ id: 3, customer: 1, qty: 2 }))
	Ok({})
}
'''),
    'p06_no_id_column': ('''# P06 (negative): `insert_new` on a table with a composite key and no `id`.
# Expected: a type error (the row has no field `id`). The full-row `insert`
# of the same table is in p02-style control p07.''', '''
Line : { order : I64, line : I64, qty : I64 }

lines : Table(Pg, Line)
lines = Table.({ name: "lines" })

main! = |_| {
	echo!(lines.insert_new({ order: 1, line: 1, qty: 2 }))
	Ok({})
}
'''),
    'p07_remover': ('''# P07 (positive): key names other than `id`, by a remover lambda
# `|{ order_id: _, ..r }| r`. Shows: at the call (`insert_without`); kept in
# a handle (`keyed`) with no annotation and with `_` in the annotation; the
# key column found as the row's fields minus `new`'s; more than one field
# taken out; a composite-key table with the full-row `insert`.
# Expected: builds and prints the reflected types.''', '''
Order : { order_id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

order_new = orders.keyed(|{ order_id: _, ..r }| r)

order_new2 : Keyed(Pg, Order, _)
order_new2 = orders.keyed(|{ order_id: _, ..r }| r)

User : { id : I64, email : Str, active : Bool, created_at : I64 }

users : Table(Pg, User)
users = Table.({ name: "users" })

Line : { order : I64, line : I64, qty : I64 }

lines : Table(Pg, Line)
lines = Table.({ name: "lines" })

main! = |_| {
	echo!("${orders.insert_without(|{ order_id: _, ..r }| r, { customer: 1, qty: 2, note: "n" })}\\n")
	echo!("${order_new.insert({ customer: 1, qty: 2 })}\\n")
	echo!("${order_new2.insert({ customer: 1, qty: 2, note: "x" })}\\n")
	echo!("${users.insert_without(|{ id: _, created_at: _, ..r }| r, { email: "a@b", active: Bool.True })}\\n")
	echo!("${lines.insert({ order: 1, line: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p08_remover_missing': ('''# P08 (negative): the remover form without the required field `qty`.
# Expected: a type error at the record.''', '''
Order : { order_id : I64, customer : I64, qty : I64 }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

order_new = orders.keyed(|{ order_id: _, ..r }| r)

main! = |_| {
	echo!(order_new.insert({ customer: 1 }))
	Ok({})
}
'''),
    'p09_remover_misspelled_key': ('''# P09 (negative): a remover lambda that names a key the row does not have
# (`orderid` for `order_id`).
# Expected: a type error at the lambda.''', '''
Order : { order_id : I64, customer : I64, qty : I64 }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(orders.insert_without(|{ orderid: _, ..r }| r, { customer: 1, qty: 2 }))
	Ok({})
}
'''),
    'p10_into_and_free': ('''# P10 (positive): an explicit insert type (`into`, annotated) and a free one
# (`insert_free`). Shows: with the annotation, literals take the column
# type; with no tie, a number literal is a Dec, and a misspelled field is
# no type error (only a check at build could find it).
# Expected: builds and prints the reflected types.''', '''
User : { id : I64, email : Str, score : I64, active : Bool }
NewUser : { email : Str, score : I64, active ?: Bool }

users : Table(Pg, User)
users = Table.({ name: "users" })

user_into : Into(Pg, User, NewUser)
user_into = users.into()

main! = |_| {
	echo!("${user_into.insert({ email: "a@b", score: 3 })}\\n")
	echo!("${users.insert_free({ email: "a@b", score: 3 })}\\n")
	echo!("${users.insert_free({ emial: "a@b", score: 3 })}\\n")
	Ok({})
}
'''),
    'p11_key_by_type': ('''# P11 (negative): remove a field by its type, with no name: `{ _ : Key(k), ..new }`.
# Expected: a parse error (a record type field needs a name).''', '''
Key(a) := [Key(a)]

insert_key : Table(db, { _ : Key(k), ..new }), Code(new) -> Str
insert_key = |_, _| "no"

main! = |_| Ok({})
'''),
    'p12_optional_back': ('''# P12 (positive?): a fixed-name signature that takes `active` out of the
# row and puts it back as `?:`: `{ active ?: a, ..new }`.
# Expected: tells whether an open record of a variable may add a `?:` field.''', '''
User : { id : I64, email : Str, active : Bool }

users : Table(Pg, User)
users = Table.({ name: "users" })

insert_opt : Table(db, { id : k, active : a, ..new }), { active ?: a, ..new } -> Str
insert_opt = |_, _| "ok"

main! = |_| {
	echo!("${insert_opt(users, { email: "a@b" })}\\n")
	echo!("${insert_opt(users, { email: "a@b", active: Bool.False })}\\n")
	Ok({})
}
'''),
    'p13_key_param': ('''# P13 (negative): a key-name parameter: the table type gets the key as a
# second record, and `insert_new` takes the row as the key and the rest.
# Roc has no union of two record types, so the only way to write "the row
# is the key plus the rest" is an extension of the rest, which is the
# closed-extension parse error of 25 §2 (already known). This case tries
# the extension of a type variable inside a nominal parameter instead.
# Expected: the call does not type-check, because `row` is closed and is
# not `{ ..key, ..new }`; a record type has one extension.''', '''
Order : { order_id : I64, customer : I64, qty : I64 }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

insert_k : Table(db, { ..key, ..new }), key, Code(new) -> Str
insert_k = |_, _, _| "no"

main! = |_| Ok({})
'''),
    'p14_remover_extra': ('''# P14 (negative): the remover form with the key given anyway.
# Expected: a type error at the record.''', '''
Order : { order_id : I64, customer : I64, qty : I64 }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

order_new = orders.keyed(|{ order_id: _, ..r }| r)

main! = |_| {
	echo!(order_new.insert({ order_id: 4, customer: 1, qty: 2 }))
	Ok({})
}
'''),
    'p15_remover_at_call_optional': ('''# P15 (negative, a finding): the remover lambda at the call, and a record
# that leaves out a `?:` field. The literal fixes `new` before the lambda
# is checked, so the `?:` field of the lambda's result does not fit.
# Expected: a type error. Compare p07, where the remover is in a handle.''', '''
Order : { order_id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(orders.insert_without(|{ order_id: _, ..r }| r, { customer: 1, qty: 2 }))
	Ok({})
}
'''),
    'p16_into_errors': ('''# P16 (negative): the annotated insert type (`into`): a misspelled field.
# Expected: a type error at the record, as for `insert_new`.''', '''
User : { id : I64, email : Str, score : I64, active : Bool }
NewUser : { email : Str, score : I64, active ?: Bool }

users : Table(Pg, User)
users = Table.({ name: "users" })

user_into : Into(Pg, User, NewUser)
user_into = users.into()

main! = |_| {
	echo!(user_into.insert({ emial: "a@b", score: 3 }))
	Ok({})
}
'''),
    'p17_many_and_from': ('''# P17 (positive): `insert_many_new` with rows that leave out different `?:`
# fields, and `insert_from_new` with a query whose result leaves out the
# `?:` field and with one that gives it.
# Expected: builds and prints the reflected types.''', '''
Sel(a) :: { label : Str }

select : Str, Code(a) -> Sel(a)
select = |label, _code| Sel.({ label, })

insert_many_new : Table(db, { id : k, ..new }), Code(List(new)) -> Str
insert_many_new = |Table.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_many_new: ${shown(Code.ty_of(p))}"
}

insert_from_new : Table(db, { id : k, ..new }), Sel(new) -> Str
insert_from_new = |Table.(t), Sel.(s)| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_from_new (${s.label}): ${shown(Code.ty_of(p))}"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("${insert_many_new(orders, [{ customer: 1, qty: 2 }, { customer: 2, qty: 3, note: "x" }])}\\n")
	echo!("${insert_from_new(orders, select("no note", { customer: 1, qty: 2 }))}\\n")
	echo!("${insert_from_new(orders, select("note", { customer: 1, qty: 2, note: "y" }))}\\n")
	Ok({})
}
'''),
    'p18_many_today': ('''# P18 (control for p17): today's shape, `Table3(db, row, new)` with the
# insert type in the table's type, and `insert_many` of literal rows that
# leave out different `?:` fields.
# Expected: tells whether p17's list error is new with rule B.''', '''
Table3(db, row, new) :: { name : Str }

insert_many3 : Table3(db, row, new), Code(List(new)) -> Str
insert_many3 = |Table3.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_many3: ${shown(Code.ty_of(p))}"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }
NewOrder : { customer : I64, qty : I64, note ?: Str }

orders3 : Table3(Pg, Order, NewOrder)
orders3 = Table3.({ name: "orders" })

main! = |_| {
	echo!("${insert_many3(orders3, [{ customer: 1, qty: 2 }, { customer: 2, qty: 3, note: "x" }])}\\n")
	Ok({})
}
'''),
    'p19_many_one_shape': ('''# P19 (positive): `insert_many_new` with rows of one shape, with and
# without the `?:` field, and `insert_from_new`.
# Expected: builds and prints the reflected types.''', '''
Sel(a) :: { label : Str }

select : Str, Code(a) -> Sel(a)
select = |label, _code| Sel.({ label, })

insert_many_new : Table(db, { id : k, ..new }), Code(List(new)) -> Str
insert_many_new = |Table.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_many_new: ${shown(Code.ty_of(p))}"
}

insert_from_new : Table(db, { id : k, ..new }), Sel(new) -> Str
insert_from_new = |Table.(t), Sel.(s)| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_from_new (${s.label}): ${shown(Code.ty_of(p))}"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("${insert_many_new(orders, [{ customer: 1, qty: 2 }, { customer: 2, qty: 3 }])}\\n")
	echo!("${insert_many_new(orders, [{ customer: 1, qty: 2, note: "a" }, { customer: 2, qty: 3, note: "x" }])}\\n")
	echo!("${insert_from_new(orders, select("no note", { customer: 1, qty: 2 }))}\\n")
	echo!("${insert_from_new(orders, select("note", { customer: 1, qty: 2, note: "y" }))}\\n")
	Ok({})
}
'''),
    'p21_today_missing': ('''# P21 (negative, control for p03): today's shape, an insert type in the
# table's type, and a record without `qty`.
# Expected: the error text of 0.0.3, to compare with p03.''', '''
Table3(db, row, new) :: { name : Str }

insert3 : Table3(db, row, new), Code(new) -> Str
insert3 = |Table3.(t), _code| t.name

Order : { id : I64, customer : I64, qty : I64, note ?: Str }
NewOrder : { customer : I64, qty : I64, note ?: Str }

orders3 : Table3(Pg, Order, NewOrder)
orders3 = Table3.({ name: "orders" })

main! = |_| {
	echo!(insert3(orders3, { customer: 1 }))
	Ok({})
}
'''),
    'p22_today_misspelled': ('''# P22 (negative, control for p04): today's shape and a misspelled field.
# Expected: the error text of 0.0.3, to compare with p04.''', '''
Table3(db, row, new) :: { name : Str }

insert3 : Table3(db, row, new), Code(new) -> Str
insert3 = |Table3.(t), _code| t.name

Order : { id : I64, customer : I64, qty : I64, note ?: Str }
NewOrder : { customer : I64, qty : I64, note ?: Str }

orders3 : Table3(Pg, Order, NewOrder)
orders3 = Table3.({ name: "orders" })

main! = |_| {
	echo!(insert3(orders3, { customer: 1, qtty: 2 }))
	Ok({})
}
'''),
    'p23_today_key_given': ('''# P23 (negative, control for p05): today's shape and the key given.
# Expected: the error text of 0.0.3, to compare with p05.''', '''
Table3(db, row, new) :: { name : Str }

insert3 : Table3(db, row, new), Code(new) -> Str
insert3 = |Table3.(t), _code| t.name

Order : { id : I64, customer : I64, qty : I64, note ?: Str }
NewOrder : { customer : I64, qty : I64, note ?: Str }

orders3 : Table3(Pg, Order, NewOrder)
orders3 = Table3.({ name: "orders" })

main! = |_| {
	echo!(insert3(orders3, { id: 3, customer: 1, qty: 2 }))
	Ok({})
}
'''),
    'p24_nested_reflection': ('''# P24 (positive, a finding): `Code.proxy` of the inferred `new` one call
# deeper. `outer` binds `new` by rule B and passes it to `inner`, a generic
# function of today's shape that reflects its own `new`. p20 showed the
# package's `Sql.insert`, called this way, write the column `id` as
# `DEFAULT`: its reflected insert type had `id`.
# Expected: prints what each level reflects.''', '''
Table3(db, row, new) :: { name : Str }

inner : Table3(db, row, new), Code(new) -> Str
inner = |Table3.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} inner: ${shown(Code.ty_of(p))}"
}

outer : Table(db, { id : k, ..new }), Code(new) -> Str
outer = |Table.(t), code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	same : Table3(db, { id : k, ..new }, new)
	same = Table3.({ name: t.name })
	"outer: ${shown(Code.ty_of(p))}; ${inner(same, code)}"
}

## The same, with the type of `new` passed down as a proxy value.
inner_p : Code.Proxy(new) -> Str
inner_p = |p| "inner_p: ${shown(Code.ty_of(p))}"

outer_p : Table(db, { id : k, ..new }), Code(new) -> Str
outer_p = |Table.(_t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	inner_p(p)
}

## The fix that needs no `new` reflection: the row's type, less `id`.
outer_row : Table(db, { id : k, ..new }), Code(new) -> Str
outer_row = |Table.(_t), _code| {
	p : Code.Proxy({ id : k, ..new })
	p = Code.proxy()
	kept = fields(Code.ty_of(p)).drop_if(|f| f.name == "id").map(|f| f.shown)
	"outer_row: { ${Str.join_with(kept, ", ")} }"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("${outer(orders, { customer: 1, qty: 2 })}\\n")
	echo!("${outer_p(orders, { customer: 1, qty: 2 })}\\n")
	echo!("${outer_row(orders, { customer: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p25_reflection_method_or_function': ('''# P25 (positive, a finding): what `Code.proxy` of the rule-B `new` reflects,
# by the form of the call. The method `insert_new` of the prelude, called as
# a method and as `Table.insert_new(..)`, and a top-level function with the
# same type and body, called as a function. p24 and p19 (top-level
# functions) reflected the whole row, `id` too; p01 and p02 (the method)
# reflected the row without `id`.
# Expected: prints what each form reflects.''', '''
insert_new_fn : Table(db, { id : k, ..new }), Code(new) -> Str
insert_new_fn = |Table.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_new_fn: ${shown(Code.ty_of(p))}"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("method call:    ${orders.insert_new({ customer: 1, qty: 2 })}\\n")
	echo!("qualified call: ${Table.insert_new(orders, { customer: 1, qty: 2 })}\\n")
	echo!("function call:  ${insert_new_fn(orders, { customer: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p26_reflection_function_only': ('''# P26 (positive, a finding): p25's top-level function alone in its file,
# with no method `insert_new` called anywhere (the specialization of one
# cannot be shared with the other).
# Expected: prints what the function reflects.''', '''
insert_new_fn : Table(db, { id : k, ..new }), Code(new) -> Str
insert_new_fn = |Table.(t), _code| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${t.name} insert_new_fn: ${shown(Code.ty_of(p))}"
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("function call:  ${insert_new_fn(orders, { customer: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p27_remover_reflection_forms': ('''# P27 (positive, a finding): p25's question for the remover lambda. The
# methods `insert_without` and `keyed` of the prelude, each called as a
# method and as a qualified function (`Table.insert_without(..)`).
# Expected: prints what each form reflects.''', '''
Order : { order_id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

by_method = orders.keyed(|{ order_id: _, ..r }| r)

by_function = Table.keyed(orders, |{ order_id: _, ..r }| r)

main! = |_| {
	echo!("method call:    ${orders.insert_without(|{ order_id: _, ..r }| r, { customer: 1, qty: 2, note: "n" })}\\n")
	echo!("qualified call: ${Table.insert_without(orders, |{ order_id: _, ..r }| r, { customer: 1, qty: 2, note: "n" })}\\n")
	echo!("keyed, method:   ${by_method.insert({ customer: 1, qty: 2 })}\\n")
	echo!("keyed, function: ${by_function.insert({ customer: 1, qty: 2 })}\\n")
	echo!("keyed, qualified insert: ${Keyed.insert(by_method, { customer: 1, qty: 2 })}\\n")
	Ok({})
}
'''),
    'p28_no_id_function_form': ('''# P28 (negative): p06 in the form of a function call, as `Sql.insert_new(t, x)`
# would be: a composite-key table with no `id`.
# Expected: a type error at the call.''', '''
insert_new_fn : Table(db, { id : k, ..new }), Code(new) -> Str
insert_new_fn = |Table.(t), _code| t.name

Line : { order : I64, line : I64, qty : I64 }

lines : Table(Pg, Line)
lines = Table.({ name: "lines" })

main! = |_| {
	echo!(insert_new_fn(lines, { order: 1, line: 1, qty: 2 }))
	Ok({})
}
'''),
    'p29_missing_function_form': ('''# P29 (negative): p03 in the form of a function call.
# Expected: a type error at the record.''', '''
insert_new_fn : Table(db, { id : k, ..new }), Code(new) -> Str
insert_new_fn = |Table.(t), _code| t.name

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!(insert_new_fn(orders, { customer: 1 }))
	Ok({})
}
'''),
    'p30_value_of_new': ('''# P30 (positive, a check of p25's finding): does the function form also
# get the value of `new` wrong, or only its reflection? A rule-B function
# that reads its `new` value (`Str.inspect`), called as a function and as
# a method; and `Code.proxy` beside it.
# Expected: the same text from both forms.''', '''
inspect_new : Table(db, { id : k, ..new }), new -> Str
inspect_new = |Table.(_t), value| {
	p : Code.Proxy(new)
	p = Code.proxy()
	"${Str.inspect(value)} reflected as ${shown(Code.ty_of(p))}"
}

Holder := [Holder].{
	inspect_new_m : Holder, Table(db, { id : k, ..new }), new -> Str
	inspect_new_m = |_, t, value| inspect_new(t, value)
}

Order : { id : I64, customer : I64, qty : I64, note ?: Str }

orders : Table(Pg, Order)
orders = Table.({ name: "orders" })

main! = |_| {
	echo!("function: ${inspect_new(orders, { customer: 1, qty: 2, note: "n" })}\\n")
	echo!("method:   ${Holder.Holder.inspect_new_m(orders, { customer: 3, qty: 4, note: "m" })}\\n")
	Ok({})
}
'''),
}

for name, (comment, body) in CASES.items():
    with open(name + '.roc', 'w') as f:
        f.write(comment + '\n' + PRELUDE + body)
print('\n'.join(sorted(CASES)))
