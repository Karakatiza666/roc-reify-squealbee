# Must compile: the control of tests/must-not-compile/nested_list_in_list.roc, with the
# nested list taken out or made of values that have the form.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Post : { id : I64, title : Str }

Comment : { id : I64, post : I64, body : Str, raw : List(U8), cents : Dec, day : Sql.Date }

Reply : { id : I64, comment : I64, body : Str }

posts : Sql.Table(Pg, Post, Post)
posts = Sql.table("posts")

comments : Sql.Table(Pg, Comment, Comment)
comments = Sql.table("comments")

replies : Sql.Table(Pg, Reply, Reply)
replies = Sql.table("replies")

lite_posts : Sql.Table(Lite, Post, Post)
lite_posts = Sql.table("posts")

LiteComment : { id : I64, post : I64, body : Str }

lite_comments : Sql.Table(Lite, LiteComment, LiteComment)
lite_comments = Sql.table("comments")

threads : Sql.Prepared(Pg, List({ title : Str, comments : List({ body : Str }) }))
threads = Sql.from(posts).select_with(|s, p| { title: p.title, comments: comments.rows(s).keep_if(|c| c.post == p.id).map(|c| { body: c.body }) }).ready()

main! = |_args| Ok({})
