# The PostgreSQL driver

`roc-postgres-wire` (`postgres-wire/` in this repository) speaks PostgreSQL's protocol in pure Roc. `PgCli` (basic-cli) and `PgServer` (basic-webserver) give it the platform's TCP stream; `PgSession` is the part that both share.

| Item | What the driver does |
| --- | --- |
| Sessions | One session for each `Sql.connect!`; `conn.close!()` ends it |
| Statements | The extended protocol, the unnamed statement, text format. Every parameter has type OID 0, so the server infers each type; where it cannot, the SQL has a cast (`$1::TIMESTAMPTZ`) |
| Results | `int2`, `int4`, `int8`, `oid` as integers; `float4`, `float8` as floats; `bool`; `bytea` as bytes; the rest as text |
| Session settings | `client_encoding` UTF8, `DateStyle` ISO, `TimeZone` UTC |
| `sleep!` | Both drivers give it (`Sleep.millis!`) |

## No TLS

Neither platform's TCP has TLS, and the driver never sends `SSLRequest`.

- Every byte is plain text: statements, parameters, rows and the login. A person on the network path can read and change them.
- SCRAM-SHA-256 keeps the password off the wire. Without channel binding it does not protect the session.
- Use the driver only to a server on the same host (`127.0.0.1`), on a private network that you control, or through a local TLS tunnel that listens on `127.0.0.1` (for example `stunnel`, `ssh -L`, or a cloud provider's SQL proxy).
- Hosted PostgreSQL services that require TLS refuse the connection. A server with only `hostssl` rules refuses the login: there is no silent fallback to plain text.

## Login methods

| `pg_hba.conf` method | Default (`allow` absent) | `allow: [Scram, Md5]` | `allow: [Scram, Cleartext]` |
| --- | --- | --- | --- |
| `trust` | Logs in | Logs in | Logs in |
| `scram-sha-256` | Logs in | Logs in | Logs in |
| `md5` | `Connection` error that names `md5` and the option `allow` | Logs in | Refused |
| `password` (cleartext) | Refused the same way | Refused | Logs in |

Use `scram-sha-256` in `pg_hba.conf`; PostgreSQL deprecates `md5`. With no TLS, a false server or a person on the path can ask for `md5` or cleartext to get the password; the default answers only SCRAM, so the password is never sent. Name the other methods only for a server that you control on a network that you trust:

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres -->
```roc
password = Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? ""
# SCRAM-SHA-256 only: the default.
pg : Sql.Conn(Pg)
pg = Sql.connect!(PgCli.driver({ host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password })) ? |e| Db(e)
count = pg.run!(Sql.from(pg_notes).totals(|n| n.len()).ready()) ? |e| Db(e)
pg.close!()
# A server that still asks for md5: name it. Do not do this on a network you do not control.
legacy : PgCli.Config
legacy = { host: "127.0.0.1", port: 5432, user: "old", database: "app", password: password, allow: [Scram, Md5] }
```

## SCRAM passwords

The driver sends the password as its UTF-8 bytes and does not apply SASLprep. Use an ASCII password, or Unicode text that SASLprep does not change (NFKC, no mapped or prohibited characters). Else the login fails with "password authentication failed", and the error says that the driver does not apply SASLprep. It never logs in with a wrong password.

## After a `Connection` error, let the `Conn` go

After any `Connection` error from the stream (a read or a write failed, or timed out with no answer to the cancel request), the session is out of step with the server: the next statement can read the reply of the last one. Do not use that `Conn` again. Let it go and connect again. A server error (`Server(..)`) and a `Timeout` are different: the session stays usable.

## Statement timeouts and cancel requests

There are two limits. The first is the server's, and it is the one to set:

| Option | Where it acts | What happens |
| --- | --- | --- |
| `statement_timeout` (ms) | The server: the driver sends it as a parameter of the login, so it costs no round trip. Both drivers | A longer statement ends with `Timeout("canceling statement due to statement timeout (SQLSTATE 57014)")`. The session goes on. In a transaction, the transaction fails as at any error, and `transaction!` rolls it back |
| `cancel_after` (ms, `PgCli` only; default 120,000) | The driver: the longest wait for a read of the stream | The driver sends a cancel request on a second TCP connection and waits 10 s more. The statement ends with `Timeout("canceling statement due to user request (SQLSTATE 57014)")`, and the session goes on. With no answer, `Connection`: let the `Conn` go |
| (none) on `PgServer` | basic-webserver's own timeout of 30 s on each read | As `cancel_after`, after 30 s, and the driver reads once more for 30 s |

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres_timeout -->
```roc
# The server ends a statement after 30 s; the driver sends a cancel request when a read waits 60 s.
timed : PgCli.Config
timed = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password, statement_timeout: 30_000, cancel_after: 60_000 }
```

Make `cancel_after` longer than `statement_timeout`, and on basic-webserver keep `statement_timeout` under 30 s: then the server's limit acts first, and the cancel request is the net under it. A role's setting is the same limit for every session of the role: `ALTER ROLE app SET statement_timeout = '30s'`. A migration tool that runs long `CREATE INDEX` statements needs a config with a longer limit, or none.

`Timeout` comes from SQLSTATE 57014 (`query_canceled`), so a statement that an administrator cancels (`pg_cancel_backend`) is `Timeout` too. A cancel request that reaches the server just after the statement ended can stop the next statement of the session, if one started by then; PostgreSQL's own clients have the same limit.

## Text order follows the database's collation

The package writes `TEXT` with no `COLLATE`, so a text column takes the database's collation. Equality is exact on every collation that PostgreSQL makes by default (deterministic), but `<`, `>`, `min_of`, `max_of` and `ORDER BY` on text follow the collation's locale. In a database made with a language locale (`en_US.utf8`, the default of the `postgres` Docker image) `'B'` sorts after `'a'`, while Roc sorts by bytes (`'B'` before `'a'`). For Roc's order, make the database with the `C` locale:

```sh
initdb --locale=C --encoding=UTF8 ..
# or, in an existing cluster:
psql -c "CREATE DATABASE app LOCALE 'C' ENCODING 'UTF8' TEMPLATE template0"
```

The package's own tests run on such a database. A `COLLATE "C"` on each text column is a planned change.

## The busy guard costs one round trip

A statement that does not come through a transaction's `tx` first sends a Sync alone and reads the session's transaction status. When the session is in a transaction, the statement fails with `Busy(InTransaction)` (see [transactions](transactions.md#do-not-use-the-outer-conn-in-the-body)). The probe costs one more round trip, about 50 µs on localhost. A statement inside a transaction sends no probe.

There is one probe for each flight, not for each statement: an `atomic()` payload, or a sequence of reads, is the probe and one flight, 2 round trips for any number of statements ([queries](queries.md#sequences-and-round-trips)). A script is the probe and one simple-protocol Query.

## `ping!`

`conn.ping!()` checks that the session is alive and not inside a transaction: `Ok({})`, `Err(Busy(InTransaction))`, or the error of the stream (`Connection(..)` after the server ended the session). On these drivers it is one Sync, with no statement; on a driver without `status!` it runs `SELECT 1`. It is a method of `Conn` only, not of `Tx`. For a health endpoint, see [basic-webserver](basic-webserver.md#a-health-check).

## A driver of your own

A driver is a record of effects, `Dialect.Driver`: `acquire!` opens a connection, `shutdown!` ends the driver, and `sleep!` waits about `ms` milliseconds. The package works without `sleep!`, but a PostgreSQL driver must give it: the migration runner waits with it between tries of its advisory lock (every 50 ms, up to 10 minutes). Without it, the runner tries again at once, with no wait, and uses a CPU core while another runner holds the lock.

A connection (`Dialect.Connection`) has three optional fields; without them the runner falls back: `run_all!` (several requests in one round trip; without it `BEGIN`, each request, `COMMIT`), `script!` (a text of several statements; without it a script is `Unsupported`) and `status!` (the session's transaction status; without it `ping!` runs `SELECT 1`). A transaction's `Dialect.Pinned` has `run_all!` and `script!` too. Give each connection and pinned record that you build its type, as a named value: `connection : Dialect.Connection`, and inside `begin!` `pinned : Dialect.Pinned`. Without the annotation the record's type has no optional fields, and putting it in a `Dialect.Driver` is a type error ("This record has no run_all! field"). A record written directly as the result of a function whose annotation names the type is not always enough: name the inner `Pinned` too.

<!-- snippet: docs/guide/snippets/driver.roc#driver -->
```roc
## `acquire!` opens a connection, `shutdown!` ends the driver, and `sleep!`
## waits about `ms` milliseconds. `sleep!` is optional, but a PostgreSQL
## driver must give it: the migration runner waits with it between tries of
## its lock. Without it the runner tries again at once, with no wait.
with_sleep : Dialect.Driver -> Dialect.Driver
with_sleep = |inner| {
	acquire!: inner.acquire!,
	shutdown!: inner.shutdown!,
	sleep!: |ms| {
		_ = Sleep.millis!(ms)
		{}
	},
}

```
