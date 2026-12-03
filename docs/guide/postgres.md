# The PostgreSQL driver

`roc-postgres-wire` (`postgres-wire/` in this repository) speaks PostgreSQL's protocol in pure Roc. `PgCli` (basic-cli) and `PgServer` (basic-webserver) give it the platform's TCP stream; `PgSession` is the part that both share.

| Item | What the driver does |
| --- | --- |
| Sessions | One session for each `Sql.connect!`; `conn.close!()` ends it |
| Statements | The extended protocol, the unnamed statement, text format. Every parameter has type OID 0, so the server infers each type; where it cannot, the SQL has a cast (`$1::TIMESTAMPTZ`) |
| Results | `int2`, `int4`, `int8`, `oid` as integers; `float4`, `float8` as floats; `bool`; `bytea` as bytes; an array as the text of a JSON array ([types](types.md#lists-on-postgresql)); the rest as text |
| Session settings | `client_encoding` UTF8, `DateStyle` ISO and `TimeZone` UTC are startup parameters; `application_name` and `settings` from the config ([below](#session-settings)) |
| `sleep!` | Both drivers give it (`Sleep.millis!`) |

## The config

`PgCli.Config` and `PgServer.Config` (the same fields, except the two that only `PgCli` has):

| Field | Default | What it does |
| --- | --- | --- |
| `host`, `port`, `user`, `database`, `password` | (required) | Where and how to log in. `password` is sent only when the server asks |
| `allow` | `[Scram]` | The password methods the driver answers ([Login methods](#login-methods)) |
| `require_password` | `Bool.False` | `Bool.True` refuses a server that lets the login in with no password (`trust`) |
| `statement_timeout` | the server's | Milliseconds; the server ends a longer statement ([Statement timeouts](#statement-timeouts-and-cancel-requests)) |
| `application_name` | none | The session's name in `pg_stat_activity` and in the server's log |
| `settings` | `[]` | Run-time parameters sent at login ([Session settings](#session-settings)) |
| `cancel_after` (`PgCli` only) | 120,000 | Milliseconds; the longest wait for a read before the driver sends a cancel request |
| `connect_timeout` (`PgCli` only) | 10,000 | Milliseconds; the longest wait for a TCP connection, the session's and a cancel request's. `PgServer` has the platform's 30 s |

A byte 0 in `user`, `database`, `password`, `application_name` or a setting is `Connection("the user contains the byte 0")` (the field's name), before any byte is sent: it would end the text early in the login message.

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

With `require_password: Bool.True`, a `trust` login is refused with `Connection("authentication failed: the server let this login in with no password (trust), and the login requires one (`require_password`)")`. Set it when the server must check the password, so that a `pg_hba.conf` mistake, or a false server, does not log the app in silently.

Use `scram-sha-256` in `pg_hba.conf`; PostgreSQL deprecates `md5`. With no TLS, a false server or a person on the path can ask for `md5` or cleartext to get the password; the default answers only SCRAM, so the password is never sent. Name the other methods only for a server that you control on a network that you trust:

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres -->
```roc
password = Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? ""
# SCRAM-SHA-256 only: the default.
pg : Sql.Conn(Pg)
pg = Sql.connect!(PgCli.driver({ host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password }))?
count = pg.run!(Sql.from(pg_notes).totals(|n| n.len()).ready())?
pg.close!()
# A server that still asks for md5: name it. Do not do this on a network you do not control.
legacy : PgCli.Config
legacy = { host: "127.0.0.1", port: 5432, user: "old", database: "app", password: password, allow: [Scram, Md5] }
```

## Session settings

`application_name` names the session in `pg_stat_activity`. `settings` are run-time parameters that the driver sends with the login, in order, so they cost no round trip: `search_path`, `lock_timeout`, `idle_in_transaction_session_timeout`, `work_mem`, an extension's `pg_trgm.similarity_threshold`.

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres_settings -->
```roc
# The session's schemas and lock limit, its name in pg_stat_activity, and no login without a password.
worker : PgCli.Config
worker = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: password, application_name: "shop-worker", settings: [("search_path", "shop, public"), ("lock_timeout", "5s")], require_password: Bool.True }
```

| Setting | Result |
| --- | --- |
| A name of letters, digits, `_` and `.` | Sent. A name the server does not know, or a value it refuses, fails the login with the server's error (`Server(Other({ code: "42704", .. }))`) |
| A name with another character | `Connection("the setting \"search path\" is not allowed: a name is letters, digits, `_` and `.`")` |
| `user`, `database`, `options`, `replication`, `client_encoding`, `DateStyle`, `TimeZone`, `statement_timeout`, `application_name` (any case) | `Connection("the setting \"TimeZone\" is not allowed: <why>")`: the driver sets these itself, or they have their own field. `options` is a second syntax for the same thing (give each `-c` item as a setting); `replication` starts a protocol the driver does not speak |

A setting of `search_path` makes a table of `Sql.table("users")` resolve in the first schema of the path that has it. The server's own `SET` and `ALTER ROLE app SET search_path = ..` do the same; the setting in the config needs no extra statement. For the tables of several schemas, see [Schemas and `search_path`](#schemas-and-search_path).

## Schemas and `search_path`

There are two ways to keep tables in schemas other than `public`:

| Way | Statements write | Use it when |
| --- | --- | --- |
| `Sql.table("users")` and the setting `search_path` | `"users"`: the server finds it in the path | All the app's tables are in one schema, chosen per deployment |
| `Sql.table_in("app", "users")` | `"app"."users"`, in every statement, the DDL and the plans | The app reads tables of several schemas, or two schemas have a table of one name |

`Sql.table_in` needs the capability `schemas`, which only PostgreSQL has for now: on another dialect it is a type error (`tests/must-not-compile/table_in_sqlite.roc`). An empty schema stops the build.

<!-- snippet: docs/guide/snippets/schemas.roc#tables -->
```roc
User : { id : I64, email : Str }

Entry : { id : I64, user : I64, what : Str }

# `"app"."users"` and `"audit"."entries"` in every statement and in the DDL.
users : Sql.Table(Pg, User, { email : Str })
users = Sql.table_in("app", "users")

entries : Sql.Table(Pg, Entry, { user : I64, what : Str })
entries = Sql.table_in("audit", "entries")

schema : List(Sql.Defined(Pg))
schema = [
	users.define().identity(|u| u.id).unique(|u| u.email).done(),
	entries.define().identity(|e| e.id).references(|e| e.user, users, |u| u.id, Cascade).done(),
]

# A join across the two schemas.
history : Str -> Sql.Prepared(Pg, List({ email : Str, what : Str }))
history = |email| Sql.from(users).join(entries, |u, e| e.user == u.id).filter(|(u, _)| u.email == email).select(|(u, e)| { email: u.email, what: e.what }).ready()
```

- The names the package gives keys and indexes (`users_pkey`, `users_email_unique`, `entries_user_fkey`) use the bare table name: they live in the table's schema, so `app.users` and `audit.users` may both have a `users_email_unique`.
- `Sql.unique_columns` names a table of a schema `app.users`. When two tables of the list have the key name the server reports, the schema and table of the error (`info.schema`, `info.table`) decide.
- A table's identity is its schema and its name. Warnings, drift and the plan tool's renames write it `app.users`.
- A plan that makes the first table of a schema writes `CREATE SCHEMA IF NOT EXISTS "app"` before it. A plan never drops a schema ([Migrations](migrations.md#tables-of-schemas)).
- `verify!` reads every schema but PostgreSQL's own, and compares the tables of the session's schema (`current_schema()`, where the tables of `Sql.table` are) and of the schemas the definitions name. A table of another schema is not drift.
- Plugin transforms (soft delete, tenancy) see a table by its bare name: a shape of `users` applies to `app.users` and `audit.users` alike.
- A CTE has no schema: a `Sql.table_in` handle given to `with_cte` is refused.

## From a URL

`PgCli.from_url` and `PgServer.from_url` read a libpq connection URL into a config, for an app that gets its database from the environment:

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres_url -->
```roc
# DATABASE_URL=postgresql://app:secret@127.0.0.1:5432/app?application_name=shop&options=-c%20search_path%3Dshop
url = Env.var_str!(OsStr.from_str("DATABASE_URL")) ?? "postgresql://app@127.0.0.1/app"
from_url : PgCli.Config
from_url = PgCli.from_url(url) ? |e| Config(e)
```

| Part | Meaning |
| --- | --- |
| `postgresql://` or `postgres://` | Required |
| `user:password@` | Percent-decoded (`%40` for `@`). The user is required |
| `host:port` | One host; `[::1]` for IPv6. Port 5432 when left out |
| `/database` | The user's name when left out |
| `?application_name=..` | The field `application_name` |
| `?options=-c%20name%3Dvalue%20..` | Only `-c name=value` items (`\` escapes a space in a value). `statement_timeout` becomes the field (`30s`, `500ms`, `5min`, or ms), the others `settings`, checked as above |
| `?connect_timeout=5` | Whole seconds, 1 or more. `PgCli` only: `PgServer.from_url` refuses it (the platform's 30 s) |
| `?sslmode=disable`, `allow`, `prefer` | Accepted; the driver has no TLS, so the session is plain text |

Everything else is `Err(InvalidUrl(why))`, where `why` names the part: another query key (the driver never ignores an option silently), `sslmode=require`, `verify-ca` or `verify-full`, several hosts (`h1,h2`), no host or a host that starts with `/` (a Unix socket), a key given twice, a bad `%` escape, a refused setting. The URL holds the password: read it from the environment, never from the source.

## Behind PgBouncer

PgBouncer in transaction pooling mode (`pool_mode = transaction`) gives each transaction, or each statement outside one, any server connection of its pool. The driver's own session parameters are startup parameters that PgBouncer tracks, so every server connection gets them. The rows marked "checked" ran with PgBouncer 1.26.1 in transaction mode in front of PostgreSQL 15 (`scripts/pg_bouncer.sh` and `adapters/postgres/tests/driver.roc`); the others are from PgBouncer's documentation:

| Item | Rule | Source |
| --- | --- | --- |
| `TimeZone`, `application_name` (and `client_encoding`, `DateStyle`) | Tracked by PgBouncer: they hold on every statement | Checked |
| `statement_timeout` | PgBouncer refuses a startup parameter it does not track: `Server(Other({ code: "08P01", message: "unsupported startup parameter: statement_timeout" }))`. Leave the option out and set it on the role (`ALTER ROLE app SET statement_timeout = '30s'`) | Checked (the refusal) |
| `search_path` and other `settings` | Refused the same way, unless PgBouncer names them in `track_extra_parameters` (1.20+; for example `track_extra_parameters = search_path`), or set them on the role | Checked (`search_path` tracked, `lock_timeout` refused) |
| Busy guard | Works: a transaction keeps its server connection, and the probe reports it | Checked |
| `SET TimeZone = 'UTC'` of `Postgres`' `on_connect` | Not sent by `PgCli` and `PgServer`: their login sends `TimeZone` as a startup parameter, and the connection names the statement in `preset`, so `Sql.connect!` sends no statement | Checked (no write at connect; `TimeZone` is `UTC`) |
| [Named statements](#named-statements) (`conn.prepare!`) | Work. `prepare!` sends Close, then Parse: PgBouncer 1.26.1 closes a client that parses a name it already prepared ("prepared statement name is already in use"). With `max_prepared_statements` above 0 (200 is PgBouncer's default since 1.22) PgBouncer prepares the statement on each server connection itself. With 0, a server connection that lacks the name answers 26000, and the driver prepares and runs the statement in one write, which PgBouncer keeps on one server connection | Checked with 200 and with 0: 1,000 runs give their rows; a second `prepare!` of a name; a run on the other server connection of the pool |
| Flights (`run_all!`, [queries](queries.md#sequences-and-round-trips)) | Work: a flight ends with one Sync, so PgBouncer keeps it on one server connection. An `atomic()` flight whose third insert fails keeps none; two reads are one flight (2 round trips with the busy guard) | Checked |
| `SET` in a plugin's `on_connect` | Reaches one server connection only: use `SET LOCAL` inside a transaction, or the role | Documentation |
| [Migrations](migrations.md) | Connect directly to PostgreSQL, not through PgBouncer: the runner holds a session advisory lock between its transactions, and transaction mode keeps no session state | Documentation |
| TLS to a remote server | A PgBouncer on `127.0.0.1` with `server_tls_sslmode = verify-full` is a TLS tunnel for the driver | Documentation |

## Named statements

`conn.prepare!(p)` prepares the statements of `p` on the session under a name, and gives a `Conn` that knows the names. From then on, `run!` of a statement with the same text sends only its values (Bind and Execute): the server does not parse or plan the text again. Use it in a worker that runs one statement many times. `p`'s values only fill the text, so any value does (`note_by_id(0)`).

<!-- snippet: docs/guide/snippets/connect_cli.roc#postgres_prepare -->
```roc
note_by_id : I64 -> Sql.Prepared(Pg, Try(Note, [NotFound]))
note_by_id = |id| Sql.from(pg_notes).filter(|n| n.id == id).ready_one()

## A worker that reads many notes by id: the server parses the text once.
bodies_of! : Sql.Conn(Pg), List(I64) => Try(List(Str), [Db(Sql.Error)])
bodies_of! = |conn, ids| {
	named = conn.prepare!(note_by_id(0))?
	var $out = []
	for id in ids {
		match named.run!(note_by_id(id))? {
			Ok(note) => {
				$out = $out.append(note.body)
			}
			Err(NotFound) => {}
		}
	}
	Ok($out)
}

```

| Item | Rule |
| --- | --- |
| Name | `r` and the first 24 hex digits of the text's SHA-256: one text has one name on the session. A second `prepare!` of the same text on the returned `Conn` sends nothing; on another `Conn` of the same session it prepares the text again under its name (Close, then Parse, in one round trip) |
| How long | Until the session ends. The `Conn` before `prepare!` does not use the names; a `Tx` of the returned `Conn` does |
| Lost names | After `DEALLOCATE ALL` or `DISCARD ALL` the server answers 26000; the driver prepares the text again and runs it once more, in one round trip |
| Flights | The steps of an `atomic()` payload and of a sequence of reads go in one flight (`run_all!`) with unnamed statements, as without `prepare!` ([queries](queries.md#sequences-and-round-trips)) |
| Scripts | `Sql.Unchecked.script` ([queries](queries.md#scripts)) is not prepared |
| A table changes | The server plans the statement again by itself. A migration that changes the type of a column that a prepared read gives makes the server answer 0A000 ("cached plan must not change result type", PostgreSQL's documentation): open a new session after such a migration |
| Other drivers | A driver without `prepare!` and `execute_named!` (`Dialect.Connection`) gives the connection back unchanged, and the statements run as before |

## SCRAM passwords

The driver sends the password as its UTF-8 bytes and does not apply SASLprep. Use an ASCII password, or Unicode text that SASLprep does not change (NFKC, no mapped or prohibited characters). Else the login fails with "password authentication failed", and the error says that the driver does not apply SASLprep. It never logs in with a wrong password.

## After a `Connection` error, let the `Conn` go

After any `Connection` error from the stream (a read or a write failed, or timed out with no answer to the cancel request), the session is out of step with the server: the next statement can read the reply of the last one. Do not use that `Conn` again. Let it go and connect again. A server error (`Server(..)`) and a `Timeout` are different: the session stays usable.

## Server errors

The drivers keep every field of the server's ErrorResponse that an app can act on: `detail`, `hint`, `position`, `context`, `schema`, `table`, `column`, `data_type` and `constraint`, besides the SQLSTATE and the message. `s.info()` gives them, on the `s` of `Err(Db(Server(s)))`, and `Sql.error_text(e)` writes them one to a line ([Errors](errors.md#what-the-server-said)). The message is the server's own text, in the server's language (`lc_messages`); the names are in their fields, so `Unique`, `ForeignKey` and `Check` carry the constraint's name and `NotNull` the column in any language.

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

`conn.ping!()` checks that the session is alive and not inside a transaction: `Ok({})`, `Err(Db(Busy(InTransaction)))`, or the error of the stream (`Connection(..)` after the server ended the session). On these drivers it is one Sync, with no statement; on a driver without `status!` it runs `SELECT 1`. It is a method of `Conn` only, not of `Tx`. For a health endpoint, see [basic-webserver](basic-webserver.md#a-health-check).

## A driver of your own

A driver is a record of effects, `Dialect.Driver`: `acquire!` opens a connection, `shutdown!` ends the driver, and `sleep!` waits about `ms` milliseconds. The package works without `sleep!`, but a PostgreSQL driver must give it: the migration runner waits with it between tries of its advisory lock (every 50 ms, up to 10 minutes). Without it, the runner tries again at once, with no wait, and uses a CPU core while another runner holds the lock.

A connection (`Dialect.Connection`) has three optional fields; without them the runner falls back: `run_all!` (several requests in one round trip, [queries](queries.md#sequences-and-round-trips); without it `BEGIN`, each request, `COMMIT`), `script!` (a text of several statements, [queries](queries.md#scripts); without it a script is `Unsupported`) and `status!` (the session's transaction status; without it `ping!` runs `SELECT 1`). A transaction's `Dialect.Pinned` has `run_all!` and `script!` too. Give each connection and pinned record that you build its type, as a named value: `connection : Dialect.Connection`, and inside `begin!` `pinned : Dialect.Pinned`. Without the annotation the record's type has no optional fields, and putting it in a `Dialect.Driver` is a type error ("This record has no run_all! field"). A record written directly as the result of a function whose annotation names the type is not always enough: name the inner `Pinned` too.

A reply (`Dialect.Reply`) has one optional field, `columns`: the reply's columns in order, each `{ name, type_name }` with the engine's name of its type (`int8`, `text`, `int4[]`; this package's PostgreSQL drivers give `oid:<n>` for a type they do not name). A driver that gives it lets `Sql.Unchecked.query` check a reply's shape also when it has no rows, and `Sql.Unchecked.rows` name the columns of an empty reply ([queries](queries.md#raw-sql-sqlunchecked)); without it only duplicate column names are checked. Give a reply that a helper builds its type (`Dialect.Reply`), as for the connection.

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
