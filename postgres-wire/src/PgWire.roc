import Md5
import Scram

## PostgreSQL's frontend/backend protocol, version 3.0, over a byte stream
## that the caller gives. Text format for every parameter and result.
##
## | Step | Messages |
## | --- | --- |
## | `startup!` | StartupMessage; cleartext, `md5` or SCRAM-SHA-256 authentication; until ReadyForQuery |
## | `startup_with_key!` | As `startup!`, and also returns the BackendKeyData that a cancel request needs |
## | `execute!` | Parse, Bind, Describe, Execute, Sync (the extended protocol, unnamed statement and portal); until ReadyForQuery |
## | `simple!` | Query (the simple protocol, several statements in one text); until ReadyForQuery |
## | `pipeline!` | Parse, Bind, Describe, Execute for each of several statements, then one Sync, in one write; until ReadyForQuery |
## | `prepare!` | Close (statement), Parse of a named statement, Sync; until ReadyForQuery |
## | `execute_prepared!` | Bind (of a named statement), Describe, Execute, Sync; until ReadyForQuery |
## | `prepare_execute!` | Close, Parse, Bind, Describe, Execute, Sync of a named statement in one write; until ReadyForQuery |
## | `status!` | Sync alone: the session's transaction status, from ReadyForQuery |
## | `terminate!` | Terminate |
## | `cancel!` | CancelRequest, on a second stream to the same server |
##
## `send_execute!` and `receive!` are the two halves of `execute!`, so that a
## caller can leave a statement waiting on one session and use another.
PgWire :: [].{

	## Reads exactly the given number of bytes, or fails; writes all bytes, or fails.
	Transport : { read! : U64 => Try(List(U8), Str), write! : List(U8) => Try({}, Str) }

	## A parameter or a result cell, in text format.
	Value : [Null, Text(Str)]

	## The transaction status of ReadyForQuery: `I`, `T` or `E`.
	Status : [Idle, InTransaction, Failed]

	## An ErrorResponse's fields, each "" when the server did not send it:
	## SQLSTATE (`C`), message (`M`), detail (`D`), constraint (`n`), severity
	## (`V`, not translated: `ERROR`, `FATAL`), hint (`H`), position (`P`, the
	## 1-based character in the statement's text, as text), context (`W`),
	## schema (`s`), table (`t`), column (`c`), data type (`d`).
	ServerError : {
		code : Str,
		message : Str,
		detail : Str,
		constraint : Str,
		severity : Str,
		hint : Str,
		position : Str,
		context : Str,
		schema : Str,
		table : Str,
		column : Str,
		data_type : Str,
	}

	Error : [Server(PgWire.ServerError), Io(Str), Protocol(Str), Auth(Str)]

	Column : { name : Str, oid : U32 }

	## One statement's result. `status` is the status after it.
	Reply : { columns : List(PgWire.Column), rows : List(List(PgWire.Value)), tag : Str, status : PgWire.Status }

	## A password method the server may ask for.
	Method : [Scram, Md5, Cleartext]

	## The startup parameters. `password` is used only when the server asks.
	## `nonce` is the SCRAM client nonce: printable ASCII without `,`, from a
	## source of randomness of the platform. `allow` lists the password methods
	## the client answers; absent, only SCRAM-SHA-256 (03 R92). With no TLS, a
	## false server can ask for `md5` or cleartext to read the password.
	## `statement_timeout` (milliseconds) is sent as the session's
	## `statement_timeout`: the server cancels a statement that runs longer,
	## with SQLSTATE 57014, and the session stays usable. Absent or 0, the
	## server's own setting holds. `settings` are more run-time parameters,
	## sent after the fixed ones in their order (`("application_name", "app")`,
	## `("search_path", "app, public")`); the names that `PgWire` sets itself
	## (`user`, `database`, `client_encoding`, `DateStyle`,
	## `statement_timeout`) and `replication` are refused with `Protocol`.
	## `require_password` refuses a server that lets the login in with no
	## password (`trust`), with `Auth`.
	Login : { user : Str, database : Str, password : Str, nonce : Str, allow ?: List(PgWire.Method), statement_timeout ?: U64, settings ?: List((Str, Str)), require_password ?: Bool }

	## The BackendKeyData of a session: the process id and the secret key
	## that a cancel request names. Zero when the server sent none.
	Key : { process : U32, secret : U32 }

	## A started session: its transaction status and its key.
	Started : { status : PgWire.Status, key : PgWire.Key }

	## Opens the session: startup, authentication, until the first ReadyForQuery.
	## `client_encoding` is UTF8 and `DateStyle` is ISO. A byte 0 in a name or
	## value of the login is `Protocol`, before any byte is sent.
	startup! : PgWire.Transport, PgWire.Login => Try(PgWire.Status, PgWire.Error)
	startup! = |stream, login| PgWire.startup_with_key!(stream, login).map_ok(|s| s.status)

	## As `startup!`, and also returns the session's BackendKeyData, which
	## `cancel!` needs.
	startup_with_key! : PgWire.Transport, PgWire.Login => Try(PgWire.Started, PgWire.Error)
	startup_with_key! = |stream, login| {
		allow = login.?allow ?? [Scram]
		require_password = login.?require_password ?? Bool.False
		send!(stream, PgWire.startup_of(login)?)?
		# True once the server asked for a password in any form.
		var $asked = Bool.False
		var $scram = Err(NotStarted)
		var $key = { process: 0, secret: 0 }
		var $budget = 1000
		while $budget > 0 {
			$budget = $budget - 1
			(kind, body) = read_message!(stream)?
			match PgWire.decode(kind, body)? {
				AuthOk => PgWire.trusted(require_password, $asked)?
				AuthCleartext => {
					$asked = Bool.True
					allowed(allow, Cleartext, "cleartext password")?
					send!(stream, PgWire.password_message(login.password))?
				}
				AuthMd5(salt) => {
					$asked = Bool.True
					allowed(allow, Md5, "md5")?
					send!(stream, PgWire.password_message(Md5.password(login.user, login.password, salt)))?
				}
				AuthSasl(mechanisms) => {
					$asked = Bool.True
					allowed(allow, Scram, "SCRAM-SHA-256")?
					if !mechanisms.contains("SCRAM-SHA-256") {
						return Err(Auth("the server offers no SASL mechanism this client has: ${Str.join_with(mechanisms, ", ")}"))
					}
					(first, client) = Scram.first("", login.password, login.nonce)
					send!(stream, PgWire.sasl_initial(first))?
					$scram = Ok(Client(client))
				}
				AuthSaslContinue(data) =>
					match $scram {
						Ok(Client(client)) => {
							f = Scram.final(client, Str.from_utf8_lossy(data))?
							send!(stream, PgWire.message('p', f.message.to_utf8()))?
							$scram = Ok(Signature(f.server_signature))
						}
						_ => return Err(Protocol("SASLContinue before SASL"))
					}
				AuthSaslFinal(data) =>
					match $scram {
						Ok(Signature(sig)) => Scram.verify(Str.from_utf8_lossy(data), sig)?
						_ => return Err(Protocol("SASLFinal before SASLContinue"))
					}
				AuthOther(code) => return Err(Auth("the server asks for authentication method ${code.to_str()}, which this client does not support"))
				Failure(e) => {
					scram = match $scram {
						Ok(_) => Bool.True
						Err(_) => Bool.False
					}
					return Err(Server(sasl_hint(e, scram, login.password)))
				}
				BackendKey(key) => {
					$key = key
				}
				Ready(status) => return Ok({ status, key: $key })
				_ => {}
			}
		}
		Err(Protocol("no ReadyForQuery after 1000 startup messages"))
	}

	## Runs one statement with the extended protocol and waits for its result.
	execute! : PgWire.Transport, Str, List(PgWire.Value) => Try(PgWire.Reply, PgWire.Error)
	execute! = |stream, sql, params| {
		PgWire.send_execute!(stream, sql, params)?
		PgWire.receive!(stream)
	}

	## Sends one statement (Parse, Bind, Describe, Execute, Sync) and does not
	## wait. A byte 0 in the text is `Protocol`, and nothing is sent.
	send_execute! : PgWire.Transport, Str, List(PgWire.Value) => Try({}, PgWire.Error)
	send_execute! = |stream, sql, params| {
		PgWire.nul_free("statement text", sql)?
		send!(stream, PgWire.extended(sql, params))
	}

	## Reads the messages of one statement until ReadyForQuery. A server
	## error is returned after its ReadyForQuery, so the session stays usable.
	receive! : PgWire.Transport => Try(PgWire.Reply, PgWire.Error)
	receive! = |stream| {
		var $columns = []
		var $rows = []
		var $tag = ""
		var $failure = Ok({})
		# A reply has at most one message per row plus a few; the loop ends at ReadyForQuery.
		while Bool.True {
			(kind, body) = read_message!(stream)?
			match PgWire.decode(kind, body)? {
				Columns(c) => {
					$columns = c
				}
				DataRow(r) => {
					$rows = $rows.append(r)
				}
				Complete(t) => {
					$tag = t
				}
				Failure(e) => {
					$failure = Err(e)
				}
				Ready(status) =>
					return match $failure {
						Ok({}) => Ok({ columns: $columns, rows: $rows, tag: $tag, status })
						Err(e) => Err(Server(e))
					}
				_ => {}
			}
		}
	}

	## Runs a text of one or more statements with the simple protocol. The
	## result is the last statement's; the first error stops the text. A byte
	## 0 in the text is `Protocol`, and nothing is sent.
	simple! : PgWire.Transport, Str => Try(PgWire.Reply, PgWire.Error)
	simple! = |stream, text| {
		PgWire.nul_free("statement text", text)?
		send!(stream, PgWire.message('Q', cstr(text)))?
		PgWire.receive!(stream)
	}

	## Runs several statements in one write: Parse, Bind, Describe, Execute for
	## each, then one Sync, so one round trip. Outside a transaction block they
	## are one implicit transaction: all are kept, or none. The first error
	## ends the run (the server skips the rest until the Sync); `index` names
	## its statement, from 0. Each reply's `status` is the status after the
	## Sync. No statement: nothing is sent.
	pipeline! : PgWire.Transport, List({ sql : Str, params : List(PgWire.Value) }) => Try(List(PgWire.Reply), { index : U64, error : PgWire.Error })
	pipeline! = |stream, statements| {
		if statements.is_empty() {
			return Ok([])
		}
		for x in statements {
			PgWire.nul_free("statement text", x.sql).map_err(|e| { index: 0, error: e })?
		}
		send!(stream, PgWire.flight(statements)).map_err(|e| { index: 0, error: e })?
		PgWire.receive_flight!(stream)
	}

	## The messages of `pipeline!`: per statement Parse, Bind, Describe
	## (portal), Execute, as `extended` writes them, then one Sync.
	flight : List({ sql : Str, params : List(PgWire.Value) }) -> List(U8)
	flight = |statements| statements.fold([], |acc, x| acc.concat(unsynced(x.sql, x.params))).concat(PgWire.message('S', []))

	## Reads the replies of a flight until ReadyForQuery: one reply per
	## CommandComplete or EmptyQueryResponse. An ErrorResponse names the
	## statement it ends; the server skips the rest of the flight.
	receive_flight! : PgWire.Transport => Try(List(PgWire.Reply), { index : U64, error : PgWire.Error })
	receive_flight! = |stream| {
		var $done = []
		var $columns = []
		var $rows = []
		var $failure = Ok({})
		while Bool.True {
			(kind, body) = read_message!(stream).map_err(|e| { index: $done.len(), error: e })?
			if kind == 'I' {
				# EmptyQueryResponse: a statement of no text ends here.
				$done = $done.append({ columns: [], rows: [], tag: "", status: Idle })
				$columns = []
				$rows = []
			} else if kind == 'n' {
				$columns = []
			} else {
				match PgWire.decode(kind, body).map_err(|e| { index: $done.len(), error: e })? {
					Columns(c) => {
						$columns = c
					}
					DataRow(r) => {
						$rows = $rows.append(r)
					}
					Complete(t) => {
						$done = $done.append({ columns: $columns, rows: $rows, tag: t, status: Idle })
						$columns = []
						$rows = []
					}
					Failure(e) => {
						$failure = Err({ index: $done.len(), error: Server(e) })
					}
					Ready(status) =>
						return match $failure {
							Ok({}) => Ok($done.map(|r| { ..r, status }))
							Err(f) => Err(f)
						}
					_ => {}
				}
			}
		}
	}

	## Prepares `sql` on the session under the name `name` (Close of the
	## statement `name`, Parse, Sync, in one write): from then on
	## `execute_prepared!` runs it with no parse. The name lasts until the
	## session ends (or `DEALLOCATE`). A statement that the session has under
	## the name already is replaced: the server does not refuse a Close of a
	## name it does not have, and PgBouncer closes a client that parses a name
	## twice. A 42P05 ("already exists") is success too. A byte 0 in the name
	## or the text is `Protocol`, and nothing is sent.
	prepare! : PgWire.Transport, Str, Str => Try({}, PgWire.Error)
	prepare! = |stream, name, sql| {
		PgWire.nul_free("statement name", name)?
		PgWire.nul_free("statement text", sql)?
		send!(stream, PgWire.prepared_message(name, sql))?
		match PgWire.receive!(stream) {
			Ok(_) => Ok({})
			Err(Server(e)) if e.code == "42P05" => Ok({})
			Err(e) => Err(e)
		}
	}

	## Runs the statement prepared under `name` with these values (Bind,
	## Describe, Execute, Sync) and waits for its result, as `execute!`. A name
	## that the session does not have is the server error 26000.
	execute_prepared! : PgWire.Transport, Str, List(PgWire.Value) => Try(PgWire.Reply, PgWire.Error)
	execute_prepared! = |stream, name, params| {
		PgWire.nul_free("statement name", name)?
		send!(stream, PgWire.bound(name, params).concat(PgWire.message('S', [])))?
		PgWire.receive!(stream)
	}

	## Prepares `sql` under `name` and runs it with these values, in one write
	## (Close, Parse, Bind, Describe, Execute, Sync), and waits for its result:
	## for a session that lost the name (26000). Behind PgBouncer in
	## transaction mode the write is one unit, so the statement runs on the
	## server connection that parsed it.
	prepare_execute! : PgWire.Transport, Str, Str, List(PgWire.Value) => Try(PgWire.Reply, PgWire.Error)
	prepare_execute! = |stream, name, sql, params| {
		PgWire.nul_free("statement name", name)?
		PgWire.nul_free("statement text", sql)?
		send!(stream, PgWire.prepared_run(name, sql, params))?
		PgWire.receive!(stream)
	}

	## The messages of `prepare_execute!`: `prepare!`'s without its Sync, then
	## `execute_prepared!`'s.
	prepared_run : Str, Str, List(PgWire.Value) -> List(U8)
	prepared_run = |name, sql, params| {
		prep = PgWire.prepared_message(name, sql)
		prep.take_first(prep.len() - 5).concat(PgWire.bound(name, params)).concat(PgWire.message('S', []))
	}

	## The messages of `prepare!`: Close (statement `name`), Parse, Sync.
	prepared_message : Str, Str -> List(U8)
	prepared_message = |name, sql| PgWire.message('C', ['S'].concat(cstr(name))).concat(PgWire.parse_named(name, sql)).concat(PgWire.message('S', []))

	## Parse of a named statement, with no parameter types (the server infers them).
	parse_named : Str, Str -> List(U8)
	parse_named = |name, sql| PgWire.message('P', cstr(name).concat(cstr(sql)).concat(be16(0)))

	## Bind of the unnamed portal to the statement `name`, Describe (portal) and
	## Execute (no row limit), with no Sync: `extended` without its Parse and Sync.
	bound : Str, List(PgWire.Value) -> List(U8)
	bound = |name, params| {
		values = params.fold(
			[],
			|acc, p| match p {
				Null => acc.concat(be32(0xFFFFFFFF))
				Text(t) => {
					bytes = t.to_utf8()
					acc.concat(be32(bytes.len().to_u32_wrap())).concat(bytes)
				}
			},
		)
		bind = PgWire.message('B', cstr("").concat(cstr(name)).concat(be16(0)).concat(be16(params.len().to_u16_wrap())).concat(values).concat(be16(0)))
		describe = PgWire.message('D', ['P'].concat(cstr("")))
		execute = PgWire.message('E', cstr("").concat(be32(0)))
		bind.concat(describe).concat(execute)
	}

	## The session's transaction status: a Sync alone, answered by ReadyForQuery.
	status! : PgWire.Transport => Try(PgWire.Status, PgWire.Error)
	status! = |stream| {
		send!(stream, PgWire.message('S', []))?
		PgWire.receive!(stream).map_ok(|r| r.status)
	}

	## Ends the session.
	terminate! : PgWire.Transport => {}
	terminate! = |stream| {
		_ = (stream.write!)(PgWire.message('X', []))
		{}
	}

	## Asks the server to cancel the statement that the session with this key
	## runs. `stream` is a new connection to the same server, used for this
	## request only: the server reads it, answers nothing and closes it. The
	## session's own stream then gets the statement's end, an ErrorResponse
	## with SQLSTATE 57014 (or its result, when it ended first), and
	## ReadyForQuery. A request for a session that is idle does nothing.
	cancel! : PgWire.Transport, PgWire.Key => Try({}, PgWire.Error)
	cancel! = |stream, key| send!(stream, PgWire.cancel_request(key))

	## CancelRequest: length 16, the code 80877102, the process id, the secret key.
	cancel_request : PgWire.Key -> List(U8)
	cancel_request = |key| be32(16).concat(be32(80877102)).concat(be32(key.process)).concat(be32(key.secret))

	## A frontend message: its type byte, its length, its body.
	message : U8, List(U8) -> List(U8)
	message = |kind, body| [kind].concat(be32((body.len() + 4).to_u32_wrap())).concat(body)

	startup_message : Str, Str -> List(U8)
	startup_message = |user, database| startup_body(user, database, [])

	password_message : Str -> List(U8)
	password_message = |text| PgWire.message('p', cstr(text))

	sasl_initial : Str -> List(U8)
	sasl_initial = |first| {
		data = first.to_utf8()
		PgWire.message('p', cstr("SCRAM-SHA-256").concat(be32(data.len().to_u32_wrap())).concat(data))
	}

	## Parse, Bind, Describe (portal), Execute (no row limit), Sync, in one write.
	extended : Str, List(PgWire.Value) -> List(U8)
	extended = |sql, params| {
		values = params.fold(
			[],
			|acc, p| match p {
				Null => acc.concat(be32(0xFFFFFFFF))
				Text(t) => {
					bytes = t.to_utf8()
					acc.concat(be32(bytes.len().to_u32_wrap())).concat(bytes)
				}
			},
		)
		parse = PgWire.message('P', cstr("").concat(cstr(sql)).concat(be16(0)))
		bind = PgWire.message('B', cstr("").concat(cstr("")).concat(be16(0)).concat(be16(params.len().to_u16_wrap())).concat(values).concat(be16(0)))
		describe = PgWire.message('D', ['P'].concat(cstr("")))
		execute = PgWire.message('E', cstr("").concat(be32(0)))
		parse.concat(bind).concat(describe).concat(execute).concat(PgWire.message('S', []))
	}

	## `Protocol("the <what> contains the byte 0")` when `text` has the byte 0,
	## which would end the string early in a message (a shorter statement, or
	## a startup parameter of the text's choosing).
	nul_free : Str, Str -> Try({}, PgWire.Error)
	nul_free = |what, text| if (text.to_utf8().contains(0)) Err(Protocol("the ${what} contains the byte 0")) else Ok({})

	## The StartupMessage of a login: `user`, `database`, `client_encoding`,
	## `DateStyle`, `statement_timeout` when given, then `settings` in order.
	## `Protocol` for a byte 0, an empty name, or a name that `PgWire` sets.
	startup_of : PgWire.Login -> Try(List(U8), PgWire.Error)
	startup_of = |login| {
		PgWire.nul_free("user", login.user)?
		PgWire.nul_free("database", login.database)?
		PgWire.nul_free("password", login.password)?
		timeout = login.?statement_timeout ?? 0
		extra = if (timeout > 0) [("statement_timeout", timeout.to_str())] else []
		settings = login.?settings ?? []
		for (name, value) in settings {
			PgWire.nul_free("name of a startup parameter", name)?
			PgWire.nul_free("value of the startup parameter \"${name}\"", value)?
			if name.is_empty() {
				return Err(Protocol("a startup parameter has an empty name"))
			}
			lower = name.with_ascii_lowercased()
			if ["user", "database", "client_encoding", "datestyle", "statement_timeout"].contains(lower) {
				return Err(Protocol("the startup parameter \"${name}\" is set by PgWire itself (`statement_timeout` with its field)"))
			}
			if lower == "replication" {
				return Err(Protocol("the startup parameter \"replication\" starts the replication protocol, which PgWire does not speak"))
			}
		}
		Ok(startup_body(login.user, login.database, extra.concat(settings)))
	}

	## The answer to AuthenticationOk: with `require_password`, a server that
	## asked for no password (`trust`) is refused.
	trusted : Bool, Bool -> Try({}, PgWire.Error)
	trusted = |require_password, asked|
		if require_password and !asked {
			Err(Auth("the server let this login in with no password (trust), and the login requires one (`require_password`)"))
		} else {
			Ok({})
		}

	## One backend message, by its type byte.
	decode : U8,
	List(U8) -> Try(
		[
			AuthOk,
			AuthCleartext,
			AuthMd5(List(U8)),
			AuthSasl(List(Str)),
			AuthSaslContinue(List(U8)),
			AuthSaslFinal(List(U8)),
			AuthOther(U32),
			BackendKey(PgWire.Key),
			Columns(List(PgWire.Column)),
			DataRow(List(PgWire.Value)),
			Complete(Str),
			Failure(PgWire.ServerError),
			Ready(PgWire.Status),
			Ignored,
		],
		PgWire.Error,
	)
	decode = |kind, body|
		match kind {
			'R' =>
				match u32_at(body, 0) {
					Ok(0) => Ok(AuthOk)
					Ok(3) => Ok(AuthCleartext)
					Ok(5) => Ok(AuthMd5(body.sublist({ start: 4, len: 4 })))
					Ok(10) => Ok(AuthSasl(cstrings(body.drop_first(4))))
					Ok(11) => Ok(AuthSaslContinue(body.drop_first(4)))
					Ok(12) => Ok(AuthSaslFinal(body.drop_first(4)))
					Ok(code) => Ok(AuthOther(code))
					Err(_) => Err(Protocol("a short Authentication message"))
				}
			'T' => row_description(body).map_ok(|c| Columns(c))
			'D' => data_row(body).map_ok(|r| DataRow(r))
			'C' => Ok(Complete(Str.from_utf8_lossy(body.take_first(body.len() - 1))))
			'E' => Ok(Failure(server_error(body)))
			'K' =>
				match (u32_at(body, 0), u32_at(body, 4)) {
					(Ok(process), Ok(secret)) => Ok(BackendKey({ process, secret }))
					_ => Err(Protocol("a short BackendKeyData"))
				}
			'Z' =>
				match body.first() {
					Ok('I') => Ok(Ready(Idle))
					Ok('T') => Ok(Ready(InTransaction))
					Ok('E') => Ok(Ready(Failed))
					_ => Err(Protocol("a ReadyForQuery with an unknown status"))
				}
			# ParameterStatus, NoticeResponse, ParseComplete, BindComplete,
			# CloseComplete, NoData, EmptyQueryResponse, ParameterDescription,
			# NotificationResponse, PortalSuspended.
			'S' | 'N' | '1' | '2' | '3' | 'n' | 'I' | 't' | 'A' | 's' => Ok(Ignored)
			_ => Err(Protocol("an unexpected backend message `${Str.from_utf8_lossy([kind])}`"))
		}
}

