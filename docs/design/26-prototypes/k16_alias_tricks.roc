# K16 (question): tricks for an alias row whose own id names the row.
#   t1: a row parameterized by its key type, `AuthorOf(id)`, then
#       `Author : AuthorOf(Key(Author))` (still the alias inside itself?)
#   t2: the phantom is the row less its id, `Key(AuthorData)` with
#       `AuthorData : { name : Str }` (no recursion; but structural)
#   t3: the phantom is a nominal over the row, `AuthorRow := Author`
#       (recursion through a nominal)
#   t4: the hole of t2: two tables with the same non-key fields
# Each part is in its own definitions; the errors name the part.

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	of : I64 -> Key(row)
	of = |n| Key.(n)
}

# t1 is in k16b (recursive alias).

# t2
AuthorData : { name : Str }
Author2 : { id : Key(AuthorData), name : Str }
Post2 : { id : I64, author : Key(AuthorData) }

t2 : Post2, Author2 -> Bool
t2 = |p, a| p.author == a.id

# t3
AuthorRow := Author3
Author3 : { id : Key(AuthorRow), name : Str }
Post3 : { id : I64, author : Key(AuthorRow) }

t3 : Post3, Author3 -> Bool
t3 = |p, a| p.author == a.id

# t4: a tag table whose only other field is also `name : Str`.
Tag2 : { id : Key({ name : Str }), name : Str }

t4 : Post2, Tag2 -> Bool
t4 = |p, t| p.author == t.id

main! = |_| {
	a : Author2
	a = { id: Key.of(1), name: "ada" }
	p : Post2
	p = { id: 1, author: Key.of(1) }
	echo!("${Str.inspect(t2(p, a))}\n")
	Ok({})
}
