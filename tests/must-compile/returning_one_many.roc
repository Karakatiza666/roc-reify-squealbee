# Control of tests/must-not-compile/returning_one_many.roc: `returning_one` after `insert` of one captured record, and `returning` after `insert_many`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

post_new = posts.without(|{ id: _, ..r }| r)

add : NewPost -> Sql.Prepared(Pg, I64)
add = |p| posts_new.insert(p).returning_one(|r| r.id).ready()

add_all : List(NewPost) -> Sql.Prepared(Pg, List(I64))
add_all = |ps| post_new.insert_many(ps).returning(|r| r.id).ready()

main! = |_args| Ok({})

posts_new = posts.without(|{ id: _, ..r }| r)
