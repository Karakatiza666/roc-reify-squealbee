# The PostgreSQL checks on basic-webserver (05 §15 Phase 10b): the
# transactions of `BankPg.run_all!`, its deadlock, the migrations of
# `Migrations.run_all!`, the platform's stream limit and a statement timeout, through the driver
# of adapters/basic-webserver (`PgServer`), in `init!`, on the server of
# PGHOST and PGPORT (user PGUSER, password PGPASSWORD). The program prints
# one line per check and exits (0 when all pass) without serving.
#
#   PGHOST=127.0.0.1 PGPORT=55441 roc tests/e2e/server_pg.roc
app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	pg: "../../postgres-wire/src/main.roc",
	server_sql: "../../adapters/basic-webserver/main.roc",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.OsStr
import pf.Server
import pf.Stdout
import http.Response
import sql.Dialect
import sql.Sql
import pg.PgWire
import server_sql.PgServer
import BankPg
import Migrations

Context : {}

program = { init!, respond!, shutdown! }

init! = || Err(Exit(check!()))

check! : () => I64
check! = || {
	base = config!()
	admin = match (PgServer.driver(base).acquire!)({}) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	setup = [
		"DROP DATABASE IF EXISTS sqlb_ws_tx",
		"CREATE DATABASE sqlb_ws_tx",
		"ALTER DATABASE sqlb_ws_tx SET deadlock_timeout = '100ms'",
		"DROP DATABASE IF EXISTS sqlb_ws_mig",
		"CREATE DATABASE sqlb_ws_mig",
	]
	for text in setup {
		match (admin.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.False }) {
			Ok(_) => {}
			Err(e) => return say!("${text}: ${Str.inspect(e)}", 2)
		}
	}
	(admin.release!)({})
	report! = |o| {
		_ = match o.problem {
			Ok(_) => Stdout.line!("ok    ${o.name}")
			Err(why) => Stdout.line!("FAIL  ${o.name}: ${why}")
		}
		{}
	}

	tx_config = { ..base, database: "sqlb_ws_tx" }
	tx_driver = PgServer.driver(tx_config)
	conn : Sql.Conn(BankPg.Pg)
	conn = match Sql.connect!(tx_driver) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	other = match (tx_driver.acquire!)({}) {
		Ok(c) => c
		Err(e) => return say!("cannot connect a second session: ${Str.inspect(e)}", 2)
	}
	tx_failed = match BankPg.run_all!(conn, other, report!) {
		Ok(n) => n
		Err(e) => return say!("a transaction check could not run: ${Str.inspect(e)}", 1)
	}
	second = match PgServer.open!(tx_config) {
		Ok(s) => s
		Err(e) => return say!("cannot open a session: ${Str.inspect(e)}", 2)
	}
	wire! = |text| PgWire.execute!(second, text, []).map_ok(|_| {}).map_err(Str.inspect)
	lock_both! = |{}| {
		wire!("SET deadlock_timeout = '10s'")?
		wire!("BEGIN")?
		wire!("UPDATE accounts SET balance = balance + 1 WHERE owner = 'dan'")?
		PgWire.send_execute!(second, "UPDATE accounts SET balance = balance + 1 WHERE owner = 'lea'", []).map_err(Str.inspect)
	}
	finish! = |{}| {
		_ = PgWire.receive!(second).map_err(Str.inspect)?
		wire!("COMMIT")
	}
	dl_failed = match BankPg.deadlock!(conn, lock_both!, finish!, report!) {
		Ok(n) => n
		Err(e) => return say!("the deadlock check could not run: ${Str.inspect(e)}", 1)
	}
	PgWire.terminate!(second)
	(other.release!)({})
	conn.close!()

	# 03 R82: the session lock and the transactions of a run on one session.
	mig_conn : Sql.Conn(Migrations.Pg)
	mig_conn = match Sql.connect!(PgServer.driver({ ..base, database: "sqlb_ws_mig" })) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	mig_failed = match Migrations.run_all!(mig_conn, Migrations.pg_versions, Migrations.pg_queries, Bool.False, report!) {
		Ok(n) => n
		Err(e) => return say!("a migration check could not run: ${e}", 1)
	}
	mig_conn.close!()

	large = large_check!(base)
	report!(large)
	limit = limit_check!(base)
	report!(limit)
	timeout = timeout_check!(base)
	report!(timeout)
	failed = tx_failed + dl_failed + mig_failed + (if (large.problem.is_err()) 1 else 0) + (if (limit.problem.is_err()) 1 else 0) + (if (timeout.problem.is_err()) 1 else 0)
	if (failed == 0) say!("all basic-webserver PostgreSQL checks passed", 0) else say!("${failed.to_str()} basic-webserver PostgreSQL checks failed", 1)
}

