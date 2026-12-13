# Step 7: transactions, and errors as values.
# `conn.transaction!` runs its body between BEGIN and COMMIT. If the body
# returns `Err`, everything it wrote is rolled back. A database error comes
# back as a value that you can match, never as a crash.
# More: guide/transactions.md and guide/errors.md.
# Run: roc tutorial/07-transactions-and-errors.roc
app [main!] {
	cli_sql: "../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../src/main.roc",
}

import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

posts : Sql.Table(Db, Post)
posts = Sql.table("posts")

# `unique` makes the database refuse a second post with the same title.
schema : List(Sql.Defined(Db))
schema = [posts.define().identity(|p| p.id).unique(|p| p.title).done()]

add_post : Str -> Sql.Prepared(Db, Sql.Written)
add_post = |title| Sql.insert_new(posts, { author: Sql.Key.of(1), title, score: 1 }).ready()

post_count : Sql.Prepared(Db, U64)
post_count = Sql.from(posts).totals(|rows| rows.len()).ready_value()

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create(schema))?

	# Inside the body, run every statement with `tx.run!`, never `conn.run!`.
	# The two inserts are kept together, or not at all.
	both = conn.transaction!(
		{},
		|tx| {
			_ = tx.run!(add_post("Hello"))?
			_ = tx.run!(add_post("Lambdas"))?
			Ok({})
		},
	)
	Stdout.line!("first transaction ok: ${Str.inspect(both.is_ok())}")?
	Stdout.line!("posts: ${conn.run!(post_count)?.to_str()}")?

	# The second insert repeats a title, so the database refuses it. The error
	# ends the body, and the first insert is rolled back with it.
	clash = conn.transaction!(
		{},
		|tx| {
			_ = tx.run!(add_post("Types"))?
			_ = tx.run!(add_post("Hello"))?
			Ok({})
		},
	)
	# `transaction!` gives its error tagged: `Db(..)` for the database's, `App(..)` for your
	# own. (In `main!`, `?` passes these on beside the platform's errors.) Match the
	# kind of error that you can act on.
	match clash {
		Ok(_) => Stdout.line!("second transaction ok")?
		Err(Db(Server(Unique({ constraint, .. })))) => Stdout.line!("duplicate: ${constraint}")?
		Err(Db(e)) => Stdout.line!("other database error: ${Sql.error_text(e)}")?
		Err(_) => Stdout.line!("another failure")?
	}
	Stdout.line!("posts: ${conn.run!(post_count)?.to_str()}")?
	conn.close!()
	Ok({})
}
