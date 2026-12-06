# P10 (positive): an explicit insert type (`into`, annotated) and a free one
# (`insert_free`). Shows: with the annotation, literals take the column
# type; with no tie, a number literal is a Dec, and a misspelled field is
# no type error (only a check at build could find it).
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

User : { id : I64, email : Str, score : I64, active : Bool }
NewUser : { email : Str, score : I64, active ?: Bool }

users : Table(Pg, User)
users = Table.({ name: "users" })

user_into : Into(Pg, User, NewUser)
user_into = users.into()

main! = |_| {
	echo!("${user_into.insert({ email: "a@b", score: 3 })}\n")
	echo!("${users.insert_free({ email: "a@b", score: 3 })}\n")
	echo!("${users.insert_free({ emial: "a@b", score: 3 })}\n")
	Ok({})
}
