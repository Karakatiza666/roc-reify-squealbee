import pf.Tcp
import pf.Duration
import pf.Random
import pf.Sleep
import pg.PgWire
import pg_session.PgSession
import sql.Dialect

## The PostgreSQL driver of roc-reify-squealbee for basic-cli (05 §11, §15
## Phase 10): `roc-postgres-wire` (postgres-wire/) over basic-cli's `Tcp`, with
## the session logic of `PgSession` (adapters/postgres/).
##
## ```roc
## conn : Sql.Conn(Pg)
## conn = Sql.connect!(PgCli.driver({ host: "127.0.0.1", port: 5432, user: "app", database: "app", password: "" }))?
## ```
##
## | Item | What the driver does |
## | --- | --- |
## | Connection | One TCP session per `acquire!`; `release!` sends Terminate |
## | Authentication | trust and SCRAM-SHA-256 (nonce from `Random`); `md5` and cleartext only when `allow` names them (03 R92) |
## | Statements | The extended protocol, unnamed statement, text format |
## | Parameters | `Bool` as `t`/`f`, `Bytes` as `\x` hex, the rest as text; type OID 0, so the server infers each type (03 R88) |
## | Results | `int2`, `int4`, `int8`, `oid` as `Int`; `float4`, `float8` as `Real`; `bool`; `bytea` as `Bytes`; the rest as `Text` |
## | Busy guard | A statement that does not come through a transaction's `Pinned` while its session is in a transaction is `InTransaction` (03 Q5, R33): the driver sends a Sync first and reads the status of ReadyForQuery |
## | Backoff | `sleep!` is `Sleep.millis!` (03 R44) |
## | Statement timeout | `statement_timeout` (ms): the server ends a longer statement; it is `Timeout`, and the session goes on |
## | Connect timeout | `connect_timeout` (ms, default 10,000), for the session and for a cancel request |
## | Session | `TimeZone` UTC, `application_name` and `settings` are startup parameters; `require_password` refuses `trust`; `from_url` reads a libpq URL |
## | Cancel | When a read waits `cancel_after` ms (default 120,000) with nothing, the driver sends a cancel request on a second TCP connection and waits 10 s more: the statement ends with `Timeout`, and the session goes on. With no answer then, `Connection`: let the `Conn` go |
##
## No TLS (03 R91). Every byte is plain text on the network: statements,
## parameters, rows and the login; a person on the network path can read and
## change them. SCRAM-SHA-256 keeps the password off the wire, but without
## channel binding it does not protect the session. Use the driver only to a
## server on the same host (`127.0.0.1`), on a private network that you
## control, or through a local TLS tunnel that listens on `127.0.0.1`
## (`stunnel`, `ssh -L`, a cloud provider's SQL proxy). Hosted PostgreSQL
## services that require TLS refuse the connection: the driver never sends
## `SSLRequest`, so there is no silent fallback.
PgCli :: [].{

	## Where and how to log in. `allow` lists the password methods the
	## driver answers; absent, SCRAM-SHA-256 only. `statement_timeout`
	## (milliseconds) is the server's limit for each statement; absent, the
	## server's setting. `cancel_after` (milliseconds, default 120,000) is the
	## driver's own: the longest wait for a read before it sends a cancel
	## request. Make it longer than `statement_timeout`, so that the server's
	## limit acts first and the driver's is the net under it.
	## `connect_timeout` (milliseconds; absent or 0: 10,000) is the longest
	## wait for a TCP connection, the session's and a cancel request's.
	## `application_name`, `settings` and `require_password` are
	## `PgSession.Config`'s.
	Config : { host : Str, port : U16, user : Str, database : Str, password : Str, allow ?: List(PgWire.Method), statement_timeout ?: U64, cancel_after ?: U64, connect_timeout ?: U64, application_name ?: Str, settings ?: List((Str, Str)), require_password ?: Bool }

	## A config from a libpq connection URL:
	## `postgresql://user:password@host:port/database?application_name=app&options=-c%20search_path%3Dapp`.
	## Port 5432 and database = user when left out. Accepted query keys:
	## `application_name`, `options` (only `-c name=value` items, which become
	## `settings`, `statement_timeout` its option), `connect_timeout` (whole
	## seconds), `sslmode` (`disable`, `allow`, `prefer`: the driver has no
	## TLS). Any other key, `sslmode=require` and up, several hosts, and a
	## Unix-socket host are refused, each with its reason.
	from_url : Str -> Try(PgCli.Config, [InvalidUrl(Str)])
	from_url = |text| {
		u = PgSession.parse_url(text) ? |why| InvalidUrl(why)
		Ok({ host: u.host, port: u.port, user: u.user, database: u.database, password: u.password, statement_timeout: u.statement_timeout, connect_timeout: u.connect_timeout, application_name: u.application_name, settings: u.settings })
	}

	## A driver that opens one session per `acquire!`.
	driver : PgCli.Config -> Dialect.Driver
	driver = |config| {
		acquire!: |{}| {
			stream = PgCli.open!(config)?
			Ok(PgSession.connection(stream))
		},
		shutdown!: |{}| {},
		sleep!: |ms| {
			_ = Sleep.millis!(ms)
			{}
		},
	}

	## A started session, for a caller that speaks the protocol itself
	## (`PgWire.execute!`), such as a test that leaves a statement waiting.
	## Its reads send a cancel request after `cancel_after`, as the driver's.
	open! : PgCli.Config => Try(PgWire.Transport, Dialect.DriverError)
	open! = |config| {
		wait = config.?cancel_after ?? 120_000
		tcp = connect!(config, Duration.millis(wait))?
		write! = |bytes| tcp.write_bytes!(bytes).map_err(|e| Str.inspect(e))
		login = {
			host: config.host,
			port: config.port,
			user: config.user,
			database: config.database,
			password: config.password,
			allow: config.?allow ?? [Scram],
			statement_timeout: config.?statement_timeout ?? 0,
			application_name: config.?application_name ?? "",
			settings: config.?settings ?? [],
			require_password: config.?require_password ?? Bool.False,
		}
		nonce = nonce!({})?
		key = PgSession.start!({ read!: |n| tcp.read_exactly!(n).map_err(|e| Str.inspect(e)), write! }, login, nonce)?
		Ok({ read!: |n| read_or_cancel!(tcp, config, key, wait, n), write! })
	}

	## Runs a request on a session and maps the reply (no busy guard).
	run! : PgWire.Transport, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
	run! = |stream, request| PgSession.run!(stream, request)
}

