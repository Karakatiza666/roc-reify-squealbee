app [main!] {
	cli_sql: "../../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../../src/main.roc",
}

# snippet: body
# The header above is for this repository. An app outside it names the
# release bundles (docs/guide/snippets/bundle_header.txt), and
# scripts/bundle_test.sh builds this file with that header.
import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

Note : { id : I64, body : Str }

NewNote : { body : Str }

notes : Sql.Table(Db, Note, NewNote)
notes = Sql.table("notes")

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Db(e)
	_ = conn.run!(Sql.create([notes.define().identity(|n| n.id).done()])) ? |e| Db(e)
	_ = conn.run!(Sql.insert(notes, { body: "from the bundles" }).ready()) ? |e| Db(e)
	bodies = conn.run!(Sql.from(notes).select(|n| n.body).ready()) ? |e| Db(e)
	conn.close!()
	Stdout.line!(Str.join_with(bodies, ", "))
}
# snippet end: body
