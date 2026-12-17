# Must not compile: arithmetic on two `U128` in a query (27 R544): a sum can pass 2^128 - 1.
# Control: tests/must-compile/u128_arithmetic.roc (a comparison of the same columns).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([Postgres.u128])
}

Pg : Sql.Db(App, Postgres.Caps({ u128 : {} }))

wallets : Sql.Table(Pg, { id : I64, balance : U128, spent : U128 })
wallets = Sql.table("wallets")

total : U128 -> Sql.Prepared(Pg, List(I64))
total = |limit| Sql.from(wallets).filter(|w| w.balance + w.spent > limit).select(|w| w.id).ready()

main! = |_args| Ok({})
