# Must not compile: the rows of a group as a nested list: only another
# table's rows (`rows(s)`) have the form (03 R250).
# Control: tests/must-compile/nested_list_group.roc.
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

bodies : Sql.Prepared(Pg, List({ post : I64, bodies : List(Str) }))
bodies = Sql.from(comments).group_by(|c| c.post).aggregate(|post, rows| { post, bodies: rows.map(|c| c.body) }).ready()

main! = |_args| Ok({})
