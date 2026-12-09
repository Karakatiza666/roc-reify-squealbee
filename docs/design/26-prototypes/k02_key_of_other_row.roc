# K02: a phantom key whose parameter is another table's row alias, on a
# foreign key column only: `Post : { author : Key(User) }`, where `User`
# keeps `id : I64`. Compiles? And the compare with the plain key?

Key(row) := I64.{
	is_eq : _
}

User : { id : I64, name : Str }
Post : { id : I64, author : Key(User), title : Str }

p : Post
p = { id: 1, author: Key.(1), title: "t" }

u : User
u = { id: 1, name: "ada" }

## The foreign key against its own type: fine.
same : Bool
same = p.author == p.author

main! = |_| {
	echo!("${Str.inspect(same)} ${u.name}\n")
	Ok({})
}
