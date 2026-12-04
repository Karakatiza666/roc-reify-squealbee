# The SQL Server checks of Phase 12.4 in pipe mode (tests/relay_mssql.py):
# the transactions (`MsTx.run_all!`) and the checks of `Sql.Unchecked`
# (tests/e2e/Raw.roc) on connection 1, the migrations (`Migrations.run_ms!`)
# on connection 3, a database of its own in the relay.
#
#   cli_ms ms
#
# One of the five cli apps (cli_lite.roc, cli_pg.roc, cli_duck.roc,
# cli_my.roc, cli_ms.roc), so that each build fits a job of 600 s (23 §27).
#
# Prints one line per check on stderr (stdout carries the requests) and
# exits with an error when one fails.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.OsStr
import sql.Sql
import MsTx
import Migrations
import Raw
import CliPipe

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	report! = |o| say!(CliPipe.line(o))
	tx_conn : Sql.Conn(MsTx.Ms)
	tx_conn = match Sql.connect!(CliPipe.pipe_driver(1, line!)) {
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
	mig_conn = match Sql.connect!(CliPipe.pipe_driver(3, line!)) {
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
		say!("all SQL Server transaction and migration checks passed")
		Ok({})
	} else {
		fail!("${all_failed.to_str()} SQL Server checks failed")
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

## One request out on stdout, its answer in from stdin.
line! : Str => Try(Str, Str)
line! = |text| {
	Stdout.line!(text) ? |_| "cannot write the request"
	Ok(Stdin.line!() ? |_| "the engine closed the pipe")
}
