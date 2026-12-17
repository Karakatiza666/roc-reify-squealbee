import sql.Dialect
import sql.Sql
import sql.Postgres

## The transactions of Phase 7 on PostgreSQL 15 (05 §6.3, §15), through the
## PostgreSQL driver of Phase 10 (tests/e2e/cli_pg.roc: `PgCli` of adapters/basic-cli
## over postgres-wire/), on a real server.
##
## Checks: a commit, logic between statements, a rollback on the
## application's error and on the server's, a `COMMIT` answered with
## `ROLLBACK` after a failed statement the body went on from, a savepoint
## that makes the transaction usable again after a failed statement, nested
## savepoints, `atomic()` inside a transaction, a read-only transaction, a
## serialisation failure (40001) provoked by a second session followed by a
## retry that commits, retries exhausted, and the busy guard. `deadlock!`: a
## deadlock (40P01) with a second session, then a retry that commits.
BankPg :: [].{

	Pg : Postgres.Db({})

	Account : { id : I64, owner : Str, balance : I64 }

	NewAccount : { owner : Str, balance : I64 }

	Outcome : { name : Str, problem : Try({}, Str) }

	## `Postgres.Timestamptz` (03 R24): written with several offsets, read back in UTC.
	Moment : { id : I64, at : Postgres.Timestamptz, seen : Try(Postgres.Timestamptz, [Null]) }

	NewMoment : { at : Postgres.Timestamptz, seen : Try(Postgres.Timestamptz, [Null]) }

	## Runs every check on `conn` (a fresh database) and `other` (a second
	## session), and reports each one with `report!`. The result is the
	## number of checks that failed.
	run_all! : Sql.Conn(BankPg.Pg), Dialect.Connection, (BankPg.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	run_all! = |conn, other, report!| {
		_ = conn.run!(Sql.create(schema))?
		var $failed = 0
		var $outcomes = []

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
		$outcomes = $outcomes.append(equal("logic between statements", transfer!(conn, "ann", "bob", 30), Ok({})))
		$outcomes = $outcomes.append(equal("logic between statements: balances", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80)])))
		$outcomes = $outcomes.append(equal("the application's error rolls back", transfer!(conn, "bob", "ann", 1000), Err("App(Insufficient)")))
		$outcomes = $outcomes.append(equal("the application's error rolls back: balances", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80)])))
		dup = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("cy", 1))?
				tx.run!(open("ann", 1))
			},
		)
		$outcomes = $outcomes.append(equal("a server error rolls back", dup.map_ok(|_| {}).map_err(tx_brief), Err("Db(Server(Unique({ constraint: \"accounts_owner_unique\" })))")))

		# PostgreSQL aborts a transaction at a failed statement: a body that
		# goes on and returns Ok is answered ROLLBACK at COMMIT.
		lost = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("cy", 1))?
				_ = tx.run!(open("ann", 1))
				Ok({})
			},
		)
		$outcomes = $outcomes.append(equal("a COMMIT answered with ROLLBACK", lost.map_err(Str.inspect), Err("Db(RolledBack)")))
		$outcomes = $outcomes.append(equal("rollbacks: nothing written", conn.run!(owners({})), Ok(["ann", "bob"])))

		saved = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("dee", 1))?
				failed = tx.savepoint!(|s| s.run!(open("ann", 1)))
				_ = tx.run!(open("eve", 1))?
				Ok(failed.is_err())
			},
		)
		$outcomes = $outcomes.append(equal("a savepoint makes the transaction usable after a failed statement", saved.map_err(Str.inspect), Ok(Bool.True)))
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
		whole = conn.transaction!(
			{},
			|tx| {
				failed = tx.run!(open("gus", 1).then(open("ann", 1)).atomic())
				_ = tx.run!(open("ivy", 1))?
				Ok(failed.is_err())
			},
		)
		$outcomes = $outcomes.append(equal("atomic() inside a transaction is undone to its savepoint", whole.map_err(Str.inspect), Ok(Bool.True)))
		$outcomes = $outcomes.append(equal("savepoints: the rows", conn.run!(balances({})), Ok([("ann", 70), ("bob", 80), ("dee", 1), ("eve", 1), ("fay", 5), ("ivy", 1)])))

		read_only = conn.transaction!({ isolation: RepeatableRead, read_only: Bool.True }, |tx| tx.run!(open("jo", 1)))
		$outcomes = $outcomes.append(
			named(
				"a read-only transaction refuses a write (25006)",
				match read_only {
					Err(Db(Server(Other(f)))) if f.code == "25006" => Ok({})
					_ => Err("got ${Str.inspect(read_only.map_ok(|_| {}))}")
				},
			),
		)

		# A serialisation failure: the transaction reads a row, another session
		# changes it and commits, and the transaction's own change fails.
		_ = conn.run!(open("kim", 1))?
		retried = conn.transaction!(
			{ isolation: Serializable },
			|tx| {
				_ = tx.run!(balance_of("kim"))?
				if tx.attempt() == 1 {
					_ = send!(other, add_to("kim", 10))
					{}
				}
				_ = tx.run!(add_to("kim", 1))?
				Ok(tx.attempt())
			},
		)
		$outcomes = $outcomes.append(equal("a serialisation failure (40001), then a retry that commits", retried.map_err(Str.inspect), Ok(2)))
		$outcomes = $outcomes.append(equal("the retry saw the other session's change", conn.run!(balance_of("kim")), Ok([12])))
		exhausted = conn.transaction!(
			{ isolation: RepeatableRead, retries: 2 },
			|tx| {
				_ = tx.run!(balance_of("kim"))?
				_ = send!(other, add_to("kim", 10))
				tx.run!(add_to("kim", 1))
			},
		)
		$outcomes = $outcomes.append(equal("retries exhausted", exhausted.map_ok(|_| {}).map_err(tx_brief), Err("TooManyRetries(Server(Serialization))")))
		$outcomes = $outcomes.append(equal("after the retries: only the other session's changes", conn.run!(balance_of("kim")), Ok([42])))

		seen = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("zed", 1))?
				n = conn.run!(owners({}))?
				Err(App(n))
			},
		)
		$outcomes = $outcomes.append(equal("a Conn captured by the body is refused", seen.map_ok(|_| {}).map_err(Str.inspect), Err("Db(Busy(InTransaction))")))

		# Timestamptz: bound as text with its offset and `$1::TIMESTAMPTZ`,
		# decoded from the server's text (offset 0: the session is in UTC).
		$outcomes = $outcomes.append(equal("timestamptz: insert_many, then read back as instants in UTC", conn.run!(add_moments(new_moments).then(all_moments({}))).map_ok(|(w, rows)| (w.affected, rows.map(moment_view))), Ok((3, [(1, 1_709_164_800_000_000, 0, Err(Null)), (2, 3_599_999_999, 0, Ok(0)), (3, 2_147_483_648_000_000, 0, Ok(1_709_164_800_000_000))]))))
		$outcomes = $outcomes.append(equal("timestamptz: the decoded value equals the bound one", conn.run!(all_moments({})).map_ok(|rows| rows.map(|r| r.at)), Ok(new_moments.map(|n| n.at))))
		$outcomes = $outcomes.append(equal("timestamptz: filter on a captured value at another offset", conn.run!(moments_from(tz("2024-02-29T05:30:00+05:30"))), Ok([1, 3])))
		$outcomes = $outcomes.append(equal("timestamptz: update setting a captured value", conn.run!(reseen(1, tz("2000-01-01T00:00:00-08:00")).then(seen_of(1))).map_ok(|(w, rows)| (w.affected, rows.map(|t| t.micros()))), Ok((1, [946_713_600_000_000]))))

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

	## A deadlock (40P01) between `conn` and a second session, then a retry that
	## commits (14 F-7.6). `lock_both!` makes the second session lock `dan`, then
	## send its update of `lea` without waiting; `finish!` waits for that update
	## and commits. The server must stop this session, not the second one: the
	## app gives this database a short `deadlock_timeout` and the second session
	## a long one. The result is the number of checks that failed.
	deadlock! : Sql.Conn(BankPg.Pg), ({} => Try({}, Str)), ({} => Try({}, Str)), (BankPg.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	deadlock! = |conn, lock_both!, finish!, report!| {
		_ = conn.run!(open("dan", 0))?
		_ = conn.run!(open("lea", 0))?
		result = conn.transaction!(
			{},
			|tx| {
				if tx.attempt() == 1 {
					_ = tx.run!(add_to("lea", 1))?
					lock_both!({}).map_err(|e| App(e))?
					# Waits for the second session, which waits for this one.
					_ = tx.run!(add_to("dan", 1))?
					Ok(tx.attempt())
				} else {
					finish!({}).map_err(|e| App(e))?
					_ = tx.run!(add_to("lea", 1))?
					_ = tx.run!(add_to("dan", 1))?
					Ok(tx.attempt())
				}
			},
		)
		outcomes = [
			equal("a deadlock (40P01) with a second session, then a retry that commits", result.map_err(Str.inspect), Ok(2)),
			equal("after the deadlock: both sessions' changes, once each", (conn.run!(balance_of("dan")), conn.run!(balance_of("lea"))), (Ok([2]), Ok([2]))),
		]
		var $failed = 0
		for o in outcomes {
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
	keys! : Sql.Conn(BankPg.Pg), (BankPg.Outcome => {}) => Try(U64, [Db(Sql.Error)])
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
		$out = $out.concat(generated!(conn))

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

equal : Str, a, a -> BankPg.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

named : Str, Try({}, Str) -> BankPg.Outcome
named = |name, problem| { name, problem }

transfer! : Sql.Conn(BankPg.Pg), Str, Str, I64 => Try({}, Str)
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

## Runs a statement of the package on the second session, outside `Sql.Conn`.
send! : Dialect.Connection, Sql.Prepared(BankPg.Pg, out) => Try(Dialect.Reply, Str)
send! = |connection, prepared| {
	steps = prepared.to_sql().map_err(Str.inspect)?
	values = prepared.params().map_err(Str.inspect)?
	match (steps, values) {
		([step], [params]) => (connection.execute!)({ sql: step.sql, params, columns: step.columns, returns_rows: !step.columns.is_empty() }).map_err(Str.inspect)
		_ => Err("not one step")
	}
}

accounts : Sql.Table(BankPg.Pg, BankPg.Account)
accounts = Sql.table("accounts")

account_new : Sql.Into(BankPg.Pg, BankPg.Account, BankPg.NewAccount)
account_new = accounts.into()

schema : List(Sql.Defined(BankPg.Pg))
schema = [accounts.define().identity(|a| a.id).unique(|a| a.owner).insert_type(account_new).done(), moments.define().identity(|m| m.id).insert_type(moment_new).done()]

moments : Sql.Table(BankPg.Pg, BankPg.Moment)
moments = Sql.table("moments")

moment_new : Sql.Into(BankPg.Pg, BankPg.Moment, BankPg.NewMoment)
moment_new = moments.into()

tz : Str -> Postgres.Timestamptz
tz = |text| match Postgres.Timestamptz.from_str(text) {
	Ok(t) => t
	Err(_) => crash "a fixture timestamptz does not parse: ${text}"
}

new_moments : List(BankPg.NewMoment)
new_moments = [
	{ at: tz("2024-02-29T05:30:00+05:30"), seen: Err(Null) },
	{ at: tz("1969-12-31T23:59:59.999999-01:00"), seen: Ok(Postgres.Timestamptz.from_micros(0)) },
	{ at: tz("2038-01-19 03:14:08+00"), seen: Ok(tz("2024-02-29T00:00:00Z")) },
]

## The id, the instant, the offset read back, and the nullable instant.
moment_view : BankPg.Moment -> (I64, I64, I64, Try(I64, [Null]))
moment_view = |m| (m.id, m.at.micros(), m.at.offset_minutes(), m.seen.map_ok(|t| t.micros()))

add_moments : List(BankPg.NewMoment) -> Sql.Prepared(BankPg.Pg, Sql.Written)
add_moments = |ns| moment_new.insert_many(ns).ready()

all_moments : {} -> Sql.Prepared(BankPg.Pg, List(BankPg.Moment))
all_moments = |{}| Sql.from(moments).order_by(|m| m.id, Asc).ready()

moments_from : Postgres.Timestamptz -> Sql.Prepared(BankPg.Pg, List(I64))
moments_from = |t| Sql.from(moments).filter(|m| m.at >= t).order_by(|m| m.id, Asc).select(|m| m.id).ready()

reseen : I64, Postgres.Timestamptz -> Sql.Prepared(BankPg.Pg, Sql.Written)
reseen = |id, t| Sql.update(moments, |m| m.id == id, |m| { ..m, seen: Ok(t) }).ready()

seen_of : I64 -> Sql.Prepared(BankPg.Pg, List(Postgres.Timestamptz))
seen_of = |id| Sql.from(moments).filter(|m| m.id == id).select(|m| m.seen ?? m.at).ready()

open : Str, I64 -> Sql.Prepared(BankPg.Pg, Sql.Written)
open = |owner, balance| account_new.insert({ owner, balance }).ready()

add_to : Str, I64 -> Sql.Prepared(BankPg.Pg, Sql.Written)
add_to = |owner, amount| Sql.update(accounts, |a| a.owner == owner, |a| { ..a, balance: a.balance + amount }).ready()

balance_of : Str -> Sql.Prepared(BankPg.Pg, List(I64))
balance_of = |owner| Sql.from(accounts).filter(|a| a.owner == owner).select(|a| a.balance).ready()

balances : {} -> Sql.Prepared(BankPg.Pg, List((Str, I64)))
balances = |{}| Sql.from(accounts).filter(|a| a.owner != "kim").select(|a| { owner: a.owner, balance: a.balance }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| (r.owner, r.balance)))

owners : {} -> Sql.Prepared(BankPg.Pg, List(Str))
owners = |{}| Sql.from(accounts).filter(|a| a.owner != "kim").select(|a| { owner: a.owner }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| r.owner))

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

Note := { id : Sql.Key(Note), text : Str }.{
	parser_for : _
}

notes : Sql.Table(BankPg.Pg, Note)
notes = Sql.table("notes")

add_note : Str -> Sql.Prepared(BankPg.Pg, Sql.Key(Note))
add_note = |t| Sql.insert_new(notes, { text: t }).returning_key().ready()

note_rows : {} -> Sql.Prepared(BankPg.Pg, List((I64, Str)))
note_rows = |{}| Sql.from(notes).select(|n| { id: n.id, text: n.text }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id.value(), r.text)))

