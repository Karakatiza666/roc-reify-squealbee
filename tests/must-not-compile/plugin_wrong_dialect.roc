# Must not compile: a plugin that names its dialects (`Plugin.dialects`) in
# the config of another dialect. The config's conflict check refuses it while
# the compiler evaluates the constant (27 R543).
# Control: tests/must-compile/plugin_wrong_dialect.roc (the same on SQLite).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Dialect
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([{ ..Dialect.plugin("u128", "u128"), dialects: ["sqlite"] }])

Pg : Sql.Db(App, Postgres.Caps({ u128 : {} }))

wallets : Sql.Table(Pg, { id : I64, owner : Str })
wallets = Sql.table("wallets")

expect Sql.config_of(wallets).capabilities().contains("u128")

main! = |_args| Ok({})
