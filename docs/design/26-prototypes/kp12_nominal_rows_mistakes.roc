# KP12 (mixed, imports the package): nominal rows (kp11) against the
# mistakes of kp03, a self-referencing foreign key, and how loosely a
# nominal row unifies with a record. Expected errors: e1 to e3. The rest
# should build; any error there is a finding.
#   e1: a join on the wrong table's key
#   e2: an insert value of the wrong table
#   e3: a record type that names the row's fields is not the row
#   s1: `boss : Try(Key(Employee), [Null])` inside `Employee` (no recursive alias)
#   s2: a join of an employee with its boss
#   l1: a whole row from a record literal, inserted with `Sql.insert`
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	of : I64 -> Key(row)
	of = |n| Key.(n)

	encoder_for : _
	parser_for : _
}

Author := { id : Key(Author), name : Str }.{
	parser_for : _
	encoder_for : _
}

Topic := { id : Key(Topic), name : Str }.{
	parser_for : _
	encoder_for : _
}

Post := { id : Key(Post), author : Key(Author), title : Str }.{
	parser_for : _
	encoder_for : _
}

Employee := { id : Key(Employee), name : Str, boss : Try(Key(Employee), [Null]) }.{
	parser_for : _
	encoder_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

employees : Sql.Table(Pg, Employee)
employees = Sql.table("employees")

e1 = |{}|
	Sql.from(posts)
		.join(topics, |p, t| p.author == t.id)
		.select(|(p, t)| { a: p.title, b: t.name })
		.ready()

e2 : Post -> Sql.Prepared(Pg, Sql.Written)
e2 = |other| Sql.insert_new(posts, { author: other.id, title: "t" }).ready()

e3 : { id : Key(Author), name : Str } -> Author
e3 = |r| r

s2 : {} -> Sql.Prepared(Pg, List({ name : Str, boss : Str }))
s2 = |{}|
	Sql.from(employees)
		.join(employees, |e, b| e.boss == Ok(b.id))
		.select(|(e, b)| { name: e.name, boss: b.name })
		.ready()

l1 : Str -> Sql.Prepared(Pg, Sql.Written)
l1 = |t| {
	row : Post
	row = { id: Key.of(1), author: Key.of(2), title: t }
	Sql.insert(posts, row).ready()
}

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("s2: ${text(s2({}))}\n")
	echo!("l1: ${text(l1("t"))}\n")
	Ok({})
}
