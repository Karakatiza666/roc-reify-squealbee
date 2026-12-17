# roc-postgres-wire

PostgreSQL's frontend/backend protocol (version 3) in pure Roc. The package imports no platform: your code gives it a byte stream (a TCP connection of basic-cli, basic-webserver or another platform), and the package logs in, sends statements and reads their results.

Version 0.0.6.

## Known limits

Read these before you use the package.

| Limit | What it means for you |
| --- | --- |
| Compiler | Tested only with the `reify` fork of Roc, `nightly-reify-2026-12-16-874f20a` (the file `.roc-version`). Other compilers are not tested |
| No TLS | Every byte is plain text on the network. Use it only on the same host, on a private network that you control, or through a local TLS tunnel (see "No TLS" below) |
| Login methods | SCRAM-SHA-256 by default. `md5` and cleartext only when you name them in `allow` |
| No SASLprep | With SCRAM, use an ASCII password (see "Login") |
| Cancel and timeout | `statement_timeout` in the login makes the server end a long statement (SQLSTATE 57014). `cancel!` sends a cancel request, on a second stream that your code opens. The package has no clock: a client-side timeout is your platform's read timeout (see "Timeouts") |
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
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	pg: "../src/main.roc",
	roc: "nightly-reify-2026-12-16-874f20a",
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
| `PgWire.startup!(stream, login)` | StartupMessage, the login, until the first ReadyForQuery. Sets `client_encoding` UTF8 and `DateStyle` ISO, `statement_timeout` when the login has it, then the login's `settings` in order. With `require_password`, a server that lets the login in with no password (`trust`) is refused with `Auth` |
| `PgWire.startup_with_key!(stream, login)` | The same, and returns `{ status, key }`: the session's BackendKeyData, which `cancel!` needs |
| `PgWire.execute!(stream, sql, params)` | One statement with the extended protocol (Parse, Bind, Describe, Execute, Sync). Returns columns, rows, the command tag and the transaction status |
| `PgWire.send_execute!`, `PgWire.receive!` | The two halves of `execute!`, so that a statement can wait on one session while you use another |
| `PgWire.simple!(stream, text)` | A text of one or more statements with the simple protocol. The result is the last statement's |
| `PgWire.pipeline!(stream, statements)` | Several statements (`{ sql, params }`) in one write: Parse, Bind, Describe, Execute for each, then one Sync. Outside a transaction block they are one implicit transaction. A reply per statement, or `{ index, error }` of the first that failed (the server skips the rest) |
| `PgWire.prepare!(stream, name, sql)` | Close of the statement `name`, Parse of `sql` under that name, Sync (one write). The name lasts until the session ends; a statement the session has under the name already is replaced, also behind PgBouncer (which closes a client that parses a name twice) |
| `PgWire.execute_prepared!(stream, name, params)` | Runs the statement prepared under `name`: Bind, Describe, Execute, Sync, with no Parse. A name the session does not have is the server error 26000 |
| `PgWire.prepare_execute!(stream, name, sql, params)` | `prepare!` and `execute_prepared!` in one write (Close, Parse, Bind, Describe, Execute, Sync): for a session that lost the name (26000); behind PgBouncer in transaction mode it is one unit, so the statement runs where it was parsed |
| `PgWire.status!(stream)` | A Sync alone: `Idle`, `InTransaction` or `Failed` |
| `PgWire.terminate!(stream)` | Ends the session |
| `PgWire.nul_free(what, text)` | `Protocol("the <what> contains the byte 0")` when `text` has the byte 0. `execute!`, `send_execute!`, `simple!` and the login check their texts with it before they send anything: a byte 0 would end a string of the message early |
| `PgWire.startup_of(login)` | The bytes of the StartupMessage, or the `Protocol` error of the login's checks (a byte 0, an empty setting name, a name that `PgWire` sets itself, `replication`) |
| `PgWire.cancel!(other, key)` | Sends a CancelRequest for the session with `key` on `other`, a new stream to the same server. The server closes `other` |

