# roc-postgres-wire

PostgreSQL's frontend/backend protocol (version 3) in pure Roc. The package imports no platform: your code gives it a byte stream (a TCP connection of basic-cli, basic-webserver or another platform), and the package logs in, sends statements and reads their results.

Version 0.0.1.

## Known limits

Read these before you use the package.

| Limit | What it means for you |
| --- | --- |
| Compiler | Tested only with the `reify` fork of Roc, `nightly-reify-2026-11-15-ee91030` (the file `.roc-version`). Other compilers are not tested |
| No TLS | Every byte is plain text on the network. Use it only on the same host, on a private network that you control, or through a local TLS tunnel (see "No TLS" below) |
| Login methods | SCRAM-SHA-256 by default. `md5` and cleartext only when you name them in `allow` |
| No SASLprep | With SCRAM, use an ASCII password (see "Login") |
| No cancel, no timeout | The package cannot cancel a running statement. Set `statement_timeout` on the server |
| Text format only | Parameters and results are text. You parse each value from its text |
| One statement at a time | The unnamed statement and portal, parsed for each call. No statement cache, no pipelining of several statements |

## Example

A program on basic-cli that runs one statement:

<!-- snippet: examples/hello.roc -->
```roc
# One query on basic-cli: open a TCP stream, log in, run a statement with a
# parameter, print the rows, end the session.
#   PGPASSWORD=.. roc examples/hello.roc
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	pg: "../src/main.roc",
}

import pf.Duration
import pf.Env
import pf.OsStr
import pf.Random
import pf.Stdout
import pf.Tcp
import pg.Md5
import pg.PgWire

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	tcp = Tcp.connect!("127.0.0.1", 5432, { connect_timeout: Duration.seconds(10), io_timeout: Duration.seconds(60) })?
	stream : PgWire.Transport
	stream = {
		read!: |n| tcp.read_exactly!(n).map_err(|e| Str.inspect(e)),
		write!: |bytes| tcp.write_bytes!(bytes).map_err(|e| Str.inspect(e)),
	}
	# The SCRAM nonce: random bytes from the operating system, as hex.
	seed = Random.seed_u64!()?
	nonce = Md5.to_hex(List.repeat(0, 8).map_with_index(|_, k| seed.shr_zf_wrap((8 * k).to_u8_wrap()).to_u8_wrap()))
	password = Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? ""
	_ = PgWire.startup!(stream, { user: "app", database: "app", password, nonce })?
	reply = PgWire.execute!(stream, "SELECT $1::int8 * 2 AS doubled", [Text("21")])?
	Stdout.line!(Str.inspect(reply.rows))?
	PgWire.terminate!(stream)
	Ok({})
}
```

In your app, import the package from its release URL in place of `"../src/main.roc"`.

## The API

| Function | What it does |
| --- | --- |
| `PgWire.startup!(stream, login)` | StartupMessage, the login, until the first ReadyForQuery. Sets `client_encoding` UTF8 and `DateStyle` ISO |
| `PgWire.execute!(stream, sql, params)` | One statement with the extended protocol (Parse, Bind, Describe, Execute, Sync). Returns columns, rows, the command tag and the transaction status |
| `PgWire.send_execute!`, `PgWire.receive!` | The two halves of `execute!`, so that a statement can wait on one session while you use another |
| `PgWire.simple!(stream, text)` | A text of one or more statements with the simple protocol. The result is the last statement's |
| `PgWire.status!(stream)` | A Sync alone: `Idle`, `InTransaction` or `Failed` |
| `PgWire.terminate!(stream)` | Ends the session |

| Type | Value |
| --- | --- |
| `PgWire.Transport` | `{ read! : U64 => Try(List(U8), Str), write! : List(U8) => Try({}, Str) }`. `read!(n)` reads exactly `n` bytes, or fails |
| `PgWire.Value` | `Null` or `Text(Str)` |
| `PgWire.Login` | `{ user, database, password, nonce, allow ?: List(PgWire.Method) }` |
| `PgWire.Error` | `Server(ServerError)` (SQLSTATE `code`, `message`, `detail`, `constraint`), `Io(Str)`, `Protocol(Str)`, `Auth(Str)` |

