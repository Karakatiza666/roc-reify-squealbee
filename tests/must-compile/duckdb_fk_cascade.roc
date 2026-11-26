# Control of tests/must-not-compile/duckdb_fk_cascade.roc: the foreign key
# with `NoAction`, which DuckDB has.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(Duck, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Duck, Post, { author : I64 })
posts = Sql.table("posts")

posts_def : Sql.Defined(Duck)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, NoAction).done()

main! = |_args| Ok({})
