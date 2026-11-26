# Transactions with logic between statements. Run: roc docs/guide/snippets/transactions.roc
app [] { sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Account : { id : I64, owner : Str, balance : I64 }

NewAccount : { owner : Str, balance : I64 }

accounts : Sql.Table(Pg, Account, NewAccount)
accounts = Sql.table("accounts")

balance_of : Str -> Sql.Prepared(Pg, List(I64))
balance_of = |owner| Sql.from(accounts).filter(|a| a.owner == owner).select(|a| a.balance).ready()

move : Str, I64 -> Sql.Prepared(Pg, Sql.Written)
move = |owner, amount| Sql.update(accounts, |a| a.owner == owner, |a| { ..a, balance: a.balance + amount }).ready()

log_line : Str -> Sql.Prepared(Pg, Sql.Written)
log_line = |owner| Sql.insert(accounts, { owner: owner, balance: 0 }).ready()

# snippet: body
## The body gets `tx`, never the outer `conn`: every statement goes through `tx.run!`.
transfer! : Sql.Conn(Pg), Str, Str, I64 => Try({}, [Db(Sql.Error), App([Insufficient]), TooManyRetries(Sql.Error)])
transfer! = |conn, from, to, amount| conn.transaction!(
	{ isolation: Serializable },
	|tx| {
		balance = tx.run!(balance_of(from)).map_err(|e| Db(e))?
		if (balance.first() ?? 0) < amount {
			Err(App(Insufficient))
		} else {
			_ = tx.run!(move(from, -amount)).map_err(|e| Db(e))?
			_ = tx.run!(move(to, amount)).map_err(|e| Db(e))?
			Ok({})
		}
	},
)

# snippet end: body

# snippet: captured
## Wrong: the body uses the outer `conn`. That statement is not part of the
## transaction. On PostgreSQL it fails with `Busy(InTransaction)`; on the
## SQLite drivers of basic-cli and basic-webserver it is not refused yet.
wrong! : Sql.Conn(Pg), Str => Try({}, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
wrong! = |conn, owner| conn.transaction!(
	{},
	|tx| {
		_ = tx.run!(move(owner, 1)).map_err(|e| Db(e))?
		_ = conn.run!(log_line(owner)).map_err(|e| Db(e))?
		Ok({})
	},
)

# snippet end: captured

# snippet: savepoint
## A statement that may fail, in a savepoint: on its error the transaction
## goes back to the savepoint and can go on, on PostgreSQL and SQLite alike.
## Without the savepoint, PostgreSQL aborts the transaction and answers the
## `COMMIT` with `ROLLBACK`: the result is `Err(Db(RolledBack))`.
open_or_skip! : Sql.Conn(Pg), Str => Try(Bool, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
open_or_skip! = |conn, owner| conn.transaction!(
	{},
	|tx| {
		opened = tx.savepoint!(|s| s.run!(log_line(owner)).map_err(|e| Db(e)))
		_ = tx.run!(move(owner, 0)).map_err(|e| Db(e))?
		Ok(opened.is_ok())
	},
)

# snippet end: savepoint

# snippet: retry
## A serialisation failure or a deadlock runs the whole body again. Effects
## other than database work repeat too: keep them out of the body, or look
## at `tx.attempt()` (1 on the first run).
counted! : Sql.Conn(Pg), Str, (Str => {}) => Try(U64, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
counted! = |conn, owner, log!| conn.transaction!(
	{ isolation: Serializable, retries: 5 },
	|tx| {
		if tx.attempt() > 1 {
			log!("retry ${tx.attempt().to_str()} for ${owner}")
		}
		_ = tx.run!(move(owner, 1)).map_err(|e| Db(e))?
		Ok(tx.attempt())
	},
)

# snippet end: retry

main! = |_args| {
	_ = transfer!
	_ = wrong!
	_ = open_or_skip!
	_ = counted!
	echo!("transactions: see docs/guide/transactions.md")
	Ok({})
}
