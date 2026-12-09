# Must not compile: a typed key against a plain column, a table not yet moved to keys (26 §4.1, §8.1).
# Control: tests/must-compile/key_against_plain.roc (the plain column made a key).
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

Legacy : { id : I64, owner : I64 }

legacy : Sql.Table(Pg, Legacy)
legacy = Sql.table("legacy")

q : {} -> Sql.Prepared(Pg, List({ a : I64, b : Str }))
q = |{}|
	Sql.from(legacy)
		.join(authors, |l, a| l.owner == a.id)
		.select(|(l, a)| { a: l.id, b: a.name })
		.ready()

main! = |_args| Ok({})
