import sql.Ast
import sql.Sql
import sql.Duckdb
import sql.Postgres

## The transactions of Phase 12.2 on DuckDB 2.0.1 (19 G42 to G46, 03 R134,
## R135, R142), through the relay's `--lib` mode (`cli.roc duck`, connection
## 1, tests/e2e.py duckdb).
##
## Checks: a commit (the transcript has the probe `SELECT 1 AS "alive"`
## before `COMMIT`); a body that catches a unique violation, writes again and
## returns `Ok`: DuckDB aborted the transaction, so the result is
## `Err(Db(RolledBack))` and nothing is kept (R142 rule 4); a body that
## catches an error that DuckDB answers before it runs the statement (a
## parameter it does not have): the transaction runs on and commits; `atomic()`
## inside a transaction runs inline (no savepoint); a read-only transaction;
## a real write-write conflict with the relay's second session (`--contend`),
## classified `Serialization`, then a retry that commits; `Postgres.Timestamptz`
## on DuckDB.
DuckTx :: [].{

	Duck : Duckdb.Db({})

	Account : { id : I64, owner : Str, balance : I64 }

	NewAccount : { owner : Str, balance : I64 }

	Counter : { name : Str, n : I64 }

	Moment : { id : I64, at : Postgres.Timestamptz }

	NewMoment : { at : Postgres.Timestamptz }

	Outcome : { name : Str, problem : Try({}, Str) }

	## The marker of the statement that the test driver sends with one
	## parameter that it does not have (tests/e2e/cli_duck.roc, `extra_param_driver`).
	extra_marker : Str
	extra_marker = "reify_extra_param"

	## Runs every check on `conn` (a fresh database) and reports each one with
	## `report!`. The result is the number of checks that failed.
	run_all! : Sql.Conn(DuckTx.Duck), (DuckTx.Outcome => {}) => Try(U64, [Db(Sql.Error)])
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

		# 03 R142 rule 4: the body catches a unique violation, writes again and
		# returns Ok. DuckDB aborted the transaction at the violation; its COMMIT
		# would succeed and keep nothing, so the runner's probe ends it in ROLLBACK.
		went_on = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("cy", 1))?
				caught = tx.run!(open("ann", 1))
				_ = tx.run!(open("dee", 1))
				Ok(caught.map_err(Str.inspect))
			},
		)
		$out = $out.append(equal("a body that goes on after a unique violation: RolledBack", went_on.map_ok(|_| {}).map_err(Str.inspect), Err("Db(RolledBack)")))
		$out = $out.append(equal("RolledBack: nothing of it is kept", conn.run!(owners({})), Ok(["ann", "bob"])))

		# An error that DuckDB answers before it runs the statement does not
		# abort the transaction: the probe finds it running, and it commits.
		extra = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(open("eve", 1))?
				caught = tx.run!(extra_param)
				_ = tx.run!(open("fay", 1))?
				Ok(caught.map_ok(|_| {}).map_err(tx_brief))
			},
		)
		$out = $out.append(equal("an error before the statement runs: the transaction commits", extra.map_err(Str.inspect), Ok(Err("Db(Server(Other({ code: \"Invalid Input Error\", message: \"cannot bind parameter 1 of 0\" })))"))))
		$out = $out.append(equal("the rows kept are those the result says", conn.run!(owners({})), Ok(["ann", "bob", "eve", "fay"])))

		# No savepoints on DuckDB (03 R119): `atomic()` runs inline, and its
		# failure aborts the whole transaction.
		whole = conn.transaction!(
			{},
			|tx| {
				failed = tx.run!(open("gus", 1).then(open("ann", 1)).atomic())
				_ = tx.run!(open("ivy", 1))
				Ok(failed.is_err())
			},
		)
		$out = $out.append(equal("atomic() inside a transaction: the whole transaction rolls back", whole.map_err(Str.inspect), Err("Db(RolledBack)")))
		$out = $out.append(equal("atomic(): nothing of it is kept", conn.run!(owners({})), Ok(["ann", "bob", "eve", "fay"])))

		read_only = conn.transaction!({ read_only: Bool.True }, |tx| tx.run!(open("jo", 1)))
		$out = $out.append(
			named(
				"a read-only transaction refuses a write",
				match read_only {
					Err(Db(Server(Other(f)))) if f.message.contains("read-only mode") => Ok({})
					_ => Err("got ${Str.inspect(read_only.map_ok(|_| {}))}")
				},
			),
		)

		# 03 R135: the relay's second session (`--contend`) updates the row and
		# holds it; this transaction's update meets a write-write conflict.
		_ = conn.run!(count_open("c"))?
		retried = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(bump("c"))?
				Ok(tx.attempt())
			},
		)
		$out = $out.append(equal("a write-write conflict (Serialization), then a retry that commits", retried.map_err(Str.inspect), Ok(2)))
		$out = $out.append(equal("the retry saw the other session's change", conn.run!(count_of("c")), Ok([101])))

		$out = $out.append(equal("timestamptz: read back as instants in UTC", conn.run!(add_moments(new_moments).then(all_moments({}))).map_ok(|(w, rows)| (w.affected, rows.map(|m| (m.id, m.at.micros(), m.at.offset_minutes())))), Ok((2, [(1, 1_709_164_800_000_000, 0), (2, 3_599_999_999, 0)]))))
		$out = $out.append(equal("timestamptz: filter on a captured value at another offset", conn.run!(moments_from(tz("2024-02-29T05:30:00+05:30"))), Ok([1])))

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

