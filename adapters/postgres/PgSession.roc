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
## | Statements | The extended protocol, unnamed statement, text format; a statement of `conn.prepare!` by its name (Bind and Execute), prepared again once when the session lost it (26000) |
## | Parameters | `Bool` as `t`/`f`, `Bytes` as `\x` hex, the rest as text; type OID 0 (03 R88) |
## | Results | `int2`, `int4`, `int8`, `oid` as `Int`; `float4`, `float8` as `Real`; `bool`; `bytea` as `Bytes`; a one-dimensional array of `bool`, an integer, a float, `text`, `varchar`, `bpchar`, `numeric`, a date or time type, `uuid` or `jsonb` as `Text` of a JSON array (03 R300); the rest as `Text` |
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
	##
	## `application_name` names the session in `pg_stat_activity`. `settings` are
	## run-time parameters sent at login (`("search_path", "app, public")`,
	## `("lock_timeout", "5s")`): a name of letters, digits, `_` and `.`. The
	## names the driver sets itself are refused: `user`, `database`, `options`,
	## `replication`, `client_encoding`, `DateStyle`, `TimeZone`,
	## `statement_timeout` and `application_name` (use their options).
	## `require_password` refuses a server that lets the login in with no
	## password (`trust` in `pg_hba.conf`).
	Config : { host : Str, port : U16, user : Str, database : Str, password : Str, allow ?: List(PgWire.Method), statement_timeout ?: U64, application_name ?: Str, settings ?: List((Str, Str)), require_password ?: Bool }

	## Startup and login on a stream, with this SCRAM nonce. The session's
	## key is for a cancel request (`PgWire.cancel!`). A refused setting or a
	## byte 0 in the config is `Connection`, before any byte is sent.
	## `TimeZone` is `UTC` from the start, a parameter that PgBouncer keeps on
	## every server connection.
	start! : PgWire.Transport, PgSession.Config, Str => Try(PgWire.Key, Dialect.DriverError)
	start! = |stream, config, nonce| {
		settings = PgSession.settings_of(config)?
		login = {
			user: config.user,
			database: config.database,
			password: config.password,
			nonce,
			allow: config.?allow ?? [Scram],
			statement_timeout: config.?statement_timeout ?? 0,
			settings,
			require_password: config.?require_password ?? Bool.False,
		}
		started = PgWire.startup_with_key!(stream, login).map_err(PgSession.failure)?
		Ok(started.key)
	}

	## The startup parameters of a config after the fixed ones: `TimeZone`
	## `UTC`, `application_name` when given, then `settings`. A byte 0 in a
	## field, or a setting that the driver does not allow, is `Connection`.
	settings_of : PgSession.Config -> Try(List((Str, Str)), Dialect.DriverError)
	settings_of = |config| {
		for (field, text) in [("user", config.user), ("database", config.database), ("password", config.password)] {
			no_nul(field, text)?
		}
		name = config.?application_name ?? ""
		no_nul("application_name", name)?
		settings = config.?settings ?? []
		for (key, value) in settings {
			PgSession.setting_allowed(key, value).map_err(|why| Connection(why))?
		}
		named = if (name.is_empty()) [] else [("application_name", name)]
		Ok([("TimeZone", "UTC")].concat(named).concat(settings))
	}

	## `Err(why)` for a setting the driver does not send: a name that is not
	## letters, digits, `_` and `.`, a name the driver sets itself, or a byte 0.
	setting_allowed : Str, Str -> Try({}, Str)
	setting_allowed = |key, value| {
		bytes = key.to_utf8()
		if bytes.contains(0) {
			return Err("the name of a setting contains the byte 0")
		}
		if value.to_utf8().contains(0) {
			return Err("the value of the setting \"${key}\" contains the byte 0")
		}
		refuse = |why| Err("the setting \"${key}\" is not allowed: ${why}")
		if bytes.is_empty() or !bytes.all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '.') {
			return refuse("a name is letters, digits, `_` and `.`")
		}
		match key.with_ascii_lowercased() {
			"user" | "database" => refuse("the config has the field `${key}`")
			"options" => refuse("give each `-c name=value` item as a setting of its own")
			"replication" => refuse("it starts the replication protocol, which the driver does not speak")
			"client_encoding" | "datestyle" => refuse("the driver reads values in UTF8 and ISO dates, and sets it itself")
			"timezone" => refuse("the driver sets UTC, which the package's timestamps need")
			"statement_timeout" => refuse("use the option `statement_timeout`")
			"application_name" => refuse("use the option `application_name`")
			_ => Ok({})
		}
	}

	## A libpq connection URL, parsed (`PgCli.from_url`, `PgServer.from_url`):
	## "" and 0 for what it leaves out. `connect_timeout` is in milliseconds.
	Url : { host : Str, port : U16, user : Str, password : Str, database : Str, application_name : Str, settings : List((Str, Str)), statement_timeout : U64, connect_timeout : U64 }

	## Parses `postgresql://user:password@host:port/database?key=value&..`
	## (or `postgres://`), percent-decoded; `[::1]` for an IPv6 host. Port
	## 5432 and database = user when left out. Keys: `application_name`;
	## `options` (only `-c name=value` items: `statement_timeout` becomes its
	## field, the others `settings`); `connect_timeout` (whole seconds, 1 or
	## more); `sslmode` `disable`, `allow` or `prefer` (the driver has no
	## TLS). Anything else is `Err` with the reason: another key, a key
	## given twice, `sslmode` `require` and up, several hosts, no host (a Unix
	## socket), no user, a setting the driver does not allow.
	parse_url : Str -> Try(PgSession.Url, Str)
	parse_url = |text| {
		scheme_error = "the URL must start with postgresql:// or postgres://"
		parts = text.split_first("://") ? |_| scheme_error
		if parts.before != "postgresql" and parts.before != "postgres" {
			return Err(scheme_error)
		}
		(head, query) = cut(parts.after, "?")
		(authority, path) = cut(head, "/")
		(userinfo, hostport) = match authority.split_last("@") {
			Ok(p) => (p.before, p.after)
			Err(_) => ("", authority)
		}
		(user_text, password_text) = cut(userinfo, ":")
		user = percent_decoded(user_text)?
		password = percent_decoded(password_text)?
		if user.is_empty() {
			return Err("the URL names no user: write postgresql://user@host/database")
		}
		if hostport.contains(",") {
			return Err("the URL names several hosts: give one host")
		}
		(host_text, port_text) =
			if hostport.starts_with("[") {
				inner = hostport.drop_prefix("[").split_first("]") ? |_| "the host \"${hostport}\" has a `[` with no `]`"
				if !inner.after.is_empty() and !inner.after.starts_with(":") {
					return Err("the host \"${hostport}\" has text after its `]`")
				}
				(inner.before, inner.after.drop_prefix(":"))
			} else {
				cut(hostport, ":")
			}
		host = percent_decoded(host_text)?
		if host.is_empty() {
			return Err("the URL names no host (libpq would use a Unix socket, which the driver cannot open): give one, such as 127.0.0.1")
		}
		if host.starts_with("/") {
			return Err("the host \"${host}\" is a Unix socket, which the driver cannot open: give a TCP host")
		}
		port =
			if port_text.is_empty() {
				5432
			} else {
				match U16.from_str(port_text) {
					Ok(n) if n > 0 and port_text.to_utf8().all(|b| b >= '0' and b <= '9') => n
					_ => return Err("the port \"${port_text}\" is not a number from 1 to 65535")
				}
			}
		named = percent_decoded(path)?
		database = if (named.is_empty()) user else named
		var $application_name = ""
		var $settings = []
		var $statement_timeout = 0
		var $connect_timeout = 0
		var $seen = []
		for item in query.split_on("&") {
			if !item.is_empty() {
				(key_text, value_text) = cut(item, "=")
				key = percent_decoded(key_text)?
				value = percent_decoded(value_text)?
				if $seen.contains(key) {
					return Err("the key \"${key}\" is given twice")
				}
				$seen = $seen.append(key)
				match key {
					"application_name" => {
						$application_name = value
					}
					"options" => {
						(settings, timeout) = options_of(value)?
						$settings = settings
						$statement_timeout = timeout
					}
					"connect_timeout" =>
						match U64.from_str(value) {
							Ok(n) if n > 0 => {
								$connect_timeout = n * 1000
							}
							_ => return Err("connect_timeout=${value}: give whole seconds, 1 or more")
						}
					"sslmode" =>
						match value {
							"disable" | "allow" | "prefer" => {}
							"require" | "verify-ca" | "verify-full" => return Err("sslmode=${value}: the driver has no TLS; connect through a local TLS tunnel with sslmode=disable")
							_ => return Err("sslmode=${value}: not an sslmode")
						}
					_ => return Err("the key \"${key}\" is not supported: the URL takes application_name, options, connect_timeout and sslmode")
				}
			}
		}
		_ = PgSession.settings_of({ host, port, user, database, password, application_name: $application_name, settings: $settings }).map_err(
			|e| match e {
				Connection(why) => why
				other => Str.inspect(other)
			},
		)?
		Ok({ host, port, user, password, database, application_name: $application_name, settings: $settings, statement_timeout: $statement_timeout, connect_timeout: $connect_timeout })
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
		prepare!: |name, text| {
			idle!(stream)?
			PgWire.prepare!(stream, name, text).map_err(PgSession.failure)
		},
		execute_named!: |name, request| {
			idle!(stream)?
			PgSession.run_named!(stream, name, request)
		},
		preset: PgSession.preset,
	}

	## The connection inside a transaction that `begin!` opened: no busy guard.
	pinned : PgWire.Transport -> Dialect.Pinned
	pinned = |stream| {
		execute!: |request| PgSession.run!(stream, request),
		run_all!: |requests| PgSession.run_all!(stream, requests),
		script!: |text| PgSession.script!(stream, text),
		execute_named!: |name, request| PgSession.run_named!(stream, name, request),
	}

	## The statements of `Postgres`' `on_connect` that the login already did:
	## `TimeZone` is a startup parameter, which PgBouncer keeps on every server
	## connection, where a `SET` would reach one (03 R376).
	preset : List(Str)
	preset = ["SET TimeZone = 'UTC'"]

	## Runs a request through the statement prepared under `name` (no busy
	## guard). When the session does not have the name (26000: after
	## `DEALLOCATE` or `DISCARD ALL`, or behind a pool without prepared
	## statements), it prepares the request's text again and runs it once more,
	## in one write (`PgWire.prepare_execute!`): behind PgBouncer that is one
	## unit, so it runs on the server connection that parsed it (03 R375).
	run_named! : PgWire.Transport, Str, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
	run_named! = |stream, name, request| {
		params = request.params.map(param)
		match PgWire.execute_prepared!(stream, name, params) {
			Err(Server(e)) if e.code == "26000" => PgWire.prepare_execute!(stream, name, request.sql, params).map_err(PgSession.failure).map_ok(reply)
			other => other.map_err(PgSession.failure).map_ok(reply)
		}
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

# The text before and after the first `sep`; all of it and "" without one.
cut : Str, Str -> (Str, Str)
cut = |text, sep| match text.split_first(sep) {
	Ok(p) => (p.before, p.after)
	Err(_) => (text, "")
}

# `%XX` escapes to their bytes; the result must be UTF-8.
percent_decoded : Str -> Try(Str, Str)
percent_decoded = |text| {
	bytes = text.to_utf8()
	hex = |b|
		if b >= '0' and b <= '9' {
			Ok(b - '0')
		} else if b >= 'a' and b <= 'f' {
			Ok(b - 'a' + 10)
		} else if b >= 'A' and b <= 'F' {
			Ok(b - 'A' + 10)
		} else {
			Err(NotHex)
		}
	var $out = List.with_capacity(bytes.len())
	var $at = 0
	while $at < bytes.len() {
		b = bytes.get($at) ?? 0
		if b == '%' {
			digit = |at| match bytes.get(at) {
				Ok(c) => hex(c)
				Err(_) => Err(NotHex)
			}
			match (digit($at + 1), digit($at + 2)) {
				(Ok(h), Ok(l)) => {
					$out = $out.append(h * 16 + l)
					$at = $at + 3
				}
				_ => return Err("\"${text}\" has a `%` that is not followed by two hex digits")
			}
		} else {
			$out = $out.append(b)
			$at = $at + 1
		}
	}
	Str.from_utf8($out).map_err(|_| "\"${text}\" is not UTF-8 after its `%` escapes")
}

# The `-c name=value` items of libpq's `options`, split on spaces (`\` escapes
# the next character): the settings, and `statement_timeout` in ms (0 when absent).
options_of : Str -> Try((List((Str, Str)), U64), Str)
options_of = |text| {
	var $words = []
	var $word = []
	var $escaped = Bool.False
	for b in text.to_utf8() {
		if $escaped {
			$word = $word.append(b)
			$escaped = Bool.False
		} else if b == '\\' {
			$escaped = Bool.True
		} else if b == ' ' or b == '\t' {
			if !$word.is_empty() {
				$words = $words.append($word)
				$word = []
			}
		} else {
			$word = $word.append(b)
		}
	}
	if !$word.is_empty() {
		$words = $words.append($word)
	}
	var $items = []
	var $at = 0
	while $at < $words.len() {
		word = Str.from_utf8($words.get($at) ?? []) ?? ""
		if word == "-c" {
			$items = $items.append(Str.from_utf8($words.get($at + 1) ?? []) ?? "")
			$at = $at + 2
		} else if word.starts_with("-c") {
			$items = $items.append(word.drop_prefix("-c"))
			$at = $at + 1
		} else {
			return Err("options: only `-c name=value` items are accepted, not \"${word}\"")
		}
	}
	var $settings = []
	var $timeout = 0
	for item in $items {
		match item.split_first("=") {
			Ok(p) if !p.before.is_empty() =>
				if p.before == "statement_timeout" {
					$timeout = milliseconds(p.after) ? |_| "options: statement_timeout=${p.after} is not a whole number of ms, s, min, h or d"
				} else {
					$settings = $settings.append((p.before, p.after))
				}
			_ => return Err("options: \"${item}\" is not `name=value`")
		}
	}
	Ok(($settings, $timeout))
}

# PostgreSQL's time setting: a whole number, then a unit (ms when none).
milliseconds : Str -> Try(U64, [Invalid])
milliseconds = |text| {
	bytes = text.trim().to_utf8()
	digits = bytes.take_first(bytes.find_first_index(|b| b < '0' or b > '9') ?? bytes.len())
	n = U64.from_str(Str.from_utf8(digits) ?? "") ? |_| Invalid
	unit = (Str.from_utf8(bytes.drop_first(digits.len())) ?? "").trim()
	match unit {
		"" | "ms" => Ok(n)
		"s" => Ok(n * 1000)
		"min" => Ok(n * 60_000)
		"h" => Ok(n * 3_600_000)
		"d" => Ok(n * 86_400_000)
		_ => Err(Invalid)
	}
}

no_nul : Str, Str -> Try({}, Dialect.DriverError)
no_nul = |field, text| if (text.to_utf8().contains(0)) Err(Connection("the ${field} contains the byte 0")) else Ok({})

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
	columns: r.columns.map(|c| { name: c.name, type_name: type_name(c.oid) }),
}

