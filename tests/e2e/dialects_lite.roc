# The dialects checks on SQLite (03 R422, R423, R480): the common checks of
# DialectsCommon.roc (`ping!`, the busy guard, raw rows, a script), then
# SQLite's own (SecondLite.roc), on one connection. One small app per engine,
# so that each build stays well under the job's 600 s (F-15n.6).
#
#   dialects_lite lite FILE   basic-cli's SQLite (SqliteCli) on the database
#                             FILE, which should not exist yet
#   dialects_lite pipe        another SQLite in pipe mode (tests/e2e.py
#                             BINARY LIBRARY, such as 3.37.2 or the
#                             system's), connection 0 (03 R481)
#
# Prints one line per check (on stderr in pipe mode, where stdout carries
# the requests) and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Path
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli
import DialectsCommon
import SecondLite

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	words = DialectsCommon.words(args.map(|a| a.display()), ["lite", "pipe"])
	ddl = "CREATE TABLE dl (a INTEGER PRIMARY KEY, b TEXT NOT NULL)"
	(piped, outcomes) = match words {
		["lite", file] => {
			db = Sqlite.open!(Path.utf8(file), {}) ? |e| Exit(fail!("cannot open SQLite ${file}: ${Str.inspect(e)}"))
			conn : Sql.Conn(Lite.Db({}))
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			# basic-cli's SQLite is one connection: a captured `Conn` runs
			# inside the transaction.
			common = DialectsCommon.common!(conn, ddl, Inside, SecondLite.scripts, Answers)
			wide : Sql.Conn(SecondLite.U128Db)
			wide = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			(Bool.False, common.concat(DialectsCommon.own("sqlite", SecondLite.checks!(conn))).concat(DialectsCommon.own("sqlite u128", SecondLite.u128!(wide))))
		}
		["pipe"] => {
			conn : Sql.Conn(Lite.Db({}))
			conn = Sql.connect!(DialectsCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			# tests/e2e.py has the busy guard and runs scripts.
			common = DialectsCommon.common!(conn, ddl, Refused, Runs, Answers)
			wide : Sql.Conn(SecondLite.U128Db)
			wide = Sql.connect!(DialectsCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			(Bool.True, common.concat(DialectsCommon.own("sqlite", SecondLite.checks!(conn))).concat(DialectsCommon.own("sqlite u128", SecondLite.u128!(wide))))
		}
		_ => return Err(Exit(fail!("usage: dialects_lite lite FILE | pipe")))
	}
	{ lines, failed } = DialectsCommon.report(outcomes)
	for text in lines {
		_ = if (piped) Stderr.line!(text) else Stdout.line!(text)
	}
	if (failed == 0) Ok({}) else Err(Exit(1))
}

## One request out on stdout, its answer in from stdin.
line! : Str => Try(Str, Str)
line! = |text| {
	Stdout.line!(text) ? |_| "cannot write the request"
	Ok(Stdin.line!() ? |_| "the engine closed the pipe")
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}
