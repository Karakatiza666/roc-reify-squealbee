# The drivers of roc-reify-sql-builder for basic-cli (05 §11): SQLite over the
# platform's `Sqlite` module, PostgreSQL over its `Tcp` (postgres-wire/).
package
	[
		PgCli,
		SqliteCli,
	]
	{
		pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
		pg: "../../postgres-wire/src/main.roc",
		pg_session: "../postgres/main.roc",
		sql: "../../src/main.roc",
	}