# Parse, Bind, Describe, Execute of one statement: `extended` without its Sync.
unsynced : Str, List(PgWire.Value) -> List(U8)
unsynced = |sql, params| {
	bytes = PgWire.extended(sql, params)
	bytes.take_first(bytes.len() - 5)
}

# A flight of two statements: P B D E twice, then one Sync.
expect {
	bytes = PgWire.flight([{ sql: "SELECT 1", params: [] }, { sql: "SELECT $1", params: [Text("a")] }])
	one = unsynced("SELECT 1", [])
	two = unsynced("SELECT $1", [Text("a")])
	kinds = |b| {
		var $at = 0
		var $out = []
		while $at < b.len() {
			$out = $out.append(b.get($at) ?? 0)
			$at = $at + 1 + (u32_at(b, $at + 1) ?? 0).to_u64()
		}
		$out
	}
	bytes == one.concat(two).concat(['S', 0, 0, 0, 4]) and kinds(bytes) == ['P', 'B', 'D', 'E', 'P', 'B', 'D', 'E', 'S']
}

# A named statement's messages are the unnamed ones with the name: Parse
# names the statement, Bind names it as its source.
expect {
	params = [Text("a"), Null]
	PgWire.extended("SELECT $1, $2", params) == PgWire.parse_named("", "SELECT $1, $2").concat(PgWire.bound("", params)).concat(['S', 0, 0, 0, 4])
}

