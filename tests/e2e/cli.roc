# The end-to-end reads of Phase 4 on basic-cli (05 §15): `Club.run_all!`
# through the SQLite driver of adapters/basic-cli (`SqliteCli`), on a fresh
# in-memory database of the SQLite that basic-cli bundles. Then the
# transactions of Phase 7 (`Bank.run_all!`) on a fresh database file,
# `e2e-tx.sqlite` in the current directory, through two connections. Then the
# migrations of Phase 8 (`Migrations.run_all!`) on a fresh in-memory database
# (connection 3 in pipe mode).
#
#   roc tests/e2e/cli.roc          the platform's SQLite (3.49)
#   roc tests/e2e/cli.roc -- pipe  each request as one JSON line on stdout,
#                                     each reply read as one JSON line from
#                                     stdin: tests/e2e.py answers them from
#                                     another SQLite, such as 3.37.2 without
#                                     JSON1 (05 §13). A line is
#                                     { conn, pinned, request }: the
#                                     connection (0 for Club, 1 and 2 for
#                                     Bank) and whether the request came
#                                     through a transaction's `Pinned`
#   roc tests/e2e/cli.roc -- pg    only the transactions of Phase 7 on
#                                     PostgreSQL (`BankPg.run_all!`), a deadlock
#                                     with a second session, and the migrations
#                                     of Phase 8, through the PostgreSQL driver
#                                     of Phase 10 (`PgCli`, postgres-wire/) on
#                                     the server of PGHOST, PGPORT, PGUSER and
#                                     PGPASSWORD; it makes the databases
#                                     sqlb_tx and sqlb_mig again
#   roc tests/e2e/cli.roc -- duck  only the DuckDB checks of Phase 12.2 in
#                                     pipe mode (tests/relay_duckdb.py --lib):
#                                     the transactions (`DuckTx.run_all!`,
#                                     connection 1) and the migrations
#                                     (`Migrations.run_duck!`, connection 3)
#   roc tests/e2e/cli.roc -- my    only the MySQL checks of Phase 12.3 in
#                                     pipe mode (tests/relay_mysql.py): the
#                                     transactions (`MyTx.run_all!`,
#                                     connection 1) and the migrations
#                                     (`Migrations.run_my!`, connection 3)
#   roc tests/e2e/cli.roc -- ms    only the SQL Server checks of Phase 12.4 in
#                                     pipe mode (tests/relay_mssql.py): the
#                                     transactions (`MsTx.run_all!`,
#                                     connection 1) and the migrations
#                                     (`Migrations.run_ms!`, connection 3)
#
# Each mode also runs the checks of `Sql.Unchecked` (tests/e2e/Raw.roc) on its
# engine: SQLite, PostgreSQL (database sqlb_tx), DuckDB, MySQL and SQL Server
# (connection 1).
#
# Prints one line per check and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	pg: "../../postgres-wire/src/main.roc",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Path
import pf.Duration
import sql.Dialect
import sql.Sql
import cli_sql.SqliteCli
import cli_sql.PgCli
import pf.Env
import pg.PgWire
import Club
import Bank
import BankPg
import Migrations
import DuckTx
import MyTx
import MsTx
import Raw

