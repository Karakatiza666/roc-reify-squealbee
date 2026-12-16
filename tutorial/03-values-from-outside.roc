# Step 3: values from outside the query.
# A lambda may use a value that your program has only when it runs (`min`
# below). The value never goes into the SQL text. It becomes a placeholder,
# and the database receives the value beside the text, as a bound parameter.
# Run: roc tutorial/03-values-from-outside.roc
app [main!] {
	cli_sql: "../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../src/main.roc",
}

import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

# The key `id` is a `Sql.Key(Post)`: a key of this table that the database
# makes. `author` stays a plain number until step 6.
Post := { id : Sql.Key(Post), author : I64, title : Str, score : I32 }.{
	parser_for : _
}

posts : Sql.Table(Db, Post)
posts = Sql.table("posts")

# The lambda captures `min`. Each call builds a statement for its own value.
posts_above : I32 -> Sql.Prepared(Db, List(Str))
posts_above = |min| Sql.from(posts).filter(|p| p.score >= min).select(|p| p.title).ready()

# `ready_one` gives the first row, or `NotFound` when there is none.
post_titled : Str -> Sql.Prepared(Db, Try(Post, [NotFound]))
post_titled = |title| Sql.from(posts).filter(|p| p.title == title).ready_one()

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([posts.define().identity(|p| p.id).done()]))?
	for (title, score) in [("Hello", 3), ("Lambdas", 9), ("Types", 6)] {
		_ = conn.run!(Sql.insert_new(posts, { author: 1, title, score }).ready())?
	}

	# The text has a placeholder (`?1`) where `min` goes, and `params` holds the value.
	for step in posts_above(5).to_sql()? {
		Stdout.line!(step.sql)?
	}
	Stdout.line!(Str.inspect(posts_above(5).params()))?
	Stdout.line!(Str.join_with(conn.run!(posts_above(5))?, ", "))?

	# A hostile text is only a value to compare with. It matches nothing, and
	# nothing is dropped. This is why a captured value is never joined into the SQL.
	hostile = "'; DROP TABLE posts; --"
	for step in post_titled(hostile).to_sql()? {
		Stdout.line!(step.sql)?
	}

	# Handle both outcomes of `ready_one`.
	for title in [hostile, "Types"] {
		match conn.run!(post_titled(title))? {
			Ok(post) => Stdout.line!("found: ${post.title} (score ${post.score.to_str()})")?
			Err(NotFound) => Stdout.line!("no post titled ${title}")?
		}
	}

	# The table is still there.
	Stdout.line!("posts left: ${conn.run!(Sql.from(posts).ready())?.len().to_str()}")?
	conn.close!()
	Ok({})
}
