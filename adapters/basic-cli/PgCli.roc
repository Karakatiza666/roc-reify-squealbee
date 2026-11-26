import pf.Tcp
import pf.Duration
import pf.Random
import pf.Sleep
import pg.PgWire
import pg_session.PgSession
import sql.Dialect

## The PostgreSQL driver of roc-reify-sql-builder for basic-cli (05 §11, §15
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

	## Where and how to log in (`PgSession.Config`). `allow` lists the
	## password methods the driver answers; absent, SCRAM-SHA-256 only.
	Config : PgSession.Config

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
	open! : PgCli.Config => Try(PgWire.Transport, Dialect.DriverError)
	open! = |config| {
		tcp = match Tcp.connect!(config.host, config.port, { connect_timeout: Duration.seconds(10), io_timeout: Duration.seconds(120) }) {
			Ok(c) => c
			Err(e) => return Err(Connection("cannot connect to ${config.host}:${config.port.to_str()}: ${Str.inspect(e)}"))
		}
		stream = {
			read!: |n| tcp.read_exactly!(n).map_err(|e| Str.inspect(e)),
			write!: |bytes| tcp.write_bytes!(bytes).map_err(|e| Str.inspect(e)),
		}
		nonce = nonce!({})?
		PgSession.start!(stream, config, nonce)?
		Ok(stream)
	}

	## Runs a request on a session and maps the reply (no busy guard).
	run! : PgWire.Transport, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
	run! = |stream, request| PgSession.run!(stream, request)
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
