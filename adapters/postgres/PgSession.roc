import pg.PgWire
import pg.Md5
import sql.Dialect

## The platform-free half of the PostgreSQL drivers of roc-reify-squealbee
## (`PgCli` for basic-cli, `PgServer` for basic-webserver): the login, the
## `Dialect.Connection` over one started session with the busy guard, and the
## value mapping. A platform adapter gives the byte stream, the SCRAM nonce
## and `sleep!`.
##
## | Item | What the session does |
## | --- | --- |
## | Login | trust; SCRAM-SHA-256; `md5` and cleartext only when `allow` names them (03 R92) |
## | Statements | The extended protocol, unnamed statement, text format |
## | Parameters | `Bool` as `t`/`f`, `Bytes` as `\x` hex, the rest as text; type OID 0 (03 R88) |
## | Results | `int2`, `int4`, `int8`, `oid` as `Int`; `float4`, `float8` as `Real`; `bool`; `bytea` as `Bytes`; the rest as `Text` |
## | Busy guard | An unpinned statement first sends a Sync; a status other than idle is `InTransaction` (03 Q5, R33, R80) |
## | Flights | `run_all!` sends several statements and one Sync in one write (`PgWire.pipeline!`): unpinned, after the busy guard's Sync, 2 round trips for any number of statements, one implicit transaction |
## | Scripts | `script!` sends a text of several statements with the simple protocol (`PgWire.simple!`) |
## | Status | `status!` is a Sync alone (`PgWire.status!`), for `conn.ping!()` |
## | Statement timeout | `statement_timeout` (ms) is a startup parameter; the server ends a longer statement with 57014 |
## | Errors | 57014 (a statement timeout or a cancel request) is `Timeout`, and the session stays usable; a server error with a constraint names it in its message, where `Postgres` reads it for `Unique` |
##
## There is no TLS (03 R91): every byte, the login included, is plain text on
## the network. SCRAM-SHA-256 keeps the password off the wire, but without
## channel binding it does not protect the session. Use it only to a server on
## the same host, on a private network you control, or through a local TLS
## tunnel on `127.0.0.1` (`stunnel`, `ssh -L`, a cloud SQL proxy). A server
## that requires TLS refuses the login.
PgSession :: [].{

	## Where and how to log in. `allow` lists the password methods the driver
	## answers; absent, only SCRAM-SHA-256 (03 R92). Add `Md5` or `Cleartext`
	## only for a server you cannot change: without TLS, a false server can ask
	## for them to read the password. `statement_timeout` (milliseconds) is
	## the session's `statement_timeout`: the server ends a longer statement,
	## which is `Timeout`, and the session goes on. Absent or 0, the server's
	## own setting holds.
	Config : { host : Str, port : U16, user : Str, database : Str, password : Str, allow ?: List(PgWire.Method), statement_timeout ?: U64 }

	## Startup and login on a stream, with this SCRAM nonce. The session's
	## key is for a cancel request (`PgWire.cancel!`).
	start! : PgWire.Transport, PgSession.Config, Str => Try(PgWire.Key, Dialect.DriverError)
	start! = |stream, config, nonce| {
		allow = config.?allow ?? [Scram]
		statement_timeout = config.?statement_timeout ?? 0
		started = PgWire.startup_with_key!(stream, { user: config.user, database: config.database, password: config.password, nonce, allow, statement_timeout }).map_err(PgSession.failure)?
		Ok(started.key)
	}

	## The connection of one started session, with the busy guard: every
	## unpinned call (`execute!`, `run_all!`, `script!`) first sends a Sync,
	## and a status other than idle is `InTransaction`.
	connection : PgWire.Transport -> Dialect.Connection
	connection = |stream| {
		execute!: |request| {
			idle!(stream)?
			PgSession.run!(stream, request)
		},
		begin!: |text| {
			_ = PgSession.run!(stream, { sql: text, params: [], columns: [], returns_rows: Bool.False })?
			Ok(PgSession.pinned(stream))
		},
		release!: |{}| PgWire.terminate!(stream),
		run_all!: |requests| {
			idle!(stream).map_err(|error| { step: 0, error })?
			PgSession.run_all!(stream, requests)
		},
		script!: |text| {
			idle!(stream)?
			PgSession.script!(stream, text)
		},
		status!: |{}| PgWire.status!(stream).map_err(PgSession.failure),
	}

	## The connection inside a transaction that `begin!` opened: no busy guard.
	pinned : PgWire.Transport -> Dialect.Pinned
	pinned = |stream| {
		execute!: |request| PgSession.run!(stream, request),
		run_all!: |requests| PgSession.run_all!(stream, requests),
		script!: |text| PgSession.script!(stream, text),
	}

	## Runs requests in one flight (`PgWire.pipeline!`) and maps the replies
	## (no busy guard).
	run_all! : PgWire.Transport, List(Dialect.Request) => Try(List(Dialect.Reply), Dialect.StepFailure)
	run_all! = |stream, requests| {
		replies = PgWire.pipeline!(stream, requests.map(|r| { sql: r.sql, params: r.params.map(param) })).map_err(|f| { step: f.index, error: PgSession.failure(f.error) })?
		Ok(replies.map(reply))
	}

	## Runs a text of several statements with the simple protocol (no busy guard).
	script! : PgWire.Transport, Str => Try({}, Dialect.DriverError)
	script! = |stream, text| {
		_ = PgWire.simple!(stream, text).map_err(PgSession.failure)?
		Ok({})
	}

	## Runs a request on a session and maps the reply (no busy guard).
	run! : PgWire.Transport, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
	run! = |stream, request| {
		PgWire.execute!(stream, request.sql, request.params.map(param)).map_err(PgSession.failure).map_ok(reply)
	}

	## A driver error from a protocol error. 57014 (`query_canceled`: a
	## statement timeout or a cancel request) is `Timeout`; the session is
	## usable after it. A constraint's name (the field `n`) that the message
	## does not quote is added to it, so that `Postgres` reads it.
	failure : PgWire.Error -> Dialect.DriverError
	failure = |e| match e {
		Server(s) if s.code == "57014" => Timeout("${s.message} (SQLSTATE 57014)")
		Server(s) => Server({ code: s.code, message: named(s) })
		Io(why) => Connection(why)
		Protocol(why) => Protocol(why)
		Auth(why) => Connection("authentication failed: ${why}")
	}

	## 24 hex digits of 12 bytes from a source of randomness: a SCRAM nonce.
	nonce_of : List(U8) -> Str
	nonce_of = |bytes| Md5.to_hex(bytes.take_first(12))
}

