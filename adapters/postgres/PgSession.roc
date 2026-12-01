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

	## The connection of one started session, with the busy guard.
	connection : PgWire.Transport -> Dialect.Connection
	connection = |stream| {
		execute!: |request| {
			# The busy guard: refuse when this session is inside a transaction.
			match PgWire.status!(stream) {
				Ok(Idle) => PgSession.run!(stream, request)
				Ok(_) => Err(InTransaction)
				Err(e) => Err(PgSession.failure(e))
			}
		},
		begin!: |text| {
			_ = PgSession.run!(stream, { sql: text, params: [], columns: [], returns_rows: Bool.False })?
			Ok({ execute!: |request| PgSession.run!(stream, request) })
		},
		release!: |{}| PgWire.terminate!(stream),
	}

	## Runs a request on a session and maps the reply (no busy guard).
	run! : PgWire.Transport, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
	run! = |stream, request| {
		reply = PgWire.execute!(stream, request.sql, request.params.map(param)).map_err(PgSession.failure)?
		Ok({
			rows: reply.rows.map(|r| row(reply.columns, r)),
			affected: affected(reply.tag),
			tag: reply.tag,
		})
	}

	## A driver error from a protocol error. 57014 (`query_canceled`: a
	## statement timeout or a cancel request) is `Timeout`; the session is
	## usable after it. A server error keeps every field of the ErrorResponse
	## that `Dialect.ServerFailure` has ("" when the server left it out;
	## `position` 0), the server's message unchanged.
	failure : PgWire.Error -> Dialect.DriverError
	failure = |e| match e {
		Server(s) if s.code == "57014" => Timeout("${s.message} (SQLSTATE 57014)")
		Server(s) =>
			Server({
				code: s.code,
				message: s.message,
				detail: s.detail,
				hint: s.hint,
				position: U64.from_str(s.position) ?? 0,
				context: s.context,
				schema: s.schema,
				table: s.table,
				column: s.column,
				data_type: s.data_type,
				constraint: s.constraint,
			})
		Io(why) => Connection(why)
		Protocol(why) => Protocol(why)
		Auth(why) => Connection("authentication failed: ${why}")
	}

	## 24 hex digits of 12 bytes from a source of randomness: a SCRAM nonce.
	nonce_of : List(U8) -> Str
	nonce_of = |bytes| Md5.to_hex(bytes.take_first(12))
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
# A server error with only a code and a message, as PgWire gives it.
wire : Str, Str -> PgWire.ServerError
wire = |code, message| { code, message, detail: "", constraint: "", severity: "ERROR", hint: "", position: "", context: "", schema: "", table: "", column: "", data_type: "" }

# Every field reaches the driver error.
expect {
	s = { ..wire("23503", "insert or update on table \"books\" violates foreign key constraint \"books_author_fkey\""), detail: "Key (author)=(5) is not present in table \"authors\".", constraint: "books_author_fkey", hint: "h", position: "17", context: "c", schema: "public", table: "books", column: "author", data_type: "int8" }
	PgSession.failure(Server(s))
		== Server({
			code: "23503",
			message: "insert or update on table \"books\" violates foreign key constraint \"books_author_fkey\"",
			detail: "Key (author)=(5) is not present in table \"authors\".",
			hint: "h",
			position: 17,
			context: "c",
			schema: "public",
			table: "books",
			column: "author",
			data_type: "int8",
			constraint: "books_author_fkey",
		})
}
# A server language that quotes with `»«`: the message stays as the server wrote it, the name is in its field.
expect {
	german = "doppelter Schlüsselwert verletzt Unique-Constraint »k«"
	match PgSession.failure(Server({ ..wire("23505", german), constraint: "k" })) {
		Server(f) => f.message == german and f.?constraint == Ok("k") and f.?position == Ok(0)
		_ => Bool.False
	}
}
expect PgSession.failure(Server(wire("57014", "canceling statement due to statement timeout"))) == Timeout("canceling statement due to statement timeout (SQLSTATE 57014)")
expect PgSession.nonce_of([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]) == "000102030405060708090a0b"
