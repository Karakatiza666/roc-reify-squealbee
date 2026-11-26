# The search example of Phase 6 on basic-cli (05 §15): `Search.run_all!`
# through the SQLite driver of adapters/basic-cli (`SqliteCli`), on a fresh
# in-memory database of the SQLite that basic-cli bundles.
#
#   roc examples/search/cli.roc          the platform's SQLite (3.49)
#   roc examples/search/cli.roc -- pipe  each request as one JSON line on stdout,
#                                     each reply read as one JSON line from
#                                     stdin: tests/e2e.py answers them from
#                                     another SQLite, such as 3.37.2 without
#                                     JSON1 (05 §13)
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
import sql.Dialect
import sql.Sql
import cli_sql.SqliteCli
import Search

main! : List(OsStr) => Try({}, _)
main! = |args| {
	piped = args.map(|a| a.display()).contains("pipe")
	driver =
		if piped {
			pipe_driver
		} else {
			match Sqlite.open_in_memory!() {
				Ok(db) => SqliteCli.driver(db)
				Err(e) => return fail!("cannot open SQLite: ${Str.inspect(e)}")
			}
		}
	conn : Sql.Conn(Search.Lite)
	conn = match Sql.connect!(driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	# In pipe mode stdout carries the requests, so the report goes to stderr.
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(piped, text)
	}
	failed = match Search.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a check could not run: ${Str.inspect(e)}")
	}
	conn.close!()
	if failed == 0 {
		say!(piped, "all search checks passed")
		Ok({})
	} else {
		fail!("${failed.to_str()} search checks failed")
	}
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

## A driver over stdin and stdout: each request is one line of JSON out, each
## reply one line of JSON in, so another process runs the statements.
pipe_driver : Dialect.Driver
pipe_driver = {
	acquire!: |{}| Ok(pipe_connection),
	shutdown!: |{}| {},
}

pipe_connection : Dialect.Connection
pipe_connection = {
	execute!: exchange!,
	begin!: |text| {
		_ = exchange!({ sql: text, params: [], columns: [], returns_rows: Bool.False })?
		Ok({ execute!: exchange! })
	},
	release!: |{}| {},
}

## The reply of the other process: the reply, or the failure it reports.
Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure)]

exchange! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |request| {
	text = Json.to_str_try(request) ? |_| Protocol("a parameter is a float with no JSON form")
	Stdout.line!(text) ? |_| Connection("cannot write the request")
	line = Stdin.line!() ? |_| Connection("the engine closed the pipe")
	answer : Try(Answer, _)
	answer = Json.parse(line)
	match answer {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
