# At most one row (`ready_single`, 03 R297), raw rows (`Sql.Unchecked.rows`,
# R301) and the reply check of `Sql.Unchecked.query` (R302) on a real engine.
# A small app of its own, so that its build stays short next to
# the cli apps (tests/e2e/cli_*.roc).
#
#   rows lite    SQLite in memory (basic-cli's): no reply columns, so only
#                duplicate names are checked, and an empty reply has no columns
#   rows pg      PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD), database
#                `postgres`, in a temporary table: the reply columns too
#   rows duck    DuckDB in pipe mode (tests/relay_duckdb.py --lib), connection 0
#   rows my      MySQL in pipe mode (tests/relay_mysql.py), connection 0
#   rows ms      SQL Server in pipe mode (tests/relay_mssql.py), connection 0:
#                the relay gives the reply columns (03 R421)
#                (a relay with no reply columns is checked as on SQLite; 03 R422)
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
import pf.Env
import sql.Dialect
import sql.Sql
import sql.Sqlite as Lite
import sql.Postgres
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import cli_sql.SqliteCli
import cli_sql.PgCli

Lt : Lite.Db({})

Pg : Postgres.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

Tagged : { k : I64, tag : Str }

tagged : {} -> Sql.Table(db, Tagged, Tagged)
tagged = |{}| Sql.table("rw")

single_tag = |t| Sql.from(tagged({})).filter(|x| x.tag == t).ready_single()

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	mode = args.map(|a| a.display()).find_first(|a| ["lite", "pg", "duck", "my", "ms"].contains(a)) ?? ""
	piped = ["duck", "my", "ms"].contains(mode)
	outcomes = match mode {
		"lite" => {
			db = Sqlite.open_in_memory!() ? |e| Exit(fail!("cannot open SQLite: ${Str.inspect(e)}"))
			conn : Sql.Conn(Lt)
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE rw (k INTEGER PRIMARY KEY, tag TEXT NOT NULL)"))
			checks!(conn, Untyped)
		}
		"pg" => {
			conn : Sql.Conn(Pg)
			conn = Sql.connect!(PgCli.driver(pg_config!({}))) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TEMP TABLE rw (k int8 PRIMARY KEY, tag text NOT NULL)"))
			checks!(conn, Typed("int8"))
		}
		"duck" => {
			conn : Sql.Conn(Duck)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE rw (k BIGINT PRIMARY KEY, tag VARCHAR NOT NULL)"))
			checks!(conn, Typed("BIGINT"))
		}
		"my" => {
			conn : Sql.Conn(My)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE rw (k BIGINT PRIMARY KEY, tag VARCHAR(20) NOT NULL)"))
			checks!(conn, Typed("BIGINT"))
		}
		"ms" => {
			conn : Sql.Conn(Ms)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE rw (k BIGINT PRIMARY KEY, tag NVARCHAR(20) NOT NULL)"))
			checks!(conn, Typed("bigint"))
		}
		_ => return Err(Exit(fail!("usage: rows lite | pg | duck | my | ms")))
	}
	var $failed = 0.U64
	for (name, result) in outcomes {
		match result {
			Ok({}) => {
				say!(piped, "ok    ${name}")
			}
			Err(why) => {
				$failed = $failed + 1
				say!(piped, "FAIL  ${name}: ${why}")
			}
		}
	}
	if $failed == 0 {
		say!(piped, "all rows checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} rows checks failed")))
	}
}

## The checks on one engine: `Typed(name)` when its driver gives the reply
## columns, with `name` the engine's name of the integer column `k`.
checks! : Sql.Conn(Sql.Db(d, c)), [Typed(Str), Untyped] => List((Str, Try({}, Str))) where [d.Sql.Dialect]
checks! = |conn, typed| {
	var $out = []
	filled : Sql.Prepared(Sql.Db(d, c), Sql.Written)
	filled = Sql.Unchecked.execute("INSERT INTO rw (k, tag) VALUES (1, 'a'), (2, 'b'), (3, 'b'), (4, 'b')")
	_ = conn.run!(filled)

	# ready_single: no row, one row, three rows (the engine stops at two).
	$out = $out.append(equal("ready_single, no row", conn.run!(single_tag("z")), Ok(Err(NotFound))))
	$out = $out.append(equal("ready_single, one row", conn.run!(single_tag("a")), Ok(Ok({ k: 1, tag: "a" }))))
	$out = $out.append(equal("ready_single, three rows", conn.run!(single_tag("b")), Ok(Err(MoreThanOne))))

	# Raw rows: the columns in order, the cells as text, a row read into a type.
	dump : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	dump = Sql.Unchecked.rows("SELECT k, tag, NULL AS n FROM rw ORDER BY k")
	raw = conn.run!(dump)
	$out = $out.append(equal("raw rows: the columns", raw.map_ok(|r| r.columns), Ok(["k", "tag", "n"])))
	$out = $out.append(equal("raw rows: the last row as text", raw.map_ok(|r| (r.rows.last() ?? []).map(|x| Sql.Unchecked.cell_text(x.cell))), Ok(["4", "b", ""])))
	first : Try(Try(Tagged, Sql.Error), [Db(Sql.Error)])
	first = raw.map_ok(|r| Sql.Unchecked.read(r.rows.first() ?? []))
	$out = $out.append(equal("raw rows: a row read into a type", first, Ok(Ok({ k: 1, tag: "a" }))))
	none : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	none = Sql.Unchecked.rows("SELECT k, tag FROM rw WHERE k < 0")
	want_columns = match typed {
		Typed(_) => ["k", "tag"]
		Untyped => []
	}
	$out = $out.append(equal("raw rows: no rows", conn.run!(none), Ok({ columns: want_columns, rows: [] })))

	# The reply check: two columns of one name, on every driver.
	two : Sql.Prepared(Sql.Db(d, c), List({ k : I64 }))
	two = Sql.Unchecked.query("SELECT k, k FROM rw")
	$out = $out.append(equal("two columns of one name", conn.run!(two), Err(Db(Decode({ column: "k", expected: "one column of this name", found: "2 columns" })))))

	# With no rows: refused where the driver gives the columns' types, else `Ok([])`.
	empty : Sql.Prepared(Sql.Db(d, c), List({ k : Str }))
	empty = Sql.Unchecked.query("SELECT k FROM rw WHERE k < 0")
	want = match typed {
		Typed(name) => Err(Db(Decode({ column: "k", expected: "text", found: "a column of type ${name}" })))
		Untyped => Ok([])
	}
	$out = $out.append(equal("an empty reply whose column has another type", conn.run!(empty), want))
	$out
}

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

## The server: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres),
## PGPASSWORD (empty), database `postgres`.
pg_config! : {} => PgCli.Config
pg_config! = |{}| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: "postgres",
		password: env!("PGPASSWORD", ""),
	}
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}

say! : Bool, Str => {}
say! = |piped, text| {
	_ = if (piped) Stderr.line!(text) else Stdout.line!(text)
	{}
}

## A driver over stdin and stdout, as in tests/e2e/uniques.roc: each request
## is one line of JSON out, each reply one line of JSON in
## (tests/relay_common.py).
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
