# Must not compile: `DISTINCT ON` on SQL Server (19 §3.5, 03 R182). `Mssql.Caps` has no
# `distinct_on` (03 R191).
# Control: tests/must-compile/mssql_distinct_on.roc (the query with `distinct`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Post : { id : I64, author : I64, at : I64 }

posts : Sql.Table(Ms, Post, Post)
posts = Sql.table("posts")

latest : Sql.Prepared(Ms, List(Post))
latest = Sql.from(posts).select(|p| p).distinct_on(|p| p.author, Asc).order_by(|p| p.at, Desc).ready()

main! = |_args| Ok({})