# Parse of a named statement: the name, the text, no parameter types.
expect PgWire.parse_named("r1", "SELECT 1") == ['P', 0, 0, 0, 18, 'r', '1', 0].concat("SELECT 1".to_utf8()).concat([0, 0, 0])

# prepare!: Close of the statement "r1", its Parse, one Sync.
expect PgWire.prepared_message("r1", "SELECT 1") == ['C', 0, 0, 0, 8, 'S', 'r', '1', 0].concat(PgWire.parse_named("r1", "SELECT 1")).concat(['S', 0, 0, 0, 4])

# prepare_execute!: Close, Parse, Bind, Describe, Execute, one Sync.
expect {
	bytes = PgWire.prepared_run("r1", "SELECT $1", [Text("x")])
	kinds = |b| {
		var $at = 0
		var $out = []
		while $at < b.len() {
			$out = $out.append(b.get($at) ?? 0)
			$at = $at + 1 + (u32_at(b, $at + 1) ?? 0).to_u64()
		}
		$out
	}
	kinds(bytes) == ['C', 'P', 'B', 'D', 'E', 'S'] and bytes.drop_first(9).take_first(20) == PgWire.parse_named("r1", "SELECT $1")
}

# Bind of the statement "r1" with one value: portal "", source "r1", no
# format codes, one value, no result format codes; then Describe and Execute.
expect {
	bytes = PgWire.bound("r1", [Text("x")])
	bytes.take_first(21) == ['B', 0, 0, 0, 19, 0, 'r', '1', 0, 0, 0, 0, 1, 0, 0, 0, 1, 'x', 0, 0, 'D']
}