## The name of a column's type from its OID (03 R302): the built-in types the
## package reads, their one-dimensional arrays as `<elem>[]`, else `oid:<n>`.
type_name : U32 -> Str
type_name = |oid| match oid {
	16 => "bool"
	17 => "bytea"
	19 => "name"
	20 => "int8"
	21 => "int2"
	23 => "int4"
	25 => "text"
	26 => "oid"
	114 => "json"
	700 => "float4"
	701 => "float8"
	1042 => "bpchar"
	1043 => "varchar"
	1082 => "date"
	1083 => "time"
	1114 => "timestamp"
	1184 => "timestamptz"
	1700 => "numeric"
	2950 => "uuid"
	3802 => "jsonb"
	1000 => "bool[]"
	1001 => "bytea[]"
	1005 => "int2[]"
	1007 => "int4[]"
	1009 => "text[]"
	1014 => "bpchar[]"
	1015 => "varchar[]"
	1016 => "int8[]"
	1021 => "float4[]"
	1022 => "float8[]"
	1115 => "timestamp[]"
	1182 => "date[]"
	1183 => "time[]"
	1185 => "timestamptz[]"
	1231 => "numeric[]"
	2951 => "uuid[]"
	199 => "json[]"
	3807 => "jsonb[]"
	_ => "oid:${oid.to_str()}"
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
			_ =>
				match array_element(oid) {
					Ok(kind) => Text(array_json(t, kind) ?? t)
					Err(_) => Text(t)
				}
		}
}

