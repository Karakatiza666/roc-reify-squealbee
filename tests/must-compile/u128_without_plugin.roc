# Control of tests/must-not-compile/u128_without_plugin.roc: the same with `Postgres.u128` in the config.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([Postgres.u128])
}

Pg : Sql.Db(App, Postgres.Caps({ u128 : {} }))

Wallet : { id : I64, balance : U128 }

wallets : Sql.Table(Pg, Wallet)
wallets = Sql.table("wallets")

schema : List(Sql.Defined(Pg))
schema = [wallets.define().identity(|w| w.id).done()]

main! = |_args| Ok({})