# The StartupMessage, with the session parameters after the fixed ones.
startup_body : Str, Str, List((Str, Str)) -> List(U8)
startup_body = |user, database, extra| {
	fixed = [("user", user), ("database", database), ("client_encoding", "UTF8"), ("DateStyle", "ISO")]
	body = fixed.concat(extra).fold(be32(196608), |acc, (name, value)| acc.concat(cstr(name)).concat(cstr(value))).append(0)
	be32((body.len() + 4).to_u32_wrap()).concat(body)
}

send! : PgWire.Transport, List(U8) => Try({}, PgWire.Error)
send! = |stream, bytes| (stream.write!)(bytes).map_err(|e| Io(e))

# The largest message this client accepts: 1 GiB, PostgreSQL's own limit for a field.
max_message : U64
max_message = 1_073_741_824

read_message! : PgWire.Transport => Try((U8, List(U8)), PgWire.Error)
read_message! = |stream| {
	head = (stream.read!)(5).map_err(|e| Io(e))?
	kind = head.first() ?? 0
	size = (u32_at(head, 1) ?? 0).to_u64()
	if size < 4 or size - 4 > max_message {
		return Err(Protocol("a message of length ${size.to_str()}"))
	}
	body = if (size == 4) [] else (stream.read!)(size - 4).map_err(|e| Io(e))?
	Ok((kind, body))
}

