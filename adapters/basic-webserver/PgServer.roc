import pf.Tcp
import pf.File
import pf.Sleep
import pg.PgWire
import pg_session.PgSession
import sql.Dialect

## The PostgreSQL driver of roc-reify-squealbee for basic-webserver 0.22.0
## (05 §11, 03 R82): `roc-postgres-wire` (postgres-wire/) over the platform's
## `Tcp`, with the session logic of `PgSession` (adapters/postgres/).
##
## ```roc
## respond! = |request, context| {
##     conn : Sql.Conn(Pg)
##     conn = Sql.connect!(PgServer.driver(context.pg))?
##     rows = conn.run!(query)
##     conn.close!()
##     ..
## }
## ```
##
## | Item | What the driver does |
## | --- | --- |
## | Connection | One TCP session per `acquire!` (no pool); `release!` (`conn.close!()`) sends Terminate. Make the `Conn` in the handler; never keep it in the context |
## | Limit | The platform keeps at most 64 TCP streams: the 65th open session is a `Connection` error that names `CapacityExhausted` |
## | Same stream twice | The platform answers `StreamBusy` when two handlers use one stream at once; the driver reports it as a `Connection` error. One session per `Conn` makes this happen only for a `Conn` shared between handlers |
## | Timeouts | The platform's: 30 s for connect, read and write. `statement_timeout` (ms) is the server's limit for each statement: a longer one is `Timeout`, and the session goes on |
## | Cancel | When a read waits the platform's 30 s with nothing, the driver sends a cancel request on a second TCP stream and reads once more (30 s): the statement ends with `Timeout`. With no answer, `Connection`: let the `Conn` go. Set `statement_timeout` below 30 s, so that the server's limit acts first |
## | Large messages | The platform reads at most 8 MiB at once; the driver reads a larger message in parts of 8 MiB (03 R102) |
## | Login | SCRAM-SHA-256 by default; `md5` and cleartext only with `allow` (03 R92). Nonce from `/dev/urandom` |
## | Busy guard | As `PgCli`: an unpinned statement inside a transaction is `InTransaction` |
## | Backoff | `sleep!` is `Sleep.millis!` (03 R44, R82) |
## | Migrations | `conn.migrate!` runs on the one session of its `Conn` (03 R82: the session lock and the transactions share a session) |
##
## There is no TLS (03 R91): statements, parameters, rows and the login are
## plain text on the network, and a person on the path can read and change
## them. SCRAM-SHA-256 keeps the password off the wire, but does not protect
## the session. Use the driver only to a server on the same host, on a
## private network you control, or through a local TLS tunnel on
## `127.0.0.1` (`stunnel`, `ssh -L`, a cloud SQL proxy). A hosted server that
## requires TLS refuses the login.
PgServer :: [].{

	## `PgSession.Config`: the login, `statement_timeout`, `application_name`,
	## `settings` and `require_password`. The connect timeout is the
	## platform's 30 s (03 R207).
	Config : PgSession.Config

	## A config from a libpq connection URL, as `PgCli.from_url`, except that
	## `connect_timeout` is refused: the platform's connect timeout is 30 s.
	##
	## ```roc
	## pg = PgServer.from_url(Env.var!("DATABASE_URL") ?? "")?
	## ```
	from_url : Str -> Try(PgServer.Config, [InvalidUrl(Str)])
	from_url = |text| {
		u = PgSession.parse_url(text) ? |why| InvalidUrl(why)
		if u.connect_timeout > 0 {
			return Err(InvalidUrl("connect_timeout: basic-webserver's connect timeout is fixed at 30 s; leave the key out"))
		}
		Ok({ host: u.host, port: u.port, user: u.user, database: u.database, password: u.password, statement_timeout: u.statement_timeout, application_name: u.application_name, settings: u.settings })
	}

	## A driver that opens one session per `acquire!`.
	driver : PgServer.Config -> Dialect.Driver
	driver = |config| {
		acquire!: |{}| {
			stream = PgServer.open!(config)?
			Ok(PgSession.connection(stream))
		},
		shutdown!: |{}| {},
		sleep!: |ms| Sleep.millis!(ms),
	}

	## A started session, for a caller that speaks the protocol itself.
	## Its reads send a cancel request after the platform's timeout, as the driver's.
	open! : PgServer.Config => Try(PgWire.Transport, Dialect.DriverError)
	open! = |config| {
		tcp = connect!(config)?
		write! = |bytes| write_all!(tcp, bytes)
		nonce = nonce!({})?
		key = PgSession.start!({ read!: |n| read_parts!(tcp, n).map_err(read_text), write! }, config, nonce)?
		Ok({ read!: |n| read_or_cancel!(tcp, config, key, n), write! })
	}
}

