# The end-to-end reads of Phase 4 on basic-cli (05 §15): `Club.run_all!`
# through the SQLite driver of adapters/basic-cli (`SqliteCli`), on a fresh
# in-memory database of the SQLite that basic-cli bundles. Then the
# transactions of Phase 7 (`Bank.run_all!`) on a fresh database file,
# `e2e-tx.sqlite` in the current directory, through two connections. Then the
# migrations of Phase 8 (`Migrations.run_all!`) on a fresh in-memory database
# (connection 3 in pipe mode). Each mode also runs the checks of
# `Sql.Unchecked` (tests/e2e/Raw.roc).
#
#   cli_lite          the platform's SQLite (3.49)
#   cli_lite pipe     each request as one JSON line on stdout, each reply
#                     read as one JSON line from stdin (tests/e2e/CliPipe.roc):
#                     tests/e2e.py answers them from another SQLite, such as
#                     3.37.2 without JSON1 (05 §13): connection 0 for Club,
#                     1 and 2 for Bank, 3 for the migrations
#
# One of the five cli apps (cli_lite.roc, cli_pg.roc, cli_duck.roc,
# cli_my.roc, cli_ms.roc), so that each build fits a job of 600 s (23 §27).
#
# Prints one line per check and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Path
import pf.Duration
import sql.Sql
import cli_sql.SqliteCli
import Club
import Bank
import Migrations
import Raw
import CliPipe

main! : List(OsStr) => Try({}, _)
main! = |args| {
	piped = args.map(|a| a.display()).contains("pipe")
	driver =
		if piped {
			CliPipe.pipe_driver(0, line!)
		} else {
			match Sqlite.open_in_memory!() {
				Ok(db) => SqliteCli.driver(db)
				Err(e) => return fail!("cannot open SQLite: ${Str.inspect(e)}")
			}
		}
	conn : Sql.Conn(Club.Lite)
	conn = match Sql.connect!(driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	# In pipe mode stdout carries the requests, so the report goes to stderr.
	report! = |o| say!(piped, CliPipe.line(o))
	failed = match Club.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a check could not run: ${Str.inspect(e)}")
	}
	raw_failed = match Raw.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("an unchecked check could not run: ${Str.inspect(e)}")
	}
	conn.close!()
	# The transactions of Phase 7, on a database file and two connections.
	(tx_driver, other, captured) =
		if piped {
			(CliPipe.pipe_driver(1, line!), CliPipe.pipe_connection(2, line!), Refused)
		} else {
			file = Path.utf8("e2e-tx.sqlite")
			_ = Path.delete!(file)
			open! = |{}| Sqlite.open!(file, { busy_timeout: Duration.millis(100) })
			match (open!({}), open!({})) {
				(Ok(a), Ok(b)) => (SqliteCli.driver(a), (SqliteCli.driver(b).acquire!)({}) ?? CliPipe.pipe_connection(2, line!), Inside)
				_ => return fail!("cannot open e2e-tx.sqlite")
			}
		}
	tx_conn : Sql.Conn(Bank.Lite)
	tx_conn = match Sql.connect!(tx_driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	tx_failed = match Bank.run_all!(tx_conn, other, captured, report!) {
		Ok(n) => n
		Err(e) => return fail!("a transaction check could not run: ${Str.inspect(e)}")
	}
	tx_conn.close!()
	if !piped {
		_ = Path.delete!(Path.utf8("e2e-tx.sqlite"))
		{}
	}
	# The migrations of Phase 8, on a fresh database of their own.
	mig_driver =
		if piped {
			CliPipe.pipe_driver(3, line!)
		} else {
			match Sqlite.open_in_memory!() {
				Ok(db) => SqliteCli.driver(db)
				Err(e) => return fail!("cannot open SQLite: ${Str.inspect(e)}")
			}
		}
	mig_conn : Sql.Conn(Migrations.Lite)
	mig_conn = match Sql.connect!(mig_driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_all!(mig_conn, Migrations.lite_versions, Migrations.lite_queries, Bool.True, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.lite_shapes_create, Migrations.lite_shapes, "sqlite", Migrations.named_drift, report!)
		Err(e) => return fail!("a migration check could not run: ${e}")
	}
	mig_conn.close!()
	merge_failed =
		if piped {
			0
		} else {
			match merged!({}) {
				Ok(_) => 0
				Err(e) => {
					say!(piped, "FAIL  ? merges the errors of Sql.connect!, conn.run! and Stdout.line!: ${Str.inspect(e)}")
					1
				}
			}
		}
	all_failed = failed + raw_failed + tx_failed + mig_failed + merge_failed
	if all_failed == 0 {
		say!(piped, "all end-to-end checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} end-to-end checks failed")
	}
}

## `?` merges the errors of `Sql.connect!`, `conn.run!` and the platform's
## `Stdout.line!`, with no tag or `map_err` of the app's own (03 R488).
merged! : {} => Try({}, _)
merged! = |{}| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Club.Lite)
	conn = Sql.connect!(SqliteCli.driver(db))?
	one : Sql.Prepared(Club.Lite, List({ one : I64 }))
	one = Sql.Unchecked.query("SELECT 1 AS one")
	rows = conn.run!(one)?
	conn.close!()
	Stdout.line!("ok    ? merges the errors of Sql.connect!, conn.run! and Stdout.line! (${rows.len().to_str()} row)")?
	Ok({})
}

say! : Bool, Str => {}
say! = |piped, text| {
	_ = if (piped) Stderr.line!(text) else Stdout.line!(text)
	{}
}

fail! : Str => Try({}, [Exit(I32)])
fail! = |why| {
	_ = Stderr.line!(why)
	Err(Exit(1))
}

## One request out on stdout, its answer in from stdin.
line! : Str => Try(Str, Str)
line! = |text| {
	Stdout.line!(text) ? |_| "cannot write the request"
	Ok(Stdin.line!() ? |_| "the engine closed the pipe")
}
