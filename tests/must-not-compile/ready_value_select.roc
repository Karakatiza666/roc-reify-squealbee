# Must not compile: `ready_value` after `select`: the read can give any number of rows (03 R232).
# Control: tests/must-compile/ready_value_select.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

title : Sql.Prepared(Pg, Str)
title = Sql.from(posts).select(|p| p.title).ready_value()

main! = |_args| Ok({})
