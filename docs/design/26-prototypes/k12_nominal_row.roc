# K12 (question): a nominal row can name itself (`User := { id : Key(User), .. }`,
# no recursive alias). Does rule B (`insert_new`) still accept it, and does a
# field read work on it?

Table(db, row) :: { name : Str }.{
	insert_new : Table(db, { id : k, ..new }), Code(new) -> Str
	insert_new = |Table.(t), _code| "${t.name} insert_new"
}

Key(row) := I64.{
	is_eq : _
}

Pg := [Pg]

User := { id : Key(User), name : Str }

users : Table(Pg, User)
users = Table.({ name: "users" })

name_of : User -> Str
name_of = |u| u.name

a : Str
a = users.insert_new({ name: "ada" })

main! = |_| {
	echo!("${a}\n")
	Ok({})
}
