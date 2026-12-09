# KP04 (negative at build, imports the package): 0.0.4's `references`
# already compares the reflected types of both sides at `done()`
# (Schema.roc, "Foreign keys: the types on both sides"). With typed keys,
# does that check catch a `references` to the wrong table, with today's
# signature (independent `k` and `k2`)? Expected: the build stops in the
# definition with the two types named.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []
Topics := []

Post : { id : Key(Posts, I64), author : Key(Users, I64), title : Str }
Topic : { id : Key(Topics, I64), title : Str }

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts_def : Sql.Defined(Pg)
posts_def = posts.define().primary_key(|p| p.id).references(|p| p.author, topics, |t| t.id, Cascade).done()

main! = |_args| {
	echo!("${Sql.schema_text([posts_def])}\n")
	Ok({})
}
