# Must not compile: a foreign key between columns of different types (05 §4.2, check 1 (keys)).
# Control: tests/must-compile/schema_fk_type.roc (the foreign key column with the referenced column's type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I32 }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, Post, { author : I32 })
posts = Sql.table("posts")

posts_def : Sql.Defined(Pg)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done()

main! = |_args| Ok({})
