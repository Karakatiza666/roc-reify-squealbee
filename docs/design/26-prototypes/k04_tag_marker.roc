# K04: the phantom is a structural tag that names the table, `Key([Users])`.
# No declaration besides the row. Positive part: compare a foreign key with
# the key it points at; a `Dict` keyed by ids; a key from a literal.

Key(t) := I64.{
	is_eq : _
	to_hash : _
	of : I64 -> Key(t)
	of = |n| Key.(n)
	value : Key(t) -> I64
	value = |Key.(n)| n
}

User : { id : Key([Users]), name : Str }
Post : { id : Key([Posts]), author : Key([Users]), title : Str }

u : User
u = { id: Key.of(1), name: "ada" }

p : Post
p = { id: Key.of(7), author: u.id, title: "t" }

ok : Bool
ok = p.author == u.id

by_id : Dict(Key([Users]), Str)
by_id = Dict.empty({}).insert(u.id, u.name)

main! = |_| {
	echo!("${Str.inspect(ok)} ${Str.inspect(by_id.get(p.author))} ${p.author.value().to_str()}\n")
	Ok({})
}
