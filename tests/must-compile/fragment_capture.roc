# Control of tests/must-not-compile/fragment_capture.roc: the piece is a named
# row function that takes the value as an argument, called inside the lambda
# of the statement's own chain.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, Post)
posts = Sql.table("posts")

mine : Post, I64 -> Bool
mine = |p, id| p.author == id and p.score > 0

titles : I64 -> Sql.Prepared(Pg, List(Str))
titles = |id| Sql.from(posts).filter(|p| mine(p, id)).select(|p| p.title).ready()

main! = |_args| Ok({})
