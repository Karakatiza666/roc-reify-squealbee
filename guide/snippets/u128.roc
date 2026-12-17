# 128-bit unsigned integers: the built-in plugin `Postgres.u128`.
# Run: roc test guide/snippets/u128.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

# snippet: config
App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([Postgres.u128])
}

Pg : Sql.Db(App, Postgres.Caps({ u128 : {} }))

# snippet end: config

# snippet: table
Wallet : { id : I64, balance : U128 }

wallets : Sql.Table(Pg, Wallet)
wallets = Sql.table("wallets")

wallets_def : Sql.Defined(Pg)
wallets_def = wallets.define().identity(|w| w.id).done()

# A captured value binds as its decimal text, `$1::u128`.
rich : U128 -> Sql.Prepared(Pg, List(I64))
rich = |min| Sql.from(wallets).filter(|w| w.balance >= min).select(|w| w.id).ready()

# snippet end: table

expect
	match wallets_def.statements() {
		[create, ..] => create.contains("\"balance\" u128 NOT NULL")
		_ => Bool.False
	}

expect
	match rich(340282366920938463463374607431768211455).to_sql() {
		Ok([step]) => step.sql.contains("$1::u128 <= \"t1\".\"balance\"")
		_ => Bool.False
	}

main! = |_args| Ok({})
