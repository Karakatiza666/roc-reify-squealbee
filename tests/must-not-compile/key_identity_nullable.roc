# Must not compile: `identity` on a nullable key (26 R515).
# Control: tests/must-compile/key_identity_nullable.roc (the key not nullable).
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

Tag := { id : Try(Sql.Key(Tag), [Null]), name : Str }.{
	parser_for : _
}

tags : Sql.Table(Pg, Tag)
tags = Sql.table("tags")

tags_def : Sql.Defined(Pg)
tags_def = tags.define().identity(|t| t.id).done()

main! = |_args| Ok({})
