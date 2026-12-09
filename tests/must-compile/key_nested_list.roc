# Control of keys in nested lists (26 R514): a nested list of keys, of a
# record with a key, and of nullable keys. Each statement is rendered in a
# top-level constant, so a refusal of the translator would stop the build.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), editor : Try(Sql.Key(Author), [Null]), title : Str }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

keys : Sql.Prepared(Pg, List({ name : Str, posts : List(Sql.Key(Post)) }))
keys = Sql.from(authors).select_with(|s, a| { name: a.name, posts: posts.rows(s).keep_if(|p| p.author == a.id).sort_by(|p| p.id).map(|p| p.id) }).ready()

records : Sql.Prepared(Pg, List({ name : Str, posts : List({ id : Sql.Key(Post), title : Str }) }))
records = Sql.from(authors).select_with(|s, a| { name: a.name, posts: posts.rows(s).keep_if(|p| p.author == a.id).map(|p| { id: p.id, title: p.title }) }).ready()

editors : Sql.Prepared(Pg, List({ name : Str, editors : List(Try(Sql.Key(Author), [Null])) }))
editors = Sql.from(authors).select_with(|s, a| { name: a.name, editors: posts.rows(s).keep_if(|p| p.author == a.id).map(|p| p.editor) }).ready()

main! = |_args| Ok({})
