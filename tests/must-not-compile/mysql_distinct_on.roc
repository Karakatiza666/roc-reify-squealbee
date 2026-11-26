# Must not compile: `DISTINCT ON` on MySQL (19 G12, 03 R187). `Mysql.Caps` has no
# `distinct_on` (03 R191).
# Control: tests/must-compile/mysql_distinct_on.roc (the query with `distinct`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Post : { id : I64, author : I64, at : I64 }

posts : Sql.Table(My, Post, Post)
posts = Sql.table("posts")

latest : Sql.Prepared(My, List(Post))
latest = Sql.from(posts).select(|p| p).distinct_on(|p| p.author, Asc).order_by(|p| p.at, Desc).ready()

main! = |_args| Ok({})
