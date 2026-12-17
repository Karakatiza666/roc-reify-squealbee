# Control of tests/must-not-compile/duckdb_on_update_cascade.roc: the
# foreign key with `on_update: Restrict`, which DuckDB writes `NO ACTION`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(Duck, User)
users = Sql.table("users")

posts : Sql.Table(Duck, Post)
posts = Sql.table("posts")

posts_def : Sql.Defined(Duck)
posts_def = posts.define().identity(|p| p.id).references_with(|p| p.author, users, |u| u.id, { on_delete: NoAction, on_update: Restrict }).done()

main! = |_args| Ok({})