connect! : PgCli.Config, Duration => Try(Tcp.Connection, Dialect.DriverError)
connect! = |config, io_timeout| match Tcp.connect!(config.host, config.port, { connect_timeout: Duration.millis(connect_ms(config)), io_timeout }) {
	Ok(c) => Ok(c)
	Err(e) => Err(Connection("cannot connect to ${config.host}:${config.port.to_str()}: ${Str.inspect(e)}"))
}

# The connect timeout in ms: the config's, 10,000 when absent or 0.
connect_ms : PgCli.Config -> U64
connect_ms = |config| match config.?connect_timeout {
	Ok(ms) if ms > 0 => ms
	_ => 10_000
}

expect connect_ms({ host: "h", port: 1, user: "u", database: "d", password: "" }) == 10_000
expect connect_ms({ host: "h", port: 1, user: "u", database: "d", password: "", connect_timeout: 2500 }) == 2500
expect PgCli.from_url("postgresql://app@h/d?connect_timeout=3").map_ok(connect_ms) == Ok(3000)
expect PgCli.from_url("postgresql://h/d") == Err(InvalidUrl("the URL names no user: write postgresql://user@host/database"))

# A read of the session. When it waits `wait` ms with nothing, a cancel
# request goes on a second connection, and the read waits 10 s more: a read
# that times out takes no bytes (basic-cli's `Tcp`), so the server's answer,
# 57014 or the statement's end, is read as usual.
read_or_cancel! : Tcp.Connection, PgCli.Config, PgWire.Key, U64, U64 => Try(List(U8), Str)
read_or_cancel! = |tcp, config, key, wait, n| match tcp.read_exactly!(n) {
	Ok(bytes) => Ok(bytes)
	Err(TcpErr(TimedOut)) => {
		sent = match connect!(config, Duration.seconds(10)) {
			Ok(other) => PgWire.cancel!({ read!: |k| other.read_exactly!(k).map_err(|e| Str.inspect(e)), write!: |bytes| other.write_bytes!(bytes).map_err(|e| Str.inspect(e)) }, key).map_err(|e| Str.inspect(e))
			Err(e) => Err(Str.inspect(e))
		}
		match tcp.with_timeout(Duration.seconds(10)).read_exactly!(n) {
			Ok(bytes) => Ok(bytes)
			Err(e) =>
				match sent {
					Ok({}) => Err("no answer from the server in ${wait.to_str()} ms, nor in 10 s after a cancel request: ${Str.inspect(e)}")
					Err(why) => Err("no answer from the server in ${wait.to_str()} ms, and the cancel request failed (${why}): ${Str.inspect(e)}")
				}
		}
	}
	Err(e) => Err(Str.inspect(e))
}

# 24 hex digits from the operating system's entropy: a SCRAM client nonce.
nonce! : {} => Try(Str, Dialect.DriverError)
nonce! = |{}| {
	var $bytes = []
	for _ in [1, 2] {
		n = Random.seed_u64!() ? |_| Connection("no random seed for the SCRAM nonce")
		$bytes = $bytes.concat(List.repeat(0, 8).map_with_index(|_, k| n.shr_zf_wrap((8 * k).to_u8_wrap()).to_u8_wrap()))
	}
	Ok(PgSession.nonce_of($bytes))
}