cstr : Str -> List(U8)
cstr = |s| s.to_utf8().append(0)

be16 : U16 -> List(U8)
be16 = |n| [n.shr_zf_wrap(8).to_u8_wrap(), n.to_u8_wrap()]

be32 : U32 -> List(U8)
be32 = |n| [n.shr_zf_wrap(24).to_u8_wrap(), n.shr_zf_wrap(16).to_u8_wrap(), n.shr_zf_wrap(8).to_u8_wrap(), n.to_u8_wrap()]

u16_at : List(U8), U64 -> Try(U16, [OutOfBounds])
u16_at = |bytes, at| {
	hi = bytes.get(at)?
	lo = bytes.get(at + 1)?
	Ok(hi.to_u16().shl_wrap(8).bitwise_or(lo.to_u16()))
}

u32_at : List(U8), U64 -> Try(U32, [OutOfBounds])
u32_at = |bytes, at| {
	hi = u16_at(bytes, at)?
	lo = u16_at(bytes, at + 2)?
	Ok(hi.to_u32().shl_wrap(16).bitwise_or(lo.to_u32()))
}

# The zero-terminated strings of a body, until an empty one.
cstrings : List(U8) -> List(Str)
cstrings = |bytes| bytes.split_on(0).keep_if(|s| !s.is_empty()).map(Str.from_utf8_lossy)

