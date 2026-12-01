# Must not compile: a reusable query piece that takes a run-time value and
# captures it in its lambda (G5). The chain ends in `Sql.Query`, which is not a
# `Code.Bound`, so the value has nowhere to be bound. The fix is the guide's
# "Reusable pieces": a named row function that takes the value as an argument,
# called inside a lambda written in the statement's own chain.
# Control: tests/must-compile/fragment_capture.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, Post)
posts = Sql.table("posts")

mine : Sql.Query(Pg, Post), I64 -> Sql.Query(Pg, Post)
mine = |q, id| q.filter(|p| p.author == id and p.score > 0)

titles : I64 -> Sql.Prepared(Pg, List(Str))
titles = |id| mine(Sql.from(posts), id).select(|p| p.title).ready()

main! = |_args| Ok({})
