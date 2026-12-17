# The key of an insert on PostgreSQL (`returning_key`, 27 R540): `RETURNING
# "id"`, in and out of a transaction. A small app of its own, so that its
# build stays short next to tests/e2e/cli_pg.roc.
#
#   keys_pg    PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD): the database
#              sqlb_keys, made again
#
# Prints one line per check and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.OsStr
import pf.Env
import sql.Sql
import cli_sql.PgCli
import BankPg

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	base = pg_config!({})
	admin : Sql.Conn(BankPg.Pg)
	admin = match Sql.connect!(PgCli.driver(base)) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	_ = admin.run!(Sql.Unchecked.execute("DROP DATABASE IF EXISTS sqlb_keys")) ? |e| Exit(code!("DROP DATABASE: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("CREATE DATABASE sqlb_keys")) ? |e| Exit(code!("CREATE DATABASE: ${Str.inspect(e)}"))
	admin.close!()
	conn : Sql.Conn(BankPg.Pg)
	conn = match Sql.connect!(PgCli.driver({ ..base, database: "sqlb_keys" })) {
		Ok(c) => c
		Err(e) => return fail!("cannot connect: ${Str.inspect(e)}")
	}
	report! = |o| {
		_ = Stdout.line!(
			match o.problem {
				Ok(_) => "ok    ${o.name}"
				Err(why) => "FAIL  ${o.name}: ${why}"
			},
		)
	}
	failed = match BankPg.keys!(conn, report!) {
		Ok(n) => n
		Err(e) => return fail!("a PostgreSQL returning_key check could not run: ${Str.inspect(e)}")
	}
	conn.close!()
	if failed == 0 {
		_ = Stdout.line!("all PostgreSQL returning_key checks passed")
		Ok({})
	} else {
		fail!("${failed.to_str()} PostgreSQL checks failed")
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

## Prints the reason; the exit code.
fail! : Str => Try({}, [Exit(I32)])
fail! = |why| {
	_ = Stderr.line!(why)
	Err(Exit(1))
}

## Prints the reason; the exit code.
code! : Str => I32
code! = |why| {
	_ = Stderr.line!(why)
	1
}
