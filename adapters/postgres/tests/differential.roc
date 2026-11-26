# The differential suite through the PostgreSQL driver (05 §13.1, §15 Phase
# 10): tests/differential.py, engine `pgwire`, sends one case per line on
# stdin, and this app runs it through `PgCli` (adapters/basic-cli) and the
# wire protocol of postgres-wire/. A line is
#   { stmts: [{ sql, params }], keep: [index, ...] }
# with `Dialect.Param` values. The app runs the statements in one
# transaction (`begin!`, then the pinned connection), rolls it back, and
# answers one line: `{ "Rows": [[cell, ...], ...] }` with the rows of the
# statements in `keep`, or `{ "Failed": message }`.
#
# Server: PGHOST (default 127.0.0.1), PGPORT (default 5432), PGUSER (default
# postgres), PGPASSWORD (default empty), PGDATABASE (default postgres).
# At most 10,000 lines.
app [main!] {
	cli_sql: "../../basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Env
import pf.OsStr
import sql.Dialect
import cli_sql.PgCli

Case : { stmts : List({ sql : Str, params : List(Dialect.Param) }), keep : List(U64) }

Answer : [Rows(List(List(Dialect.Cell))), Failed(Str)]

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	config = config!({})
	connection = match (PgCli.driver(config).acquire!)({}) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	var $n = 0
	while $n < 10_000 {
		$n = $n + 1
		line = match Stdin.line!() {
			Ok(l) => l
			Err(_) => break
		}
		parsed : Try(Case, _)
		parsed = Json.parse(line)
		answer = match parsed {
			Ok(c) => run_case!(connection, c)
			Err(_) => Failed("the line is not a case: ${line}")
		}
		text = Json.to_str_try(answer) ?? "{\"Failed\":\"a value has no JSON form\"}"
		match Stdout.line!(text) {
			Ok(_) => {}
			Err(_) => break
		}
	}
	(connection.release!)({})
	Ok({})
}

run_case! : Dialect.Connection, Case => Answer
run_case! = |connection, c| {
	pinned = match (connection.begin!)("BEGIN") {
		Ok(p) => p
		Err(e) => return Failed(message(e))
	}
	var $rows = []
	var $k = 0
	var $failed = Err(None)
	for s in c.stmts {
		match (pinned.execute!)({ sql: s.sql, params: s.params, columns: [], returns_rows: Bool.True }) {
			Ok(reply) =>
				if c.keep.contains($k) {
					$rows = $rows.concat(reply.rows.map(|r| r.map(|x| x.cell)))
				}
			Err(e) => {
				$failed = Ok(message(e))
				break
			}
		}
		$k = $k + 1
	}
	_ = (pinned.execute!)({ sql: "ROLLBACK", params: [], columns: [], returns_rows: Bool.False })
	match $failed {
		Ok(why) => Failed(why)
		Err(None) => Rows($rows)
	}
}

message : Dialect.DriverError -> Str
message = |e| match e {
	Server(f) => "ERROR: ${f.message} (${f.code})"
	_ => Str.inspect(e)
}

config! : {} => PgCli.Config
config! = |{}| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: env!("PGDATABASE", "postgres"),
		password: env!("PGPASSWORD", ""),
	}
}

fail! : Str => Try({}, [Exit(I32)])
fail! = |why| {
	_ = Stderr.line!(why)
	Err(Exit(1))
}
