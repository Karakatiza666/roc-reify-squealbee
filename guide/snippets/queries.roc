# Reads: each chain is a Roc lambda that the compiler translates to SQL for
# the dialect of the table's database type. Run: roc guide/snippets/queries.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

# snippet: rows
## Each row names itself in its key: `Sql.Key(Author)` is the key of an
## author, never of a post. `parser_for : _` lets a read return the row;
## `is_eq : _` lets a test compare rows.
Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
	is_eq : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
	is_eq : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

# snippet end: rows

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
by_author : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).ready()

titles_by_author : Sql.Key(Author) -> Sql.Prepared(Pg, List(Str))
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

Event := { id : Sql.Key(Event), name : Str, at : Sql.Timestamp, seen : Sql.Timestamp }.{
	parser_for : _
}

events : Sql.Table(Pg, Event)
events = Sql.table("events")

# snippet: clock
## `at` and `seen` take the database clock when an insert leaves them out.
event_def : Sql.Defined(Pg)
event_def = events.define().identity(|e| e.id).default_now(|e| e.at).default_now(|e| e.seen).done()

## The events that have happened, by the database clock.
past : Sql.Prepared(Pg, List(Str))
past = Sql.from(events).filter_with(|s, e| e.at <= Sql.now(s)).select(|e| e.name).ready()

## One event seen now.
mark_seen : Sql.Key(Event) -> Sql.Prepared(Pg, Sql.Written)
mark_seen = |id| Sql.update_with(events, |_, e| e.id == id, |s, e| { ..e, seen: Sql.now(s) }).ready()

# A `TIMESTAMP` in UTC, whatever the session's time zone.
expect match past.to_sql() {
	Ok([step]) => step.sql.contains("(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')")
	_ => Bool.False
}
# snippet end: clock

# snippet: search
## A case-insensitive search of the ASCII letters, on every dialect: only `A`
## to `Z` change, as in Roc (`É` stays `É`).
search : Str -> Sql.Prepared(Pg, List(Str))
search = |text| Sql.from(authors).filter(|a| a.name.with_ascii_lowercased().contains(text.with_ascii_lowercased())).select(|a| a.name).ready()

## PostgreSQL's `ILIKE`: the case of every letter, by the database's locale.
## The caller builds the pattern: `like_escaped` makes `%` and `_` of the
## text literal.
search_pg : Str -> Sql.Prepared(Pg, List(Str))
search_pg = |pattern| Sql.from(authors).filter_with(|s, a| Postgres.ilike(s, a.name, pattern)).select(|a| a.name).ready()

expect search_pg("%${Postgres.like_escaped("50%_off")}%").to_sql().is_ok()
# snippet end: search

# snippet: pieces
## A reusable condition: a row function that takes the run-time value as an
## argument. It has no SQL of its own; each statement calls it in its lambda.
visible_to : Post, Sql.Key(Author) -> Bool
visible_to = |p, reader| p.score > 0 or p.author == reader

feed : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
feed = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).ready()

feed_titles : Sql.Key(Author) -> Sql.Prepared(Pg, List(Str))
feed_titles = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).order_by(|p| p.id, Desc).select(|p| p.title).ready()

# Refused: a function of a query that captures its value has no place to
# bind it ("reified function captures a value").
#   mine = |q, id| q.filter(|p| p.author == id)
# snippet end: pieces

# snippet: combine
written_by : Sql.Key(Author) -> Sql.Clause(Pg, Post)
written_by = |id| posts.clause(|p| p.author == id)

popular : I32 -> Sql.Clause(Pg, Post)
popular = |min| posts.clause(|p| p.score >= min)

## The popular posts of none of the authors `ids`.
others_popular : List(Sql.Key(Author)), I32 -> Sql.Prepared(Pg, List(Post))
others_popular = |ids, min|
	posts.dynamic()
		.filter(Sql.Clause.all_of([Sql.Clause.negated(Sql.Clause.any_of(ids.map(written_by))), popular(min)]))
		.ready()

# A dynamic statement renders when the program runs: `checked` is its error, if any.
expect others_popular([Sql.Key.of(1), Sql.Key.of(2)], 3).to_sql().is_ok()
# snippet end: combine

# snippet: unchecked
## SQL text of your own. Each `${..}` is a value, bound as a parameter;
## the rows decode into the annotated record type.
Count : { author : Sql.Key(Author), posts : I64 }

