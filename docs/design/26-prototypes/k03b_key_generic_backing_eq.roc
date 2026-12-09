# K03b: `Key(t, k) := k` with `is_eq` and `to_hash` written by hand, with a
# `where` on `k` (K03 shows that the derived ones refuse a type-variable
# backing). Storage types I64, Str and a nominal (a stand-in UUID).

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	of : k -> Key(t, k)
	of = |v| Key.(v)

	value : Key(t, k) -> k
	value = |Key.(v)| v
}

Uuid := Str.{
	is_eq : _
}

User : { id : Key([Users], I64), name : Str }
Post : { id : Key([Posts], Uuid), author : Key([Users], I64), title : Str }
Tag : { name : Key([Tags], Str) }

u : User
u = { id: Key.of(1), name: "ada" }

p : Post
p = { id: Key.of(Uuid.("x")), author: Key.of(1), title: "t" }

t : Tag
t = { name: Key.of("roc") }

ok : Bool
ok = p.author == u.id and t.name == Key.of("roc")

main! = |_| {
	echo!("${Str.inspect(ok)} ${p.author.value().to_str()}\n")
	Ok({})
}
