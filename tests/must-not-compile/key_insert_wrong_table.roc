# Must not compile: an insert whose foreign key is a key of the wrong table, a post's own key as its author (26 §4.1).
# Control: tests/must-compile/key_insert_wrong_table.roc (the author's key).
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

q : Post -> Sql.Prepared(Pg, Sql.Written)
q = |other| Sql.insert_new(posts, { author: other.id, title: "t" }).ready()

main! = |_args| Ok({})
