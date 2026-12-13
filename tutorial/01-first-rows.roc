# Step 1: a database type, a table, and a first statement.
# A statement is a value that you build and then run. The database type names
# the dialect (here SQLite), so the compiler knows which SQL to write.
# Run: roc tutorial/01-first-rows.roc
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

# The database type. It is part of every table and statement type.
Db : Lite.Db({})

# One row of the blog's `authors` table: a plain record, one field for each column.
Author : { id : I64, name : Str }

# A table is a typed value. The text is the table's name in the database.
authors : Sql.Table(Db, Author)
authors = Sql.table("authors")

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	# Open an in-memory database and connect to it. `?` passes an error up.
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?

	# `identity` says that `id` is a key that the database makes.
	_ = conn.run!(Sql.create([authors.define().identity(|a| a.id).done()]))?

	# `insert_new` takes the row without its `id`. Building the statement sends
	# nothing: `run!` does.
	_ = conn.run!(Sql.insert_new(authors, { name: "Ann" }).ready())?
	_ = conn.run!(Sql.insert_new(authors, { name: "Bo" }).ready())?

	# Read every row back, as a list of `Author`.
	everyone = conn.run!(Sql.from(authors).ready())?
	for a in everyone {
		Stdout.line!("${a.id.to_str()}: ${a.name}")?
	}

	conn.close!()
	Ok({})
}
