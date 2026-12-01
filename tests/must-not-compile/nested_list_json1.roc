# Must not compile: a nested list on SQLite without `json1`: it is
# `json_group_array` (03 R253).
# Control: tests/must-compile/nested_list_json1.roc.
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

bodies : Sql.Prepared(Lite, List({ title : Str, bodies : List(Str) }))
bodies = Sql.from(lite_posts).select_with(|s, p| { title: p.title, bodies: lite_comments.rows(s).keep_if(|c| c.post == p.id).map(|c| c.body) }).ready()

main! = |_args| Ok({})
