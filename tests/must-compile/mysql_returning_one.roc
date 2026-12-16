# Control of tests/must-not-compile/mysql_returning_one.roc: the insert with no `RETURNING`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

posts : Sql.Table(My, Post)
posts = Sql.table("posts")

add : Sql.Prepared(My, Sql.Written)
add = posts_new.insert({ author: 1, title: "a", score: 0 }).ready()

main! = |_args| Ok({})

posts_new = posts.without(|{ id: _, ..r }| r)
