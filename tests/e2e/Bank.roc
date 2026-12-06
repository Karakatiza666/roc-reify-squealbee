import sql.Dialect
import sql.Sql
import sql.Sqlite

## The transactions of Phase 7 on a real SQLite (05 §6.3, §15), shared by the
## apps of basic-cli (`cli.roc`, also in pipe mode) and basic-webserver
## (`server.roc`): `conn.transaction!` with a commit, logic between its
## statements, a rollback on the application's error and on the server's,
## savepoints (one rolled back, nested ones), a split write undone to its
## savepoint, a read-only transaction, retries against a second connection
## (`SQLITE_BUSY_SNAPSHOT` and `SQLITE_BUSY`, each followed by a success, and
## retries exhausted), and what a `Conn` captured by the body does on each
## transport (14 F-7.1).
##
## The database is a file in WAL mode, so that a second connection can hold
## the write lock or commit while a transaction reads. The second connection
## is a `Dialect.Connection` of the same file, used directly: it must hold a
## lock across the body of a transaction, which `transaction!`'s callback
## cannot do. Its statements are the package's own (`to_sql`, `params`).
Bank :: [].{

	Lite : Sqlite.Db({})

	Account : { id : I64, owner : Str, balance : I64, note ?: Str }

	NewAccount : { owner : Str, balance : I64, note ?: Str }

	## What a `Conn` captured by a transaction's body does on this transport
	## (14 F-7.1): the driver refuses it (`Busy(InTransaction)`); it runs on the
	## transaction's own connection (one connection, basic-cli); or it runs on
	## another pooled connection, outside the transaction (basic-webserver).
	Captured : [Refused, Inside, Outside]

	## One check: its name, and the problem when its result is not the
	## expected value.
	Outcome : { name : Str, problem : Try({}, Str) }

	## Runs every check on `conn` (a fresh database file) and `other` (a second
	## connection to the same file), and reports each one with `report!`. The
	## result is the number of checks that failed.
	run_all! : Sql.Conn(Bank.Lite), Dialect.Connection, Bank.Captured, (Bank.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	run_all! = |conn, other, captured, report!| {
		_ = (other.execute!)({ sql: "PRAGMA journal_mode = WAL", params: [], columns: ["journal_mode"], returns_rows: Bool.True }) ? |_| Db(Protocol("cannot switch to WAL"))
		_ = conn.run!(Sql.create(schema))?
		var $failed = 0
		var $outcomes = []

		# A commit, and logic between statements.
		opened = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("ann", 100))?
				_ = tx.run!(open("bob", 50))?
				Ok({})
			},
		)
		$outcomes = $outcomes.append(equal("commit", opened.map_ok(|_| {}).map_err(Str.inspect), Ok({})))
		$outcomes = $outcomes.append(equal("commit: both rows", conn.run!(balances({})), Ok([("ann", 100), ("bob", 50)])))
		moved = transfer!(conn, "ann", "bob", 30)
		$outcomes = $outcomes.append(equal("logic between statements", moved, Ok({})))
		$outcomes = $outcomes.append(equal("logic between statements: balances", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80)])))

		# Rollbacks.
		short = transfer!(conn, "bob", "ann", 1000)
		$outcomes = $outcomes.append(equal("the application's error rolls back", short, Err("App(Insufficient)")))
		$outcomes = $outcomes.append(equal("the application's error rolls back: balances", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80)])))
		dup = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("cy", 1))?
				tx.run!(open("ann", 1))
			},
		)
		$outcomes = $outcomes.append(equal("a server error rolls back", dup.map_ok(|_| {}).map_err(tx_brief), Err("Db(Server(Unique({ constraint: \"accounts.owner\" })))")))
		$outcomes = $outcomes.append(equal("a server error rolls back: nothing written", conn.run!(owners({})), Ok(["ann", "bob"])))

		# Savepoints.
		saved = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("dee", 1))?
				failed = tx.savepoint!(|s| s.run!(open("ann", 1)))
				_ = tx.run!(open("eve", 1))?
				Ok(failed.is_err())
			},
		)
		$outcomes = $outcomes.append(equal("a savepoint rolls back, the transaction commits", saved.map_err(Str.inspect), Ok(Bool.True)))
		nested = conn.transaction!(
			{},
			|tx| tx.savepoint!(
				|outer| {
					_ = outer.run!(open("fay", 0))?
					inner = outer.savepoint!(|s| s.run!(open("fay", 9)))
					_ = outer.savepoint!(|s| s.run!(add_to("fay", 5)))?
					Ok(inner.is_err())
				},
			),
		)
		$outcomes = $outcomes.append(equal("nested savepoints", nested.map_err(Str.inspect), Ok(Bool.True)))
		$outcomes = $outcomes.append(equal("savepoints: the rows", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80), ("dee", 1), ("eve", 1), ("fay", 5)])))

		# A split write (two row shapes, two statements) inside a transaction.
		split = conn.transaction!(
			{},
			|tx| {
				failed = tx.run!(open_many([{ owner: "gus", balance: 1 }, { owner: "hal", balance: 1, note: "x" }, { owner: "ann", balance: 1, note: "y" }]))
				_ = tx.run!(open("ivy", 1))?
				Ok(failed.map_ok(|_| {}).map_err(tx_brief))
			},
		)
		$outcomes = $outcomes.append(equal("a split write is undone to its savepoint", split.map_err(Str.inspect), Ok(Err("Db(Server(Unique({ constraint: \"accounts.owner\" })))"))))
		$outcomes = $outcomes.append(equal("a split write: neither statement kept, the rest committed", conn.run!(owners({})), Ok(["ann", "bob", "dee", "eve", "fay", "ivy"])))

		# A read-only transaction.
		read_only = conn.transaction!({ read_only: Bool.True }, |tx| tx.run!(open("jo", 1)))
		$outcomes = $outcomes.append(
			named(
				"a read-only transaction refuses a write",
				match read_only {
					Err(Db(Server(Other(_)))) => Ok({})
					_ => Err("got ${Str.inspect(read_only.map_ok(|_| {}))}")
				},
			),
		)
		$outcomes = $outcomes.append(equal("the connection writes again after it", conn.run!(open("jo", 1)).map_ok(|w| w.affected), Ok(1)))

		# Retries against the second connection.
		snapshot = conn.transaction!(
			{ sqlite_mode: Deferred },
			|tx| {
				_ = tx.run!(owners({}))?
				if tx.attempt() == 1 {
					# Another connection commits after this transaction read:
					# its write must fail with SQLITE_BUSY_SNAPSHOT.
					_ = send!(other, open("kim", 1))
					{}
				}
				_ = tx.run!(add_to("kim", 1))?
				Ok(tx.attempt())
			},
		)
		$outcomes = $outcomes.append(equal("SQLITE_BUSY_SNAPSHOT, then a retry that commits", snapshot.map_err(Str.inspect), Ok(2)))
		$outcomes = $outcomes.append(equal("the retry saw the other connection's row", conn.run!(balances({})).map_ok(|xs| xs.keep_if(|(o, _)| o == "kim")), Ok([("kim", 2)])))
		busy = hold!(
			other,
			|release!| conn.transaction!(
				{ sqlite_mode: Deferred },
				|tx| {
					result = tx.run!(add_to("bob", 1))
					match result {
						Err(_) if tx.attempt() == 1 => {
							# The other connection still holds the write lock:
							# let it commit, then let the runner retry.
							release!("COMMIT")
							{}
						}
						_ => {}
					}
					_ = result?
					Ok(tx.attempt())
				},
			),
		)
		$outcomes = $outcomes.append(equal("SQLITE_BUSY, then a retry that commits", busy.map_err(Str.inspect), Ok(2)))
		exhausted = hold!(
			other,
			|release!| {
				r = conn.transaction!({ retries: 2 }, |tx| tx.run!(add_to("bob", 1)))
				release!("ROLLBACK")
				r
			},
		)
		$outcomes = $outcomes.append(equal("retries exhausted while another connection writes", exhausted.map_ok(|_| {}).map_err(tx_brief), Err("TooManyRetries(Server(Busy))")))
		$outcomes = $outcomes.append(equal("after the retries: balances", conn.run!(balances({})).map_ok(|xs| xs.keep_if(|(o, _)| o == "bob")), Ok([("bob", 81)])))

		# The Conn that the body captured (03 Q5, 14 F-7.1).
		seen = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("zed", 1))?
				n = conn.run!(count({}))?
				Err(App(n))
			},
		)
		before = conn.run!(count({})).map_ok(|xs| xs.first() ?? 0) ?? 0
		want_seen = match captured {
			Refused => Err("Db(Busy(InTransaction))")
			Inside => Err("App([${(before + 1).to_str()}])")
			Outside => Err("App([${before.to_str()}])")
		}
		$outcomes = $outcomes.append(equal("a Conn captured by the body (${Str.inspect(captured)})", seen.map_ok(|_| {}).map_err(Str.inspect), want_seen))
		$outcomes = $outcomes.append(equal("the body rolled back", conn.run!(owners({})).map_ok(|xs| xs.contains("zed")), Ok(Bool.False)))

		for o in $outcomes {
			match o.problem {
				Ok(_) => {}
				Err(_) => {
					$failed = $failed + 1
				}
			}
			report!(o)
		}
		Ok($failed)
	}
}

