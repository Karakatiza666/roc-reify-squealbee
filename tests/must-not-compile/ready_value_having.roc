# Must not compile: `ready_value` after `totals(..).filter(..)`: the `HAVING` can leave no row (03 R232).
# Control: tests/must-compile/ready_value_having.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

busy : Sql.Prepared(Pg, U64)
busy = Sql.from(posts).totals(|rows| rows.len()).filter(|n| n > 3).ready_value()

main! = |_args| Ok({})
