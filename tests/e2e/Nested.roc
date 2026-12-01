import sql.Sql

## Nested lists (03 R250) through a real driver, decoded into Roc values:
## a post with its author and its comments in one statement. The comments
## come newest first (`sort_by_reversed`); a post with no comment has `[]`;
## the text has quotes, a tab, non-ASCII and a character outside the BMP; a
## nullable field is absent and present; a Bool column is read whole. Run on
## PostgreSQL (`cli pg`), DuckDB (`cli duck`), MySQL (`cli my`) and SQL
## Server (`cli ms`), each on a fresh database.
Nested :: [].{

	Outcome : { name : Str, problem : Try({}, Str) }

	## Creates the tables, writes the rows and reads them back nested. The
	## result is the number of checks that failed.
	run_all! : Sql.Conn(Sql.Db(d, c)), (Nested.Outcome => {}) => Try(U64, Sql.Error) where [d.Sql.Dialect]
	run_all! = |conn, report!| {
		_ = conn.run!(Sql.create([authors({}).define().primary_key(|a| a.id).done(), posts({}).define().primary_key(|p| p.id).done(), comments({}).define().primary_key(|c| c.id).done()]))?
		_ = conn.run!(Sql.insert_many(authors({}), author_rows).ready())?
		_ = conn.run!(Sql.insert_many(posts({}), post_rows).ready())?
		_ = conn.run!(Sql.insert_many(comments({}), comment_rows).ready())?
		outcomes = [
			equal("nested: posts with their author and comments, newest comment first", conn.run!(pages({})), Ok(want)),
			equal("nested: one post's comment bodies", conn.run!(bodies(1)), Ok([{ id: 1, bodies: ["🐦 bird", "say \"hi\"\tthere"] }])),
		]
		var $failed = 0
		for o in outcomes {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		Ok($failed)
	}
}

Author : { id : I64, name : Str }

Post : { id : I64, author : I64, title : Str }

Comment : { id : I64, post : I64, body : Str, note ?: Str, ok : Bool }

authors : {} -> Sql.Table(db, Author, Author)
authors = |{}| Sql.table("nested_authors")

posts : {} -> Sql.Table(db, Post, Post)
posts = |{}| Sql.table("nested_posts")

comments : {} -> Sql.Table(db, Comment, Comment)
comments = |{}| Sql.table("nested_comments")

author_rows : List(Author)
author_rows = [{ id: 1, name: "ann" }, { id: 2, name: "Zoë ✓ 日本" }]

post_rows : List(Post)
post_rows = [{ id: 1, author: 1, title: "first" }, { id: 2, author: 2, title: "second" }, { id: 3, author: 1, title: "none" }]

comment_rows : List(Comment)
comment_rows = [
	{ id: 1, post: 1, body: "say \"hi\"\tthere", ok: Bool.True },
	{ id: 2, post: 1, body: "🐦 bird", note: "n", ok: Bool.False },
	{ id: 3, post: 2, body: "", ok: Bool.True },
]

Page : { title : Str, by : Str, comments : List({ id : I64, body : Str, note : Try(Str, [Null]), ok : Bool }) }

pages : {} -> Sql.Prepared(Sql.Db(d, c), List(Page)) where [d.Sql.Dialect]
pages = |{}|
	Sql.from(posts({}))
		.join(authors({}), |p, a| p.author == a.id)
		.order_by(|(p, _)| p.id, Asc)
		.select_with(
			|s, (p, a)| {
				title: p.title,
				by: a.name,
				comments: comments({}).rows(s).keep_if(|c| c.post == p.id).sort_by_reversed(|c| c.id).map(|c| { id: c.id, body: c.body, note: Sql.null(c.?note), ok: c.ok }),
			},
		)
		.ready()

want : List(Page)
want = [
	{ title: "first", by: "ann", comments: [{ id: 2, body: "🐦 bird", note: Ok("n"), ok: Bool.False }, { id: 1, body: "say \"hi\"\tthere", note: Err(Null), ok: Bool.True }] },
	{ title: "second", by: "Zoë ✓ 日本", comments: [{ id: 3, body: "", note: Err(Null), ok: Bool.True }] },
	{ title: "none", by: "ann", comments: [] },
]

bodies : I64 -> Sql.Prepared(Sql.Db(d, c), List({ id : I64, bodies : List(Str) })) where [d.Sql.Dialect]
bodies = |id| Sql.from(posts({})).filter(|p| p.id == id).select_with(|s, p| { id: p.id, bodies: comments({}).rows(s).keep_if(|c| c.post == p.id).sort_by_reversed(|c| c.id).map(|c| c.body) }).ready()

equal : Str, a, a -> Nested.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, expected| { name, problem: if (got == expected) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(expected)}") }
