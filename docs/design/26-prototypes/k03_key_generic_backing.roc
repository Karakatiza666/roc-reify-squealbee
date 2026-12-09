# K03 (question): a key nominal over any storage type, `Key(t, k) := k`,
# with derived `is_eq`, `to_hash` and `to_inspect`.

Key(t, k) := k.{
	is_eq : _
	to_hash : _
}

Users := [Users]

User : { id : Key(Users, I64), name : Str }
Post : { id : Key([Posts], I64), author : Key(Users, I64), title : Str }

u : User
u = { id: Key.(1), name: "ada" }

p : Post
p = { id: Key.(7), author: Key.(1), title: "t" }

ok : Bool
ok = p.author == u.id

main! = |_| {
	echo!("${Str.inspect(ok)}\n")
	Ok({})
}