equal : Str, a, a -> DuckTx.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

named : Str, Try({}, Str) -> DuckTx.Outcome
named = |name, problem| { name, problem }

accounts : Sql.Table(DuckTx.Duck, DuckTx.Account)
accounts = Sql.table("accounts")

account_new : Sql.Into(DuckTx.Duck, DuckTx.Account, DuckTx.NewAccount)
account_new = accounts.into()

counters : Sql.Table(DuckTx.Duck, DuckTx.Counter)
counters = Sql.table("counters")

moments : Sql.Table(DuckTx.Duck, DuckTx.Moment)
moments = Sql.table("moments")

moment_new : Sql.Into(DuckTx.Duck, DuckTx.Moment, DuckTx.NewMoment)
moment_new = moments.into()

schema : List(Sql.Defined(DuckTx.Duck))
schema = [
	accounts.define().identity(|a| a.id).unique(|a| a.owner).insert_type(account_new).done(),
	counters.define().primary_key(|c| c.name).done(),
	moments.define().identity(|m| m.id).insert_type(moment_new).done(),
]

## A statement with no placeholder; the test driver sends it with one parameter (cli.roc).
extra_param : Sql.Prepared(DuckTx.Duck, Sql.Written)
extra_param = Sql.from_ast(Select({ ..Ast.select, outputs: [{ alias: DuckTx.extra_marker, value: Literal(Int(1)) }] }), Sql.read_written)

open : Str, I64 -> Sql.Prepared(DuckTx.Duck, Sql.Written)
open = |owner, balance| account_new.insert({ owner, balance }).ready()

owners : {} -> Sql.Prepared(DuckTx.Duck, List(Str))
owners = |{}| Sql.from(accounts).select(|a| { owner: a.owner }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| r.owner))

balances : {} -> Sql.Prepared(DuckTx.Duck, List((Str, I64)))
balances = |{}| Sql.from(accounts).select(|a| { owner: a.owner, balance: a.balance }).order_by(|r| r.owner, Asc).ready().map(|rows| rows.map(|r| (r.owner, r.balance)))

count_open : Str -> Sql.Prepared(DuckTx.Duck, Sql.Written)
count_open = |name| Sql.insert(counters, { name, n: 0 }).ready()

bump : Str -> Sql.Prepared(DuckTx.Duck, Sql.Written)
bump = |name| Sql.update(counters, |c| c.name == name, |c| { ..c, n: c.n + 1 }).ready()

count_of : Str -> Sql.Prepared(DuckTx.Duck, List(I64))
count_of = |name| Sql.from(counters).filter(|c| c.name == name).select(|c| c.n).ready()

tz : Str -> Postgres.Timestamptz
tz = |text| match Postgres.Timestamptz.from_str(text) {
	Ok(t) => t
	Err(_) => crash "a fixture timestamptz does not parse: ${text}"
}

new_moments : List(DuckTx.NewMoment)
new_moments = [{ at: tz("2024-02-29T05:30:00+05:30") }, { at: tz("1969-12-31T23:59:59.999999-01:00") }]

add_moments : List(DuckTx.NewMoment) -> Sql.Prepared(DuckTx.Duck, Sql.Written)
add_moments = |ns| moment_new.insert_many(ns).ready()

all_moments : {} -> Sql.Prepared(DuckTx.Duck, List(DuckTx.Moment))
all_moments = |{}| Sql.from(moments).order_by(|m| m.id, Asc).ready()

moments_from : Postgres.Timestamptz -> Sql.Prepared(DuckTx.Duck, List(I64))
moments_from = |t| Sql.from(moments).filter(|m| m.at >= t).order_by(|m| m.id, Asc).select(|m| m.id).ready()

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
