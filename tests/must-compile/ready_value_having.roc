# Control of tests/must-not-compile/ready_value_having.roc: the same read with `ready_one`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

busy : Sql.Prepared(Pg, Try(U64, [NotFound]))
busy = Sql.from(posts).totals(|rows| rows.len()).filter(|n| n > 3).ready_one()

main! = |_args| Ok({})
