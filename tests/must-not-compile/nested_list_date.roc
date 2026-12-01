# Must not compile: a column type of the package (`Sql.Date`) in a nested
# list: the engines write dates into JSON in different forms (03 R251).
# Control: tests/must-compile/nested_list_date.roc.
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

days : Sql.Prepared(Pg, List({ title : Str, days : List(Sql.Date) }))
days = Sql.from(posts).select_with(|s, p| { title: p.title, days: comments.rows(s).keep_if(|c| c.post == p.id).map(|c| c.day) }).ready()

main! = |_args| Ok({})
