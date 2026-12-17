# The key of an insert on MySQL (`returning_key`, 27 R540), through
# tests/relay_mysql.py: the insert and `SELECT LAST_INSERT_ID()` on two
# sessions of one database (connections 1 and 2 share it). A small app of its
# own, so that its build stays short next to tests/e2e/cli_my.roc.
#
#   keys_my my
#
# Prints one line per check on stderr (stdout carries the requests) and
# exits with an error when one fails.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.OsStr
import sql.Sql
import MyTx
import CliPipe

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	report! = |o| say!(CliPipe.line(o))
	conn : Sql.Conn(MyTx.My)
	conn = match Sql.connect!(CliPipe.pipe_driver(1, line!)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	other : Sql.Conn(MyTx.My)
	other = match Sql.connect!(CliPipe.pipe_driver(2, line!)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	failed = match MyTx.keys!(conn, other, report!) {
		Ok(n) => n
		Err(e) => return fail!("a MySQL returning_key check could not run: ${Str.inspect(e)}")
	}
	other.close!()
	conn.close!()
	if failed == 0 {
		say!("all MySQL returning_key checks passed")
		Ok({})
	} else {
		fail!("${failed.to_str()} MySQL checks failed")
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