main! : List(OsStr) => Try({}, _)
main! = |args| {
	if args.map(|a| a.display()).contains("pg") {
		return postgres!({})
	}
	if args.map(|a| a.display()).contains("duck") {
		return duckdb!({})
	}
	if args.map(|a| a.display()).contains("my") {
		return mysql!({})
	}
	if args.map(|a| a.display()).contains("ms") {
		return mssql!({})
	}
	piped = args.map(|a| a.display()).contains("pipe")
	driver =
		if piped {
			pipe_driver(0)
		} else {
			match Sqlite.open_in_memory!() {
				Ok(db) => SqliteCli.driver(db)
				Err(e) => return fail!("cannot open SQLite: ${Str.inspect(e)}")
			}
		}
	conn : Sql.Conn(Club.Lite)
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
	failed = match Club.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a check could not run: ${Str.inspect(e)}")
	}
	raw_failed = match Raw.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("an unchecked check could not run: ${Str.inspect(e)}")
	}
	conn.close!()
	# The transactions of Phase 7, on a database file and two connections.
	(tx_driver, other, captured) =
		if piped {
			(pipe_driver(1), pipe_connection(2), Refused)
		} else {
			file = Path.utf8("e2e-tx.sqlite")
			_ = Path.delete!(file)
			open! = |{}| Sqlite.open!(file, { busy_timeout: Duration.millis(100) })
			match (open!({}), open!({})) {
				(Ok(a), Ok(b)) => (SqliteCli.driver(a), (SqliteCli.driver(b).acquire!)({}) ?? pipe_connection(2), Inside)
				_ => return fail!("cannot open e2e-tx.sqlite")
			}
		}
	tx_conn : Sql.Conn(Bank.Lite)
	tx_conn = match Sql.connect!(tx_driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	tx_failed = match Bank.run_all!(tx_conn, other, captured, report!) {
		Ok(n) => n
		Err(e) => return fail!("a transaction check could not run: ${Str.inspect(e)}")
	}
	tx_conn.close!()
	if !piped {
		_ = Path.delete!(Path.utf8("e2e-tx.sqlite"))
		{}
	}
	# The migrations of Phase 8, on a fresh database of their own.
	mig_driver =
		if piped {
			pipe_driver(3)
		} else {
			match Sqlite.open_in_memory!() {
				Ok(db) => SqliteCli.driver(db)
				Err(e) => return fail!("cannot open SQLite: ${Str.inspect(e)}")
			}
		}
	mig_conn : Sql.Conn(Migrations.Lite)
	mig_conn = match Sql.connect!(mig_driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_all!(mig_conn, Migrations.lite_versions, Migrations.lite_queries, Bool.True, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.lite_shapes_create, Migrations.lite_shapes, "sqlite", Migrations.named_drift, report!)
		Err(e) => return fail!("a migration check could not run: ${e}")
	}
	mig_conn.close!()
	merge_failed =
		if piped {
			0
		} else {
			match merged!({}) {
				Ok(_) => 0
				Err(e) => {
					say!(piped, "FAIL  ? merges the errors of Sql.connect!, conn.run! and Stdout.line!: ${Str.inspect(e)}")
					1
				}
			}
		}
	all_failed = failed + raw_failed + tx_failed + mig_failed + merge_failed
	if all_failed == 0 {
		say!(piped, "all end-to-end checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} end-to-end checks failed")
	}
}

