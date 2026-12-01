# The checks of roc-postgres-wire on a PostgreSQL server, with no other
# package: basic-cli's `Tcp` gives the byte stream, `PgWire` speaks the
# protocol. scripts/engines.sh builds and runs it. It also checks a statement
# timeout and a cancel request (each waits about 1 s).
#
# Server: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres, a
# superuser that logs in with trust or PGPASSWORD). With PG_AUTH=1 (the
# default), pg_hba.conf must ask the roles wire_scram, wire_md5 and
# wire_clear for scram-sha-256, md5 and password (see README.md); the app
# makes the roles. PG_AUTH=0 skips those checks.
#
# Prints one line per check; exits 1 when one fails.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	pg: "../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.Env
import pf.OsStr
import pf.Tcp
import pf.Duration
import pf.Random
import pf.Sleep
import pg.PgWire
import pg.Md5

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| match run!({}) {
	Ok(0) => {
		_ = Stdout.line!("all wire checks passed")
		Ok({})
	}
	Ok(n) => {
		_ = Stderr.line!("${n.to_str()} wire checks failed")
		Err(Exit(1))
	}
	Err(why) => {
		_ = Stderr.line!(why)
		Err(Exit(1))
	}
}

Check : (Str, Try({}, Str))

Target : { host : Str, port : U16, user : Str, password : Str }

