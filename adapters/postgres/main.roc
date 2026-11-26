# The platform-free part of the PostgreSQL drivers of roc-reify-sql-builder:
# the login and the `Dialect.Connection` over a started postgres-wire session.
# The platform adapters (adapters/basic-cli `PgCli`, adapters/basic-webserver
# `PgServer`) give the byte stream, the SCRAM nonce and `sleep!`.
package
	[
		PgSession,
	]
	{
		pg: "../../postgres-wire/src/main.roc",
		sql: "../../src/main.roc",
	}
