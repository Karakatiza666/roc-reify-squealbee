# Must not compile: a foreign key to the key of a `unique_index` (03 R192), on every
# dialect: SQL Server does not let a foreign key reference a filtered index (1776).
# Control: tests/must-compile/schema_fk_unique_index.roc (the key made `unique`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, Post, { author : Str })
posts = Sql.table("posts")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).unique_index(|u| u.name).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.name, Cascade).done()])

main! = |_args| Ok({})
