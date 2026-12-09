# K14n (mixed): the mistakes of the shape of k14. Expected:
#   bad1: `p.author.is(t)`, a topic row: a type error
#   bad2: `p.author == p.id`: a type error (Key(Author) against I64)
#   hole1: `p.author == authors.key(t.id)`, a topic's id through the
#          author table's helper: compiles (the id is a plain I64)
#   hole2: `a.id == t.id`, two own ids of different tables: compiles
#   hole3: `p.author == Key.of(t.id)`: compiles
# The file reports bad1 and bad2 only if the holes compile.

Table(row) :: { name : Str }.{
	key : Table(row), I64 -> Key(row)
	key = |_, n| Key.(n)
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	is : Key({ id : I64, ..r }), { id : I64, ..r } -> Bool
	is = |Key.(k), row| k == row.id

	of : I64 -> Key(row)
	of = |n| Key.(n)
}

Author : { id : I64, name : Str }
Topic : { id : I64, title : Str }
Post : { id : I64, author : Key(Author), title : Str }

authors : Table(Author)
authors = table("authors")

bad1 : Post, Topic -> Bool
bad1 = |p, t| p.author.is(t)

bad2 : Post -> Bool
bad2 = |p| p.author == p.id

hole1 : Post, Topic -> Bool
hole1 = |p, t| p.author == authors.key(t.id)

hole2 : Author, Topic -> Bool
hole2 = |a, t| a.id == t.id

hole3 : Post, Topic -> Bool
hole3 = |p, t| p.author == Key.of(t.id)

main! = |_| Ok({})
