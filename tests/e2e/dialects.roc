# The checks of the four engines other than PostgreSQL, one small app (03
# R422, R423): first the common checks (`ping!`, the busy guard, raw rows, a
# script), then the engine's own module (tests/e2e/SecondLite.roc,
# SecondDuck.roc, SecondMy.roc, SecondMs.roc), on one connection. A small app
# of its own, so that its build stays short next to tests/e2e/cli.roc.
#
#   dialects lite FILE   basic-cli's SQLite (SqliteCli) on the database FILE,
#                        which should not exist yet
#   dialects duck        DuckDB in pipe mode (tests/relay_duckdb.py --lib), connection 0
#   dialects my          MySQL in pipe mode (tests/relay_mysql.py), connection 0
#   dialects ms          SQL Server in pipe mode (tests/relay_mssql.py), connection 0
#
# The pipe driver below gives every optional part of the relays' protocol
# (tests/relay_common.py): a script is its own request line (`script!`), and
# a reply's `columns` and a failure's optional fields are read when present
# (`Json.parse` fills a present `?:` field, 03 R435).
#
# Prints one line per check (on stderr in pipe mode, where stdout carries the
# requests) and exits with an error when one fails.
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
import sql.Dialect
import sql.Sql
import sql.Sqlite as Lite
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import cli_sql.SqliteCli
import SecondLite
import SecondDuck
import SecondMy
import SecondMs

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	# The mode and its argument, after whatever comes before them.
	all = args.map(|a| a.display())
	words = match all.find_first_index(|a| ["lite", "duck", "my", "ms"].contains(a)) {
		Ok(i) => all.drop_first(i)
		Err(_) => []
	}
	piped = match words {
		["duck"] | ["my"] | ["ms"] => Bool.True
		_ => Bool.False
	}
	outcomes = match words {
		["lite", file] => {
			db = Sqlite.open!(Path.utf8(file), {}) ? |e| Exit(fail!("cannot open SQLite ${file}: ${Str.inspect(e)}"))
			conn : Sql.Conn(Lite.Db({}))
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			common = common!(conn, "CREATE TABLE dl (a INTEGER PRIMARY KEY, b TEXT NOT NULL)", Inside, SecondLite.scripts, Answers)
			common.concat(own("sqlite", SecondLite.checks!(conn)))
		}
		["duck"] => {
			conn : Sql.Conn(Duckdb.Db({}))
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			common = common!(conn, "CREATE TABLE dl (a BIGINT PRIMARY KEY, b VARCHAR NOT NULL)", Refused, SecondDuck.scripts, Answers)
			common.concat(own("duckdb", SecondDuck.checks!(conn)))
		}
		["my"] => {
			conn : Sql.Conn(Mysql.Db({}))
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			common = common!(conn, "CREATE TABLE dl (a BIGINT PRIMARY KEY, b VARCHAR(20) NOT NULL)", Refused, SecondMy.scripts, Answers)
			common.concat(own("mysql", SecondMy.checks!(conn)))
		}
		["ms"] => {
			conn : Sql.Conn(Mssql.Db({}))
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			common = common!(conn, "CREATE TABLE dl (a BIGINT PRIMARY KEY, b NVARCHAR(20) NOT NULL)", Refused, SecondMs.scripts, SecondMs.select_one)
			common.concat(own("mssql", SecondMs.checks!(conn)))
		}
		_ => return Err(Exit(fail!("usage: dialects lite FILE | duck | my | ms")))
	}
	var $failed = 0.U64
	for (name, result) in outcomes {
		match result {
			Ok({}) => say!(piped, "ok    ${name}")
			Err(why) => {
				$failed = $failed + 1
				say!(piped, "FAIL  ${name}: ${why}")
			}
		}
	}
	if $failed == 0 {
		say!(piped, "all dialects checks passed (${outcomes.len().to_str()})")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} dialects checks failed")))
	}
}

## What a `Conn` captured by a transaction's body does on this transport (14
## F-7.1): the driver refuses it (`Busy(InTransaction)`, the relays' busy
## guard), or it runs on the transaction's own connection (basic-cli's
## SQLite is one connection).
Captured : [Refused, Inside]

## What `Sql.Unchecked.script` does on this transport: it runs; the driver
## has no `script!` (`Unsupported`); or the relay has no `script(text)` and
## answers `relay-script`. Each engine module says which (`SecondLite.scripts`).
Scripts : [Runs, Unsupported, RelayRefuses]

## What `ping!`'s fallback, `SELECT 1`, gives on this transport: it
## answers, or the transport fails it with the code given (SQL Server's
## relay, `SecondMs.select_one`).
SelectOne : [Answers, Fails(Str)]

