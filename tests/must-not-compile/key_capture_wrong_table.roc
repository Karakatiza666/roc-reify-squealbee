# Must not compile: a filter on a captured key of the wrong table (26 §4.1).
# Control: tests/must-compile/key_capture_wrong_table.roc (a captured key of the right table).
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

q : Sql.Key(Post) -> Sql.Prepared(Pg, List(Post))
q = |who| Sql.from(posts).filter(|p| p.author == who).ready()

main! = |_args| Ok({})