equal : Str, a, a -> Bank.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

named : Str, Try({}, Str) -> Bank.Outcome
named = |name, problem| { name, problem }

## 05 §3.9's transfer: a read, a decision, a write.
transfer! : Sql.Conn(Bank.Lite), Str, Str, I64 => Try({}, Str)
transfer! = |conn, from, to, amount| conn
	.transaction!(
		{},
		|tx| {
			rows = tx.run!(balance_of(from))?
			balance = rows.first() ?? 0
			if balance < amount {
				Err(App(Insufficient))
			} else {
				_ = tx.run!(add_to(from, -amount))?
				_ = tx.run!(add_to(to, amount))?
				Ok({})
			}
		},
	)
	.map_err(Str.inspect)

## Runs a statement of the package on a plain driver connection (outside
## `Sql.Conn`): its one step, bound.
send! : Dialect.Connection, Sql.Prepared(Bank.Lite, out) => Try(Dialect.Reply, Str)
send! = |connection, prepared| {
	steps = prepared.to_sql().map_err(Str.inspect)?
	values = prepared.params().map_err(Str.inspect)?
	match (steps, values) {
		([step], [params]) => (connection.execute!)({ sql: step.sql, params, columns: step.columns, returns_rows: !step.columns.is_empty() }).map_err(Str.inspect)
		_ => Err("not one step")
	}
}