## The common checks (03 R422): `ping!`, the busy guard, raw rows and a
## script, on one connection whose database has no table `dl` yet; `ddl`
## makes it, with an integer key `a` and a text `b`.
common! : Sql.Conn(Sql.Db(d, c)), Str, Captured, Scripts, SelectOne => List((Str, Try({}, Str))) where [d.Sql.Dialect]
common! = |conn, ddl, captured, scripts, select_one| {
	var $out = []

	# ping!: no `status!` in these drivers, so `SELECT 1` (03 R328).
	$out = $out.append(pinged("ping!", conn.ping!(), select_one))
	seen : Try(Try({}, Sql.Error), [Db(Sql.Error), App({}), TooManyRetries(Sql.Error)])
	seen = conn.transaction!({}, |_tx| Ok(conn.ping!()))
	want_seen = match captured {
		Refused => Ok(Err(Busy(InTransaction)))
		Inside => Ok(Ok({}))
	}
	$out = $out.append(equal("ping! of a Conn captured by a transaction's body (${Str.inspect(captured)})", seen, want_seen))
	$out = $out.append(pinged("ping! after the transaction", conn.ping!(), select_one))

	# Raw rows (03 R301): the names of a two-column read and its cells as text.
	made : Sql.Prepared(Sql.Db(d, c), Sql.Written)
	made = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(ddl)]))
	$out = $out.append(equal("the table", conn.run!(made).map_ok(|_| {}), Ok({})))
	filled : Sql.Prepared(Sql.Db(d, c), Sql.Written)
	filled = Sql.Unchecked.execute("INSERT INTO dl (a, b) VALUES (1, 'x'), (2, 'y;z')")
	$out = $out.append(equal("two rows written", conn.run!(filled), Ok({ affected: 2 })))
	dump : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	dump = Sql.Unchecked.rows("SELECT a, b FROM dl ORDER BY a")
	raw = conn.run!(dump)
	$out = $out.append(equal("raw rows: the columns", raw.map_ok(|r| r.columns), Ok(["a", "b"])))
	$out = $out.append(equal("raw rows: the cells as text", raw.map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell)))), Ok([["1", "x"], ["2", "y;z"]])))

	# A script: a `;` inside a string literal, then a second statement.
	two : Sql.Prepared(Sql.Db(d, c), {})
	two = Sql.Unchecked.script("INSERT INTO dl (a, b) VALUES (10, 'p;q'); INSERT INTO dl (a, b) VALUES (11, 'r')")
	ran = conn.run!(two)
	after : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	after = Sql.Unchecked.rows("SELECT b FROM dl WHERE a >= 10 ORDER BY a")
	left = conn.run!(after).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell))))
	$out = match scripts {
		Runs =>
			$out
				.append(equal("a script of two statements runs", ran, Ok({})))
				.append(equal("a script: both rows are there", left, Ok([["p;q"], ["r"]])))
		Unsupported =>
			$out
				.append(("a script without the driver's script! is Unsupported", if (is_unsupported(ran)) Ok({}) else Err("got ${Str.inspect(ran)}")))
				.append(equal("a refused script writes nothing", left, Ok([])))
		RelayRefuses => {
			# The relay's answer carries an optional field (`hint`), which
			# the pipe driver reads into `Sql.Error.info`.
			info = match ran {
				Err(e) => Sql.Error.info(e).map_ok(|i| (i.code, i.hint)).map_err(|_| "not a server error: ${Str.inspect(e)}")
				Ok(_) => Err("the script ran")
			}
			$out
				.append(equal("a script the relay does not run: its code and hint", info, Ok(("relay-script", "a relay runs a script when its connection has script(text)"))))
				.append(equal("a refused script writes nothing", left, Ok([])))
		}
	}
	$out
}

## A check of `ping!`'s result: `Ok({})`, or the server error of the code
## the transport is known to fail `SELECT 1` with.
pinged : Str, Try({}, Sql.Error), SelectOne -> (Str, Try({}, Str))
pinged = |name, got, select_one| match select_one {
	Answers => equal(name, got, Ok({}))
	Fails(code) => {
		seen_code = match got {
			Err(e) => Sql.Error.info(e).map_ok(|i| i.code) ?? ""
			Ok(_) => ""
		}
		("${name} (SELECT 1 fails through this transport with ${code})", if (seen_code == code) Ok({}) else Err("got ${Str.inspect(got)}"))
	}
}

is_unsupported : Try({}, Sql.Error) -> Bool
is_unsupported = |r| match r {
	Err(Unsupported(_)) => Bool.True
	_ => Bool.False
}

## The engine module's failures as checks: one passing line when it has none.
own : Str, List(Str) -> List((Str, Try({}, Str)))
own = |engine, failures| if (failures.is_empty()) [("${engine}: the engine's own checks", Ok({}))] else failures.map(|why| ("${engine}", Err(why)))

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

say! : Bool, Str => {}
say! = |piped, text| {
	_ = if (piped) Stderr.line!(text) else Stdout.line!(text)
	{}
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}

## A driver over stdin and stdout (tests/relay_common.py): each request is
## one line of JSON out, each answer one line of JSON in. A script is a line
## of its own, `{"conn", "pinned", "script"}`.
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
		pinned = {
			execute!: |request| exchange!({ conn: id, pinned: Bool.True, request }),
			script!: |text2| script!({ conn: id, pinned: Bool.True, script: text2 }),
		}
		Ok(pinned)
	},
	release!: |{}| {},
	script!: |text| script!({ conn: id, pinned: Bool.False, script: text }),
}

## The answer of the relay: the reply (with its `columns` when the relay
## gives them), the failure with every field the relay gives, or the refusal
## of the busy guard.
Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	answer!(text)
}

script! : { conn : U64, pinned : Bool, script : Str } => Try({}, Dialect.DriverError)
script! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("the script has no JSON form")
	answer!(text).map_ok(|_| {})
}

answer! : Str => Try(Dialect.Reply, Dialect.DriverError)
answer! = |text| {
	Stdout.line!(text) ? |_| Connection("cannot write the request")
	line = Stdin.line!() ? |_| Connection("the engine closed the pipe")
	parsed : Try(Answer, _)
	parsed = Json.parse(line)
	match parsed {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
