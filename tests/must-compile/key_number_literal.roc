# Control of tests/must-not-compile/key_number_literal.roc: `Sql.Key.of(1)` in place of the mistake.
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

q : {} -> Sql.Prepared(Pg, List(Post))
q = |{}| Sql.from(posts).filter(|p| p.author == Sql.Key.of(1)).ready()

main! = |_args| Ok({})
