# basic-webserver

The adapters for basic-webserver 0.22.0 are `SqliteServer` (the platform's SQLite pool) and `PgServer` (PostgreSQL over the platform's `Tcp`).

## One `Conn` for each request

Make the `Conn` in the handler, once for each request. Let it go at the end of the handler (`conn.close!()`, or return: the stream closes when the last reference to it goes). Never keep a `Conn` in the context, in a list or in another value that lives longer than the request. Two handlers on one PostgreSQL session would mix their statements and their transactions. A `Conn` in the context compiles: this is a rule of these docs, not of the types.

<!-- snippet: docs/guide/snippets/webserver.roc#context -->
```roc
## The context holds the config only: plain data. Never a `Conn`, and never
## a list of them: two handlers on one session mix their statements.
Context : { pg : PgServer.Config }

```

<!-- snippet: docs/guide/snippets/webserver.roc#respond -->
```roc
## Make the `Conn` here, once for each request, and let it go at the end.
respond! = |_request, context| {
	conn = match Sql.connect!(PgServer.driver(context.pg)) {
		Ok(c) => c
		Err(Db(e)) => return unavailable!(e)
	}
	seen = conn.run!(owners({}))
	conn.close!()
	match seen {
		Ok(names) => text(200, Str.join_with(names, "\n"))
		# An error is a value: the server goes on. A `crash` would end the process.
		# Its text is for the log: it can name tables and values.
		Err(Db(e)) => {
			_ = Stderr.line!("internal error: ${Sql.error_text(e)}")
			text(500, "internal error")
		}
	}
}

## The process has at most 64 open TCP streams. The next connect is
## `Connection(..CapacityExhausted..)`: answer HTTP 503.
unavailable! : Sql.Error => Try(Server.Outcome, _)
unavailable! = |e| {
	_ = Stderr.line!("cannot connect: ${Sql.error_text(e)}")
	match e {
		Connection(why) if why.contains("CapacityExhausted") => text(503, "busy, try again")
		_ => text(500, "internal error")
	}
}

```

Each `PgServer` connect is a new login, about 5 ms on localhost. basic-webserver has no shared mutable value, so the package cannot keep a pool of sessions; a pool waits for a platform change (basic-webserver #274).

## A health check

`conn.ping!()` answers whether the database is there and the session is not in a transaction. On PostgreSQL it is one Sync ([`ping!`](postgres.md#ping)).

<!-- snippet: docs/guide/snippets/webserver.roc#health -->
```roc
## A health check: the database answers, and the session is not in a
## transaction. On PostgreSQL `ping!` is one Sync, with no statement.
health! : PgServer.Config => Try(Server.Outcome, _)
health! = |config| {
	conn : Sql.Conn(Pg)
	conn = match Sql.connect!(PgServer.driver(config)) {
		Ok(c) => c
		Err(Db(e)) => return unavailable!(e)
	}
	alive = conn.ping!()
	conn.close!()
	match alive {
		Ok({}) => text(200, "ok")
		Err(Db(e)) => {
			_ = Stderr.line!("health: ${Sql.error_text(e)}")
			text(503, "unavailable")
		}
	}
}

```

## At most 64 streams

The platform keeps at most 64 open TCP streams in one process, for all of the app's `Tcp` use. While 64 are open, the next `connect!` fails at once with a `Connection` error whose text names `CapacityExhausted`. Answer it with HTTP 503 (`unavailable!` above).

## `max_handlers`

basic-webserver runs at most `max_handlers` handlers at once (default 32) and queues the rest. Set `max_handlers` above the number of requests that should hold a `Conn` at once. With the default 32, the 33rd request waits in the queue; it does not get a 503. With 80, 64 requests hold a stream and the 65th gets a 503 at once:

<!-- snippet: docs/guide/snippets/webserver.roc#init -->
```roc
init! = || {
	pg : PgServer.Config
	pg = { host: "127.0.0.1", port: 5432, user: "app", database: "app", password: Env.var_str!(OsStr.from_str("PGPASSWORD")) ?? "" }
	# 80 handlers can run at once, so 64 requests that hold a `Conn` run
	# together, and the 65th gets HTTP 503 at once instead of a place in the queue.
	config =
		Server.default_config
			.with_listen({ host: "127.0.0.1", port: 8000 })
			.with_limits({ max_connections: 256, max_handlers: 80, max_queued_handlers: 64 })
	Ok({ config, context: { pg: pg } })
}

```

## A crash ends the whole server

A Roc `crash` in a handler ends the whole process, with every request in it: basic-webserver 0.22.0 does not answer 500 and go on. This includes the run-time crash of a statement that the translator refuses when the program runs (a chain that runs at run time; see [queries](queries.md#run-time-values)).

- Return errors as values in handlers (`Err(..)` or an HTTP 500 response). The server logs a handler's `Err` and goes on. Write the error's text (`Sql.error_text(e)`) to the log (stderr) and send a generic 500 body: the text can name tables, columns and values.
- Run the server under a supervisor that restarts it: for example systemd with `Restart=always`, or a container restart policy (`restart: always`).

## The SCRAM nonce

basic-webserver 0.22.0 has no random module. `PgServer` reads 12 bytes of `/dev/urandom` (through `File`) for each SCRAM login. A host with no `/dev/urandom` fails closed: the login is a `Connection` error that names the nonce. The driver never makes a nonce from the clock.

## SQLite

`SqliteServer.driver(pool)` uses the platform's pool. A statement runs on whichever pooled connection the platform leases; a transaction pins one connection. The platform sets `PRAGMA foreign_keys = ON` on every connection, so a migration that rebuilds a table is refused on the pool: apply the migrations with the basic-cli tool before the server starts ([migrations](migrations.md#sqlite-on-basic-webserver)). The busy guard (a statement on the outer `Conn` in a transaction body) is not refused yet on this driver ([transactions](transactions.md#do-not-use-the-outer-conn-in-the-body)).
