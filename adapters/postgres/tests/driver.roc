# The PostgreSQL driver's own checks on a server (05 §15 Phase 10): the
# authentication methods, the value mapping both ways, server errors with
# SQLSTATE, the name of a unique key, the busy guard, the `ROLLBACK` tag, the
# simple protocol, a large result, and a statement timeout and a cancel
# request (each waits about 1 s); flights, scripts and `ping!` through the
# runner (03 R285 to R291), with the round trips counted by a transport that
# notes each write in PGDRIVER_LOG; named statements (`conn.prepare!`, 03
# R303) and the `on_connect` statement that the login already did (03 R376),
# directly and through PgBouncer. scripts/pg_driver.sh runs it.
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
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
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
import sql.Postgres
import sql.Sql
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

Pg : Postgres.Db({})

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
	$checks = $checks.append(equal("a server error has its SQLSTATE", one!(c, "SELECT 1/0").map_err(|e| (code_of(e), message_of(e))), Err(("22012", "division by zero"))))
	$checks = $checks.append(equal("the session goes on after an error", one!(c, "SELECT 1"), Ok([[Int(1)]])))
	$checks = $checks.append(equal("a syntax error", one!(c, "SELEC 1").map_err(|e| code_of(e)), Err("42601")))

	# A unique violation names its key, for a constraint and for a unique index.
	_ = one!(c, "CREATE TEMP TABLE u (k int CONSTRAINT u_k_key UNIQUE, j int)")
	_ = one!(c, "CREATE UNIQUE INDEX u_j_unique ON u (j)")
	_ = one!(c, "INSERT INTO u VALUES (1, 1)")
	$checks = $checks.append(equal("a unique constraint's name", one!(c, "INSERT INTO u VALUES (1, 2)").map_err(classified), Err("Unique u_k_key")))
	$checks = $checks.append(equal("a unique index's name", one!(c, "INSERT INTO u VALUES (2, 1)").map_err(classified), Err("Unique u_j_unique")))

	# Writes: the affected count from the command tag.
	_ = one!(c, "CREATE TEMP TABLE w (x int8)")
	inserted = (c.execute!)({ sql: "INSERT INTO w SELECT generate_series(1, 3)", params: [], columns: [], returns_rows: Bool.False })
	$checks = $checks.append(equal("affected rows of an insert", inserted.map_ok(|r| (r.affected, r.tag)), Ok((3, "INSERT 0 3"))))

	$checks = $checks.concat(error_checks!(base))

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
	$checks = $checks.concat(named!(base, "", Bool.True))
	$checks = $checks.concat(shapes!(base))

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

	$checks = $checks.concat(session!(base))
	$checks = $checks.concat(schemas!(base))
	match Env.var_str!(OsStr.from_str("PG_BOUNCER_PORT")) {
		Ok(port) => {
			bouncer = { ..base, port: U16.from_str(port) ?? 0 }
			$checks = $checks.concat(bouncer!(bouncer))
			$checks = $checks.concat(named!(bouncer, "PgBouncer: ", Bool.False))
		}
		Err(_) => {
			_ = Stdout.line!("skip  PgBouncer (PG_BOUNCER_PORT unset)")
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
		required = match (PgCli.driver({ ..login, password: "reify-pw", require_password: Bool.True }).acquire!)({}) {
			Ok(c) => {
				(c.release!)({})
				Ok({})
			}
			Err(e) => Err(e)
		}
		$out = $out.append(equal("${method}: require_password logs in when the server asks for a password", required, Ok({})))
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

## The session config (03 R292 to R296): `application_name` and `settings`
## at login, `TimeZone` UTC over a database whose own setting differs,
## refused settings, a URL, `require_password` against trust, a byte 0.
session! : PgCli.Config => List(Check)
session! = |base| {
	var $out = []
	configured = { ..base, application_name: "reify-c-check", settings: [("search_path", "reify_c, public"), ("lock_timeout", "4s")] }
	match (PgCli.driver(configured).acquire!)({}) {
		Ok(c) => {
			$out = $out.append(equal("settings: search_path", one!(c, "SHOW search_path"), Ok([[Text("reify_c, public")]])))
			$out = $out.append(equal("settings: lock_timeout", one!(c, "SHOW lock_timeout"), Ok([[Text("4s")]])))
			$out = $out.append(equal("application_name in pg_stat_activity", one!(c, "SELECT application_name FROM pg_stat_activity WHERE pid = pg_backend_pid()"), Ok([[Text("reify-c-check")]])))
			(c.release!)({})
		}
		Err(e) => {
			$out = $out.append(("settings", Err(Str.inspect(e))))
		}
	}
	# TimeZone is a startup parameter: it wins over the database's own setting (03 R293).
	match (PgCli.driver(base).acquire!)({}) {
		Ok(admin) => {
			_ = one!(admin, "DROP DATABASE IF EXISTS reify_tz")
			_ = one!(admin, "CREATE DATABASE reify_tz")
			_ = one!(admin, "ALTER DATABASE reify_tz SET TimeZone = 'Europe/Berlin'")
			(admin.release!)({})
		}
		Err(e) => {
			$out = $out.append(("TimeZone setup", Err(Str.inspect(e))))
		}
	}
	zone = match (PgCli.driver({ ..base, database: "reify_tz" }).acquire!)({}) {
		Ok(c) => {
			r = one!(c, "SHOW TimeZone")
			(c.release!)({})
			r
		}
		Err(e) => Err(e)
	}
	$out = $out.append(equal("TimeZone UTC from the login, over the database's Europe/Berlin", zone, Ok([[Text("UTC")]])))
	refused = (PgCli.driver({ ..base, settings: [("TimeZone", "Europe/Berlin")] }).acquire!)({}).map_ok(|_| {})
	$out = $out.append(equal("a setting the driver owns is refused", refused, Err(Connection("the setting \"TimeZone\" is not allowed: the driver sets UTC, which the package's timestamps need"))))
	unknown = (PgCli.driver({ ..base, settings: [("no_such_setting", "1")] }).acquire!)({}).map_ok(|_| {}).map_err(code_of)
	$out = $out.append(equal("a setting the server does not know fails the login (42704)", unknown, Err("42704")))
	# A URL.
	url = "postgresql://${base.user}:${base.password}@${base.host}:${base.port.to_str()}/postgres?application_name=from-url&options=-c%20search_path%3Durl_schema%20-c%20statement_timeout%3D2s&sslmode=disable"
	from_url = match PgCli.from_url(url) {
		Ok(config) =>
			match (PgCli.driver(config).acquire!)({}) {
				Ok(c) => {
					r = one!(c, "SELECT current_setting('search_path'), current_setting('statement_timeout'), application_name FROM pg_stat_activity WHERE pid = pg_backend_pid()")
					(c.release!)({})
					r.map_err(|e| Str.inspect(e))
				}
				Err(e) => Err(Str.inspect(e))
			}
		Err(e) => Err(Str.inspect(e))
	}
	$out = $out.append(equal("a connection from a URL", from_url, Ok([[Text("url_schema"), Text("2s"), Text("from-url")]])))
	# require_password: this server logs the superuser in with trust.
	trust = (PgCli.driver({ ..base, require_password: Bool.True }).acquire!)({}).map_ok(|_| {})
	$out = $out.append(equal("require_password refuses a trust login", trust, Err(Connection("authentication failed: the server let this login in with no password (trust), and the login requires one (`require_password`)"))))
	# A byte 0: refused before any byte is sent.
	nul_user = (PgCli.driver({ ..base, user: "postgres\u(0)options" }).acquire!)({}).map_ok(|_| {})
	$out = $out.append(equal("a byte 0 in the user", nul_user, Err(Connection("the user contains the byte 0"))))
	match PgCli.open!(base) {
		Ok(s) => {
			$out = $out.append(equal("a byte 0 in a statement is Protocol, and nothing is sent", PgWire.execute!(s, "SELECT 1\u(0); SELECT 2", []).map_ok(|r| r.rows), Err(Protocol("the statement text contains the byte 0"))))
			$out = $out.append(equal("the session goes on after it", PgWire.execute!(s, "SELECT 3", []).map_ok(|r| r.rows), Ok([[Text("3")]])))
			$out = $out.append(equal("a byte 0 in a simple-protocol text", PgWire.simple!(s, "SELECT 1\u(0)").map_ok(|r| r.rows), Err(Protocol("the statement text contains the byte 0"))))
			PgWire.terminate!(s)
		}
		Err(e) => {
			$out = $out.append(("open!", Err(Str.inspect(e))))
		}
	}
	$out
}

## Through PgBouncer in transaction mode (PG_BOUNCER_PORT; scripts/pg_bouncer.sh
## starts it with `track_extra_parameters = search_path`): the tracked
## parameters on every statement, an untracked one refused, the busy guard.
bouncer! : PgCli.Config => List(Check)
bouncer! = |base| {
	var $out = []
	match (PgCli.driver({ ..base, application_name: "via-bouncer", settings: [("search_path", "b_schema, public")] }).acquire!)({}) {
		Ok(c) => {
			for k in ["1", "2", "3"] {
				$out = $out.append(equal("PgBouncer: statement ${k} has application_name, TimeZone, search_path", one!(c, "SELECT current_setting('application_name'), current_setting('TimeZone'), current_setting('search_path')"), Ok([[Text("via-bouncer"), Text("UTC"), Text("b_schema, public")]])))
			}
			match (c.begin!)("BEGIN") {
				Ok(p) => {
					$out = $out.append(equal("PgBouncer: the busy guard refuses an unpinned statement in a transaction", one!(c, "SELECT 2"), Err(InTransaction)))
					$out = $out.append(equal("PgBouncer: the pinned connection runs it", pinned_one!(p, "SELECT 2"), Ok([[Int(2)]])))
					_ = pinned_one!(p, "COMMIT")
					$out = $out.append(equal("PgBouncer: after COMMIT, an unpinned statement runs", one!(c, "SELECT 3"), Ok([[Int(3)]])))
				}
				Err(e) => {
					$out = $out.append(("PgBouncer: begin!", Err(Str.inspect(e))))
				}
			}
			(c.release!)({})
		}
		Err(e) => {
			$out = $out.append(("PgBouncer: connect", Err(Str.inspect(e))))
		}
	}
	timeout = (PgCli.driver({ ..base, statement_timeout: 1000 }).acquire!)({}).map_ok(|_| {}).map_err(|e| Str.inspect(e))
	$out = $out.append(("PgBouncer: statement_timeout is refused as a startup parameter: ${Str.inspect(timeout)}", if (timeout.is_err()) Ok({}) else Err("it logged in")))
	untracked = (PgCli.driver({ ..base, settings: [("lock_timeout", "4s")] }).acquire!)({}).map_ok(|_| {}).map_err(|e| Str.inspect(e))
	$out = $out.append(("PgBouncer: an untracked setting is refused: ${Str.inspect(untracked)}", if (untracked.is_err()) Ok({}) else Err("it logged in")))
	$out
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

Item : { k : I64 }

items : Sql.Table(Pg, Item)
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
					Db(Server(Unique(_))) => "unique"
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
					Db(Server(Other(f))) => f.code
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
				Err(Db(Connection(_))) => Ok({})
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

series : I64 -> Sql.Prepared(Pg, List({ n : I64 }))
series = |k| Sql.Unchecked.query("SELECT g::int8 AS n FROM generate_series(1, ${Int(k)}) AS g")

## A text that only the PgBouncer check prepares.
pool_series : I64 -> Sql.Prepared(Pg, List({ n : I64 }))
pool_series = |k| Sql.Unchecked.query("SELECT g::int8 AS n FROM generate_series(1, ${Int(k)}) AS g WHERE g > 0")

## The statements of the protocol that the session has (not those of SQL `PREPARE`).
protocol_prepared : Sql.Prepared(Pg, List({ n : I64 }))
protocol_prepared = Sql.Unchecked.query("SELECT count(*)::int8 AS n FROM pg_prepared_statements WHERE NOT from_sql")

## How many times the session ran its prepared statements (PostgreSQL 14+).
prepared_runs : Sql.Prepared(Pg, List({ n : I64 }))
prepared_runs = Sql.Unchecked.query("SELECT coalesce(sum(generic_plans + custom_plans), 0)::int8 AS n FROM pg_prepared_statements WHERE NOT from_sql")

## The rows of `series(k)`.
upto : I64 -> List({ n : I64 })
upto = |k| {
	var $out = []
	var $n = 1
	while $n <= k {
		$out = $out.append({ n: $n })
		$n = $n + 1
	}
	$out
}

insert_nf : I64 -> Sql.Prepared(Pg, Sql.Written)
insert_nf = |k| Sql.Unchecked.execute("INSERT INTO named_flight VALUES (${Int(k)})")

## Named statements (`conn.prepare!`, 03 R303), the session statements that
## the login already did (03 R376), and flights, on `base`: directly
## (`direct`, with the checks that read the session's own catalog) or
## through PgBouncer. Each check's name starts with `prefix`.
named! : PgCli.Config, Str, Bool => List(Check)
named! = |base, prefix, direct| {
	log = Path.unix(Env.var_str!(OsStr.from_str("PGDRIVER_LOG")) ?? "pgdriver-writes.log")
	driver : Dialect.Driver
	driver = {
		acquire!: |{}| {
			stream = PgCli.open!(base)?
			Ok(PgSession.connection(counting(stream, log)))
		},
		shutdown!: |{}| {},
	}
	reset! = |{}| {
		_ = Path.write_bytes!(log, [])
		{}
	}
	writes! = |{}| Path.size_in_bytes!(log) ?? 0
	var $out = []
	reset!({})
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(driver) {
		Ok(x) => x
		Err(e) => return [("${prefix}named: connect", Err(Str.inspect(e)))]
	}
	# R376: `SET TimeZone` is not sent; the startup parameter holds.
	$out = $out.append(equal("${prefix}connect! sends no statement (TimeZone is a startup parameter)", writes!({}), 0))
	$out = $out.append(equal("${prefix}TimeZone is UTC with no SET", conn.run!(Sql.Unchecked.query("SELECT current_setting('TimeZone') AS tz")).map_ok(|rows| rows.map(|r| r.tz)), Ok(["UTC"])))

	# prepare! twice of one text: one statement on the session.
	prepared = match conn.prepare!(series(1)) {
		Ok(c) => c.prepare!(series(2))
		Err(e) => Err(e)
	}
	match prepared {
		Ok(conn2) => {
			if direct {
				$out = $out.append(equal("${prefix}two prepare! of one text: one statement on the session", conn.run!(protocol_prepared).map_ok(|rows| rows.map(|r| r.n)), Ok([1])))
			}
			var $same = Bool.True
			for k in 1..=1000 {
				got = conn2.run!(series(k % 5 + 1))
				if got != Ok(upto(k % 5 + 1)) {
					$same = Bool.False
				}
			}
			$out = $out.append(equal("${prefix}1,000 runs of a prepared read give its rows", $same, Bool.True))
			if direct {
				$out = $out.append(equal("${prefix}the 1,000 runs went through the named statement", conn.run!(prepared_runs).map_ok(|rows| rows.map(|r| r.n)), Ok([1000])))
				# The session lost the name: it is prepared again, once.
				_ = conn.run!(Sql.Unchecked.execute("DEALLOCATE ALL"))
				$out = $out.append(equal("${prefix}after DEALLOCATE ALL a prepared read is prepared again", conn2.run!(series(3)).map_ok(|rows| rows.len()), Ok(3)))
				$out = $out.append(equal("${prefix}after DEALLOCATE ALL: one statement again", conn.run!(protocol_prepared).map_ok(|rows| rows.map(|r| r.n)), Ok([1])))
			}
			# The Conn before prepare! does not know the name: the server's 42P05 is success.
			again = conn.prepare!(series(1)).map_ok(|_| {}).map_err(|e| Str.inspect(e))
			$out = $out.append(equal("${prefix}prepare! of a text the session has already", again, Ok({})))
			in_tx = conn2.transaction!({}, |tx| tx.run!(series(4)).map_ok(|rows| rows.len()))
			$out = $out.append(equal("${prefix}a prepared read in a transaction", in_tx, Ok(4)))
		}
		Err(e) => {
			$out = $out.append(("${prefix}prepare!", Err(Str.inspect(e))))
		}
	}

	# Through PgBouncer (a pool of three server connections, handed out in
	# turn: scripts/pg_bouncer.sh sets default_pool_size = 3 and
	# server_round_robin = 1). h1 and h2 hold two in transactions while the
	# text is prepared on the third; h3 then holds that one, and h1 and h2
	# let theirs go, so two server connections without the name are free, in
	# the order h1's, h2's. With max_prepared_statements = 0
	# (PG_BOUNCER_PREPARED=0) the run goes to h1's and the server says 26000;
	# the pool puts that one last, so the retry goes to h2's, where the driver
	# prepares and runs the text in one write (03 R375). A retry in two writes
	# would run on h1's again and get 26000 (23 F-15p.1).
	if !direct {
		match ((PgCli.driver(base).acquire!)({}), (PgCli.driver(base).acquire!)({}), (PgCli.driver(base).acquire!)({})) {
			(Ok(h1), Ok(h2), Ok(h3)) => {
				moved = match (hold!(h1), hold!(h2)) {
					(Ok((p1, pid1)), Ok((p2, pid2))) => {
						prepared_here = conn.prepare!(pool_series(1))
						held = hold!(h3)
						_ = pinned_one!(p1, "COMMIT")
						_ = pinned_one!(p2, "COMMIT")
						got = match prepared_here {
							Ok(c) => c.run!(pool_series(3)).map_ok(|rows| rows.len()).map_err(|e| Str.inspect(e))
							Err(e) => Err(Str.inspect(e))
						}
						match held {
							Ok((p3, pid3)) => {
								_ = pinned_one!(p3, "COMMIT")
								distinct = pid1 != pid2 and pid2 != pid3 and pid1 != pid3
								$out = $out.append(equal("${prefix}the pool check holds three server connections", distinct, Bool.True))
								got
							}
							Err(e) => Err(e)
						}
					}
					(a, b) => Err(Str.inspect((a.map_ok(|(_, pid)| pid), b.map_ok(|(_, pid)| pid))))
				}
				$out = $out.append(equal("${prefix}a name missing on the pool's server connection, two others free", moved, Ok(3)))
				(h1.release!)({})
				(h2.release!)({})
				(h3.release!)({})
			}
			_ => {
				$out = $out.append(("${prefix}a name missing on the pool's server connection: connect", Err("no connection")))
			}
		}
	}

	# Flights: one implicit transaction; reads in one flight.
	_ = conn.run!(Sql.Unchecked.execute("DROP TABLE IF EXISTS named_flight"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE named_flight (k int8 PRIMARY KEY)"))
	failed = conn.run!(insert_nf(1).then(insert_nf(2)).then(insert_nf(1)).atomic()).is_err()
	$out = $out.append(equal("${prefix}an atomic flight whose 3rd insert fails keeps none", (failed, conn.run!(count_of("named_flight")).map_ok(|rows| rows.map(|r| r.n))), (Bool.True, Ok([0]))))
	kept = conn.run!(insert_nf(1).then(insert_nf(2)).atomic()).is_ok()
	$out = $out.append(equal("${prefix}an atomic flight of 2 inserts keeps both", (kept, conn.run!(count_of("named_flight")).map_ok(|rows| rows.map(|r| r.n))), (Bool.True, Ok([2]))))
	reset!({})
	two = conn.run!(series(2).then(series(3)).atomic()).map_ok(|(a, b)| (a.len(), b.len()))
	$out = $out.append(equal("${prefix}two reads in one flight", (two, writes!({})), (Ok((2, 3)), 2)))
	_ = conn.run!(Sql.Unchecked.execute("DROP TABLE named_flight"))
	conn.close!()
	$out
}

# At most one row, the reply check of `Sql.Unchecked.query` and raw rows
# (03 R297, R301, R302).

Tagged : { k : I64, tag : Str }

tagged : Sql.Table(Pg, Tagged)
tagged = Sql.table("sg")

single_tag : Str -> Sql.Prepared(Pg, Try(Tagged, [NotFound, MoreThanOne]))
single_tag = |t| Sql.from(tagged).filter(|x| x.tag == t).ready_single()

wrong_kind : Sql.Prepared(Pg, List({ k : I64 }))
wrong_kind = Sql.Unchecked.query("SELECT 'x'::text AS k WHERE false")

no_column : Sql.Prepared(Pg, List({ k : I64 }))
no_column = Sql.Unchecked.query("SELECT 1::int8 AS j WHERE false")

two_named : Sql.Prepared(Pg, List({ a : I64 }))
two_named = Sql.Unchecked.query("SELECT 1::int8 AS a, 2::int8 AS a")

fitting : Sql.Prepared(Pg, List({ k : I64, tag : Str, ok : Bool, n : Try(Str, [Null]) }))
fitting = Sql.Unchecked.query("SELECT k, tag, k > 1 AS ok, NULL::text AS n FROM sg WHERE false")

dump : Sql.Prepared(Pg, Sql.Unchecked.Rows)
dump = Sql.Unchecked.rows("SELECT k, tag, NULL::text AS n, '\\x01ff'::bytea AS y, 1.50::numeric AS m FROM sg ORDER BY k")

dump_none : Sql.Prepared(Pg, Sql.Unchecked.Rows)
dump_none = Sql.Unchecked.rows("SELECT k, tag FROM sg WHERE k < ${Int(0)}")

shapes! : PgCli.Config => List(Check)
shapes! = |base| {
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(PgCli.driver(base)) {
		Ok(x) => x
		Err(e) => return [("shapes: connect", Err(Str.inspect(e)))]
	}
	var $out = []
	_ = conn.run!(Sql.Unchecked.execute("CREATE TEMP TABLE sg (k int8 PRIMARY KEY, tag text)"))
	_ = conn.run!(Sql.Unchecked.execute("INSERT INTO sg VALUES (1, 'a'), (2, 'b'), (3, 'b'), (4, 'b')"))

	# ready_single: LIMIT 2; no row, one row, more rows than one.
	$out = $out.append(equal("ready_single, no row", conn.run!(single_tag("z")), Ok(Err(NotFound))))
	$out = $out.append(equal("ready_single, one row", conn.run!(single_tag("a")), Ok(Ok({ k: 1, tag: "a" }))))
	$out = $out.append(equal("ready_single, three rows", conn.run!(single_tag("b")), Ok(Err(MoreThanOne))))

	# The reply check: no rows, and still the column's type is refused.
	$out = $out.append(equal("an empty reply whose column has the wrong type", conn.run!(wrong_kind), Err(Db(Decode({ column: "k", expected: "an integer", found: "a column of type text" })))))
	$out = $out.append(equal("an empty reply with no column for a field", conn.run!(no_column), Err(Db(Decode({ column: "k", expected: "a column", found: "no column of that name" })))))
	$out = $out.append(equal("two columns of one name", conn.run!(two_named), Err(Db(Decode({ column: "a", expected: "one column of this name", found: "2 columns" })))))
	$out = $out.append(equal("an empty reply that fits", conn.run!(fitting), Ok([])))

	# Raw rows: the columns in order, the cells as text, a row read into a type.
	raw = conn.run!(dump)
	$out = $out.append(equal("raw rows: the columns", raw.map_ok(|r| r.columns), Ok(["k", "tag", "n", "y", "m"])))
	$out = $out.append(equal("raw rows: a row as text", raw.map_ok(|r| (r.rows.first() ?? []).map(|c| Sql.Unchecked.cell_text(c.cell))), Ok(["1", "a", "", "\\x01ff", "1.50"])))
	first : Try(Try(Tagged, Sql.Error), [Db(Sql.Error)])
	first = raw.map_ok(|r| Sql.Unchecked.read(r.rows.first() ?? []))
	$out = $out.append(equal("raw rows: a row read into a type", first, Ok(Ok({ k: 1, tag: "a" }))))
	$out = $out.append(equal("raw rows: a cell by name", raw.map_ok(|r| Sql.Unchecked.cell(r.rows.last() ?? [], "tag")), Ok(Ok(Text("b")))))
	$out = $out.append(equal("raw rows: no rows, and the columns", conn.run!(dump_none), Ok({ columns: ["k", "tag"], rows: [] })))
	$out
}

## A server error as `Postgres` classifies it: its class and key.
classified : Dialect.DriverError -> Str
classified = |e| match e {
	Server(f) => class_key(Db(Server(Dialect.postgres_classify(f))))
	other => Str.inspect(other)
}

## The class of an error and the name it carries.
class_key : [Db(Sql.Error)] -> Str
class_key = |Db(e)| match e {
	Server(Unique({ constraint, .. })) => "Unique ${constraint}"
	Server(ForeignKey({ constraint, .. })) => "ForeignKey ${constraint}"
	Server(Check({ constraint, .. })) => "Check ${constraint}"
	Server(NotNull({ column, .. })) => "NotNull ${column}"
	_ => Sql.error_text(e)
}

## What the server said about a failed run, or why there is nothing to read.
said : Try(a, [Db(Sql.Error)]) -> Try(Dialect.ServerInfo, Str)
said = |r| match r {
	Ok(_) => Err("the statement did not fail")
	Err(Db(Server(s))) => Ok(s.info())
	Err(Db(e)) => Err(Sql.error_text(e))
}

message_of : Dialect.DriverError -> Str
message_of = |e| match e {
	Server(f) => f.message
	_ => Str.inspect(e)
}

## Server errors keep what the server said (03 R282): through the runner,
## read with `s.info()` on `Server(s)`, and as text with `Sql.error_text`.
error_checks! : PgCli.Config => List(Check)
error_checks! = |base| {
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(PgCli.driver(base)) {
		Ok(x) => x
		Err(Db(e)) => return [("connect for the error checks", Err(Sql.error_text(e)))]
	}
	_ = conn.run!(Sql.Unchecked.execute("DROP TABLE IF EXISTS r282_books, r282_authors"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE r282_authors (id int8 PRIMARY KEY, name text NOT NULL CONSTRAINT r282_name_short CHECK (length(name) < 10), email text CONSTRAINT r282_authors_email_unique UNIQUE)"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE r282_books (id int8 PRIMARY KEY, author int8 CONSTRAINT r282_books_author_fkey REFERENCES r282_authors (id))"))
	_ = conn.run!(Sql.Unchecked.execute("INSERT INTO r282_authors VALUES (1, 'ann', 'a@b.c')"))
	unique = conn.run!(Sql.Unchecked.execute("INSERT INTO r282_authors VALUES (2, 'bob', 'a@b.c')"))
	fk = conn.run!(Sql.Unchecked.execute("INSERT INTO r282_books VALUES (1, 5)"))
	check = conn.run!(Sql.Unchecked.execute("INSERT INTO r282_authors VALUES (3, 'a long name', 'c@d.e')"))
	not_null = conn.run!(Sql.Unchecked.execute("INSERT INTO r282_authors VALUES (4, NULL, 'f@g.h')"))
	syntax = conn.run!(Sql.Unchecked.execute("SELECT 1 FROM WHERE"))
	_ = conn.run!(Sql.Unchecked.execute("DROP TABLE r282_books, r282_authors"))
	[
		equal("unique: its class and key", unique.map_err(class_key), Err("Unique r282_authors_email_unique")),
		equal("unique: detail, schema and table", said(unique).map_ok(|i| (i.detail, i.schema, i.table)), Ok(("Key (email)=(a@b.c) already exists.", "public", "r282_authors"))),
		equal("foreign key: its class and name", fk.map_err(class_key), Err("ForeignKey r282_books_author_fkey")),
		equal("foreign key: detail and table", said(fk).map_ok(|i| (i.detail, i.table)), Ok(("Key (author)=(5) is not present in table \"r282_authors\".", "r282_books"))),
		equal("check: its class and name", check.map_err(class_key), Err("Check r282_name_short")),
		equal("not null: its class and column", not_null.map_err(class_key), Err("NotNull name")),
		equal("not null: column, table and code", said(not_null).map_ok(|i| (i.column, i.table, i.code)), Ok(("name", "r282_authors", "23502"))),
		equal("a syntax error: its position", said(syntax).map_ok(|i| (i.code, i.position)), Ok(("42601", 15))),
		equal(
			"to_str of a unique violation",
			unique.map_err(|Db(e)| Sql.error_text(e)),
			Err("server error 23505 (unique key \"r282_authors_email_unique\"): duplicate key value violates unique constraint \"r282_authors_email_unique\"\ndetail: Key (email)=(a@b.c) already exists.\ntable: public.r282_authors"),
		),
	]
}

one! : Dialect.Connection, Str => Try(List(List(Dialect.Cell)), Dialect.DriverError)
one! = |c, text| (c.execute!)({ sql: text, params: [], columns: [], returns_rows: Bool.True }).map_ok(|r| r.rows.map(|row| row.map(|x| x.cell)))

## Begins a transaction on `c` and runs a statement in it, so that PgBouncer
## keeps one server connection for it; with that connection's process id.
hold! : Dialect.Connection => Try((Dialect.Pinned, Str), Str)
hold! = |c| match (c.begin!)("BEGIN") {
	Ok(p) => match pinned_one!(p, "SELECT pg_backend_pid()::text") {
		Ok([[Text(pid)]]) => Ok((p, pid))
		other => Err("pg_backend_pid: ${Str.inspect(other)}")
	}
	Err(e) => Err(Str.inspect(e))
}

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

## Tables of schemas (03 R304): `Sql.create` makes the schemas and the
## tables; writes and reads name `"r304_app"."accts"`; `verify!` is clean,
## reports a drift in a schema the definitions name, and not a table of
## another schema; two `accts` with one key name are told apart by
## `unique_columns`. The session's schema is `r304_home`, an empty one, so
## that tables of other checks are not in the drift.
Acct : { id : I64, email : Str }

app_accts : Sql.Table(Pg, Acct)
app_accts = Sql.table_in("r304_app", "accts")

audit_accts : Sql.Table(Pg, Acct)
audit_accts = Sql.table_in("r304_audit", "accts")

acct_schema : List(Sql.Defined(Pg))
acct_schema = [
	app_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
	audit_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
]

add_app : Str -> Sql.Prepared(Pg, Sql.Written)
add_app = |email| app_accts_new.insert({ email: email }).ready()

add_audit : Str -> Sql.Prepared(Pg, Sql.Written)
add_audit = |email| audit_accts_new.insert({ email: email }).ready()

app_emails : Sql.Prepared(Pg, List(Str))
app_emails = Sql.from(app_accts).order_by(|a| a.email, Asc).select(|a| a.email).ready()

both_emails : Sql.Prepared(Pg, List({ ours : Str, theirs : Str }))
both_emails = Sql.from(app_accts).join(audit_accts, |a, b| a.email == b.email).select(|(a, b)| { ours: a.email, theirs: b.email }).ready()

rename_app : Str, Str -> Sql.Prepared(Pg, Sql.Written)
rename_app = |from, to| Sql.update(app_accts, |a| a.email == from, |a| { ..a, email: to }).ready()

drop_app : Str -> Sql.Prepared(Pg, Sql.Written)
drop_app = |email| Sql.delete(app_accts, |a| a.email == email).ready()

schemas! : PgCli.Config => List(Check)
schemas! = |base| {
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(PgCli.driver({ ..base, settings: [("search_path", "r304_home")] })) {
		Ok(x) => x
		Err(Db(e)) => return [("connect for the schema checks", Err(Sql.error_text(e)))]
	}
	_ = conn.run!(Sql.Unchecked.execute("DROP SCHEMA IF EXISTS r304_app, r304_audit, r304_other, r304_home CASCADE"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE SCHEMA r304_home"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE SCHEMA r304_other"))
	_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE r304_other.stray (x int)"))
	created = conn.run!(Sql.create(acct_schema))
	added = [conn.run!(add_app("a@b.c")), conn.run!(add_audit("a@b.c")), conn.run!(add_app("d@e.f"))].map(|r| r.map_ok(|w| w.affected).map_err(|Db(e)| Sql.error_text(e)))
	updated = conn.run!(rename_app("d@e.f", "g@h.i"))
	deleted = conn.run!(drop_app("zzz"))
	read = conn.run!(app_emails)
	joined = conn.run!(both_emails)
	clean = conn.verify!(acct_schema)
	app_dup = conn.run!(add_app("a@b.c"))
	audit_dup = conn.run!(add_audit("a@b.c"))
	_ = conn.run!(Sql.Unchecked.execute("ALTER TABLE r304_app.accts ADD COLUMN extra int"))
	drifted = conn.verify!(acct_schema)
	_ = conn.run!(Sql.Unchecked.execute("DROP SCHEMA r304_app, r304_audit, r304_other, r304_home CASCADE"))
	[
		equal("schemas: Sql.create makes the schemas and the tables", created.map_err(|Db(e)| Sql.error_text(e)), Ok({})),
		equal("schemas: inserts into two schemas", added, [Ok(1), Ok(1), Ok(1)]),
		equal("schemas: an update and a delete", [updated, deleted].map(|r| r.map_ok(|w| w.affected).map_err(|Db(e)| Sql.error_text(e))), [Ok(1), Ok(0)]),
		equal("schemas: a read of a table of a schema", read.map_err(|Db(e)| Sql.error_text(e)), Ok(["a@b.c", "g@h.i"])),
		equal("schemas: a join across two schemas", joined.map_err(|Db(e)| Sql.error_text(e)), Ok([{ ours: "a@b.c", theirs: "a@b.c" }])),
		equal("schemas: verify! is clean, and another schema is not drift", clean.map_err(|Db(e)| Sql.error_text(e)), Ok([])),
		equal("schemas: verify! reports a drift in a schema the definitions name", drifted.map_err(|Db(e)| Sql.error_text(e)), Ok([ExtraColumn({ table: "r304_app.accts", column: "extra" })])),
		equal("schemas: unique_columns tells apart two tables of one name (app)", app_dup.map_err(|Db(e)| Sql.unique_columns(acct_schema, e)), Err(Ok({ table: "r304_app.accts", columns: ["email"] }))),
		equal("schemas: unique_columns tells apart two tables of one name (audit)", audit_dup.map_err(|Db(e)| Sql.unique_columns(acct_schema, e)), Err(Ok({ table: "r304_audit.accts", columns: ["email"] }))),
	]
}

app_accts_new = app_accts.without(|{ id: _, ..r }| r)

audit_accts_new = audit_accts.without(|{ id: _, ..r }| r)
