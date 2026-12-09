# K16b (negative): t1 of k16 alone: a row parameterized by its key type,
# `Author1 : AuthorOf(Key(Author1))`. Expected: recursive alias.

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b
}

# t1
AuthorOf(id) : { id : id, name : Str }
Author1 : AuthorOf(Key(Author1))

main! = |_| Ok({})
