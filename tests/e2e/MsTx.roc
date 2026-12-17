import sql.Sql
import sql.Mssql

## The transactions of Phase 12.4 on SQL Server 2022 (19 G42 to G46, 03 R135),
## through tests/relay_mssql.py (`cli.roc ms`, connection 1).
##
## | Check | SQL Server |
## | --- | --- |
## | a commit | `BEGIN TRANSACTION` .. `COMMIT` |
## | a serializable transaction | `SET TRANSACTION ISOLATION LEVEL SERIALIZABLE`, then the default again |
## | a body that catches a unique violation (2627) and goes on | the statement fails alone; the transaction commits |
## | `atomic()` inside a transaction | `SAVE TRANSACTION`: only its writes roll back |
## | a read-only transaction | no form: refused before `BEGIN` |
## | a deadlock with the relay's second session (`--contend`) | 1205 is `Deadlock`; the retry commits |
## | a long key value | an error (2628), never cut |
MsTx :: [].{

	Ms : Mssql.Db({})

	Outcome : { name : Str, problem : Try({}, Str) }

	## Runs every check on `conn` (a fresh database) and reports each one with
	## `report!`. The result is the number of checks that failed.
	run_all! : Sql.Conn(MsTx.Ms), (MsTx.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	run_all! = |conn, report!| {
		_ = conn.run!(Sql.create(schema))?
		var $out = []

		opened = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("ann", 100))?
				_ = tx.run!(open("bob", 50))?
				Ok({})
			},
		)
		$out = $out.append(equal("commit", opened.map_err(Str.inspect), Ok({})))
		$out = $out.append(equal("commit: both rows", conn.run!(balances({})), Ok([("ann", 100), ("bob", 50)])))

		serial = conn.transaction!({ isolation: Serializable }, |tx| tx.run!(open("zed", 5)))
		$out = $out.append(equal("a serializable transaction commits", serial.map_err(Str.inspect).map_ok(|_| {}), Ok({})))

		# A failed statement does not end a SQL Server transaction: the body that
		# catches it goes on, and the transaction commits.
		went_on = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("cy", 1))?
				caught = tx.run!(open("ann", 1))
				_ = tx.run!(open("dee", 1))?
				Ok(caught.map_ok(|_| {}))
			},
		)
		$out = $out.append(equal("a body that catches a unique violation goes on and commits", went_on.map_ok(|r| r.map_err(tx_brief)), Ok(Err("Db(Server(Unique({ constraint: \"accounts_owner_unique\" })))"))))
		$out = $out.append(equal("the rows of the body are kept, the failed row is not", conn.run!(owners({})), Ok(["ann", "bob", "cy", "dee", "zed"])))

		# A savepoint: `atomic()` inside a transaction rolls back its own writes only.
		saved = conn.transaction!(
			{},
			|tx| {
				failed = tx.run!(open("gus", 1).then(open("ann", 1)).atomic())
				_ = tx.run!(open("ivy", 1))?
				Ok(failed.is_err())
			},
		)
		$out = $out.append(equal("atomic() inside a transaction: a savepoint", saved.map_err(Str.inspect), Ok(Bool.True)))
		$out = $out.append(equal("atomic(): its writes roll back, the others stay", conn.run!(owners({})), Ok(["ann", "bob", "cy", "dee", "ivy", "zed"])))

		# 19 G43: no read-only transaction on SQL Server: refused before `BEGIN`.
		read_only = conn.transaction!({ read_only: Bool.True }, |tx| tx.run!(open("jo", 1)))
		$out = $out.append(
			named(
				"a read-only transaction is refused before BEGIN",
				match read_only {
					Err(Db(Unsupported(why))) if why == "a read-only transaction has no form on mssql" => Ok({})
					_ => Err("got ${Str.inspect(read_only.map_ok(|_| {}))}")
				},
			),
		)

		# 03 R135: the relay's second session (`--contend`) locks `b`, waits for
		# `a`, which this transaction holds; this transaction then waits for
		# `b`: a deadlock. The script's session has `DEADLOCK_PRIORITY HIGH`, so
		# SQL Server rolls back this one (1205).
		_ = conn.run!(count_open("a"))?
		_ = conn.run!(count_open("b"))?
		retried = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(bump("a"))?
				_ = tx.run!(bump("b"))?
				Ok(tx.attempt())
			},
		)
		$out = $out.append(equal("a deadlock (1205), then a retry that commits", retried.map_err(Str.inspect), Ok(2)))
		$out = $out.append(equal("the retry saw the other session's changes", (conn.run!(count_of("a")), conn.run!(count_of("b"))), (Ok([101]), Ok([101]))))

		# 19 G41: a key text longer than its column is an error, never cut.
		long = conn.run!(open(Str.repeat("x", 500), 1))
		$out = $out.append(
			named(
				"a key text longer than NVARCHAR(450) is an error",
				match long {
					Err(Db(Server(Other(f)))) if f.code == "2628" => Ok({})
					_ => Err("got ${Str.inspect(long.map_ok(|_| {}))}")
				},
			),
		)

		var $failed = 0
		for o in $out {
			if o.problem.is_err() {
				$failed = $failed + 1
			}
			report!(o)
		}
		Ok($failed)
	}

	## The key of an insert (`returning_key`, 27 R540), numbered by the
	## identity, in and out of a transaction. The result is the number of
	## checks that failed.
	keys! : Sql.Conn(MsTx.Ms), (MsTx.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	keys! = |conn, report!| {
		_ = conn.run!(Sql.create(notes_schema))?
		var $out = []

		# The key of an insert (`returning_key`, 27 R540): `OUTPUT INSERTED`/`RETURNING`, numbered by the identity.
		first_key = conn.run!(add_note("a"))
		second_key = conn.run!(add_note("b"))
		$out = $out.append(equal("returning_key: the keys of two inserts", (first_key.map_ok(|k| k.value()), second_key.map_ok(|k| k.value())), (Ok(1), Ok(2))))
		$out = $out.append(equal("returning_key: the keys name the rows", conn.run!(note_rows({})), Ok([(1, "a"), (2, "b")])))
		in_key_tx = conn.transaction!({}, |tx| tx.run!(add_note("c")).map_ok(|k| k.value()))
		$out = $out.append(equal("returning_key in a transaction", in_key_tx.map_err(Str.inspect), Ok(3)))

		var $failed = 0
		for o in $out {
			if o.problem.is_err() {
				$failed = $failed + 1
			}
			report!(o)
		}
		Ok($failed)
	}
}