## `other` holds the write lock (`BEGIN IMMEDIATE` and a write) while `body!`
## runs; `body!` gets a function that ends that transaction (`COMMIT` or
## `ROLLBACK`).
hold! : Dialect.Connection, ((Str => {}) => Try(a, e)) => Try(a, e)
hold! = |other, body!| match (other.begin!)("BEGIN IMMEDIATE") {
	Ok(pinned) => {
		_ = send!({ ..other, execute!: pinned.execute! }, open("lock", 0))
		body!(
			|text| {
				_ = (pinned.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.False })
				{}
			},
		)
	}
	Err(e) => crash "the second connection cannot begin: ${Str.inspect(e)}"
}

# ---------------------------------------------------------------------------
# The table and its statements.

accounts : Sql.Table(Bank.Lite, Bank.Account)
accounts = Sql.table("accounts")

account_new : Sql.Into(Bank.Lite, Bank.Account, Bank.NewAccount)
account_new = accounts.into()

schema : List(Sql.Defined(Bank.Lite))
schema = [accounts.define().identity(|a| a.id).unique(|a| a.owner).insert_type(account_new).done()]

open : Str, I64 -> Sql.Prepared(Bank.Lite, Sql.Written)
open = |owner, balance| account_new.insert({ owner, balance }).ready()

## Rows of two shapes (with and without `note`): two statements on SQLite.
open_many : List(Bank.NewAccount) -> Sql.Prepared(Bank.Lite, Sql.Written)
open_many = |rows| account_new.insert_many(rows).ready()

add_to : Str, I64 -> Sql.Prepared(Bank.Lite, Sql.Written)
add_to = |owner, amount| Sql.update(accounts, |a| a.owner == owner, |a| { ..a, balance: a.balance + amount }).ready()

balance_of : Str -> Sql.Prepared(Bank.Lite, List(I64))
balance_of = |owner| Sql.from(accounts).filter(|a| a.owner == owner).select(|a| a.balance).ready()

balances : {} -> Sql.Prepared(Bank.Lite, List((Str, I64)))
balances = |{}| Sql.from(accounts).filter(|a| a.owner != "lock").select(|a| { owner: a.owner, balance: a.balance }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| (r.owner, r.balance)))

owners : {} -> Sql.Prepared(Bank.Lite, List(Str))
owners = |{}| Sql.from(accounts).filter(|a| a.owner != "lock").select(|a| { owner: a.owner }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| r.owner))

count : {} -> Sql.Prepared(Bank.Lite, List(U64))
count = |{}| Sql.from(accounts).filter(|a| a.owner != "lock").totals(|rows| rows.len()).ready()

## An error as 0.0.1's `Str.inspect` wrote it: a server error's class and key
## without the rest of what the server said, which differs by engine.
brief : Sql.Error -> Str
brief = |e| match e {
	Server(Unique({ constraint, .. })) => "Server(Unique({ constraint: ${Str.inspect(constraint)} }))"
	Server(ForeignKey(_)) => "Server(ForeignKey)"
	Server(Check(_)) => "Server(Check)"
	Server(NotNull(_)) => "Server(NotNull)"
	Server(Serialization(_)) => "Server(Serialization)"
	Server(Deadlock(_)) => "Server(Deadlock)"
	Server(Busy(_)) => "Server(Busy)"
	Server(BusySnapshot(_)) => "Server(BusySnapshot)"
	Server(LockNotAvailable(_)) => "Server(LockNotAvailable)"
	Server(Other(i)) => "Server(Other({ code: ${Str.inspect(i.code)}, message: ${Str.inspect(i.message)} }))"
	_ => Str.inspect(e)
}

## A transaction's error, with `brief` for the database's.
tx_brief = |e| match e {
	Db(d) => "Db(${brief(d)})"
	TooManyRetries(d) => "TooManyRetries(${brief(d)})"
	_ => Str.inspect(e)
}