# The message, with the constraint's name in double quotes when the server's
# text does not have it so (a server language that quotes with `»«`).
named : PgWire.ServerError -> Str
named = |s|
	if s.constraint.is_empty() or s.message.contains("\"${s.constraint}\"") {
		s.message
	} else {
		"${s.message} (constraint \"${s.constraint}\")"
	}

# The busy guard: a Sync; refuse when this session is inside a transaction.
idle! : PgWire.Transport => Try({}, Dialect.DriverError)
idle! = |stream| match PgWire.status!(stream) {
	Ok(Idle) => Ok({})
	Ok(_) => Err(InTransaction)
	Err(e) => Err(PgSession.failure(e))
}

reply : PgWire.Reply -> Dialect.Reply
reply = |r| {
	rows: r.rows.map(|x| row(r.columns, x)),
	affected: affected(r.tag),
	tag: r.tag,
}

param : Dialect.Param -> PgWire.Value
param = |p| match p {
	Null => Null
	Bool(b) => Text(if (b) "t" else "f")
	Int(n) => Text(n.to_str())
	Real(f) => Text(f.to_str())
	Text(t) => Text(t)
	Bytes(b) => Text("\\x${Md5.to_hex(b)}")
	Typed(t) => Text(t.text)
}

row : List(PgWire.Column), List(PgWire.Value) -> Dialect.Row
row = |columns, values| List.map2(columns, values, |c, v| { name: c.name, cell: cell(c.oid, v) })

cell : U32, PgWire.Value -> Dialect.Cell
cell = |oid, v| match v {
	Null => Null
	Text(t) =>
		match oid {
			20 | 21 | 23 | 26 =>
				match I64.from_str(t) {
					Ok(n) => Int(n)
					Err(_) => Text(t)
				}
			700 | 701 =>
				match F64.from_str(t) {
					Ok(f) => Real(f)
					Err(_) => Text(t)
				}
			16 => Bool(t == "t")
			17 => Bytes(unhex(t.drop_prefix("\\x")))
			_ => Text(t)
		}
}

unhex : Str -> List(U8)
unhex = |t| {
	digit = |c|
		if c >= '0' and c <= '9' {
			c - '0'
		} else if c >= 'a' and c <= 'f' {
			c - 'a' + 10
		} else if c >= 'A' and c <= 'F' {
			c - 'A' + 10
		} else {
			0
		}
	t.to_utf8().chunks_of(2).map(|pair| digit(pair.get(0) ?? '0') * 16 + digit(pair.get(1) ?? '0'))
}

# Rows changed: the last word of an INSERT, UPDATE, DELETE or MERGE tag.
affected : Str -> U64
affected = |tag| {
	words = tag.split_on(" ")
	match words.first() {
		Ok("INSERT") | Ok("UPDATE") | Ok("DELETE") | Ok("MERGE") => U64.from_str(words.last() ?? "0") ?? 0
		_ => 0
	}
}

expect affected("INSERT 0 3") == 3
expect affected("UPDATE 2") == 2
expect affected("SELECT 5") == 0
expect unhex("\\x00ff10".drop_prefix("\\x")) == [0, 255, 16]
expect cell(20, Text("-7")) == Int(-7)
expect cell(17, Text("\\x6869")) == Bytes([104, 105])
expect param(Bytes([104, 105])) == Text("\\x6869")
expect param(Bool(Bool.True)) == Text("t")
expect PgSession.failure(Server({ code: "23505", message: "duplicate key value violates unique constraint \"k\"", detail: "", constraint: "k" })) == Server({ code: "23505", message: "duplicate key value violates unique constraint \"k\"" })
expect PgSession.failure(Server({ code: "23505", message: "doppelter Schlüsselwert verletzt Unique-Constraint »k«", detail: "", constraint: "k" })) == Server({ code: "23505", message: "doppelter Schlüsselwert verletzt Unique-Constraint »k« (constraint \"k\")" })
expect PgSession.failure(Server({ code: "57014", message: "canceling statement due to statement timeout", detail: "", constraint: "" })) == Timeout("canceling statement due to statement timeout (SQLSTATE 57014)")
expect PgSession.nonce_of([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]) == "000102030405060708090a0b"
