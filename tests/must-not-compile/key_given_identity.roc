# Must not compile: `identity` on a key that the app gives (`Sql.KeyOf(Post, I64)`): an identity is generated (27 R535).
# Control: tests/must-compile/key_given_identity.roc (`Sql.Key(Post)`, a generated key).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Post := { id : Sql.KeyOf(Post, I64), title : Str }.{
	parser_for : _
}

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

posts_def : Sql.Defined(Pg)
posts_def = posts.define().identity(|p| p.id).done()

main! = |_args| Ok({})
