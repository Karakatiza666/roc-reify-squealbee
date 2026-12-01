# Must not compile: `Prepared.map` in a chain whose lambda captures a run-time value (G3,
# probe p9). The compiler names the filter lambda, which reads `id`; the
# cause is the `map` at the end of the chain. `ready_one()` is the one-row read.
# Control: tests/must-compile/map_capture_one_row.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

by_id : I64 -> Sql.Prepared(Pg, Try(Post, [NotFound]))
by_id = |id| Sql.from(posts).filter(|p| p.id == id).ready().map(|rows| rows.first().map_err(|_| NotFound))

main! = |_args| Ok({})
