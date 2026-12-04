# Nested lists (03 R250) through a real driver: `Nested.run_all!` in pipe
# mode on connection 1, answered by an engine relay:
#
#   python3 -I tests/relay_duckdb.py --lib BINARY duck
#   python3 -I tests/relay_mysql.py BINARY my
#   python3 -I tests/relay_mssql.py BINARY ms
#
# An app of its own, not a mode of the cli apps (tests/e2e/cli_*.roc): four more dialects'
# statements there push that build past the 600 s cap of one local job.
# PostgreSQL reads a nested list through its own driver in the shop example
# (`Shop.orders_of`, tests/shop_http.py).
#
# The report goes to stderr; exits with an error when a check fails.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.OsStr
import sql.Dialect
import sql.Sql
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import Nested

main! : List(OsStr) => Try({}, _)
main! = |args| {
	mode = args.map(|a| a.display())
	failed =
		if mode.contains("duck") {
			conn : Sql.Conn(Duckdb.Db({}))
			conn = Sql.connect!(pipe_driver(1)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Nested.run_all!(conn, duck_stmts, report!) ? |e| Exit(fail!("a check could not run: ${Str.inspect(e)}"))
		} else if mode.contains("my") {
			conn : Sql.Conn(Mysql.Db({}))
			conn = Sql.connect!(pipe_driver(1)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Nested.run_all!(conn, my_stmts, report!) ? |e| Exit(fail!("a check could not run: ${Str.inspect(e)}"))
		} else if mode.contains("ms") {
			conn : Sql.Conn(Mssql.Db({}))
			conn = Sql.connect!(pipe_driver(1)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Nested.run_all!(conn, ms_stmts, report!) ? |e| Exit(fail!("a check could not run: ${Str.inspect(e)}"))
		} else {
			return Err(Exit(fail!("usage: nested duck | my | ms")))
		}
	if failed == 0 {
		_ = Stderr.line!("all nested-list checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${failed.to_str()} nested-list checks failed")))
	}
}

# The statements of each database type, rendered while the compiler runs.
duck_stmts : Nested.Stmts(Duckdb.Db({}))
duck_stmts = Nested.stmts({})

my_stmts : Nested.Stmts(Mysql.Db({}))
my_stmts = Nested.stmts({})

ms_stmts : Nested.Stmts(Mssql.Db({}))
ms_stmts = Nested.stmts({})

report! : Nested.Outcome => {}
report! = |o| {
	text = match o.problem {
		Ok(_) => "ok    ${o.name}"
		Err(why) => "FAIL  ${o.name}: ${why}"
	}
	_ = Stderr.line!(text)
	{}
}

fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}

## A driver over stdin and stdout: each request is one line of JSON out, each
## reply one line of JSON in (as tests/e2e/CliPipe.roc).
pipe_driver : U64 -> Dialect.Driver
pipe_driver = |id| {
	acquire!: |{}| Ok(pipe_connection(id)),
	shutdown!: |{}| {},
}

pipe_connection : U64 -> Dialect.Connection
pipe_connection = |id| {
	execute!: |request| exchange!({ conn: id, pinned: Bool.False, request }),
	begin!: |text| {
		_ = exchange!({ conn: id, pinned: Bool.False, request: { sql: text, params: [], columns: [], returns_rows: Bool.False } })?
		pinned : Dialect.Pinned
		pinned = { execute!: |request| exchange!({ conn: id, pinned: Bool.True, request }) }
		Ok(pinned)
	},
	release!: |{}| {},
}

Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	Stdout.line!(text) ? |_| Connection("cannot write the request")
	line = Stdin.line!() ? |_| Connection("the engine closed the pipe")
	answer : Try(Answer, _)
	answer = Json.parse(line)
	match answer {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