connect! : PgServer.Config => Try(Tcp.Connection, Dialect.DriverError)
connect! = |config| match Tcp.connect!(config.host, config.port) {
	Ok(c) => Ok(c)
	Err(e) => Err(Connection("cannot connect to ${config.host}:${config.port.to_str()}: ${Tcp.connect_err_to_str(e)}"))
}

write_all! : Tcp.Connection, List(U8) => Try({}, Str)
write_all! = |tcp, bytes| match tcp.write!(bytes) {
	Ok({}) => Ok({})
	Err(TcpWriteErr(e)) => Err(Tcp.stream_err_to_str(e))
}

# A read of the session. When the platform's read times out (30 s), a cancel
# request goes on a second stream, and the read is tried once more.
read_or_cancel! : Tcp.Connection, PgServer.Config, PgWire.Key, U64 => Try(List(U8), Str)
read_or_cancel! = |tcp, config, key, n| match read_parts!(tcp, n) {
	Ok(bytes) => Ok(bytes)
	Err(TimedOut) => {
		sent = match connect!(config) {
			Ok(other) => PgWire.cancel!({ read!: |k| read_parts!(other, k).map_err(read_text), write!: |bytes| write_all!(other, bytes) }, key).map_err(|e| Str.inspect(e))
			Err(e) => Err(Str.inspect(e))
		}
		match read_parts!(tcp, n) {
			Ok(bytes) => Ok(bytes)
			Err(e) =>
				match sent {
					Ok({}) => Err("no answer from the server in 30 s, nor in 30 s after a cancel request: ${read_text(e)}")
					Err(why) => Err("no answer from the server in 30 s, and the cancel request failed (${why}): ${read_text(e)}")
				}
		}
	}
	Err(e) => Err(read_text(e))
}

read_text : [TimedOut, Failed(Str)] -> Str
read_text = |e| match e {
	TimedOut => "TimedOut"
	Failed(why) => why
}

# The platform's largest materialised read (Tcp.roc: 8 MiB).
part_bytes : U64
part_bytes = 8 * 1024 * 1024

# Reads `n` bytes in parts of at most 8 MiB and joins them (03 R102).
read_parts! : Tcp.Connection, U64 => Try(List(U8), [TimedOut, Failed(Str)])
read_parts! = |tcp, n| {
	if n <= part_bytes {
		return read_part!(tcp, n)
	}
	var $bytes = List.with_capacity(n)
	var $left = n
	while $left > 0 {
		size = if ($left > part_bytes) part_bytes else $left
		$bytes = $bytes.concat(read_part!(tcp, size)?)
		$left = $left - size
	}
	Ok($bytes)
}

read_part! : Tcp.Connection, U64 => Try(List(U8), [TimedOut, Failed(Str)])
read_part! = |tcp, n| match tcp.read_exactly!(n) {
	Ok(bytes) => Ok(bytes)
	Err(TcpReadErr(TimedOut)) => Err(TimedOut)
	Err(TcpReadErr(e)) => Err(Failed(Tcp.stream_err_to_str(e)))
	Err(e) => Err(Failed(Str.inspect(e)))
}

# 12 bytes of /dev/urandom: the platform has no random module. A line of it
# ends at the first byte 10, about 256 bytes on average.
nonce! : {} => Try(Str, Dialect.DriverError)
nonce! = |{}| {
	reader = File.open_reader!("/dev/urandom") ? |_| Connection("cannot open /dev/urandom for the SCRAM nonce")
	var $bytes = []
	var $tries = 0
	while $bytes.len() < 12 and $tries < 64 {
		$tries = $tries + 1
		line = reader.read_line!() ? |_| Connection("cannot read /dev/urandom for the SCRAM nonce")
		$bytes = $bytes.concat(line.drop_if(|b| b == 10))
	}
	if ($bytes.len() < 12) Err(Connection("too few random bytes for the SCRAM nonce")) else Ok(PgSession.nonce_of($bytes))
}

expect PgServer.from_url("postgresql://app@h/d?connect_timeout=3") == Err(InvalidUrl("connect_timeout: basic-webserver's connect timeout is fixed at 30 s; leave the key out"))
expect PgServer.from_url("postgresql://app:pw@h:6432/d?application_name=web").map_ok(|c| (c.host, c.port, c.database, c.password)) == Ok(("h", 6432, "d", "pw"))
