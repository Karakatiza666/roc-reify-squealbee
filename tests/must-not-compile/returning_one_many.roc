# Must not compile: `returning_one` after `insert_many` of a captured list (03 R231).
# Control: tests/must-compile/returning_one_many.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

add_all : List(NewPost) -> Sql.Prepared(Pg, I64)
add_all = |ps| Sql.insert_many(posts, ps).returning_one(|r| r.id).ready()

main! = |_args| Ok({})
