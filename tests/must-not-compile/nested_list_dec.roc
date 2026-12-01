# Must not compile: a `Dec` in a nested list: a JSON number does not keep
# its digits (03 R251).
# Control: tests/must-compile/nested_list_dec.roc.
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

amounts : Sql.Prepared(Pg, List({ title : Str, amounts : List({ id : I64, cents : Dec }) }))
amounts = Sql.from(posts).select_with(|s, p| { title: p.title, amounts: comments.rows(s).keep_if(|c| c.post == p.id).map(|c| { id: c.id, cents: c.cents }) }).ready()

main! = |_args| Ok({})
