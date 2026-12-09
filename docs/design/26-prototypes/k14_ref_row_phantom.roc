# K14 (positive): SurrealDB's shape in SQL. The own id stays a plain `I64`;
# a foreign key is `Key(Author)`, the referenced row alias as the phantom
# (k02). A join compares with `p.author.is(a)`, which takes the whole row
# and reads its `id`; a typed key comes from the table (`authors.key(n)`).

Table(row) :: { name : Str }.{
	## A typed key of this table from a plain value.
	key : Table(row), I64 -> Key(row)
	key = |_, n| Key.(n)
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	## The foreign key points at this row: the row's `id` is the key.
	is : Key({ id : I64, ..r }), { id : I64, ..r } -> Bool
	is = |Key.(k), row| k == row.id

	value : Key(row) -> I64
	value = |Key.(n)| n
}

Author : { id : I64, name : Str }
Post : { id : I64, author : Key(Author), editor : Try(Key(Author), [Null]), title : Str }

authors : Table(Author)
authors = table("authors")

a : Author
a = { id: 1, name: "ada" }

p : Post
p = { id: 7, author: authors.key(1), editor: Err(Null), title: "t" }

joined : Bool
joined = p.author.is(a)

by_key : Bool
by_key = p.author == authors.key(a.id)

edited : Bool
edited = match p.editor {
	Ok(e) => e.is(a)
	Err(Null) => Bool.False
}

main! = |_| {
	echo!("${Str.inspect(joined)} ${Str.inspect(by_key)} ${Str.inspect(edited)}\n")
	Ok({})
}
