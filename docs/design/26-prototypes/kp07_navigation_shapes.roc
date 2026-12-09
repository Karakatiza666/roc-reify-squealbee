# KP07 (positive, imports the package): the SQL that a `.get()` through a key
# would have to write, built with what 0.0.4 has, to compare the shapes.
#   join:   two fields of the author through one join (what a user writes today)
#   scalar: the same two fields as two correlated scalar subqueries, the form
#           of a `.get()` that writes a subquery per read
#           (`Sql.max_of` over the matching rows stands in for "the one row";
#           it needs an ordered type, so the fields are numbers)
#   left:   a nullable foreign key: the join must become a LEFT JOIN
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []

User : { id : Key(Users, I64), name : Str, karma : I64, age : I64 }
Post : { id : Key(Posts, I64), author : Key(Users, I64), editor : Try(Key(Users, I64), [Null]), title : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

join : {} -> Sql.Prepared(Pg, List({ title : Str, karma : I64, age : I64 }))
join = |{}|
	Sql.from(posts)
		.join(users, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar : {} -> Sql.Prepared(Pg, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar = |{}|
	Sql.from(posts)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

left : {} -> Sql.Prepared(Pg, List({ title : Str, editor : Try(Str, [Null]) }))
left = |{}|
	Sql.from(posts)
		.left_join(users, |p, u| p.editor == Ok(u.id))
		.select(|(p, u)| { title: p.title, editor: u.map_ok(|x| x.name) })
		.ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("join: ${text(join({}))}\n")
	echo!("scalar: ${text(scalar({}))}\n")
	echo!("left: ${text(left({}))}\n")
	Ok({})
}