## The transactions of Phase 7, a deadlock, and the migrations of Phase 8
## on PostgreSQL, through the driver of Phase 10. The report goes to stderr.
postgres! : {} => Try({}, [Exit(I32)])
postgres! = |{}| {
	base = pg_config!({})
	# Fresh databases; this one gets a short deadlock_timeout (the deadlock check).
	admin = match (PgCli.driver(base).acquire!)({}) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	setup = [
		"DROP DATABASE IF EXISTS sqlb_tx",
		"CREATE DATABASE sqlb_tx",
		"ALTER DATABASE sqlb_tx SET deadlock_timeout = '100ms'",
		"DROP DATABASE IF EXISTS sqlb_mig",
		"CREATE DATABASE sqlb_mig",
		"SHOW server_version",
	]
	for text in setup {
		match (admin.execute!)({ sql: text, params: [], columns: [], returns_rows: text.starts_with("SHOW") }) {
			Ok(r) if text.starts_with("SHOW") => say!(Bool.True, "# PostgreSQL ${Str.inspect(r.rows.map(|x| x.map(|c| c.cell)))}")
			Ok(_) => {}
			Err(e) => return fail!("${text}: ${Str.inspect(e)}")
		}
	}
	(admin.release!)({})
	tx_config = { ..base, database: "sqlb_tx" }
	tx_driver = PgCli.driver(tx_config)
	conn : Sql.Conn(BankPg.Pg)
	conn = match Sql.connect!(tx_driver) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	other = match (tx_driver.acquire!)({}) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect a second session: ${Str.inspect(e)}")
	}
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(Bool.True, text)
	}
	tx_failed = match BankPg.run_all!(conn, other, report!) {
		Ok(n) => n
		Err(e) => return fail!("a PostgreSQL transaction check could not run: ${Str.inspect(e)}")
	}
	# The second session of the deadlock speaks the protocol itself, so that
	# its update can wait while this session goes on.
	second = match PgCli.open!(tx_config) {
		Ok(s) => s
		Err(e) => return fail!("cannot open a session: ${Str.inspect(e)}")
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
		Err(e) => return fail!("the deadlock check could not run: ${Str.inspect(e)}")
	}
	PgWire.terminate!(second)
	(other.release!)({})
	raw_failed = match Raw.run_all!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a PostgreSQL unchecked check could not run: ${Str.inspect(e)}")
	}
	conn.close!()
	mig_conn : Sql.Conn(Migrations.Pg)
	mig_conn = match Sql.connect!(PgCli.driver({ ..base, database: "sqlb_mig" })) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_all!(mig_conn, Migrations.pg_versions, Migrations.pg_queries, Bool.False, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.pg_shapes_create, Migrations.pg_shapes, "postgres", Migrations.named_drift, report!)
		Err(e) => return fail!("a PostgreSQL migration check could not run: ${e}")
	}
	mig_conn.close!()
	all_failed = tx_failed + dl_failed + raw_failed + mig_failed
	if all_failed == 0 {
		say!(Bool.True, "all PostgreSQL transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} PostgreSQL checks failed")
	}
}

## The DuckDB checks of Phase 12.2 in pipe mode: the transactions on
## connection 1, the migrations on connection 3 (a database of its own in
## the relay). The report goes to stderr.
duckdb! : {} => Try({}, [Exit(I32)])
duckdb! = |{}| {
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(Bool.True, text)
	}
	tx_conn : Sql.Conn(DuckTx.Duck)
	tx_conn = match Sql.connect!(extra_param_driver(pipe_driver(1))) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	tx_failed = match DuckTx.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a DuckDB transaction check could not run: ${Str.inspect(e)}")
	}
	raw_failed = match Raw.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a DuckDB unchecked check could not run: ${Str.inspect(e)}")
	}
	tx_conn.close!()
	mig_conn : Sql.Conn(Migrations.Duck)
	mig_conn = match Sql.connect!(pipe_driver(3)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_duck!(mig_conn, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.duck_shapes_create, Migrations.duck_shapes, "duckdb", Migrations.duck_drift, report!)
		Err(e) => return fail!("a DuckDB migration check could not run: ${e}")
	}
	mig_conn.close!()
	all_failed = tx_failed + raw_failed + mig_failed
	if all_failed == 0 {
		say!(Bool.True, "all DuckDB transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} DuckDB checks failed")
	}
}

## The MySQL checks of Phase 12.3 in pipe mode: the transactions on
## connection 1, the migrations on connection 3 (a database of its own in
## the relay). The report goes to stderr.
mysql! : {} => Try({}, [Exit(I32)])
mysql! = |{}| {
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(Bool.True, text)
	}
	tx_conn : Sql.Conn(MyTx.My)
	tx_conn = match Sql.connect!(pipe_driver(1)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	tx_failed = match MyTx.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a MySQL transaction check could not run: ${Str.inspect(e)}")
	}
	raw_failed = match Raw.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a MySQL unchecked check could not run: ${Str.inspect(e)}")
	}
	tx_conn.close!()
	mig_conn : Sql.Conn(Migrations.My)
	mig_conn = match Sql.connect!(pipe_driver(3)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_my!(mig_conn, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.my_shapes_create, Migrations.my_shapes, "mysql", Migrations.named_drift, report!)
		Err(e) => return fail!("a MySQL migration check could not run: ${e}")
	}
	mig_conn.close!()
	all_failed = tx_failed + raw_failed + mig_failed
	if all_failed == 0 {
		say!(Bool.True, "all MySQL transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} MySQL checks failed")
	}
}

