# Control of tests/must-not-compile/schema_fk_type.roc: the foreign key column with the referenced column's type.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, Post, { author : I64 })
posts = Sql.table("posts")

posts_def : Sql.Defined(Pg)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done()

main! = |_args| Ok({})
