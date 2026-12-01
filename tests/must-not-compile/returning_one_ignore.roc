# Must not compile: `returning_one` after `on_conflict_ignore`: the insert can write no row (03 R231).
# Control: tests/must-compile/returning_one_ignore.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

add : NewPost -> Sql.Prepared(Pg, I64)
add = |p| Sql.insert(posts, p).on_conflict_ignore(|r| r.title).returning_one(|r| r.id).ready()

main! = |_args| Ok({})
