# Must not compile: a plugin's setup statement of two lines. A snapshot holds
# each setup statement on one line (`-- setup: <statement>;`), so `done()`
# refuses it (27 R543).
# Control: tests/must-compile/plugin_builtin_type.roc (a setup statement of one line).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Dialect
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([{ ..Dialect.plugin("audit", "audit"), ddl: [Setup({ text: "CREATE TABLE IF NOT EXISTS audit\n(id BIGINT)" })] }])
}

Pg : Sql.Db(App, Postgres.Caps({ audit : {} }))

wallets : Sql.Table(Pg, { id : I64, owner : Str })
wallets = Sql.table("wallets")

schema : List(Sql.Defined(Pg))
schema = [wallets.define().identity(|w| w.id).done()]

main! = |_args| Ok({})