prolific : I64 -> Sql.Prepared(Pg, List(Count))
prolific = |min| Sql.Unchecked.query("SELECT author, COUNT(*) AS posts FROM posts GROUP BY author HAVING COUNT(*) >= ${Int(min)}")

## A statement with no rows: the result is the count of changed rows.
reindex : Sql.Prepared(Pg, Sql.Written)
reindex = Sql.Unchecked.execute("REINDEX TABLE posts")

expect prolific(3).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT author, COUNT(*) AS posts FROM posts GROUP BY author HAVING COUNT(*) >= $1"])
expect prolific(3).params() == Ok([[Int(3)]])
# snippet end: unchecked

# snippet: raw_rows
## Rows of a shape known only when the program runs: the column names, and
## each row's cells. Here, one CSV line per row (no quoting, for brevity).
dump : Sql.Prepared(Pg, Sql.Unchecked.Rows)
dump = Sql.Unchecked.rows("SELECT * FROM authors ORDER BY id")

csv : Sql.Unchecked.Rows -> List(Str)
csv = |r| [Str.join_with(r.columns, ",")].concat(r.rows.map(|row| Str.join_with(row.map(|c| Sql.Unchecked.cell_text(c.cell)), ",")))

## One row read into a type, as `query` reads it; one cell by name.
first_author : Sql.Unchecked.Rows -> Try(Author, Sql.Error)
first_author = |r| Sql.Unchecked.read(r.rows.first() ?? [])

expect csv({ columns: ["id", "name"], rows: [[{ name: "id", cell: Int(1) }, { name: "name", cell: Text("Ann") }]] }) == ["id,name", "1,Ann"]
expect first_author({ columns: ["id", "name"], rows: [[{ name: "id", cell: Int(1) }, { name: "name", cell: Text("Ann") }]] }) == Ok({ id: Sql.Key.of(1), name: "Ann" })
expect Sql.Unchecked.cell([{ name: "id", cell: Int(1) }], "name") == Err(NoColumn("name"))
# snippet end: raw_rows

# snippet: unchecked_pieces
## Text that the program builds: give each part as a piece. A `Text` piece
## is sent as it is, so it must never hold text from outside the program.
by_column : Bool, Str -> Sql.Prepared(Pg, List(Author))
by_column = |by_name, value| {
	column = if (by_name) "name" else "CAST(id AS TEXT)"
	Sql.Unchecked.query(Sql.Unchecked.pieces([Text("SELECT id, name FROM authors WHERE ${column} = "), Value(Text(value))]))
}

expect by_column(Bool.True, "Ann").to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT id, name FROM authors WHERE name = $1"])
# snippet end: unchecked_pieces

# snippet: script
## A seed: several statements in one text, sent as it is. A `;` inside a
## string is safe: the server splits the text. A script has no values, so a
## `${..}` in its literal is a type error.
seed : Sql.Prepared(Pg, {})
seed = Sql.Unchecked.script("INSERT INTO authors (name) VALUES ('Ann; the first'); INSERT INTO authors (name) VALUES ('Bo')")

## A fixture file that the program read: `Script.from_text`. Never text from a user.
fixture : Str -> Sql.Prepared(Pg, {})
fixture = |text| Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))

expect seed.to_sql().map_ok(|steps| steps.map(|s| (s.sql, s.kind))) == Ok([("INSERT INTO authors (name) VALUES ('Ann; the first'); INSERT INTO authors (name) VALUES ('Bo')", Script)])
# snippet end: script

# snippet: sequences
## Two reads: one round trip on PostgreSQL, and one snapshot, so the
## two lists agree. (`Sql.Unchecked.query` counts as a write.)
authors_and_posts : Sql.Prepared(Pg, (List(Author), List(Post)))
authors_and_posts = Sql.from(authors).ready().then(Sql.from(posts).ready())

## A write, then a read: two round trips, and the write stays when the read
## fails. `.atomic()` makes them all or nothing, in one round trip.
renamed : Sql.Key(Author), Str -> Sql.Prepared(Pg, (Sql.Written, List(Author)))
renamed = |id, name| Sql.update(authors, |a| a.id == id, |a| { ..a, name: name }).ready().then(Sql.from(authors).ready()).atomic()

expect authors_and_posts.to_sql().map_ok(|steps| steps.map(|s| s.kind)) == Ok([Read, Read])
expect renamed(Sql.Key.of(1), "Ann").to_sql().map_ok(|steps| steps.map(|s| s.kind)) == Ok([Write, Read])
# snippet end: sequences

