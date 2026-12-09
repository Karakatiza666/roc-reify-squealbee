# K01 (question): a phantom key whose parameter is the row alias itself,
# `User : { id : Key(User), .. }`. Is that a recursive alias?

Key(row) := I64.{
	is_eq : _
}

User : { id : Key(User), name : Str }

u : User
u = { id: Key.(1), name: "ada" }

main! = |_| {
	echo!("${Str.inspect(u.name)}\n")
	Ok({})
}
