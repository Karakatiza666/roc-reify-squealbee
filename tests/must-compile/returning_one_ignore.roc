# Control of tests/must-not-compile/returning_one_ignore.roc: `returning_one` after `on_conflict` (an update writes the row), and `returning` after `on_conflict_ignore`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

add : NewPost -> Sql.Prepared(Pg, I64)
add = |p| posts_new.insert(p).on_conflict(|r| r.title, |old, new| { ..old, score: new.score }).returning_one(|r| r.id).ready()

add_new : NewPost -> Sql.Prepared(Pg, List(I64))
add_new = |p| posts_new.insert(p).on_conflict_ignore(|r| r.title).returning(|r| r.id).ready()

main! = |_args| Ok({})

posts_new = posts.without(|{ id: _, ..r }| r)