# snippet: one
## One row by key: the row, or `NotFound`.
post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## The top row: the first one in the order of the query.
best_title : Sql.Key(Author) -> Sql.Prepared(Pg, Try(Str, [NotFound]))
best_title = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.score, Desc).select(|p| p.title).ready_one()

## At most one row: the row, `NotFound`, or `MoreThanOne` when the
## title you believed unique is not.
titled : Str -> Sql.Prepared(Pg, Try(Post, [NotFound, MoreThanOne]))
titled = |title| Sql.from(posts).filter(|p| p.title == title).ready_single()

## One value: `totals` always gives one row.
post_count : Sql.Key(Author) -> Sql.Prepared(Pg, U64)
post_count = |author| Sql.from(posts).filter(|p| p.author == author).totals(|rows| rows.len()).ready_value()

# `ready_one` adds `LIMIT 1`.
expect match post(Sql.Key.of(7)).to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 1")
	_ => Bool.False
}

# `ready_single` adds `LIMIT 2`: the engine stops at the second row.
expect match titled("Hello").to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 2")
	_ => Bool.False
}
# snippet end: one

# `ready_single` on a row lock and on a set operation: `LIMIT 2` too.
locked_post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound, MoreThanOne]))
locked_post = |id| Sql.from(posts).filter(|p| p.id == id).for_update().ready_single()

any_name : Str -> Sql.Prepared(Pg, Try({ label : Str }, [NotFound, MoreThanOne]))
any_name = |n| Sql.from(authors).filter(|a| a.name == n).select(|a| { label: a.name }).union(Sql.from(posts).filter(|p| p.title == n).select(|p| { label: p.title })).ready_single()

expect match locked_post(Sql.Key.of(1)).to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 2 FOR UPDATE")
	_ => Bool.False
}

expect match any_name("x").to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 2")
	_ => Bool.False
}

Comment := { id : Sql.Key(Comment), post : Sql.Key(Post), body : Str }.{
	parser_for : _
	is_eq : _
}

comments : Sql.Table(Pg, Comment)
comments = Sql.table("comments")

# snippet: nested
## A post with its author and its comments, oldest first, in one statement.
## Each row's `comments` is one JSON array that the package decodes; a post
## with no comment has `[]`.
PostPage : { title : Str, by : Str, comments : List({ id : Sql.Key(Comment), body : Str }) }

post_page : Sql.Key(Post) -> Sql.Prepared(Pg, List(PostPage))
post_page = |id|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.id == id)
		.select_with(
			|s, (p, a)| {
				title: p.title,
				by: a.name,
				comments: comments.rows(s)
					.keep_if(|c| c.post == p.id)
					.sort_by(|c| c.id)
					.map(|c| { id: c.id, body: c.body }),
			},
		)
		.ready()

expect match post_page(Sql.Key.of(1)).to_sql() {
	Ok([step]) => step.sql.contains("json_agg(json_build_object('body', \"s1j\".\"body\", 'id', \"s1j\".\"id\") ORDER BY \"s1j\".\"__o0\" ASC)")
	_ => Bool.False
}
# snippet end: nested

# snippet: two_queries
## The same in two statements, put together in Roc: the posts, then all
## their comments, each comment under the post it belongs to.
posts_of : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
posts_of = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.id, Asc).ready()

comments_of : Sql.Key(Author) -> Sql.Prepared(Pg, List(Comment))
comments_of = |author|
	Sql.from(comments)
		.filter_with(|s, c| posts.rows(s).any(|p| p.id == c.post and p.author == author))
		.order_by(|c| c.id, Asc)
		.ready()

with_comments : List(Post), List(Comment) -> List((Post, List(Comment)))
with_comments = |ps, cs| Sql.group_children(ps, |p| p.id, cs, |c| c.post)

expect {
	p : Post
	p = { id: Sql.Key.of(1), author: Sql.Key.of(1), title: "a", score: 0 }
	c : Comment
	c = { id: Sql.Key.of(5), post: Sql.Key.of(1), body: "hi" }
	with_comments([p], [c]) == [(p, [c])]
}
# snippet end: two_queries

# `main!` prints one statement; the expects check the others. (A statement
# with a captured key, printed with `to_sql()` here, made the compiler crash:
# fork issue 18.)
main! = |_args| {
	match top_posts(10, 5).to_sql() {
		Ok(steps) => for step in steps {
			echo!(step.sql)
		}
		Err(_) => echo!("error")
	}
	Ok({})
}