notes_schema : List(Sql.Defined(BankPg.Pg))
notes_schema = [notes.define().identity(|n| n.id).done()]

# ------------------------------------------------ generated keys and values

Device := { id : Sql.GeneratedOf(Device, Sql.Uuid), label : Str }.{
	parser_for : _
}

Badge := { id : Sql.GeneratedOf(Badge, I32), name : Str }.{
	parser_for : _
}

Token := { id : Sql.Key(Token), n : I64, secret : Sql.Uuid }.{
	parser_for : _
}

devices : Sql.Table(BankPg.Pg, Device)
devices = Sql.table("devices")

badges : Sql.Table(BankPg.Pg, Badge)
badges = Sql.table("badges")

tokens : Sql.Table(BankPg.Pg, Token)
tokens = Sql.table("tokens")

generated_schema : List(Sql.Defined(BankPg.Pg))
generated_schema = [
	devices.define().identity(|d| d.id).done(),
	badges.define().identity(|b| b.id).done(),
	tokens.define().identity_never_reused(|t| t.id).default_uuid(|t| t.secret).done(),
]

add_device : Str -> Sql.Prepared(BankPg.Pg, Sql.GeneratedOf(Device, Sql.Uuid))
add_device = |l| Sql.insert_new(devices, { label: l }).returning_key().ready()

