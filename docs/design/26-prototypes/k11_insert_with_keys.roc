# K11: rule B (`insert_new`, 25) with a typed key `id : Key([Users])`, and
# the values of a foreign key column in an insert: another row's key, a
# key made from a run-time number (`Key.of(n)`), a number literal through
# `from_numeral`, and the reflection of the column's type (`Code.ty_of`).

Table(db, row) :: { name : Str }.{
	insert : Table(db, row), Code(row) -> Str
	insert = |Table.(t), _code| {
		p : Code.Proxy(row)
		p = Code.proxy()
		"${t.name} insert: ${shown(Code.ty_of(p))}"
	}

	insert_new : Table(db, { id : k, ..new }), Code(new) -> Str
	insert_new = |Table.(t), _code| {
		p : Code.Proxy({ id : k, ..new })
		p = Code.proxy()
		"${t.name} insert_new: ${shown(Code.ty_of(p))}"
	}
}

Key(t) := I64.{
	is_eq : _
	of : I64 -> Key(t)
	of = |n| Key.(n)
	from_numeral : Numeral -> Try(Key(t), [InvalidNumeral(Str)])
	from_numeral = |n| I64.from_numeral(n).map_ok(|v| Key.(v))
}

shown : Code.Ty -> Str
shown = |ty| match ty {
	Record(fs) => "{ ${Str.join_with(fs.map(|f| "${f.name} : ${shown(f.ty)}"), ", ")} }"
	Named(n, args, backing) => "${n}(${Str.join_with(args.map(shown), ", ")}) over ${shown(backing)}"
	TagUnion(tags) => "[${Str.join_with(tags.map(|t| t.name), ", ")}]"
	I64 => "I64"
	Str => "Str"
	_ => Str.inspect(ty)
}

Pg := [Pg]

User : { id : Key([Users]), name : Str }
Post : { id : Key([Posts]), author : Key([Users]), title : Str }

users : Table(Pg, User)
users = Table.({ name: "users" })

posts : Table(Pg, Post)
posts = Table.({ name: "posts" })

ada : User
ada = { id: Key.of(1), name: "ada" }

a : Str
a = users.insert_new({ name: "ada" })

b : Str
b = posts.insert_new({ author: ada.id, title: "t" })

c : I64 -> Str
c = |n| posts.insert_new({ author: Key.of(n), title: "t" })

d : Str
d = posts.insert_new({ author: 1, title: "t" })

main! = |_| {
	echo!("${a}\n${b}\n${c(3)}\n${d}\n")
	Ok({})
}