# ---------------------------------------------------------------------------
# Arrays (03 R300): a one-dimensional array of a known element type reaches
# `Decode` as the text of a JSON array, which its nested-list path reads into
# a `List`. Every loop moves forward or stops.

## How JSON writes the elements of an array type: numbers and booleans as
## themselves, the rest as strings of the element's text.
array_element : U32 -> Try([Number, Boolean, String], [NotArray])
array_element = |oid| match oid {
	# bool[]
	1000 => Ok(Boolean)
	# int2[], int4[], int8[], float4[], float8[]
	1005 | 1007 | 1016 | 1021 | 1022 => Ok(Number)
	# text[], varchar[], bpchar[], numeric[], date[], time[], timestamp[], timestamptz[], uuid[], jsonb[]
	1009 | 1015 | 1014 | 1231 | 1182 | 1183 | 1115 | 1185 | 2951 | 3807 => Ok(String)
	_ => Err(NotArray)
}

## The array text of PostgreSQL (`{1,NULL,"a b"}`) as the text of a JSON array
## (`[1,null,"a b"]`). `Err` for what has no JSON form here: a
## multi-dimensional array, an array with bounds (`[2:3]={..}`), a float `NaN`
## or `Infinity`; the cell then stays the server's text.
array_json : Str, [Number, Boolean, String] -> Try(Str, Str)
array_json = |text, kind| {
	items = array_items(text)?
	parts = items.map_try(
		|item| match item {
			Null => Ok("null")
			Item(x) => element_json(x, kind)
		},
	)?
	Ok("[${Str.join_with(parts, ",")}]")
}

