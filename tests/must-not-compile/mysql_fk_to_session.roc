# Must not compile: a table of another MySQL database (`Sql.table_in`) with a
# foreign key to a table of `Sql.table` (03 R459): MySQL looks for the
# unqualified name in the referencing table's own database (error 1824).
# Control: tests/must-compile/mysql_fk_to_session.roc (both tables of `Sql.table_in`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(My, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(My, Post, { author : I64 })
posts = Sql.table_in("blog", "posts")

posts_def : Sql.Defined(My)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).done()

main! = |_args| Ok({})
