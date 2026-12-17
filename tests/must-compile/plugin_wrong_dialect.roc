# Control of tests/must-not-compile/plugin_wrong_dialect.roc: the same plugin
# on SQLite, a dialect it names (27 R543).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Dialect
import sql.Sqlite

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Sqlite.config([{ ..Dialect.plugin("u128", "u128"), dialects: ["sqlite"] }])

Lite : Sql.Db(App, Sqlite.Caps({ u128 : {} }))

wallets : Sql.Table(Lite, { id : I64, owner : Str })
wallets = Sql.table("wallets")

expect Sql.config_of(wallets).capabilities().contains("u128")

main! = |_args| Ok({})