## The elements of a one-dimensional array text: unquoted `NULL` is `Null`;
## a quoted element keeps its text, with `\` taking the next byte as it is.
array_items : Str -> Try(List([Null, Item(Str)]), Str)
array_items = |text| {
	b = text.to_utf8()
	match b.first() {
		Ok('{') => {}
		Ok('[') => return Err("an array with bounds")
		_ => return Err("text that is not an array")
	}
	if b == ['{', '}'] {
		return Ok([])
	}
	var $i = 1
	var $items = []
	while $i < b.len() {
		match b.get($i) {
			Ok('{') => return Err("a multi-dimensional array")
			Ok('"') => {
				var $j = $i + 1
				var $acc = []
				var $closed = Bool.False
				while $j < b.len() and !$closed {
					c = b.get($j) ?? 0
					if c == '\\' and $j + 1 < b.len() {
						$acc = $acc.append(b.get($j + 1) ?? 0)
						$j = $j + 2
					} else if c == '"' {
						$closed = Bool.True
						$j = $j + 1
					} else {
						$acc = $acc.append(c)
						$j = $j + 1
					}
				}
				if !$closed {
					return Err("an array that ends inside a quoted element")
				}
				$items = $items.append(Item(Str.from_utf8($acc) ? |_| "an element that is not UTF-8"))
				$i = $j
			}
			_ => {
				var $j = $i
				var $acc = []
				var $escaped = Bool.False
				while $j < b.len() and b.get($j) != Ok(',') and b.get($j) != Ok('}') {
					c = b.get($j) ?? 0
					if c == '\\' and $j + 1 < b.len() {
						$acc = $acc.append(b.get($j + 1) ?? 0)
						$escaped = Bool.True
						$j = $j + 2
					} else {
						$acc = $acc.append(c)
						$j = $j + 1
					}
				}
				word = Str.from_utf8($acc) ? |_| "an element that is not UTF-8"
				if word == "" and !$escaped {
					return Err("an array with an empty element at byte ${$i.to_str()}")
				}
				$items = $items.append(if (!$escaped and word.with_ascii_uppercased() == "NULL") Null else Item(word))
				$i = $j
			}
		}
		match b.get($i) {
			Ok(',') => {
				$i = $i + 1
			}
			Ok('}') => return if ($i + 1 == b.len()) Ok($items) else Err("text after the array's `}`")
			_ => return Err("an array with no `,` or `}` at byte ${$i.to_str()}")
		}
	}
	Err("an array that ends inside its braces")
}

