# Reads: each chain is a Roc lambda that the compiler translates to SQL for
# the dialect of the table's database type. Run: roc docs/guide/snippets/queries.roc
app [] { sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author : { id : I64, name : Str }

NewAuthor : { name : Str }

Post : { id : I64, author : I64, title : Str, score : I32 }

NewPost : { author : I64, title : Str, score : I32 }

authors : Sql.Table(Pg, Author, NewAuthor)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post, NewPost)
posts = Sql.table("posts")

# snippet: read
## The run-time values (`min`, `n`) are captures of the lambdas, or the
## value of `limit`: each one becomes a bound parameter.
top_posts : I32, U64 -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
top_posts = |min, n|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.score >= min)
		.order_by(|(p, _)| p.score, Desc)
		.limit(n)
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

# snippet end: read

# snippet: bases
## Two statements on the same base: write the base inside each chain.
by_author : I64 -> Sql.Prepared(Pg, List(Post))
by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).ready()

titles_by_author : I64 -> Sql.Prepared(Pg, List(Str))
titles_by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).select(|p| p.title).ready()

# Do not do this: a base in a top-level value compiles and gives the same SQL,
# but the translator becomes part of the program (a larger binary, a slower build).
#   visible = Sql.from(posts).filter(|p| p.score > 0)
#   titles = |id| visible.filter(|p| p.author == id).select(|p| p.title).ready()
# snippet end: bases

# snippet: distinct_on
## The latest post of each author: `DISTINCT ON (author)`, then the highest
## id first within each author. Needs `distinct_on` (PostgreSQL, DuckDB).
latest_per_author : Sql.Prepared(Pg, List(Post))
latest_per_author =
	Sql.from(posts)
		.select(|p| p)
		.distinct_on(|p| p.author, Asc)
		.order_by(|p| p.id, Desc)
		.ready()

# The `ORDER BY` starts with the key, as PostgreSQL requires.
expect match latest_per_author.to_sql() {
	Ok([step]) => step.sql.ends_with(" ORDER BY \"t1\".\"author\" ASC, \"t1\".\"id\" DESC")
	_ => Bool.False
}
# snippet end: distinct_on

# snippet: one
## One row by key: the row, or `NotFound`.
post : I64 -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## The top row: the first one in the order of the query.
best_title : I64 -> Sql.Prepared(Pg, Try(Str, [NotFound]))
best_title = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.score, Desc).select(|p| p.title).ready_one()

## One value: `totals` always gives one row.
post_count : I64 -> Sql.Prepared(Pg, U64)
post_count = |author| Sql.from(posts).filter(|p| p.author == author).totals(|rows| rows.len()).ready_value()

# `ready_one` adds `LIMIT 1`.
expect match post(7).to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 1")
	_ => Bool.False
}
# snippet end: one

main! = |_args| {
	echo!(Str.inspect(top_posts(10, 5).to_sql()))
	echo!(Str.inspect(post(1).to_sql()))
	echo!(Str.inspect(best_title(1).to_sql()))
	echo!(Str.inspect(post_count(1).to_sql()))
	echo!(Str.inspect(by_author(1).to_sql()))
	echo!(Str.inspect(titles_by_author(1).to_sql()))
	Ok({})
}
