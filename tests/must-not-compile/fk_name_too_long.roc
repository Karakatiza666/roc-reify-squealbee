# Must not compile: a foreign key name of 64 bytes (27 K6). A name is 1 to
# 63 letters, digits and `_` on every dialect (PostgreSQL's limit), so that
# a schema keeps its names on each engine: the definition is refused when it
# is evaluated.
# Control: tests/must-compile/fk_name_too_long.roc (a name of 63 bytes).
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
posts_def = posts.define().identity(|p| p.id).references_with(|p| p.author, users, |u| u.id, { on_delete: Cascade, name: "posts_author_references_the_user_who_wrote_the_post_in_the_blogs" }).done()

main! = |_args| Ok({})