A server error comes after its ReadyForQuery, so the session stays usable. After an `Io` error the session is out of step: close the stream and open a new one.

`Md5` and `Scram` are the hash and the SCRAM-SHA-256 client that the login uses. `Md5.to_hex` is also useful for a nonce.

## Login

| Method in `pg_hba.conf` | Default | With `allow: [Scram, Md5]` or `[Scram, Cleartext]` |
| --- | --- | --- |
| `trust` | Logs in (no password request) | Logs in |
| `scram-sha-256` | Logs in | Logs in |
| `md5` | Refused: `Auth("the server asks for md5 authentication, which this login does not allow ..")` | Logs in |
| `password` (cleartext) | Refused the same way | Logs in |

- Use `scram-sha-256` in `pg_hba.conf`. PostgreSQL deprecates `md5`.
- The allow-list stops a downgrade: with no TLS, a false server can ask for `md5` or cleartext to get the password. The default sends the password only through SCRAM.
- The `nonce` must be printable ASCII without `,`, from a random source of the platform (for example basic-cli's `Random.seed_u64!`, or 12 bytes of `/dev/urandom`). Never make it from the clock.
- No SASLprep: the password is sent as its UTF-8 bytes. Use an ASCII password, or Unicode text that SASLprep does not change. Else the login fails with "password authentication failed", and the message says that the client does not apply SASLprep. It never logs in with a wrong password.

## No TLS

The package never sends `SSLRequest`, and no platform `Tcp` has TLS.

- Every byte is plain text: statements, parameters, rows and the login. A person on the network path can read and change them.
- SCRAM-SHA-256 keeps the password off the wire. Without channel binding it does not protect the session.
- Connect only to a server on the same host (`127.0.0.1`), on a private network that you control, or through a local TLS tunnel that listens on `127.0.0.1` (for example `stunnel`, `ssh -L`, or a cloud provider's SQL proxy).
- Hosted PostgreSQL services that require TLS refuse the connection. There is no silent fallback to plain text on a server that requires TLS.

## Timeouts

The package has no cancel request and no timeout of its own. A statement runs until the server ends it. Set a limit on the server, for example:

```sql
ALTER ROLE app SET statement_timeout = '30s';
```

Your platform's stream can also have a read timeout (basic-cli: `io_timeout` of `Tcp.connect!`).

## Tests

| Command | What it checks | Needs |
| --- | --- | --- |
| `scripts/test.sh` | Format; `roc check` and the expects of the package (messages, MD5, SCRAM-SHA-256 with the RFC 7677 vectors); the engine app and the README's examples compile; each Roc block of this README is the same text as its file | The compiler |
| `scripts/engines.sh` | `tests/wire.roc` on a server: parameters and rows, SQLSTATE, the session after an error, the simple protocol, the transaction status, `COMMIT` of a failed transaction, 20,000 rows, and each login method with a right and a wrong password and the allow-list | A PostgreSQL 15 server at `PGHOST`, `PGPORT` (`PGUSER` a superuser) |

For the login checks, the server's `pg_hba.conf` needs these lines before the others (or set `PG_AUTH=0` to skip them):

```
host all wire_scram 127.0.0.1/32 scram-sha-256
host all wire_md5 127.0.0.1/32 md5
host all wire_clear 127.0.0.1/32 password
```

Set `ROC` to the compiler. Each compiler run is capped (`scripts/capped.sh`: 16 GB and a time limit in a systemd scope; on CI with `CI=true`, the time limit only). Temporary files and caches stay in `.tmp/` and `.cache/`.

## Release bundle

`scripts/bundle.sh [OUT]` writes `OUT/<hash>.tar.zst` (default `.tmp/bundle/`) and prints its URL under `URL_BASE` (default `https://github.com/Karakatiza666/roc-postgres-wire/releases/download/0.0.1`). Upload the file to that release. The package has no dependencies, so its bundle names no other URL.

## License

The Universal Permissive License (UPL), Version 1.0. See `LICENSE`.
