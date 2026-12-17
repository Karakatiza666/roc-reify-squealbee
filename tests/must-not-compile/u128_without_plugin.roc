# Must not compile: a `U128` column on a dialect with no u128 plugin in its config (27 R544).
# Control: tests/must-compile/u128_without_plugin.roc (`Postgres.u128` in the config).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([])
}

Pg : Sql.Db(App, Postgres.Caps({}))

Wallet : { id : I64, balance : U128 }

wallets : Sql.Table(Pg, Wallet)
wallets = Sql.table("wallets")

schema : List(Sql.Defined(Pg))
schema = [wallets.define().identity(|w| w.id).done()]

main! = |_args| Ok({})
