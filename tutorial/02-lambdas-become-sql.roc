# Step 2: lambdas become SQL.
# `filter`, `order_by` and `select` take ordinary Roc lambdas. At compile time
# the compiler hands each lambda's body to a translator, which writes SQL. The
# lambda is never called on rows: the database does the work.
# Run: roc tutorial/02-lambdas-become-sql.roc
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
import sql.Postgres
import cli_sql.SqliteCli

Db : Lite.Db({})

# A second database type. It only names the dialect; this step never connects to it.
Pg : Postgres.Db({})

# The key `id` is a `Sql.Key(Post)`: a key of this table that the database
# makes. `author` stays a plain number until step 6.
Post := { id : Sql.Key(Post), author : I64, title : Str, score : I32 }.{
	parser_for : _
}

posts : Sql.Table(Db, Post)
posts = Sql.table("posts")

# The same table on PostgreSQL: only the database type differs.
pg_posts : Sql.Table(Pg, Post)
pg_posts = Sql.table("posts")

# Titles of the posts with a high score that mention "a", best first.
best : Sql.Prepared(Db, List(Str))
best = Sql.from(posts).filter(|p| p.score >= 5 and p.title.contains("a")).order_by(|p| p.score, Desc).select(|p| p.title).ready()

# The same lambdas. The table's type picks the dialect, so the SQL text differs.
pg_best : Sql.Prepared(Pg, List(Str))
pg_best = Sql.from(pg_posts).filter(|p| p.score >= 5 and p.title.contains("a")).order_by(|p| p.score, Desc).select(|p| p.title).ready()

# `to_sql` gives the statements as text. It needs no connection.
show! : Sql.Prepared(_, _) => Try({}, _)
show! = |statement| {
	for step in statement.to_sql()? {
		Stdout.line!(step.sql)?
	}
	Ok({})
}

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([posts.define().identity(|p| p.id).done()]))?
	for (title, score) in [("Hello", 3), ("Lambdas", 9), ("Types", 6)] {
		_ = conn.run!(Sql.insert_new(posts, { author: 1, title, score }).ready())?
	}

	# The text that SQLite receives, and its result.
	show!(best)?
	titles = conn.run!(best)?
	Stdout.line!(Str.join_with(titles, ", "))?

	# The same query as PostgreSQL text: only the type changed.
	show!(pg_best)?
	conn.close!()
	Ok({})
}
