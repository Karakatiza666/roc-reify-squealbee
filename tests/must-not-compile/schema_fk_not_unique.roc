# Must not compile: a foreign key to columns that are not a key of their table (05 §4.2) (schema list check).
# Control: tests/must-compile/schema_fk_not_unique.roc (the referenced column made unique).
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
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.name, Cascade).done()])

main! = |_args| Ok({})
