# Step 4: what a lambda can say.
# A lambda may hold comparisons, `and`, `or`, `!`, `+ - *`, text joining, and
# a few `Str` functions (`contains`, `starts_with`, `ends_with`, ...). Your own
# functions work too, as long as they only use those. The translator refuses
# the rest when you build, not when you run. Full list: guide/queries.md,
# "Functions in lambdas". The messages: guide/errors.md.
# Run: roc tutorial/04-what-a-lambda-can-say.roc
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

# Your own function, used inside a lambda. The translator reads its body too.
double_score : Post -> I32
double_score = |p| p.score * 2

# `and`, `or`, arithmetic, a function of your own, and a `Str` function.
picks : Sql.Prepared(Db, List(Str))
picks = Sql.from(posts)
	.filter(|p| (double_score(p) > 10 and p.title.starts_with("L")) or p.title.ends_with("s"))
	.order_by(|p| p.id, Asc)
	.select(|p| "${p.title}!")
	.ready()

# Refused when you build: integer division has no SQL form that every database
# agrees on (the case is tests/must-not-compile/refuse_unmapped_builtin.roc).
#
#   |p| p.score // 2 > 1
#
# The compiler says:
#
#   translation refused
#   `Num.I32.div_trunc_by` has no SQL form
#
# The fix: do that part in Roc, outside the function that builds the statement,
# and pass the result in. It is captured, so it becomes a bound parameter, as
# in step 3.
after : Sql.Key(Post) -> Sql.Prepared(Db, List(Str))
after = |id| Sql.from(posts).filter(|p| p.id > id).select(|p| p.title).ready()

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([posts.define().identity(|p| p.id).done()]))?
	for (title, score) in [("Hello", 3), ("Lambdas", 9), ("Types", 6), ("Roc", 1)] {
		_ = conn.run!(Sql.insert_new(posts, { author: 1, title, score }).ready())?
	}

	Stdout.line!(Str.join_with(conn.run!(picks)?, ", "))?
	count = 5
	# Roc does this division, not the database.
	half = count // 2
	Stdout.line!(Str.join_with(conn.run!(after(Sql.Key.of(half)))?, ", "))?
	conn.close!()
	Ok({})
}
