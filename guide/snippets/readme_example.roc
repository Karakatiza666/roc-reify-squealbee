# The README example (the cut `example`), with a use site. Run: roc guide/snippets/readme_example.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

# snippet: example
# A function's type annotation is optional: the commented one can be left out.
Pg : Postgres.Db({})

# Each row names itself in its key, so `p.author == a.id` is checked: an
# author's key is never a post's. `parser_for : _` lets a read return the row.
Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

# top_posts : I32, U64 -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
top_posts = |min, n|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.score >= min)
		.order_by(|(p, _)| p.score, Desc)
		.limit(n)
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

# snippet end: example

# The use site fixes the result type.
query : Sql.Prepared(Pg, List({ title : Str, by : Str }))
query = top_posts(10, 5)

main! = |_args| {
	match query.to_sql() {
		Ok(steps) => for step in steps {
			echo!(step.sql)
		}
		Err(_) => echo!("error")
	}
	Ok({})
}
