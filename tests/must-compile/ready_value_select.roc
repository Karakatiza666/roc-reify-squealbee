# Control of tests/must-not-compile/ready_value_select.roc: the same read with `ready_one`, and `ready_value` after `totals`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

title : Sql.Prepared(Pg, Try(Str, [NotFound]))
title = Sql.from(posts).select(|p| p.title).ready_one()

count : Sql.Prepared(Pg, U64)
count = Sql.from(posts).totals(|rows| rows.len()).ready_value()

main! = |_args| Ok({})