## One element as JSON.
element_json : Str, [Number, Boolean, String] -> Try(Str, Str)
element_json = |x, kind| match kind {
	Number => if (json_number(x)) Ok(x) else Err("the element ${x}, which is not a JSON number")
	Boolean => if (x == "t") Ok("true") else if (x == "f") Ok("false") else Err("the element ${x}, which is not a boolean")
	String => Ok(json_string(x))
}

## A number as PostgreSQL writes an integer or a float, in JSON's form: not
## `NaN`, `Infinity` or `-Infinity`.
json_number : Str -> Bool
json_number = |x| {
	b = x.to_utf8()
	digits = if (b.first() == Ok('-')) b.drop_first(1) else b
	starts = match digits.first() {
		Ok(c) => c >= '0' and c <= '9'
		Err(_) => Bool.False
	}
	starts and b.all(|c| (c >= '0' and c <= '9') or c == '-' or c == '+' or c == '.' or c == 'e' or c == 'E')
}

## A text as a JSON string: `"` and `\` escaped, control bytes as `\u00XX`.
json_string : Str -> Str
json_string = |x| {
	escaped = x.to_utf8().fold(
		[],
		|acc, c|
			if c == '"' or c == '\\' {
				acc.concat(['\\', c])
			} else if c < 0x20 {
				acc.concat("\\u00${Md5.to_hex([c])}".to_utf8())
			} else {
				acc.append(c)
			},
	)
	"\"${Str.from_utf8(escaped) ?? ""}\""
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
expect type_name(20) == "int8"
expect type_name(1007) == "int4[]"
expect type_name(600) == "oid:600"
expect reply({ columns: [{ name: "a", oid: 23 }, { name: "b", oid: 25 }], rows: [], tag: "SELECT 0", status: Idle }).?columns == Ok([{ name: "a", type_name: "int4" }, { name: "b", type_name: "text" }])
expect affected("UPDATE 2") == 2
expect affected("SELECT 5") == 0
expect unhex("\\x00ff10".drop_prefix("\\x")) == [0, 255, 16]
expect cell(20, Text("-7")) == Int(-7)
expect cell(17, Text("\\x6869")) == Bytes([104, 105])
# Arrays (03 R300): one dimension, as JSON; NULL elements; quotes, `,`, `"`, `\`, control bytes.
expect cell(1016, Text("{1,NULL,-3}")) == Text("[1,null,-3]")
expect cell(1007, Text("{}")) == Text("[]")
expect cell(1000, Text("{t,f,NULL}")) == Text("[true,false,null]")
expect cell(1022, Text("{1.5,-0,1e+100,-2.5e-05}")) == Text("[1.5,-0,1e+100,-2.5e-05]")
expect cell(1009, Text("{a,\"b c\",\"q\\\"x\",\"back\\\\slash\",NULL,\"NULL\",\"x,y\",\"\",é,\"{}\"}")) == Text("[\"a\",\"b c\",\"q\\\"x\",\"back\\\\slash\",null,\"NULL\",\"x,y\",\"\",\"é\",\"{}\"]")
expect cell(1009, Text("{\"a\tb\"}")) == Text("[\"a\\u0009b\"]")
expect cell(1009, Text("{null,Null}")) == Text("[null,null]")
expect cell(1231, Text("{1.50,NaN}")) == Text("[\"1.50\",\"NaN\"]")
expect cell(1182, Text("{2024-02-29,NULL}")) == Text("[\"2024-02-29\",null]")
expect cell(1185, Text("{\"2024-02-29 10:00:00+00\"}")) == Text("[\"2024-02-29 10:00:00+00\"]")
# What has no JSON form stays the server's text: two dimensions, bounds, NaN, broken text.
expect cell(1007, Text("{{1,2},{3,4}}")) == Text("{{1,2},{3,4}}")
expect cell(1007, Text("[2:3]={1,2}")) == Text("[2:3]={1,2}")
expect cell(1022, Text("{1.5,NaN}")) == Text("{1.5,NaN}")
expect cell(1022, Text("{-Infinity}")) == Text("{-Infinity}")
expect cell(1016, Text("{1,2")) == Text("{1,2")
expect cell(1016, Text("{1,,2}")) == Text("{1,,2}")
expect cell(1009, Text("{\"a}")) == Text("{\"a}")
expect cell(1009, Text("{a}x")) == Text("{a}x")
# A column that is not an array keeps its text.
expect cell(25, Text("{a,b}")) == Text("{a,b}")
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

# Settings: TimeZone first, then the application name, then the settings in order.
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", application_name: "app", settings: [("search_path", "app, public"), ("lock_timeout", "5s")] }) == Ok([("TimeZone", "UTC"), ("application_name", "app"), ("search_path", "app, public"), ("lock_timeout", "5s")])
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "" }) == Ok([("TimeZone", "UTC")])
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", settings: [("TimeZone", "Europe/Berlin")] }) == Err(Connection("the setting \"TimeZone\" is not allowed: the driver sets UTC, which the package's timestamps need"))
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", settings: [("datestyle", "SQL")] }).is_err()
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", settings: [("search path", "x")] }) == Err(Connection("the setting \"search path\" is not allowed: a name is letters, digits, `_` and `.`"))
expect PgSession.settings_of({ host: "h", port: 1, user: "u\u(0)x", database: "d", password: "" }) == Err(Connection("the user contains the byte 0"))
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", application_name: "a\u(0)" }) == Err(Connection("the application_name contains the byte 0"))
expect PgSession.settings_of({ host: "h", port: 1, user: "u", database: "d", password: "", settings: [("search_path", "a\u(0)")] }) == Err(Connection("the value of the setting \"search_path\" contains the byte 0"))
expect PgSession.setting_allowed("pg_trgm.similarity_threshold", "0.4") == Ok({})

