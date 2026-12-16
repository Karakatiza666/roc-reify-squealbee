# A basic-cli app that reads from SQLite and from PostgreSQL.
#   PGPASSWORD=.. roc guide/snippets/connect_cli.roc
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Postgres
import sql.Sqlite as Lite
import cli_sql.PgCli
import cli_sql.SqliteCli

# snippet: types
## One database type for each database. The type names the dialect, so a
## statement of one database cannot run on a connection of the other.
Pg : Postgres.Db({})

Db : Lite.Db({})

Note := { id : Sql.Key(Note), body : Str }.{
	parser_for : _
}

pg_notes : Sql.Table(Pg, Note)
pg_notes = Sql.table("notes")

lite_notes : Sql.Table(Db, Note)
lite_notes = Sql.table("notes")

# snippet end: types

# snippet: postgres_prepare
note_by_id : Sql.Key(Note) -> Sql.Prepared(Pg, Try(Note, [NotFound]))
note_by_id = |id| Sql.from(pg_notes).filter(|n| n.id == id).ready_one()

## A worker that reads many notes by id: the server parses the text once.
bodies_of! : Sql.Conn(Pg), List(Sql.Key(Note)) => Try(List(Str), [Db(Sql.Error)])
bodies_of! = |conn, ids| {
	named = conn.prepare!(note_by_id(Sql.Key.of(0)))?
	var $out = []
	for id in ids {
		match named.run!(note_by_id(id))? {
			Ok(note) => {
				$out = $out.append(note.body)
			}
			Err(NotFound) => {}
		}
	}
	Ok($out)
}

# snippet end: postgres_prepare

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	# snippet: sqlite
	# `?` merges the database's errors, tagged `Db(..)`, with the platform's.
	db = Sqlite.open_in_memory!()?
	lite : Sql.Conn(Db)
	lite = Sql.connect!(SqliteCli.driver(db))?
	_ = lite.run!(Sql.create([lite_notes.define().identity(|n| n.id).done()]))?
	_ = lite.run!(Sql.insert_new(lite_notes, { body: "first" }).ready())?
	bodies = lite.run!(Sql.from(lite_notes).select(|n| n.body).ready())?
	lite.close!()
	# snippet end: sqlite
	Stdout.line!(Str.join_with(bodies, ", "))?
	# snippet: postgres
	password = Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? ""
	# SCRAM-SHA-256 only: the default.
	pg : Sql.Conn(Pg)
	pg = Sql.connect!(PgCli.driver({ host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password }))?
	count = pg.run!(Sql.from(pg_notes).totals(|n| n.len()).ready())?
	pg.close!()
	# A server that still asks for md5: name it. Do not do this on a network you do not control.
	legacy : PgCli.Config
	legacy = { host: "127.0.0.1", port: 5432, user: "old", database: "app", password: password, allow: [Scram, Md5] }
	# snippet end: postgres
	_ = legacy
	# snippet: postgres_timeout
	# The server ends a statement after 30 s; the driver sends a cancel request when a read waits 60 s.
	timed : PgCli.Config
	timed = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password, statement_timeout: 30_000, cancel_after: 60_000 }
	# snippet end: postgres_timeout
	_ = timed
	# snippet: postgres_settings
	# The session's schemas and lock limit, its name in pg_stat_activity, and no login without a password.
	worker : PgCli.Config
	worker = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password, application_name: "shop-worker", settings: [("search_path", "shop, public"), ("lock_timeout", "5s")], require_password: Bool.True }
	# snippet end: postgres_settings
	_ = worker
	# snippet: postgres_url
	# DATABASE_URL=postgresql://app:secret@127.0.0.1:5432/app?application_name=shop&options=-c%20search_path%3Dshop
	url = Env.var_str!(OsStr.from_str("DATABASE_URL")) ?? "postgresql://app@127.0.0.1/app"
	from_url : PgCli.Config
	from_url = PgCli.from_url(url) ? |e| Config(e)
	# snippet end: postgres_url
	_ = from_url
	Stdout.line!("notes on PostgreSQL: ${Str.inspect(count)}")?
	Ok({})
}
