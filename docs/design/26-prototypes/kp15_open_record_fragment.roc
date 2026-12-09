# KP15 (positive, imports the package; stage K1, 26 §10.1): a reusable
# fragment over an open record (`{ score : I32, ..r } -> Bool`, as in 00
# §3.6) applied to a nominal row. The control is the same fragment on an
# alias row; `typed` is the fragment written for the row type.
#   alias:   the open-record fragment on an alias row (0.0.4's form)
#   nominal: the open-record fragment on a nominal row
#   typed:   the fragment annotated with the nominal row
#   roc:     the open-record fragment called on a nominal row value in Roc
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Plain : { id : I64, score : I32, title : Str }

Post := { id : Sql.Key(Post), score : I32, title : Str }.{
	parser_for : _
}

plains : Sql.Table(Pg, Plain)
plains = Sql.table("plains")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## The open-record fragment.
popular : { score : I32, ..r } -> Bool
popular = |x| x.score > 10

## The fragment for the row type.
popular_post : Post -> Bool
popular_post = |p| p.score > 10

alias : {} -> Sql.Prepared(Pg, List(Plain))
alias = |{}| Sql.from(plains).filter(popular).ready()

nominal : {} -> Sql.Prepared(Pg, List(Post))
nominal = |{}| Sql.from(posts).filter(popular).ready()

typed : {} -> Sql.Prepared(Pg, List(Post))
typed = |{}| Sql.from(posts).filter(popular_post).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("alias: ${text(alias({}))}\n")
	echo!("nominal: ${text(nominal({}))}\n")
	echo!("typed: ${text(typed({}))}\n")
	p : Post
	p = { id: Sql.Key.of(1), score: 20, title: "t" }
	echo!("roc: ${Str.inspect(popular(p))}\n")
	Ok({})
}
