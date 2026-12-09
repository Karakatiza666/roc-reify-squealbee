# K06 (negative): a typed key against a plain `I64` column (design 25 p11's
# second point): `p.author == u.id` with `author : I64`, `id : Key([Users])`.

Key(t) := I64.{
	is_eq : _
}

User : { id : Key([Users]), name : Str }
Post : { id : I64, author : I64, title : Str }

wrong : Post, User -> Bool
wrong = |p, u| p.author == u.id

main! = |_| Ok({})