## The SQL Server checks of Phase 12.4 in pipe mode: the transactions on
## connection 1, the migrations on connection 3 (a database of its own in
## the relay). The report goes to stderr.
mssql! : {} => Try({}, [Exit(I32)])
mssql! = |{}| {
	report! = |o| {
		text = match o.problem {
			Ok(_) => "ok    ${o.name}"
			Err(why) => "FAIL  ${o.name}: ${why}"
		}
		say!(Bool.True, text)
	}
	tx_conn : Sql.Conn(MsTx.Ms)
	tx_conn = match Sql.connect!(pipe_driver(1)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	tx_failed = match MsTx.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a SQL Server transaction check could not run: ${Str.inspect(e)}")
	}
	raw_failed = match Raw.run_all!(tx_conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a SQL Server unchecked check could not run: ${Str.inspect(e)}")
	}
	tx_conn.close!()
	mig_conn : Sql.Conn(Migrations.Ms)
	mig_conn = match Sql.connect!(pipe_driver(3)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	mig_failed = match Migrations.run_ms!(mig_conn, report!) {
		Ok(n) => n + Migrations.exprs!(mig_conn, Migrations.ms_shapes_create, Migrations.ms_shapes, "mssql", Migrations.named_drift, report!)
		Err(e) => return fail!("a SQL Server migration check could not run: ${e}")
	}
	mig_conn.close!()
	all_failed = tx_failed + raw_failed + mig_failed
	if all_failed == 0 {
		say!(Bool.True, "all SQL Server transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} SQL Server checks failed")
	}
}

## A driver that sends the statement of `DuckTx.extra_marker` with one
## parameter that it does not have: DuckDB refuses it before it runs.
extra_param_driver : Dialect.Driver -> Dialect.Driver
extra_param_driver = |d| {
	acquire!: |{}| {
		c = (d.acquire!)({})?
		more = |r| if (r.sql.contains(DuckTx.extra_marker)) { ..r, params: r.params.append(Int(1)) } else r
		wrapped : Dialect.Connection
		wrapped = {
			execute!: |r| (c.execute!)(more(r)),
			begin!: |text| {
				p = (c.begin!)(text)?
				pinned : Dialect.Pinned
				pinned = { execute!: |r| (p.execute!)(more(r)) }
				Ok(pinned)
			},
			release!: c.release!,
		}
		Ok(wrapped)
	},
	shutdown!: d.shutdown!,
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

## `?` merges the errors of `Sql.connect!`, `conn.run!` and the platform's
## `Stdout.line!`, with no tag or `map_err` of the app's own (03 R488).
merged! : {} => Try({}, _)
merged! = |{}| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Club.Lite)
	conn = Sql.connect!(SqliteCli.driver(db))?
	one : Sql.Prepared(Club.Lite, List({ one : I64 }))
	one = Sql.Unchecked.query("SELECT 1 AS one")
	rows = conn.run!(one)?
	conn.close!()
	Stdout.line!("ok    ? merges the errors of Sql.connect!, conn.run! and Stdout.line! (${rows.len().to_str()} row)")?
	Ok({})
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
## reply one line of JSON in, so another process runs the statements on its
## connection `id`.
pipe_driver : U64 -> Dialect.Driver
pipe_driver = |id| {
	acquire!: |{}| Ok(pipe_connection(id)),
	shutdown!: |{}| {},
}

## A request that does not come through a transaction's `Pinned` while that
## connection is in a transaction is refused by the other process with
## `InTransaction` (it asks its SQLite, `sqlite3_get_autocommit`): the busy
## guard of 03 Q5 (14 F-7.1).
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

## The reply of the other process: the reply, the failure it reports, or the
## refusal of the busy guard.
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
