# Must not compile: `returning_one` on MySQL (19 G27). `Mysql.Caps` has no `returning`.
# Control: tests/must-compile/mysql_returning_one.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(My, Post, NewPost)
posts = Sql.table("posts")

add : Sql.Prepared(My, I64)
add = Sql.insert(posts, { author: 1, title: "a", score: 0 }).returning_one(|p| p.id).ready()

main! = |_args| Ok({})
