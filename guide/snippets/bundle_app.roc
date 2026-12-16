app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

# snippet: body
# The header above is for this repository. An app outside it names the
# release bundles (guide/snippets/bundle_header.txt), and
# scripts/bundle_test.sh builds this file with that header.
import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

Note := { id : Sql.Key(Note), body : Str }.{
	parser_for : _
}

notes : Sql.Table(Db, Note)
notes = Sql.table("notes")

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([notes.define().identity(|n| n.id).done()]))?
	_ = conn.run!(Sql.insert_new(notes, { body: "from the bundles" }).ready())?
	bodies = conn.run!(Sql.from(notes).select(|n| n.body).ready())?
	conn.close!()
	Stdout.line!(Str.join_with(bodies, ", "))
}
# snippet end: body
