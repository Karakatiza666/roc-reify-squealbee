# K07 (question): can the key's type name its table, so that `references`
# needs no table argument? The phantom is a nominal marker with a static
# method that gives the table handle; the library reaches it through a
# `where` on the phantom, as `Sql` reaches a dialect's `sql_config`.

Table(row) :: { name : Str }.{
	name : Table(row) -> Str
	name = |Table.(t)| t.name

	define : Table(row) -> Def(row)
	define = |Table.(t)| Def.({ table: t.name, refs: [] })
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Key(t) := I64.{
	is_eq : _
}

Def(row) :: { table : Str, refs : List(Str) }.{
	## The target comes from the column's type: `t.table`.
	references : Def(row), (row -> Key(t)), [Cascade, NoAction] -> Def(row) where [t.target : {} -> Str]
	references = |Def.(d), _col, _action| {
		T : t
		Def.({ ..d, refs: d.refs.append(T.target({})) })
	}

	text : Def(row) -> Str
	text = |Def.(d)| "${d.table} -> ${Str.join_with(d.refs, ", ")}"
}

## The marker of the users table. Its one method names the table.
Users := [].{
	target : {} -> Str
	target = |{}| users.name()
}

User : { id : Key(Users), name : Str }
Post : { id : Key([Posts]), author : Key(Users), title : Str }

users : Table(User)
users = table("users")

posts : Table(Post)
posts = table("posts")

posts_def : Def(Post)
posts_def = posts.define().references(|p| p.author, Cascade)

main! = |_| {
	echo!("${posts_def.text()}\n")
	Ok({})
}
