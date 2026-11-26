# The end-to-end reads of Phase 4 on basic-webserver (05 §15): `Club.run_all!`
# through the SQLite driver of adapters/basic-webserver (`SqliteServer`), in
# `init!`, on a fresh database file in the current directory. Then the
# transactions of Phase 7 (`Bank.run_all!`) on a second pool, of the file
# `e2e-tx.sqlite`. The program prints one line per check and exits (0 when
# all pass) without serving.
#
#   roc examples/e2e/server.roc
app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	server_sql: "../../adapters/basic-webserver/main.roc",
	sql: "../../src/main.roc",
}

import pf.Path
import pf.Server
import pf.Sqlite
import pf.Stdout
import http.Response
import sql.Sql
import server_sql.SqliteServer
import Club
import Bank

Context : {}

program = { init!, respond!, shutdown! }

path : Path
path = "e2e-server.sqlite"

tx_path : Path
tx_path = "e2e-tx.sqlite"

init! = || {
	code = check!()
	_ = Path.delete!(path)
	tx_code = check_tx!()
	_ = Path.delete!(tx_path)
	_ = Path.delete!("e2e-tx.sqlite-wal")
	_ = Path.delete!("e2e-tx.sqlite-shm")
	Err(Exit(if (code == 0) tx_code else code))
}

## The transactions: a pool in WAL mode with a 100 ms busy timeout. The
## second connection of `Bank.run_all!` is another lease of the same pool; a
## `Conn` captured by a body runs on another pooled connection (`Outside`).
check_tx! : () => I64
check_tx! = || {
	_ = Path.delete!(tx_path)
	db = match Sqlite.open!({ ..Sqlite.default_config(tx_path), busy_timeout_ms: 100, journal_mode: Wal }) {
		Ok(x) => x
		Err(e) => return say!("cannot open SQLite: ${Str.inspect(e)}", 2)
	}
	driver = SqliteServer.driver(db)
	conn : Sql.Conn(Bank.Lite)
	conn = match Sql.connect!(driver) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	other = match (driver.acquire!)({}) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	report! = |o| {
		_ = match o.problem {
			Ok(_) => Stdout.line!("ok    ${o.name}")
			Err(why) => Stdout.line!("FAIL  ${o.name}: ${why}")
		}
		{}
	}
	match Bank.run_all!(conn, other, Outside, report!) {
		Ok(0) => say!("all transaction checks passed", 0)
		Ok(n) => say!("${n.to_str()} transaction checks failed", 1)
		Err(e) => say!("a transaction check could not run: ${Str.inspect(e)}", 1)
	}
}

check! : () => I64
check! = || {
	_ = Path.delete!(path)
	db = match Sqlite.open!({ ..Sqlite.default_config(path), journal_mode: Delete }) {
		Ok(x) => x
		Err(e) => return say!("cannot open SQLite: ${Str.inspect(e)}", 2)
	}
	conn : Sql.Conn(Club.Lite)
	conn = match Sql.connect!(SqliteServer.driver(db)) {
		Ok(c) => c
		Err(e) => return say!("cannot connect: ${Str.inspect(e)}", 2)
	}
	report! = |o| {
		_ = match o.problem {
			Ok(_) => Stdout.line!("ok    ${o.name}")
			Err(why) => Stdout.line!("FAIL  ${o.name}: ${why}")
		}
		{}
	}
	match Club.run_all!(conn, report!) {
		Ok(0) => say!("all end-to-end checks passed", 0)
		Ok(n) => say!("${n.to_str()} end-to-end checks failed", 1)
		Err(e) => say!("a check could not run: ${Str.inspect(e)}", 1)
	}
}

say! : Str, I64 => I64
say! = |text, code| {
	_ = Stdout.line!(text)
	code
}

respond! = |_request, _context| Ok(Server.respond(Response.from_status(404)))

shutdown! = |_reason, _context| Ok({})
