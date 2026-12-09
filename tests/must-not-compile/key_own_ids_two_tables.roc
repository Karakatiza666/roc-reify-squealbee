# Must not compile: a join that compares the own keys of two tables (26 §12.3).
# Control: tests/must-compile/key_own_ids_two_tables.roc (a foreign key against the key it references).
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
	Sql.from(authors)
		.join(topics, |a, t| a.id == t.id)
		.select(|(a, t)| { a: a.name, b: t.title })
		.ready()

main! = |_args| Ok({})
