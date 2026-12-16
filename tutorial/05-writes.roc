# Step 5: changing rows.
# `update` and `delete` take a filter lambda, like a read, and run as a value
# of the same kind. A write gives back `{ affected }`, the number of rows it
# changed. `returning_one` gives back a value of the row that you inserted,
# such as the id that the database made (SQLite supports `RETURNING`).
# Run: roc tutorial/05-writes.roc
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

# One post in, its new id out. With no `returning_one`, you would run the
# insert and then read the table to find out what id the database chose.
add : Str, I32 -> Sql.Prepared(Db, Sql.Key(Post))
add = |title, score| Sql.insert_new(posts, { author: 1, title, score }).returning_one(|p| p.id).ready()

# The update lambda gets the old row and gives the new one. `..p` keeps every
# field that you do not name.
bump : Sql.Key(Post) -> Sql.Prepared(Db, Sql.Written)
bump = |id| Sql.update(posts, |p| p.id == id, |p| { ..p, score: p.score + 10 }).ready()

# Delete every post below a score. The lambda can capture a value, as before.
prune : I32 -> Sql.Prepared(Db, Sql.Written)
prune = |min| Sql.delete(posts, |p| p.score < min).ready()

scores : Sql.Prepared(Db, List({ title : Str, score : I32 }))
scores = Sql.from(posts).order_by(|p| p.id, Asc).select(|p| { title: p.title, score: p.score }).ready()

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([posts.define().identity(|p| p.id).done()]))?

	hello = conn.run!(add("Hello", 3))?
	lambdas = conn.run!(add("Lambdas", 9))?
	_ = conn.run!(add("Draft", 0))?
	Stdout.line!("new ids: ${hello.value().to_str()}, ${lambdas.value().to_str()}")?

	changed = conn.run!(bump(hello))?
	Stdout.line!("bumped ${changed.affected.to_str()} row")?

	removed = conn.run!(prune(5))?
	Stdout.line!("deleted ${removed.affected.to_str()} row")?

	for row in conn.run!(scores)? {
		Stdout.line!("${row.title}: ${row.score.to_str()}")?
	}
	conn.close!()
	Ok({})
}
