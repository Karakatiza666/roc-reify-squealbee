# Must not compile: `ON DELETE SET DEFAULT` on MySQL (19 G38): InnoDB rejects it, so the schema is refused when it is evaluated.
# Control: tests/must-compile/mysql_fk_set_default.roc (the foreign key with `SetNull`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : Try(I64, [Null]) }

users : Sql.Table(My, User, { name : Str })
users = Sql.table("users")

posts : Sql.Table(My, Post, { author : Try(I64, [Null]) })
posts = Sql.table("posts")

posts_def : Sql.Defined(My)
posts_def = posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, SetDefault).done()

main! = |_args| Ok({})
