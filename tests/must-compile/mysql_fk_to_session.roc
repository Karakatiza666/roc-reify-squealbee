# Control of tests/must-not-compile/mysql_fk_to_session.roc: both tables of
# `Sql.table_in`, so the foreign key names the referenced table's database.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(My, User, { name : Str })
users = Sql.table_in("people", "users")

posts : Sql.Table(My, Post, { author : I64 })
posts = Sql.table_in("blog", "posts")

posts_def : Sql.Defined(My)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done()

main! = |_args| Ok({})
