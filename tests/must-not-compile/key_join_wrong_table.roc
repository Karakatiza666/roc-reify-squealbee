# Must not compile: a join that compares a foreign key with the key of the wrong table (26 §4.1, F-26.11).
# Control: tests/must-compile/key_join_wrong_table.roc (the key of the right table).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Topic := { id : Sql.Key(Topic), title : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

q : {} -> Sql.Prepared(Pg, List({ a : Str, b : Str }))
q = |{}|
	Sql.from(posts)
		.join(topics, |p, t| p.author == t.id)
		.select(|(p, t)| { a: p.title, b: t.title })
		.ready()

main! = |_args| Ok({})
