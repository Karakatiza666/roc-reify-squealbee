# KP12b (positive, imports the package): the parts of kp12 that build
# (s1, s2, l1), with `parser_for` as the only opt-in of the rows: does a
# captured whole row (l1) need `encoder_for`?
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
}

Topic := { id : Key(Topic), name : Str }.{
	parser_for : _
}

Post := { id : Key(Post), author : Key(Author), title : Str }.{
	parser_for : _
}

Employee := { id : Key(Employee), name : Str, boss : Try(Key(Employee), [Null]) }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

employees : Sql.Table(Pg, Employee)
employees = Sql.table("employees")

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
