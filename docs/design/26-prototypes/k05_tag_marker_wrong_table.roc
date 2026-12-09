# K05 (negative): with `Key([Users])` and `Key([Posts])`, the compare of a
# post's author with a post's id must be a type error.

Key(t) := I64.{
	is_eq : _
	of : I64 -> Key(t)
	of = |n| Key.(n)
}

User : { id : Key([Users]), name : Str }
Post : { id : Key([Posts]), author : Key([Users]), title : Str }

wrong : Post, Post -> Bool
wrong = |a, b| a.author == b.id

main! = |_| Ok({})