run! : {} => Try(U64, Str)
run! = |{}| {
	target = target!({})
	auth = (Env.var_str!(OsStr.from_str("PG_AUTH")) ?? "1") != "0"
	s = open!(target, { user: target.user, database: "postgres", password: target.password, nonce: "", allow: [Scram, Md5, Cleartext] }).map_err(|e| "cannot log in: ${Str.inspect(e)}")?
	var $checks = scripted!({})

	# The extended protocol: text parameters both ways, NULL, column names.
	values = PgWire.execute!(s, "SELECT $1::int8 + 1 AS a, $2::text AS b, $3::text AS c", [Text("41"), Null, Text("Zoë ✓")])
	$checks = $checks.append(equal("parameters and rows in text format", values.map_ok(|r| r.rows), Ok([[Text("42"), Null, Text("Zoë ✓")]])))
	$checks = $checks.append(equal("column names", values.map_ok(|r| r.columns.map(|c| c.name)), Ok(["a", "b", "c"])))

	# A server error: its SQLSTATE; the session goes on.
	$checks = $checks.append(equal("a server error has its SQLSTATE", PgWire.execute!(s, "SELECT 1/0", []).map_err(code_of), Err("22012")))
	$checks = $checks.append(equal("the session goes on after an error", PgWire.execute!(s, "SELECT 1", []).map_ok(|r| r.rows), Ok([[Text("1")]])))

	# The simple protocol: several statements in one text; the last one's rows.
	simple = PgWire.simple!(s, "CREATE TEMP TABLE x (a int); INSERT INTO x VALUES (1), (2); SELECT count(*) FROM x")
	$checks = $checks.append(equal("the simple protocol: the last statement's rows", simple.map_ok(|r| r.rows), Ok([[Text("2")]])))
	$checks = $checks.append(equal("the command tag of a write", PgWire.execute!(s, "INSERT INTO x VALUES (3)", []).map_ok(|r| r.tag), Ok("INSERT 0 1")))

	# The transaction status, and COMMIT of a failed transaction.
	$checks = $checks.append(equal("idle", PgWire.status!(s), Ok(Idle)))
	_ = PgWire.simple!(s, "BEGIN")
	$checks = $checks.append(equal("in a transaction", PgWire.status!(s), Ok(InTransaction)))
	_ = PgWire.execute!(s, "SELECT 1/0", [])
	$checks = $checks.append(equal("failed", PgWire.status!(s), Ok(Failed)))
	$checks = $checks.append(equal("COMMIT of a failed transaction has the tag ROLLBACK", PgWire.execute!(s, "COMMIT", []).map_ok(|r| r.tag), Ok("ROLLBACK")))

	# A large result.
	many = PgWire.execute!(s, "SELECT generate_series(1, 20000)", [])
	$checks = $checks.append(equal("20,000 rows", many.map_ok(|r| (r.rows.len(), r.rows.last() ?? [])), Ok((20000, [Text("20000")]))))
	PgWire.terminate!(s)

	$checks = $checks.concat(cancel!(target)?)

	if auth {
		$checks = $checks.concat(auth!(target)?)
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
## is refused with 28P01; with no `allow`, md5 and cleartext are refused.
auth! : Target => Try(List(Check), Str)
auth! = |target| {
	admin = open!(target, { user: target.user, database: "postgres", password: target.password, nonce: "" }).map_err(|e| "cannot log in: ${Str.inspect(e)}")?
	setup = "DROP ROLE IF EXISTS wire_scram; DROP ROLE IF EXISTS wire_md5; DROP ROLE IF EXISTS wire_clear; SET password_encryption = 'scram-sha-256'; CREATE ROLE wire_scram LOGIN PASSWORD 'wire-pw'; CREATE ROLE wire_clear LOGIN PASSWORD 'wire-pw'; SET password_encryption = 'md5'; CREATE ROLE wire_md5 LOGIN PASSWORD 'wire-pw'"
	_ = PgWire.simple!(admin, setup).map_err(|e| "role setup: ${Str.inspect(e)}")?
	PgWire.terminate!(admin)
	var $out = []
	for (user, method, allow) in [("wire_scram", "SCRAM-SHA-256", [Scram]), ("wire_md5", "md5", [Scram, Md5]), ("wire_clear", "cleartext", [Scram, Cleartext])] {
		good = login!(target, { user, database: "postgres", password: "wire-pw", nonce: "", allow })
		$out = $out.append(equal("${method}: the right password logs in", good, Ok([[Text(user)]])))
		bad = login!(target, { user, database: "postgres", password: "wrong", nonce: "", allow }).map_err(code_of)
		$out = $out.append(equal("${method}: a wrong password is refused (28P01)", bad, Err("28P01")))
	}
	for (user, method) in [("wire_md5", "md5"), ("wire_clear", "cleartext password")] {
		refused = match login!(target, { user, database: "postgres", password: "wire-pw", nonce: "" }) {
			Err(Auth(why)) if why.contains("asks for ${method} authentication") => Err("refused")
			other => Err(Str.inspect(other))
		}
		$out = $out.append(equal("${method}: refused by default", refused, Err("refused")))
	}
	hint = match login!(target, { user: "wire_scram", database: "postgres", password: "pässwörd", nonce: "" }) {
		Err(Server(f)) if f.code == "28P01" and f.message.contains("SASLprep") => Err("hint")
		other => Err(Str.inspect(other))
	}
	$out = $out.append(equal("SCRAM-SHA-256: a refused password that is not ASCII names SASLprep", hint, Err("hint")))
	Ok($out)
}

## A statement timeout of the login, and a cancel request on a second stream:
## each ends `pg_sleep(5)` with 57014, and the session goes on.
cancel! : Target => Try(List(Check), Str)
cancel! = |target| {
	var $out = []
	login : PgWire.Login
	login = { user: target.user, database: "postgres", password: target.password, nonce: "" }
	timed = open!(target, { ..login, statement_timeout: 1000 }).map_err(|e| "cannot log in: ${Str.inspect(e)}")?
	slow = PgWire.execute!(timed, "SELECT pg_sleep(5)", []).map_err(|e| (code_of(e), message_of(e)))
	$out = $out.append(equal("statement_timeout: a longer statement ends with 57014", slow, Err(("57014", "canceling statement due to statement timeout"))))
	$out = $out.append(equal("statement_timeout: the session goes on", PgWire.execute!(timed, "SELECT 1", []).map_ok(|r| r.rows), Ok([[Text("1")]])))
	PgWire.terminate!(timed)

	(s, key) = open_keyed!(target, login).map_err(|e| "cannot log in: ${Str.inspect(e)}")?
	$out = $out.append(equal("the key names the session's process", PgWire.execute!(s, "SELECT pg_backend_pid()", []).map_ok(|r| r.rows), Ok([[Text(key.process.to_str())]])))
	PgWire.send_execute!(s, "SELECT pg_sleep(5)", []).map_err(|e| "send: ${Str.inspect(e)}")?
	# Let the statement start: a cancel request that comes first does nothing.
	_ = Sleep.millis!(500)
	sent = match connect!(target) {
		Ok(other) => PgWire.cancel!(other, key).map_err(|e| Str.inspect(e))
		Err(e) => Err(Str.inspect(e))
	}
	$out = $out.append(equal("a cancel request is sent on a second stream", sent, Ok({})))
	canceled = PgWire.receive!(s).map_err(|e| (code_of(e), message_of(e)))
	$out = $out.append(equal("a cancel request ends the statement with 57014", canceled, Err(("57014", "canceling statement due to user request"))))
	$out = $out.append(equal("after a cancel, the session goes on", PgWire.execute!(s, "SELECT 2", []).map_ok(|r| r.rows), Ok([[Text("2")]])))
	PgWire.terminate!(s)
	Ok($out)
}

## Logs in, reads `current_user`, and ends the session.
login! : Target, PgWire.Login => Try(List(List(PgWire.Value)), PgWire.Error)
login! = |target, login| {
	s = open!(target, login)?
	reply = PgWire.execute!(s, "SELECT current_user::text", [])
	PgWire.terminate!(s)
	reply.map_ok(|r| r.rows)
}

## A TCP stream with a started session. The SCRAM nonce is 24 hex digits
## from the operating system's entropy (the `nonce` field is replaced).
open! : Target, PgWire.Login => Try(PgWire.Transport, PgWire.Error)
open! = |target, login| open_keyed!(target, login).map_ok(|(stream, _)| stream)

## As `open!`, with the session's key.
open_keyed! : Target, PgWire.Login => Try((PgWire.Transport, PgWire.Key), PgWire.Error)
open_keyed! = |target, login| {
	stream = connect!(target)?
	var $bytes = []
	for _ in [1, 2] {
		n = Random.seed_u64!() ? |_| Io("no random seed for the SCRAM nonce")
		$bytes = $bytes.concat(List.repeat(0, 8).map_with_index(|_, k| n.shr_zf_wrap((8 * k).to_u8_wrap()).to_u8_wrap()))
	}
	started = PgWire.startup_with_key!(stream, { ..login, nonce: Md5.to_hex($bytes.take_first(12)) })?
	Ok((stream, started.key))
}

## A TCP stream to the server, with no session yet.
connect! : Target => Try(PgWire.Transport, PgWire.Error)
connect! = |target| {
	tcp = match Tcp.connect!(target.host, target.port, { connect_timeout: Duration.seconds(10), io_timeout: Duration.seconds(120) }) {
		Ok(c) => c
		Err(e) => return Err(Io("cannot connect to ${target.host}:${target.port.to_str()}: ${Str.inspect(e)}"))
	}
	Ok({
		read!: |n| tcp.read_exactly!(n).map_err(|e| Str.inspect(e)),
		write!: |bytes| tcp.write_bytes!(bytes).map_err(|e| Str.inspect(e)),
	})
}

## Checks on a scripted stream, with no server. The stream's `write!` fails,
## so `Io("written")` shows that a byte was sent; its `read!` answers every
## header with AuthenticationOk.
scripted! : {} => List(Check)
scripted! = |{}| {
	refusing : PgWire.Transport
	refusing = { read!: |_| Err("read"), write!: |_| Err("written") }
	trusting : PgWire.Transport
	trusting = {
		read!: |n| if (n == 5) Ok(['R', 0, 0, 0, 8]) else Ok([0, 0, 0, 0]),
		write!: |_| Ok({}),
	}
	login : PgWire.Login
	login = { user: "u", database: "d", password: "pw", nonce: "n" }
	[
		equal("a byte 0 in the user: Protocol, nothing written", PgWire.startup!(refusing, { ..login, user: "a\u(0)options" }), Err(Protocol("the user contains the byte 0"))),
		equal("a byte 0 in a setting: Protocol, nothing written", PgWire.startup!(refusing, { ..login, settings: [("search_path", "a\u(0)")] }), Err(Protocol("the value of the startup parameter \"search_path\" contains the byte 0"))),
		equal("a clean login is written", PgWire.startup!(refusing, login), Err(Io("written"))),
		equal("a byte 0 in a statement: Protocol, nothing written", PgWire.execute!(refusing, "SELECT 1\u(0)", []).map_ok(|_| {}), Err(Protocol("the statement text contains the byte 0"))),
		equal("a byte 0 in a simple-protocol text: Protocol, nothing written", PgWire.simple!(refusing, "SELECT 1\u(0)").map_ok(|_| {}), Err(Protocol("the statement text contains the byte 0"))),
		equal("require_password: AuthenticationOk first is refused", PgWire.startup!(trusting, { ..login, require_password: Bool.True }).map_ok(|_| {}), Err(Auth("the server let this login in with no password (trust), and the login requires one (`require_password`)"))),
		(
			"without require_password, AuthenticationOk first is accepted",
			match PgWire.startup!(trusting, login) {
				Err(Auth(why)) => Err(why)
				_ => Ok({})
			},
		),
	]
}

code_of : PgWire.Error -> Str
code_of = |e| match e {
	Server(f) => f.code
	_ => Str.inspect(e)
}

message_of : PgWire.Error -> Str
message_of = |e| match e {
	Server(f) => f.message
	_ => Str.inspect(e)
}

equal : Str, a, a -> Check where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

target! : {} => Target
target! = |{}| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		password: env!("PGPASSWORD", ""),
	}
}