## 03 R102: a row larger than the platform's 8 MiB read limit, a 9 MiB
## `TEXT` and a 5 MiB `BYTEA` (10 MiB as hex), read back whole.
large_check! : PgServer.Config => { name : Str, problem : Try({}, Str) }
large_check! = |base| {
	name = "a 9 MiB TEXT and a 5 MiB BYTEA read back (messages larger than 8 MiB)"
	text_size = 9 * 1024 * 1024
	bytes_size = 5 * 1024 * 1024
	c = match (PgServer.driver(base).acquire!)({}) {
		Ok(x) => x
		Err(e) => return { name, problem: Err("cannot connect: ${Str.inspect(e)}") }
	}
	read! = |text| (c.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.True })
	text_reply = read!("SELECT repeat('x', ${text_size.to_str()}) AS t")
	bytes_reply = read!("SELECT decode(repeat('ab', ${bytes_size.to_str()}), 'hex') AS b")
	(c.release!)({})
	cell_of = |reply| match reply {
		Ok({ rows: [[{ cell, .. }]], .. }) => Ok(cell)
		Ok(r) => Err("${r.rows.len().to_str()} rows")
		Err(e) => Err(Str.inspect(e))
	}
	describe = |x| match x {
		Ok(_) => "a value of another type"
		Err(e) => e
	}
	problem =
		match (cell_of(text_reply), cell_of(bytes_reply)) {
			(Ok(Text(t)), Ok(Bytes(b))) if t == Str.repeat("x", text_size) and b == List.repeat(0xab, bytes_size) => Ok({})
			(Ok(Text(t)), Ok(Bytes(b))) => Err("wrong values: ${t.count_utf8_bytes().to_str()} text bytes, ${b.len().to_str()} bytes")
			(t, b) => Err("text: ${describe(t)}, bytes: ${describe(b)}")
		}
	{ name, problem }
}

## The platform keeps at most 64 TCP streams: 64 sessions open, the 65th is
## refused with an error that names the limit, and after closing one a new
## session opens again.
limit_check! : PgServer.Config => { name : Str, problem : Try({}, Str) }
limit_check! = |base| {
	name = "64 sessions open; the 65th is refused (CapacityExhausted); after a close, one opens again"
	driver = PgServer.driver(base)
	first = match (driver.acquire!)({}) {
		Ok(c) => c
		Err(e) => return { name, problem: Err("the first session: ${Str.inspect(e)}") }
	}
	var $open = []
	var $refused = Err("no session was refused")
	for _ in List.repeat({}, 64) {
		match (driver.acquire!)({}) {
			Ok(c) => {
				$open = $open.append(c)
			}
			Err(e) => {
				$refused = Ok(Str.inspect(e))
				break
			}
		}
	}
	count = $open.len() + 1
	# The platform frees a stream when its last reference goes: this is the
	# last use of `first`.
	(first.release!)({})
	again = (driver.acquire!)({})
	problem =
		match ($refused, again) {
			(Ok(why), Ok(c)) if count == 64 and why.contains("CapacityExhausted") => {
				(c.release!)({})
				Ok({})
			}
			_ => Err("opened ${count.to_str()}, refused: ${Str.inspect($refused)}, again: ${Str.inspect(again.map_ok(|_| {}))}")
		}
	for c in $open {
		(c.release!)({})
	}
	{ name, problem }
}

## `statement_timeout`: the server ends `pg_sleep(5)` after 1 s; the driver
## gives `Timeout`, and the session goes on.
timeout_check! : PgServer.Config => { name : Str, problem : Try({}, Str) }
timeout_check! = |base| {
	name = "statement_timeout: a longer statement is Timeout, and the session goes on"
	c = match (PgServer.driver({ ..base, statement_timeout: 1000 }).acquire!)({}) {
		Ok(x) => x
		Err(e) => return { name, problem: Err("cannot connect: ${Str.inspect(e)}") }
	}
	read! = |text| (c.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.True }).map_ok(|r| r.rows.map(|row| row.map(|x| x.cell)))
	slow = read!("SELECT pg_sleep(5)")
	after = read!("SELECT 1")
	(c.release!)({})
	problem =
		match (slow, after) {
			(Err(Timeout("canceling statement due to statement timeout (SQLSTATE 57014)")), Ok([[Int(1)]])) => Ok({})
			_ => Err("slow: ${Str.inspect(slow)}, after: ${Str.inspect(after)}")
		}
	{ name, problem }
}

config! : () => PgServer.Config
config! = || {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: "postgres",
		password: env!("PGPASSWORD", ""),
	}
}

say! : Str, I64 => I64
say! = |text, code| {
	_ = Stdout.line!(text)
	code
}

respond! = |_request, _context| Ok(Server.respond(Response.from_status(404)))

shutdown! = |_reason, _context| Ok({})
