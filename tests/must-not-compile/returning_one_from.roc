# Must not compile: `returning_one` after `insert_from` (03 R231).
# Control: tests/must-compile/returning_one_from.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

post_new = posts.without(|{ id: _, ..r }| r)

copy : Sql.Prepared(Pg, I64)
copy = post_new.insert_from(Sql.from(posts).select(|p| { author: p.author, title: p.title, score: p.score })).returning_one(|r| r.id).ready()

main! = |_args| Ok({})
