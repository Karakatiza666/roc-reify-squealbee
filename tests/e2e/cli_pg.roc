# The transactions of Phase 7 on PostgreSQL (`BankPg.run_all!`), a deadlock
# with a second session, the checks of `Sql.Unchecked` (tests/e2e/Raw.roc, on
# the database sqlb_tx) and the migrations of Phase 8, through the PostgreSQL
# driver of Phase 10 (`PgCli`, postgres-wire/) on the server of PGHOST,
# PGPORT, PGUSER and PGPASSWORD. It makes the databases sqlb_tx and sqlb_mig
# again.
#
#   cli_pg
#
# One of the five cli apps (cli_lite.roc, cli_pg.roc, cli_duck.roc,
# cli_my.roc, cli_ms.roc), so that each build fits a job of 600 s (23 §27).
#
# Prints one line per check on stderr and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	pg: "../../postgres-wire/src/main.roc",
	sql: "../../src/main.roc",
}

import pf.Stderr
import pf.OsStr
import pf.Env
import sql.Sql
import cli_sql.PgCli
import pg.PgWire
import BankPg
import Migrations
import Raw
import CliPipe

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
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
			Ok(r) if text.starts_with("SHOW") => say!("# PostgreSQL ${Str.inspect(r.rows.map(|x| x.map(|c| c.cell)))}")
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
	report! = |o| say!(CliPipe.line(o))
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
		say!("all PostgreSQL transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} PostgreSQL checks failed")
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

say! : Str => {}
say! = |text| {
	_ = Stderr.line!(text)
	{}
}

fail! : Str => Try({}, [Exit(I32)])
fail! = |why| {
	_ = Stderr.line!(why)
	Err(Exit(1))
}
