# Control of tests/must-not-compile/schema_fk_cycle.roc: one foreign key, from a
# table listed before the table it references. `schema_text` writes the
# referenced table first (03 R12) and keeps list order otherwise.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

Tag : { id : I64, label : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, Post, { author : I64 })
posts = Sql.table("posts")

tags : Sql.Table(Pg, Tag, { label : Str })
tags = Sql.table("tags")

snapshot : Str
snapshot = Sql.schema_text([tags.define().identity(|t| t.id).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done(), users.define().identity(|u| u.id).done()])

expect snapshot.split_on("\n").map(|l| l.split_on(" (").first() ?? "") == ["CREATE TABLE \"tags\"", "CREATE TABLE \"users\"", "CREATE TABLE \"posts\"", ""]

main! = |_args| Ok({})
