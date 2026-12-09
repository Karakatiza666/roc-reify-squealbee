# KP08 (question, imports the package): can a join that infers its `ON` from
# a key be written in user code, on top of `join`? `join_key(q, users, |p| p.author)`
# would mean `q.join(users, |p, u| col(p) == u.id)`. The column lambda is a
# `Code` description; calling it inside another lambda is the question.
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

User : { id : Key(Users, I64), name : Str }
Post : { id : Key(Posts, I64), author : Key(Users, I64), title : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

join_key : Sql.Query(db, row), Sql.Table(db, { id : Key(t, k), ..o }), (row -> Key(t, k)) -> Sql.Query(db, (row, { id : Key(t, k), ..o })) where [k.is_eq : k, k -> Bool]
join_key = |q, target, col| q.join(target, |r, o| col(r) == o.id)

q1 : {} -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
q1 = |{}|
	Sql.from(posts)
		|> join_key(users, |p| p.author)
		|> Sql.Query.select(|(p, u)| { title: p.title, by: u.name })
		|> Sql.Selected.ready

main! = |_args| {
	match q1({}).to_sql() {
		Ok(steps) => echo!("${Str.join_with(steps.map(|s| s.sql), "; ")}\n")
		Err(_) => echo!("error\n")
	}
	Ok({})
}