# URLs: the accepted forms.
expect PgSession.parse_url("postgresql://app:s%40cret@db.local:6432/shop?application_name=web&options=-c%20search_path%3Dapp%2Cpublic%20-c%20statement_timeout%3D30s&connect_timeout=5&sslmode=disable") == Ok({ host: "db.local", port: 6432, user: "app", password: "s@cret", database: "shop", application_name: "web", settings: [("search_path", "app,public")], statement_timeout: 30_000, connect_timeout: 5000 })
expect PgSession.parse_url("postgres://app@127.0.0.1") == Ok({ host: "127.0.0.1", port: 5432, user: "app", password: "", database: "app", application_name: "", settings: [], statement_timeout: 0, connect_timeout: 0 })
expect PgSession.parse_url("postgresql://app:pw@[::1]:5433/") == Ok({ host: "::1", port: 5433, user: "app", password: "pw", database: "app", application_name: "", settings: [], statement_timeout: 0, connect_timeout: 0 })
expect PgSession.parse_url("postgresql://app@h/d?options=-clock_timeout=5s%20-c%20x.y=a\\%20b").map_ok(|u| u.settings) == Ok([("lock_timeout", "5s"), ("x.y", "a b")])
expect PgSession.parse_url("postgresql://app@h/d?options=-c%20statement_timeout%3D250").map_ok(|u| u.statement_timeout) == Ok(250)
# URLs: each refusal, with its reason.
expect PgSession.parse_url("mysql://app@h/d") == Err("the URL must start with postgresql:// or postgres://")
expect PgSession.parse_url("postgresql://h/d") == Err("the URL names no user: write postgresql://user@host/database")
expect PgSession.parse_url("postgresql://app@h1,h2/d") == Err("the URL names several hosts: give one host")
expect PgSession.parse_url("postgresql://app@/d") == Err("the URL names no host (libpq would use a Unix socket, which the driver cannot open): give one, such as 127.0.0.1")
expect PgSession.parse_url("postgresql://app@%2Fvar%2Frun%2Fpostgresql/d") == Err("the host \"/var/run/postgresql\" is a Unix socket, which the driver cannot open: give a TCP host")
expect PgSession.parse_url("postgresql://app@h:99999/d") == Err("the port \"99999\" is not a number from 1 to 65535")
expect PgSession.parse_url("postgresql://app@h/d?sslmode=require") == Err("sslmode=require: the driver has no TLS; connect through a local TLS tunnel with sslmode=disable")
expect PgSession.parse_url("postgresql://app@h/d?sslmode=fast") == Err("sslmode=fast: not an sslmode")
expect PgSession.parse_url("postgresql://app@h/d?target_session_attrs=any") == Err("the key \"target_session_attrs\" is not supported: the URL takes application_name, options, connect_timeout and sslmode")
expect PgSession.parse_url("postgresql://app@h/d?application_name=a&application_name=b") == Err("the key \"application_name\" is given twice")
expect PgSession.parse_url("postgresql://app@h/d?connect_timeout=0") == Err("connect_timeout=0: give whole seconds, 1 or more")
expect PgSession.parse_url("postgresql://app@h/d?options=--search_path%3Dapp") == Err("options: only `-c name=value` items are accepted, not \"--search_path=app\"")
expect PgSession.parse_url("postgresql://app@h/d?options=-c%20search_path") == Err("options: \"search_path\" is not `name=value`")
expect PgSession.parse_url("postgresql://app@h/d?options=-c%20statement_timeout%3Dsoon") == Err("options: statement_timeout=soon is not a whole number of ms, s, min, h or d")
expect PgSession.parse_url("postgresql://app@h/d?options=-c%20TimeZone%3DUTC") == Err("the setting \"TimeZone\" is not allowed: the driver sets UTC, which the package's timestamps need")
expect PgSession.parse_url("postgresql://app@h/d%ZZ") == Err("\"d%ZZ\" has a `%` that is not followed by two hex digits")
expect PgSession.parse_url("postgresql://app@[::1/d") == Err("the host \"[::1\" has a `[` with no `]`")
