# A driver of your own: a record of effects (`Dialect.Driver`).
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import pf.OsStr
import pf.Sleep
import pf.Sqlite
import pf.Stdout
import sql.Dialect
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

# snippet: driver
## `acquire!` opens a connection, `shutdown!` ends the driver, and `sleep!`
## waits about `ms` milliseconds. `sleep!` is optional, but a PostgreSQL
## driver must give it: the migration runner waits with it between tries of
## its lock. Without it the runner tries again at once, with no wait.
with_sleep : Dialect.Driver -> Dialect.Driver
with_sleep = |inner| {
	acquire!: inner.acquire!,
	shutdown!: inner.shutdown!,
	sleep!: |ms| {
		_ = Sleep.millis!(ms)
		{}
	},
}

# snippet end: driver

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(with_sleep(SqliteCli.driver(db)))?
	conn.close!()
	Stdout.line!("connected")
}