# The string that starts at `at`, and the offset after its terminator.
cstr_at : List(U8), U64 -> Try((Str, U64), PgWire.Error)
cstr_at = |bytes, at| {
	rest = bytes.drop_first(at)
	match rest.find_first_index(|b| b == 0) {
		Ok(end) => Ok((Str.from_utf8_lossy(rest.take_first(end)), at + end + 1))
		Err(_) => Err(Protocol("a string with no terminator"))
	}
}

row_description : List(U8) -> Try(List(PgWire.Column), PgWire.Error)
row_description = |body| {
	n = u16_at(body, 0) ? |_| Protocol("a short RowDescription")
	var $at = 2
	var $out = []
	var $k = 0
	while $k < n {
		(name, after) = cstr_at(body, $at)?
		oid = u32_at(body, after + 6) ? |_| Protocol("a short RowDescription")
		$out = $out.append({ name, oid })
		$at = after + 18
		$k = $k + 1
	}
	Ok($out)
}

data_row : List(U8) -> Try(List(PgWire.Value), PgWire.Error)
data_row = |body| {
	n = u16_at(body, 0) ? |_| Protocol("a short DataRow")
	var $at = 2
	var $out = List.with_capacity(n.to_u64())
	var $k = 0
	while $k < n {
		size = u32_at(body, $at) ? |_| Protocol("a short DataRow")
		$at = $at + 4
		if size == 0xFFFFFFFF {
			$out = $out.append(Null)
		} else {
			len = size.to_u64()
			if $at + len > body.len() {
				return Err(Protocol("a DataRow value past the end of its message"))
			}
			bytes = body.sublist({ start: $at, len })
			text = Str.from_utf8(bytes) ? |_| Protocol("a result value is not UTF-8")
			$out = $out.append(Text(text))
			$at = $at + len
		}
		$k = $k + 1
	}
	Ok($out)
}