| Type | Value |
| --- | --- |
| `PgWire.Transport` | `{ read! : U64 => Try(List(U8), Str), write! : List(U8) => Try({}, Str) }`. `read!(n)` reads exactly `n` bytes, or fails |
| `PgWire.Value` | `Null` or `Text(Str)` |
| `PgWire.Login` | `{ user, database, password, nonce, allow ?: List(PgWire.Method), statement_timeout ?: U64, settings ?: List((Str, Str)), require_password ?: Bool }`. `statement_timeout` is in milliseconds; absent or 0, the server's setting holds. `settings` are more startup parameters (`("application_name", "app")`, `("search_path", "app, public")`); `user`, `database`, `client_encoding`, `DateStyle`, `statement_timeout` and `replication` are refused with `Protocol` |
| `PgWire.Key` | `{ process : U32, secret : U32 }`, the BackendKeyData. Zero when the server sent none |
| `PgWire.Error` | `Server(ServerError)` (the ErrorResponse's fields, each `""` when absent: SQLSTATE `code`, `message`, `detail`, `constraint`, `severity`, `hint`, `position` (text), `context`, `schema`, `table`, `column`, `data_type`), `Io(Str)`, `Protocol(Str)`, `Auth(Str)` |

A server error comes after its ReadyForQuery, so the session stays usable. After an `Io` error the session is out of step: close the stream and open a new one.

`Md5` and `Scram` are the hash and the SCRAM-SHA-256 client that the login uses. `Md5.to_hex` is also useful for a nonce.

## Login

| Method in `pg_hba.conf` | Default | With `allow: [Scram, Md5]` or `[Scram, Cleartext]` |
| --- | --- | --- |
| `trust` | Logs in (no password request); refused with `require_password: Bool.True` | Logs in; refused with `require_password: Bool.True` |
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

There are two ways to end a statement that runs too long.

- The server's timeout. Give the login `statement_timeout: 30_000` (milliseconds). The package sends it as a parameter of the StartupMessage, so the session starts with it and it costs no round trip. A statement that runs longer ends with `Server` error 57014 (`canceling statement due to statement timeout`), and the session stays usable. A role's setting does the same: `ALTER ROLE app SET statement_timeout = '30s'`.
- A cancel request. `startup_with_key!` returns the session's key. When your code decides to stop a statement (for example, a read of the stream timed out), open a second stream to the same server and call `PgWire.cancel!(other, key)`. Then read the first stream again: `receive!` ends with 57014 (`canceling statement due to user request`), or with the statement's result when it ended first, and the session stays usable.

The package has no clock. The read timeout is your platform's: on basic-cli, `io_timeout` of `Tcp.connect!` or `Connection.with_timeout`. A basic-cli read that times out takes no bytes, so you can read again after the cancel request. On another platform, check that a timed-out read loses nothing before you read again; if it can, close the stream instead.

A cancel request that comes after the statement ended can stop the next statement of the session, if one has started by then. PostgreSQL's own clients have the same limit.

## Tests

| Command | What it checks | Needs |
| --- | --- | --- |
| `scripts/test.sh` | Format; `roc check` and the expects of the package (messages, MD5, SCRAM-SHA-256 with the RFC 7677 vectors); the engine app and the README's examples compile; each Roc block of this README is the same text as its file | The compiler |
| `scripts/engines.sh` | `tests/wire.roc` on a server: parameters and rows, SQLSTATE, the session after an error, the simple protocol, the transaction status, `COMMIT` of a failed transaction, 20,000 rows, `statement_timeout` and a cancel request (each ends `pg_sleep(5)` with 57014, and the session goes on), and each login method with a right and a wrong password and the allow-list | A PostgreSQL 15 server at `PGHOST`, `PGPORT` (`PGUSER` a superuser) |

For the login checks, the server's `pg_hba.conf` needs these lines before the others (or set `PG_AUTH=0` to skip them):

```
host all wire_scram 127.0.0.1/32 scram-sha-256
host all wire_md5 127.0.0.1/32 md5
host all wire_clear 127.0.0.1/32 password
```

Set `ROC` to the compiler. Each compiler run is capped (`scripts/capped.sh`: 16 GB and a time limit in a systemd scope; on CI with `CI=true`, the time limit only). Temporary files and caches stay in `.tmp/` and `.cache/`.

## Release bundle

`scripts/bundle.sh [OUT]` writes `OUT/<hash>.tar.zst` (default `.tmp/bundle/`) and prints its URL under `URL_BASE` (default `https://github.com/Karakatiza666/roc-postgres-wire/releases/download/0.0.6`). Upload the file to that release. The package has no dependencies, so its bundle names no other URL.

## License

The Universal Permissive License (UPL), Version 1.0. See `LICENSE`.
