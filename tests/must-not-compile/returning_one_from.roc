# Must not compile: `returning_one` after `insert_from` (03 R231).
# Control: tests/must-compile/returning_one_from.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

copy : Sql.Prepared(Pg, I64)
copy = Sql.insert_from(posts, Sql.from(posts).select(|p| { author: p.author, title: p.title, score: p.score })).returning_one(|r| r.id).ready()

main! = |_args| Ok({})
