# Control of tests/must-not-compile/fk_name_too_long.roc: a foreign key name
# of 63 bytes, the longest one.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

Post : { id : I64, author : I64 }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

posts_def : Sql.Defined(Pg)
posts_def = posts.define().identity(|p| p.id).references_with(|p| p.author, users, |u| u.id, { on_delete: Cascade, name: "posts_author_references_the_user_who_wrote_the_post_in_the_blog" }).done()

main! = |_args| Ok({})
