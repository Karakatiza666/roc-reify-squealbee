# Must not compile: foreign keys in a cycle (05 §4.2, 03 R12) (schema list check):
# `users` references `posts` and `posts` references `users`, so no order
# creates each table after the tables it references.
# Control: tests/must-compile/schema_fk_forward.roc (a table listed before the
# table it references, which `schema_text` now moves down).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str, pinned ?: I64 }

Post : { id : I64, author : I64 }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, Post, { author : I64 })
posts = Sql.table("posts")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).references(|u| u.?pinned, posts, |p| p.id, SetNull).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done()])

main! = |_args| Ok({})
