# K09: `references` with one type variable for both sides. Today's form
# (`Code(row -> k)` and `Code(other -> k2)`) accepts any pair; with a typed
# key the two lambdas must give the same `Key(t)`. Also a short form for a
# target whose key is `id`: the type of the table ties `t`.
# Positive here; the negative cases are k09n1 to k09n3.

Table(row) :: { name : Str }.{
	define : Table(row) -> Def(row)
	define = |Table.(t)| Def.({ table: t.name, refs: [] })
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Key(t) := I64.{
	is_eq : _
}

Def(row) :: { table : Str, refs : List(Str) }.{
	## Today's shape: `k` and `k2` independent.
	references_today : Def(row), Code(row -> k), Table(other), Code(other -> k2), [Cascade, NoAction] -> Def(row)
	references_today = |Def.(d), _ours, Table.(o), _theirs, _action| Def.({ ..d, refs: d.refs.append(o.name) })

	## The typed shape: the same `k` on both sides.
	references : Def(row), Code(row -> k), Table(other), Code(other -> k), [Cascade, NoAction] -> Def(row)
	references = |Def.(d), _ours, Table.(o), _theirs, _action| Def.({ ..d, refs: d.refs.append(o.name) })

	## The short form: the target's key is its field `id`.
	references_id : Def(row), Code(row -> Key(t)), Table({ id : Key(t), ..other }), [Cascade, NoAction] -> Def(row)
	references_id = |Def.(d), _ours, Table.(o), _action| Def.({ ..d, refs: d.refs.append(o.name) })

	text : Def(row) -> Str
	text = |Def.(d)| "${d.table} -> ${Str.join_with(d.refs, ", ")}"
}

User : { id : Key([Users]), name : Str }
Post : { id : Key([Posts]), author : Key([Users]), editor : Try(Key([Users]), [Null]), title : Str }
Account : { account_no : Key([Accounts]), owner : Key([Users]) }

users : Table(User)
users = table("users")

posts : Table(Post)
posts = table("posts")

accounts : Table(Account)
accounts = table("accounts")

posts_def : Def(Post)
posts_def = posts.define()
	.references(|p| p.author, users, |u| u.id, Cascade)
	.references_id(|p| p.author, users, Cascade)

accounts_def : Def(Account)
accounts_def = accounts.define().references_id(|a| a.owner, users, NoAction)

main! = |_| {
	echo!("${posts_def.text()}\n${accounts_def.text()}\n")
	Ok({})
}
