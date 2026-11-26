# Control of tests/must-not-compile/mssql_distinct_on.roc: the query with
# `distinct` in place of `distinct_on`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Post : { id : I64, author : I64, at : I64 }

posts : Sql.Table(Ms, Post, Post)
posts = Sql.table("posts")

latest : Sql.Prepared(Ms, List(Post))
latest = Sql.from(posts).select(|p| p).distinct().order_by(|p| p.at, Desc).ready()

main! = |_args| Ok({})