equal : Str, a, a -> MsTx.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

named : Str, Try({}, Str) -> MsTx.Outcome
named = |name, problem| { name, problem }

Account : { id : I64, owner : Str, balance : I64 }

Counter : { name : Str, n : I64 }

accounts : Sql.Table(MsTx.Ms, Account)
accounts = Sql.table("accounts")

counters : Sql.Table(MsTx.Ms, Counter)
counters = Sql.table("counters")

schema : List(Sql.Defined(MsTx.Ms))
schema = [
	accounts.define().identity(|a| a.id).unique(|a| a.owner).done(),
	counters.define().primary_key(|c| c.name).done(),
]

open : Str, I64 -> Sql.Prepared(MsTx.Ms, Sql.Written)
open = |owner, balance| accounts_new.insert({ owner, balance }).ready()

owners : {} -> Sql.Prepared(MsTx.Ms, List(Str))
owners = |{}| Sql.from(accounts).select(|a| { owner: a.owner }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| r.owner))

balances : {} -> Sql.Prepared(MsTx.Ms, List((Str, I64)))
balances = |{}| Sql.from(accounts).select(|a| { owner: a.owner, balance: a.balance }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| (r.owner, r.balance)))

count_open : Str -> Sql.Prepared(MsTx.Ms, Sql.Written)
count_open = |name| Sql.insert(counters, { name, n: 0 }).ready()

bump : Str -> Sql.Prepared(MsTx.Ms, Sql.Written)
bump = |name| Sql.update(counters, |c| c.name == name, |c| { ..c, n: c.n + 1 }).ready()

count_of : Str -> Sql.Prepared(MsTx.Ms, List(I64))
count_of = |name| Sql.from(counters).filter(|c| c.name == name).select(|c| c.n).ready()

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

accounts_new = accounts.without(|{ id: _, ..r }| r)

Note := { id : Sql.Key(Note), text : Str }.{
	parser_for : _
}

notes : Sql.Table(MsTx.Ms, Note)
notes = Sql.table("notes")

add_note : Str -> Sql.Prepared(MsTx.Ms, Sql.Key(Note))
add_note = |t| Sql.insert_new(notes, { text: t }).returning_key().ready()

note_rows : {} -> Sql.Prepared(MsTx.Ms, List((I64, Str)))
note_rows = |{}| Sql.from(notes).select(|n| { id: n.id, text: n.text }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id.value(), r.text)))

notes_schema : List(Sql.Defined(MsTx.Ms))
notes_schema = [notes.define().identity(|n| n.id).done()]