server_error : List(U8) -> PgWire.ServerError
server_error = |body| {
	fields = body.split_on(0).keep_if(|f| !f.is_empty())
	field = |code| match fields.find_first(|f| f.first() == Ok(code)) {
		Ok(f) => Str.from_utf8_lossy(f.drop_first(1))
		Err(_) => ""
	}
	{
		code: field('C'),
		message: field('M'),
		detail: field('D'),
		constraint: field('n'),
		severity: field('V'),
		hint: field('H'),
		position: field('P'),
		context: field('W'),
		schema: field('s'),
		table: field('t'),
		column: field('c'),
		data_type: field('d'),
	}
}

## A server error with only a code and a message (the other fields "").
server_error_of : Str, Str -> PgWire.ServerError
server_error_of = |code, message| { code, message, detail: "", constraint: "", severity: "", hint: "", position: "", context: "", schema: "", table: "", column: "", data_type: "" }

# A Sync is five bytes.
expect PgWire.message('S', []) == ['S', 0, 0, 0, 4]
expect be32(196608) == [0, 3, 0, 0]
expect PgWire.startup_message("u", "d").take_first(8) == [0, 0, 0, 62, 0, 3, 0, 0]
# A Bind with a NULL and a text value.
expect {
	bytes = PgWire.extended("SELECT $1, $2", [Null, Text("ab")])
	bind_at = 1 + 4 + 1 + 14 + 2
	bytes.get(bind_at) == Ok('B') and bytes.ends_with(['S', 0, 0, 0, 4])
}
expect PgWire.decode('Z', ['T']) == Ok(Ready(InTransaction))
expect PgWire.decode('K', [0, 0, 1, 2, 0xDE, 0xAD, 0xBE, 0xEF]) == Ok(BackendKey({ process: 258, secret: 0xDEADBEEF }))
expect PgWire.decode('K', [0, 0, 1]).is_err()
expect PgWire.cancel_request({ process: 258, secret: 0xDEADBEEF }) == [0, 0, 0, 16, 4, 210, 22, 46, 0, 0, 1, 2, 0xDE, 0xAD, 0xBE, 0xEF]
# A statement timeout is one more startup parameter, after the fixed ones.
expect startup_body("u", "d", [("statement_timeout", "1000")]).drop_first(61) == cstr("statement_timeout").concat(cstr("1000")).append(0)
expect PgWire.decode('R', [0, 0, 0, 5, 1, 2, 3, 4]) == Ok(AuthMd5([1, 2, 3, 4]))
expect PgWire.decode('R', [0, 0, 0, 10].concat(cstr("SCRAM-SHA-256")).append(0)) == Ok(AuthSasl(["SCRAM-SHA-256"]))
expect PgWire.decode('C', cstr("INSERT 0 3")) == Ok(Complete("INSERT 0 3"))
expect PgWire.decode('D', [0, 2, 255, 255, 255, 255, 0, 0, 0, 2, 'h', 'i']) == Ok(DataRow([Null, Text("hi")]))
expect PgWire.decode('D', [0, 1, 0, 0, 0, 9, 'h']).is_err()
expect {
	body = cstr("SERROR").concat(cstr("C23505")).concat(cstr("Mduplicate key")).concat(cstr("nusers_pkey")).append(0)
	PgWire.decode('E', body) == Ok(Failure({ ..server_error_of("23505", "duplicate key"), constraint: "users_pkey" }))
}
# Every field of an ErrorResponse that the record keeps; `F`, `L`, `R` are dropped.
expect {
	fields = ["SERROR", "VERROR", "C23503", "Minsert or update violates foreign key constraint \"books_author_fkey\"", "DKey (author)=(5) is not present in table \"authors\".", "Hcheck the key", "P17", "WSQL function \"f\"", "spublic", "tbooks", "cauthor", "dint8", "nbooks_author_fkey", "Fri_triggers.c", "L2619", "Rri_ReportViolation"]
	body = fields.fold([], |acc, f| acc.concat(cstr(f))).append(0)
	PgWire.decode('E', body)
		== Ok(
			Failure({
				code: "23503",
				message: "insert or update violates foreign key constraint \"books_author_fkey\"",
				detail: "Key (author)=(5) is not present in table \"authors\".",
				constraint: "books_author_fkey",
				severity: "ERROR",
				hint: "check the key",
				position: "17",
				context: "SQL function \"f\"",
				schema: "public",
				table: "books",
				column: "author",
				data_type: "int8",
			}),
		)
}
expect {
	field = |name, oid| cstr(name).concat([0, 0, 0, 0, 0, 0]).concat(be32(oid)).concat([0, 8, 255, 255, 255, 255, 0, 0])
	body = [0, 2].concat(field("id", 20)).concat(field("name", 25))
	PgWire.decode('T', body) == Ok(Columns([{ name: "id", oid: 20 }, { name: "name", oid: 25 }]))
}
expect PgWire.decode('?', []).is_err()

