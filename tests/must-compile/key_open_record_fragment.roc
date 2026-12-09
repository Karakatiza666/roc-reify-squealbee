# A helper over an open record (`{ score : I32, ..r } -> Bool`) takes a
# nominal row whose record has those fields (26 §10.1, F-26.37): in a
# `filter` lambda, passed as the lambda itself, and called in Roc. The SQL is
# that of the same helper on an alias row.
app [main!] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Plain : { id : I64, score : I32, title : Str }

Post := { id : Sql.Key(Post), score : I32, title : Str }.{
	parser_for : _
}

plains : Sql.Table(Pg, Plain)
plains = Sql.table("posts")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## The helper over an open record.
popular : { score : I32, ..r } -> Bool
popular = |x| x.score > 10

alias : Sql.Prepared(Pg, List(Plain))
alias = Sql.from(plains).filter(popular).ready()

passed : Sql.Prepared(Pg, List(Post))
passed = Sql.from(posts).filter(popular).ready()

called : Sql.Prepared(Pg, List(Post))
called = Sql.from(posts).filter(|p| popular(p) and p.title != "").ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(_) => "error"
}

expect text(passed) == text(alias)
expect text(passed) == "SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"score\" AS \"score\", \"t1\".\"title\" AS \"title\" FROM \"posts\" AS \"t1\" WHERE (10 < \"t1\".\"score\")"
expect text(called).ends_with("WHERE ((10 < \"t1\".\"score\") AND (NOT (\"t1\".\"title\" = '')))")

expect {
	p : Post
	p = { id: Sql.Key.of(1), score: 20, title: "t" }
	popular(p)
}

main! = |_args| Ok({})
