# The dialects checks on DuckDB (03 R422, R423, R480): the common checks of
# DialectsCommon.roc (`ping!`, the busy guard, raw rows, a script), then
# DuckDB's own (SecondDuck.roc), on one connection. One small app per engine,
# so that each build stays well under the job's 600 s (F-15n.6).
#
#   dialects_duck duck   DuckDB in pipe mode (tests/relay_duckdb.py --lib), connection 0
#
# Prints one line per check on stderr (stdout carries the requests) and
# exits with an error when one fails.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.OsStr
import sql.Sql
import sql.Duckdb
import DialectsCommon
import SecondDuck

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	match DialectsCommon.words(args.map(|a| a.display()), ["duck"]) {
		["duck"] => {}
		_ => return Err(Exit(fail!("usage: dialects_duck duck")))
	}
	conn : Sql.Conn(Duckdb.Db({}))
	conn = Sql.connect!(DialectsCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	common = DialectsCommon.common!(conn, "CREATE TABLE dl (a BIGINT PRIMARY KEY, b VARCHAR NOT NULL)", Refused, SecondDuck.scripts, Answers)
	# The `U128` checks: a second connection of the same engine, with the plugin `u128`.
	wide : Sql.Conn(SecondDuck.U128Db)
	wide = Sql.connect!(DialectsCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	finish!(common.concat(DialectsCommon.own("duckdb", SecondDuck.checks!(conn))).concat(DialectsCommon.own("duckdb u128", SecondDuck.u128!(wide))))
}

## Prints the report on stderr; an error when a check failed.
finish! : List((Str, Try({}, Str))) => Try({}, [Exit(I32)])
finish! = |outcomes| {
	{ lines, failed } = DialectsCommon.report(outcomes)
	for text in lines {
		_ = Stderr.line!(text)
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
