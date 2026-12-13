# Step 6: keys that know their table, and a join.
# A row type declared with `:=` can name itself in its key: `Sql.Key(Author)` is
# the key of an author, never of a post. The compiler then stops you from
# comparing keys of different tables. Under the hood a key is still an I64.
# More: guide/types.md, "Typed keys".
# Run: roc tutorial/06-keys-and-joins.roc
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

# `parser_for : _` lets a read give back a row of this type.
Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

# `author` is a foreign key: it has the type of the key that it points to.
Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

authors : Sql.Table(Db, Author)
authors = Sql.table("authors")

posts : Sql.Table(Db, Post)
posts = Sql.table("posts")

# `references` makes the database check the foreign key too. Both sides must be
# keys of one row type, or the build stops.
schema : List(Sql.Defined(Db))
schema = [
	authors.define().identity(|a| a.id).done(),
	posts.define().identity(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
]

add_author : Str -> Sql.Prepared(Db, Sql.Key(Author))
add_author = |name| Sql.insert_new(authors, { name: name }).returning_one(|a| a.id).ready()

add_post : Sql.Key(Author), Str -> Sql.Prepared(Db, Sql.Written)
add_post = |who, title| Sql.insert_new(posts, { author: who, title, score: 1 }).ready()

# Join each post to its author. `p.author == a.id` compares two keys of Author.
with_authors : Sql.Prepared(Db, List({ title : Str, by : Str }))
with_authors = Sql.from(posts)
	.join(authors, |p, a| p.author == a.id)
	.order_by(|(p, _)| p.id, Asc)
	.select(|(p, a)| { title: p.title, by: a.name })
	.ready()

# A key from outside the program is made with `Sql.Key.of`, as in a literal here.
first_authors_posts : Sql.Prepared(Db, List(Str))
first_authors_posts = Sql.from(posts).filter(|p| p.author == Sql.Key.of(1)).select(|p| p.title).ready()

# A post's key is not an author's key. This does not compile:
#
#   by_author = |post_key| Sql.from(posts).filter(|p| p.author == post_key).ready()
#   (with post_key : Sql.Key(Post); the case is tests/must-not-compile/key_capture_wrong_table.roc)
#
# The compiler says:
#
#   type mismatch
#   Sql.Key(Post)
#   But you are trying to use it as:
#   Sql.Key(Author)

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create(schema))?

	ann = conn.run!(add_author("Ann"))?
	bo = conn.run!(add_author("Bo"))?
	_ = conn.run!(add_post(ann, "Hello"))?
	_ = conn.run!(add_post(bo, "Lambdas"))?
	_ = conn.run!(add_post(ann, "Types"))?

	# `value` gives the number inside a key.
	Stdout.line!("author keys: ${ann.value().to_str()}, ${bo.value().to_str()}")?
	for row in conn.run!(with_authors)? {
		Stdout.line!("${row.title} by ${row.by}")?
	}
	Stdout.line!(Str.join_with(conn.run!(first_authors_posts)?, ", "))?
	conn.close!()
	Ok({})
}
