# Control of tests/must-not-compile/map_capture_one_row.roc: the same read with `ready_one()`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

by_id : I64 -> Sql.Prepared(Pg, Try(Post, [NotFound]))
by_id = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

main! = |_args| Ok({})
