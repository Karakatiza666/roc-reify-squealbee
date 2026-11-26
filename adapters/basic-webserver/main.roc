# The drivers of roc-reify-sql-builder for basic-webserver (05 §11): SQLite over
# the platform's `Sqlite` module, PostgreSQL over its `Tcp` (postgres-wire/).
package
	[
		PgServer,
		SqliteServer,
	]
	{
		pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
		pg: "../../postgres-wire/src/main.roc",
		pg_session: "../postgres/main.roc",
		sql: "../../src/main.roc",
	}
