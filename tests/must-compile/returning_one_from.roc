# Control of tests/must-not-compile/returning_one_from.roc: `returning` after `insert_from`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

copy : Sql.Prepared(Pg, List(I64))
copy = Sql.insert_from(posts, Sql.from(posts).select(|p| { author: p.author, title: p.title, score: p.score })).returning(|r| r.id).ready()

main! = |_args| Ok({})
