# Control of tests/must-not-compile/key_join_wrong_table.roc: the key of the right table in place of the mistake.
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
		.join(authors, |p, a| p.author == a.id)
		.select(|(p, a)| { a: p.title, b: a.name })
		.ready()

main! = |_args| Ok({})