add_badge : Str -> Sql.Prepared(BankPg.Pg, Sql.GeneratedOf(Badge, I32))
add_badge = |name| Sql.insert_new(badges, { name: name }).returning_key().ready()

## An insert that leaves out the key and the secret: the database makes both.
tokens_new = tokens.without(|{ id: _, secret: _, ..r }| r)

add_token : I64 -> Sql.Prepared(BankPg.Pg, Sql.Written)
add_token = |n| tokens_new.insert({ n: n }).ready()

device_keys : Sql.Prepared(BankPg.Pg, List(Sql.GeneratedOf(Device, Sql.Uuid)))
device_keys = Sql.from(devices).select(|d| { id: d.id, label: d.label }).order_by(|r| r.label, Asc).ready().map(|rows| rows.map(|r| r.id))

token_secrets : Sql.Prepared(BankPg.Pg, List(Sql.Uuid))
token_secrets = Sql.from(tokens).select(|t| { secret: t.secret }).ready().map(|rows| rows.map(|r| r.secret))

## The keys and values that PostgreSQL makes (27 R538, R539): a UUID key and
## an `I32` key read back with `returning_key`, a new UUID in a column, and
## `verify!` clean on the tables that `Sql.create` made.
generated! : Sql.Conn(BankPg.Pg) => List(BankPg.Outcome)
generated! = |conn| {
	made = conn.run!(Sql.create(generated_schema)).map_ok(|_| {}).map_err(Str.inspect)
	first = conn.run!(add_device("a")).map_err(Str.inspect)
	second = conn.run!(add_device("b")).map_err(Str.inspect)
	stored = conn.run!(device_keys).map_err(Str.inspect)
	returned = match (first, second) {
		(Ok(a), Ok(b)) => Ok([a, b])
		(Err(e), _) | (_, Err(e)) => Err(e)
	}
	badge_keys = (conn.run!(add_badge("x")).map_ok(|k| k.value()), conn.run!(add_badge("y")).map_ok(|k| k.value()))
	_ = conn.run!(add_token(1))
	_ = conn.run!(add_token(2))
	secrets = conn.run!(token_secrets).map_ok(|xs| xs.len() == 2 and xs.first() != xs.last()).map_err(Str.inspect)
	drift = conn.verify!(generated_schema).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	[
		equal("generated: Sql.create", made, Ok({})),
		equal("generated: returning_key gives the UUID keys of the rows", returned, stored),
		equal("generated: the I32 keys of two inserts", badge_keys, (Ok(1), Ok(2))),
		equal("generated: two new UUIDs in a column", secrets, Ok(Bool.True)),
		equal("generated: verify! is clean", drift, Ok([])),
	]
}
