# The PostgreSQL driver's own checks on a server (05 §15 Phase 10): the
# authentication methods, the value mapping both ways, server errors with
# SQLSTATE, the name of a unique key, the busy guard, the `ROLLBACK` tag, the
# simple protocol, a large result, and a statement timeout and a cancel
# request (each waits about 1 s); flights, scripts and `ping!` through the
# runner (03 R285 to R291), with the round trips counted by a transport that
# notes each write in PGDRIVER_LOG. scripts/pg_driver.sh runs it.
#
# Server: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres, a
# superuser that logs in with trust or PGPASSWORD). With PG_AUTH=1 (the
# default), the server's pg_hba.conf must ask the roles sqlb_scram, sqlb_md5
# and sqlb_clear for scram-sha-256, md5 and password (scripts/pg15_local.sh
# auth); the app makes the roles. A wrong password must be refused, so a
# server that trusts the roles fails the checks. PG_AUTH=0 skips them.
#
# Prints one line per check; exits 1 when one fails.
app [main!] {
	cli_sql: "../../basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	pg: "../../../postgres-wire/src/main.roc",
	pg_session: "../main.roc",
	sql: "../../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.Env
import pf.OsStr
import pf.Path
import sql.Dialect
import sql.Sql
import sql.Postgres
import pg.PgWire
import pg_session.PgSession
import cli_sql.PgCli

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| match run!({}) {
	Ok(0) => {
		_ = Stdout.line!("all driver checks passed")
		Ok({})
	}
	Ok(n) => {
		_ = Stderr.line!("${n.to_str()} driver checks failed")
		Err(Exit(1))
	}
	Err(why) => {
		_ = Stderr.line!(why)
		Err(Exit(1))
	}
}

Check : (Str, Try({}, Str))

run! : {} => Try(U64, Str)
run! = |{}| {
	base = config!({})
	auth = (Env.var_str!(OsStr.from_str("PG_AUTH")) ?? "1") != "0"
	c = (PgCli.driver(base).acquire!)({}).map_err(|e| "cannot connect: ${Str.inspect(e)}")?
	var $checks = []

	# Values both ways.
	values = (c.execute!)({
		sql: "SELECT $1::int8 AS i, $2::float8 AS r, $3::bool AS b, $4::bytea AS y, $5::text AS t, $6::text AS n, $7::int4 AS i4, $8::float4 AS f4, '2024-02-29'::date AS d, 1.50::numeric(4, 2) AS m, '00000000-0000-4000-8000-000000000003'::uuid AS u, '{\"a\": 1}'::jsonb AS j, ''::text AS e",
		params: [Int(-9223372036854775807), Real(-1.25), Bool(Bool.True), Bytes([0, 255, 104]), Text("Zoë ✓ 'q'"), Null, Int(7), Real(0.5)],
		columns: [],
		returns_rows: Bool.True,
	})
	$checks = $checks.append(
		equal(
			"values both ways",
			values.map_ok(|r| r.rows.map(|row| row.map(|x| x.cell))),
			Ok([[Int(-9223372036854775807), Real(-1.25), Bool(Bool.True), Bytes([0, 255, 104]), Text("Zoë ✓ 'q'"), Null, Int(7), Real(0.5), Text("2024-02-29"), Text("1.50"), Text("00000000-0000-4000-8000-000000000003"), Text("{\"a\": 1}"), Text("")]]),
		),
	)
	$checks = $checks.append(equal("column names", values.map_ok(|r| (r.rows.first() ?? []).map(|x| x.name).take_first(3)), Ok(["i", "r", "b"])))

	# A server error: its SQLSTATE; the session goes on.
	$checks = $checks.append(equal("a server error has its SQLSTATE", one!(c, "SELECT 1/0"), Err(Server({ code: "22012", message: "division by zero" }))))
	$checks = $checks.append(equal("the session goes on after an error", one!(c, "SELECT 1"), Ok([[Int(1)]])))
	$checks = $checks.append(equal("a syntax error", one!(c, "SELEC 1").map_err(|e| code_of(e)), Err("42601")))

	# A unique violation names its key, for a constraint and for a unique index.
	_ = one!(c, "CREATE TEMP TABLE u (k int CONSTRAINT u_k_key UNIQUE, j int)")
	_ = one!(c, "CREATE UNIQUE INDEX u_j_unique ON u (j)")
	_ = one!(c, "INSERT INTO u VALUES (1, 1)")
	$checks = $checks.append(equal("a unique constraint's name", one!(c, "INSERT INTO u VALUES (1, 2)").map_err(classified), Err(Server(Unique({ constraint: "u_k_key" })))))
	$checks = $checks.append(equal("a unique index's name", one!(c, "INSERT INTO u VALUES (2, 1)").map_err(classified), Err(Server(Unique({ constraint: "u_j_unique" })))))

	# Writes: the affected count from the command tag.
	_ = one!(c, "CREATE TEMP TABLE w (x int8)")
	inserted = (c.execute!)({ sql: "INSERT INTO w SELECT generate_series(1, 3)", params: [], columns: [], returns_rows: Bool.False })
	$checks = $checks.append(equal("affected rows of an insert", inserted.map_ok(|r| (r.affected, r.tag)), Ok((3, "INSERT 0 3"))))

	# The busy guard (03 Q5, R33): an unpinned statement during a transaction.
	match (c.begin!)("BEGIN") {
		Ok(p) => {
			$checks = $checks.append(equal("the busy guard refuses an unpinned statement in a transaction", one!(c, "SELECT 2"), Err(InTransaction)))
			$checks = $checks.append(equal("the pinned connection runs it", pinned_one!(p, "SELECT 2"), Ok([[Int(2)]])))
			_ = pinned_one!(p, "SELECT 1/0")
			committed = (p.execute!)({ sql: "COMMIT", params: [], columns: [], returns_rows: Bool.False })
			$checks = $checks.append(equal("COMMIT of a failed transaction has the tag ROLLBACK", committed.map_ok(|r| r.tag), Ok("ROLLBACK")))
			$checks = $checks.append(equal("after COMMIT, an unpinned statement runs", one!(c, "SELECT 3"), Ok([[Int(3)]])))
		}
		Err(e) => {
			$checks = $checks.append(("begin!", Err(Str.inspect(e))))
		}
	}

	# A large result, and a large value.
	many = one!(c, "SELECT generate_series(1, 20000)")
	$checks = $checks.append(equal("20,000 rows", many.map_ok(|rows| (rows.len(), rows.last() ?? [])), Ok((20000, [Int(20000)]))))
	big = Str.join_with(List.repeat("abcdefgh", 131072), "")
	echoed = (c.execute!)({ sql: "SELECT length($1::text) AS n, $1::text AS t", params: [Text(big)], columns: [], returns_rows: Bool.True })
	$checks = $checks.append(equal("a value of 1 MiB both ways", echoed.map_ok(|r| r.rows.map(|row| row.map(|x| x.cell))), Ok([[Int(1048576), Text(big)]])))
	(c.release!)({})

	$checks = $checks.concat(timeouts!(base))
	$checks = $checks.concat(flights!(base))

	# The simple protocol: several statements in one text.
	match PgCli.open!(base) {
		Ok(s) => {
			reply = PgWire.simple!(s, "CREATE TEMP TABLE x (a int); INSERT INTO x VALUES (1), (2); SELECT count(*) FROM x")
			$checks = $checks.append(equal("the simple protocol: the last statement's rows", reply.map_ok(|r| r.rows), Ok([[Text("2")]])))
			$checks = $checks.append(equal("the status after a statement", PgWire.status!(s), Ok(Idle)))
			PgWire.terminate!(s)
		}
		Err(e) => {
			$checks = $checks.append(("open!", Err(Str.inspect(e))))
		}
	}

	if auth {
		$checks = $checks.concat(auth!(base)?)
	} else {
		_ = Stdout.line!("skip  authentication (PG_AUTH=0)")
	}

	var $failed = 0
	for (name, result) in $checks {
		match result {
			Ok({}) => {
				_ = Stdout.line!("ok    ${name}")
			}
			Err(why) => {
				$failed = $failed + 1
				_ = Stdout.line!("FAIL  ${name}: ${why}")
			}
		}
	}
	Ok($failed)
}

## SCRAM-SHA-256, md5 and cleartext: the right password logs in, a wrong one
## is refused with 28P01.
auth! : PgCli.Config => Try(List(Check), Str)
auth! = |base| {
	admin = (PgCli.driver(base).acquire!)({}).map_err(|e| "cannot connect: ${Str.inspect(e)}")?
	setup = [
		"DROP ROLE IF EXISTS sqlb_scram",
		"DROP ROLE IF EXISTS sqlb_md5",
		"DROP ROLE IF EXISTS sqlb_clear",
		"SET password_encryption = 'scram-sha-256'",
		"CREATE ROLE sqlb_scram LOGIN PASSWORD 'reify-pw'",
		"CREATE ROLE sqlb_clear LOGIN PASSWORD 'reify-pw'",
		"SET password_encryption = 'md5'",
		"CREATE ROLE sqlb_md5 LOGIN PASSWORD 'reify-pw'",
	]
	for text in setup {
		_ = one!(admin, text).map_err(|e| "${text}: ${Str.inspect(e)}")?
	}
	(admin.release!)({})
	var $out = []
	for (user, method, allow) in [("sqlb_scram", "SCRAM-SHA-256", [Scram]), ("sqlb_md5", "md5", [Scram, Md5]), ("sqlb_clear", "cleartext", [Scram, Cleartext])] {
		login = { ..base, user, database: "postgres", allow }
		good = match (PgCli.driver({ ..login, password: "reify-pw" }).acquire!)({}) {
			Ok(c) => {
				r = one!(c, "SELECT current_user")
				(c.release!)({})
				r
			}
			Err(e) => Err(e)
		}
		$out = $out.append(equal("${method}: the right password logs in", good, Ok([[Text(user)]])))
		bad = match (PgCli.driver({ ..login, password: "wrong" }).acquire!)({}) {
			Ok(c) => {
				(c.release!)({})
				Ok({})
			}
			Err(e) => Err(code_of(e))
		}
		$out = $out.append(equal("${method}: a wrong password is refused (28P01)", bad, Err("28P01")))
	}
	# 03 R92: with no `allow`, only SCRAM-SHA-256 is answered; the password is never sent.
	for (user, method) in [("sqlb_md5", "md5"), ("sqlb_clear", "cleartext password")] {
		refused = match (PgCli.driver({ ..base, user, database: "postgres", password: "reify-pw" }).acquire!)({}) {
			Ok(c) => {
				(c.release!)({})
				Ok({})
			}
			Err(Connection(why)) if why.contains("asks for ${method} authentication") and why.contains("allow") => Err("refused")
			Err(e) => Err(Str.inspect(e))
		}
		$out = $out.append(equal("${method}: refused by default (03 R92)", refused, Err("refused")))
	}
	# 03 R85: a failed SCRAM login with a password that is not ASCII names SASLprep.
	hint = match (PgCli.driver({ ..base, user: "sqlb_scram", database: "postgres", password: "pässwörd" }).acquire!)({}) {
		Ok(c) => {
			(c.release!)({})
			Ok({})
		}
		Err(Server(f)) if f.code == "28P01" and f.message.contains("SASLprep") => Err("hint")
		Err(e) => Err(Str.inspect(e))
	}
	$out = $out.append(equal("SCRAM-SHA-256: a refused password that is not ASCII names SASLprep (03 R85)", hint, Err("hint")))
	Ok($out)
}

## `statement_timeout` and `cancel_after`: each ends `pg_sleep(5)` after
## about 1 s with `Timeout`, and the session goes on.
timeouts! : PgCli.Config => List(Check)
timeouts! = |base| {
	var $out = []
	for (name, config, why) in [("statement_timeout", { ..base, statement_timeout: 1000 }, "statement timeout"), ("cancel_after", { ..base, cancel_after: 1000 }, "user request")] {
		match (PgCli.driver(config).acquire!)({}) {
			Ok(c) => {
				$out = $out.append(equal("${name}: a longer statement ends with Timeout", one!(c, "SELECT pg_sleep(5)"), Err(Timeout("canceling statement due to ${why} (SQLSTATE 57014)"))))
				$out = $out.append(equal("${name}: the session goes on", one!(c, "SELECT 1"), Ok([[Int(1)]])))
				(c.release!)({})
			}
			Err(e) => {
				$out = $out.append((name, Err(Str.inspect(e))))
			}
		}
	}
	$out
}

Pg : Postgres.Db({})

Item : { k : I64 }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("pl")

paged_items : Sql.Prepared(Pg, Sql.Page(Item))
paged_items = Sql.from(items).order_by(|i| i.k, Asc).ready_paged()

insert_k : I64 -> Sql.Prepared(Pg, Sql.Written)
insert_k = |k| Sql.Unchecked.execute("INSERT INTO pl VALUES (${Int(k)})")

count_of : Str -> Sql.Prepared(Pg, List({ n : I64 }))
count_of = |table| Sql.Unchecked.query(Sql.Unchecked.pieces([Text("SELECT count(*)::int8 AS n FROM ${table}")]))

backend_pid : Sql.Prepared(Pg, List({ pid : I64 }))
backend_pid = Sql.Unchecked.query("SELECT pg_backend_pid()::int8 AS pid")

## The transport, with one byte appended to `log` for each write: a write
## is a round trip (every write of the driver waits for its answer).
counting : PgWire.Transport, Path -> PgWire.Transport
counting = |stream, log| {
	read!: stream.read!,
	write!: |bytes| {
		_ = Path.append_bytes!(log, ['w'])
		(stream.write!)(bytes)
	},
}

## Flights (`run_all!`), scripts (`script!`) and `ping!` (`status!`) through
## the runner, with the round trips counted.
flights! : PgCli.Config => List(Check)
flights! = |base| {
	log = Path.unix(Env.var_str!(OsStr.from_str("PGDRIVER_LOG")) ?? "pgdriver-writes.log")
	driver : Dialect.Driver
	driver = {
		acquire!: |{}| {
			stream = PgCli.open!(base)?
			Ok(PgSession.connection(counting(stream, log)))
		},
		shutdown!: |{}| {},
	}
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(driver) {
		Ok(x) => x
		Err(e) => return [("flights: connect", Err(Str.inspect(e)))]
	}
	reset! = |{}| {
		_ = Path.write_bytes!(log, [])
		{}
	}
	writes! = |{}| Path.size_in_bytes!(log) ?? 0
	n! = |table| conn.run!(count_of(table)).map_ok(|rows| rows.map(|r| r.n))
	var $out = []
	_ = conn.run!(Sql.Unchecked.execute("CREATE TEMP TABLE pl (k int8 PRIMARY KEY)"))

	# An atomic payload is one implicit transaction: the third insert fails, none is kept.
	reset!({})
	atomic3 = conn.run!(insert_k(1).then(insert_k(2)).then(insert_k(1)).atomic())
	$out = $out.append(
		equal(
			"an atomic flight of 3 inserts whose 3rd fails is the unique error",
			atomic3.map_err(
				|e| match e {
					Server(Unique(_)) => "unique"
					other => Str.inspect(other)
				},
			),
			Err("unique"),
		),
	)
	$out = $out.append(equal("an atomic flight is 2 round trips (the busy guard's Sync, the flight)", writes!({}), 2))
	$out = $out.append(equal("an atomic flight whose 3rd insert fails keeps none", n!("pl"), Ok([0])))
	$out = $out.append(equal("after a failed flight the session is idle", conn.ping!(), Ok({})))

	# A sequence of reads is one flight: the page and its count agree.
	_ = conn.run!(Sql.Unchecked.execute("INSERT INTO pl VALUES (1), (2), (3)"))
	reset!({})
	page = conn.run!(paged_items)
	$out = $out.append(equal("ready_paged: the page and its count", page, Ok({ rows: [{ k: 1 }, { k: 2 }, { k: 3 }], total: 3 })))
	$out = $out.append(equal("ready_paged is 2 round trips", writes!({}), 2))

	# A sequence with a write runs step by step: the first write stays.
	writes_then = conn.run!(insert_k(5).then(insert_k(5)))
	$out = $out.append(equal("a then of two writes whose second fails", writes_then.is_err(), Bool.True))
	$out = $out.append(equal("a then of two writes keeps the first", n!("pl"), Ok([4])))

	# A syntax error in the middle of a flight of reads.
	broken = conn.run!(Sql.all([count_of("pl"), count_of("pl WHERE"), count_of("pl")]))
	$out = $out.append(
		equal(
			"a syntax error in a flight is that step's error",
			broken.map_err(
				|e| match e {
					Server(Other(f)) => f.code
					other => Str.inspect(other)
				},
			),
			Err("42601"),
		),
	)
	$out = $out.append(equal("after a syntax error in a flight the session is idle", conn.ping!(), Ok({})))

	# atomic() in a transaction: a savepoint flight, undone on failure.
	in_tx = conn.transaction!(
		{},
		|tx| {
			failed = tx.run!(insert_k(7).then(insert_k(8)).then(insert_k(7)).atomic()).is_err()
			after = tx.run!(count_of("pl"))?
			Ok((failed, after.map(|r| r.n)))
		},
	)
	$out = $out.append(equal("a savepoint flight in a transaction is undone, and the body goes on", in_tx, Ok((Bool.True, [4]))))

	# Scripts: the simple protocol; a `;` in a string; one implicit transaction.
	script = conn.run!(Sql.Unchecked.script("CREATE TEMP TABLE sc (t text); INSERT INTO sc VALUES ('a;b'); INSERT INTO sc VALUES ('c')"))
	$out = $out.append(equal("a script of three statements", script, Ok({})))
	$out = $out.append(equal("a ; inside a string literal of a script", n!("sc WHERE t = 'a;b'"), Ok([1])))
	failing = conn.run!(Sql.Unchecked.script("INSERT INTO sc VALUES ('d'); INSERT INTO sc_missing VALUES ('e')"))
	$out = $out.append(equal("a script whose 2nd statement fails", failing.is_err(), Bool.True))
	$out = $out.append(equal("a script whose 2nd statement fails keeps nothing of the 1st", n!("sc"), Ok([2])))
	scripted = conn.transaction!({}, |tx| tx.run!(Sql.Unchecked.script("INSERT INTO sc VALUES ('e'); INSERT INTO sc VALUES ('f')")))
	$out = $out.append(equal("a script in a transaction", scripted, Ok({})))
	$out = $out.append(equal("the script's rows after COMMIT", n!("sc"), Ok([4])))

	# ping!: one Sync; Connection after the server ended the session.
	reset!({})
	$out = $out.append(equal("ping! of a live session", conn.ping!(), Ok({})))
	$out = $out.append(equal("ping! is 1 round trip", writes!({}), 1))
	pid = conn.run!(backend_pid).map_ok(|rows| rows.map(|r| r.pid))
	match ((PgCli.driver(base).acquire!)({}), pid) {
		(Ok(other), Ok([p])) => {
			_ = one!(other, "SELECT pg_terminate_backend(${p.to_str()}, 5000)")
			(other.release!)({})
			lost = match conn.ping!() {
				Err(Connection(_)) => Ok({})
				other_result => Err(Str.inspect(other_result))
			}
			$out = $out.append(equal("ping! after pg_terminate_backend is Connection", lost, Ok({})))
		}
		(a, b) => {
			$out = $out.append(("ping! after pg_terminate_backend", Err(Str.inspect((a.map_ok(|_| {}), b)))))
		}
	}
	$out
}

## A server error as `Postgres` classifies it.
classified : Dialect.DriverError -> [Server(Dialect.ServerError), Driver(Dialect.DriverError)]
classified = |e| match e {
	Server(f) => Server(Dialect.postgres_classify(f))
	other => Driver(other)
}

one! : Dialect.Connection, Str => Try(List(List(Dialect.Cell)), Dialect.DriverError)
one! = |c, text| (c.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.True }).map_ok(|r| r.rows.map(|row| row.map(|x| x.cell)))

pinned_one! : Dialect.Pinned, Str => Try(List(List(Dialect.Cell)), Dialect.DriverError)
pinned_one! = |p, text| (p.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.True }).map_ok(|r| r.rows.map(|row| row.map(|x| x.cell)))

code_of : Dialect.DriverError -> Str
code_of = |e| match e {
	Server(f) => f.code
	_ => Str.inspect(e)
}

equal : Str, a, a -> Check where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

config! : {} => PgCli.Config
config! = |{}| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: "postgres",
		password: env!("PGPASSWORD", ""),
	}
}
