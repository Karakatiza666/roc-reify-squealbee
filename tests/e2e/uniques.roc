# Which key of the schema a unique violation names, on each engine (03 R270,
# R271; tests/e2e/Uniques.roc). A small app of its own, so that its build
# stays short next to the cli apps (tests/e2e/cli_*.roc).
#
#   uniques lite    SQLite in memory (basic-cli's)
#   uniques pg      PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD): the
#                   database sqlb_uniques, made again
#   uniques duck    DuckDB in pipe mode (tests/relay_duckdb.py --lib), connection 0
#   uniques my      MySQL in pipe mode (tests/relay_mysql.py), connection 0
#   uniques ms      SQL Server in pipe mode (tests/relay_mssql.py), connection 0
#
# Prints one line per check (on stderr in pipe mode) and exits with an error
# when one fails.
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
import cli_sql.SqliteCli
import cli_sql.PgCli
import Uniques

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	mode = args.map(|a| a.display()).find_first(|a| ["lite", "pg", "duck", "my", "ms"].contains(a)) ?? ""
	piped = ["duck", "my", "ms"].contains(mode)
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(piped, text)
	}
	failed = match mode {
		"lite" => {
			db = Sqlite.open_in_memory!() ? |e| Exit(fail!("cannot open SQLite: ${Str.inspect(e)}"))
			conn : Sql.Conn(Uniques.Lite)
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Uniques.run!(conn, Uniques.lite_schema, Bool.True, report!)
		}
		"pg" => {
			base = pg_config!({})
			admin : Sql.Conn(Uniques.Pg)
			admin = Sql.connect!(PgCli.driver(base)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = admin.run!(Sql.Unchecked.execute("DROP DATABASE IF EXISTS sqlb_uniques")) ? |e| Exit(fail!("DROP DATABASE: ${Str.inspect(e)}"))
			_ = admin.run!(Sql.Unchecked.execute("CREATE DATABASE sqlb_uniques")) ? |e| Exit(fail!("CREATE DATABASE: ${Str.inspect(e)}"))
			admin.close!()
			conn : Sql.Conn(Uniques.Pg)
			conn = Sql.connect!(PgCli.driver({ ..base, database: "sqlb_uniques" })) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Uniques.run!(conn, Uniques.pg_schema, Bool.True, report!)
		}
		"duck" => {
			conn : Sql.Conn(Uniques.Duck)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Uniques.run!(conn, Uniques.duck_schema, Bool.True, report!)
		}
		"my" => {
			conn : Sql.Conn(Uniques.My)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Uniques.run!(conn, Uniques.my_schema, Bool.True, report!)
		}
		"ms" => {
			conn : Sql.Conn(Uniques.Ms)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			Uniques.run!(conn, Uniques.ms_schema, Bool.True, report!)
		}
		_ => return Err(Exit(fail!("usage: uniques lite | pg | duck | my | ms")))
	}
	if failed == 0 {
		say!(piped, "all unique key checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${failed.to_str()} unique key checks failed")))
	}
}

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

## A driver over stdin and stdout, as in tests/e2e/CliPipe.roc: each request is
## one line of JSON out, each reply one line of JSON in.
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
