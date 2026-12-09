# Control of tests/must-not-compile/key_references_wrong_table.roc: the referenced table of the key in place of the mistake.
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

posts_def : Sql.Defined(Pg)
posts_def = posts.define().primary_key(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done()

main! = |_args| Ok({})