## Refuses a password method that the login does not allow (03 R92).
allowed : List(PgWire.Method), PgWire.Method, Str -> Try({}, PgWire.Error)
allowed = |allow, method, name| {
	known = allow.any(
		|m| match (m, method) {
			(Scram, Scram) | (Md5, Md5) | (Cleartext, Cleartext) => Bool.True
			_ => Bool.False
		},
	)
	if (known) Ok({}) else Err(Auth("the server asks for ${name} authentication, which this login does not allow (the option `allow`; the default is SCRAM-SHA-256 only)"))
}

## A failed SCRAM login with a password that is not ASCII: the client does not
## apply SASLprep, so say so (03 R85).
sasl_hint : PgWire.ServerError, Bool, Str -> PgWire.ServerError
sasl_hint = |e, scram, password|
	if scram and password.to_utf8().any(|b| b > 127) {
		{ ..e, message: "${e.message} (the password is not ASCII, and this client does not apply SASLprep: use an ASCII password, or text that SASLprep does not change)" }
	} else {
		e
	}

expect allowed([Scram], Md5, "md5").is_err()
expect allowed([Scram, Md5], Md5, "md5") == Ok({})
expect sasl_hint(server_error_of("28P01", "m"), Bool.True, "pässword").message.contains("SASLprep")
expect sasl_hint(server_error_of("28P01", "m"), Bool.True, "password").message == "m"

# Settings go after the fixed parameters and the statement timeout, in order.
expect {
	login : PgWire.Login
	login = { user: "u", database: "d", password: "", nonce: "", statement_timeout: 1000, settings: [("application_name", "app"), ("search_path", "a, b")] }
	tail = cstr("statement_timeout").concat(cstr("1000")).concat(cstr("application_name")).concat(cstr("app")).concat(cstr("search_path")).concat(cstr("a, b")).append(0)
	PgWire.startup_of(login).map_ok(|bytes| bytes.drop_first(61)) == Ok(tail)
}
expect PgWire.startup_of({ user: "u", database: "d", password: "", nonce: "" }) == Ok(PgWire.startup_message("u", "d"))
# A byte 0 would end the user early and start a parameter of the text's choosing.
expect PgWire.startup_of({ user: "a\u(0)options", database: "d", password: "", nonce: "" }) == Err(Protocol("the user contains the byte 0"))
expect PgWire.startup_of({ user: "u", database: "d", password: "", nonce: "", settings: [("search_path", "a\u(0)b")] }) == Err(Protocol("the value of the startup parameter \"search_path\" contains the byte 0"))
expect PgWire.startup_of({ user: "u", database: "d", password: "", nonce: "", settings: [("", "x")] }) == Err(Protocol("a startup parameter has an empty name"))
expect PgWire.startup_of({ user: "u", database: "d", password: "", nonce: "", settings: [("DateStyle", "SQL")] }).is_err()
expect PgWire.startup_of({ user: "u", database: "d", password: "", nonce: "", settings: [("replication", "true")] }).is_err()
expect PgWire.nul_free("statement text", "SELECT 1\u(0); DROP TABLE t") == Err(Protocol("the statement text contains the byte 0"))
expect PgWire.nul_free("statement text", "SELECT 'ü'") == Ok({})
# `require_password`: AuthenticationOk before any password request is refused.
expect PgWire.trusted(Bool.True, Bool.False).is_err()
expect PgWire.trusted(Bool.True, Bool.True) == Ok({})
expect PgWire.trusted(Bool.False, Bool.False) == Ok({})
