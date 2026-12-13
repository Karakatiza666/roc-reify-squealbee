# Transactions

`conn.transaction!(options, |tx| ..)` sends `BEGIN`, runs the body, then `COMMIT`. The body gets a `Sql.Tx(db)`, a different type from `Sql.Conn(db)`: `tx.run!` runs a statement in the transaction, `tx.savepoint!` nests, and a transaction cannot start on a `Tx`. The body's error is `Db(e)` for a database error or `App(e)` for your own; either one sends `ROLLBACK` and is the result. `tx.run!` gives its error tagged already, `Try(out, [Db(Sql.Error)])`, so `tx.run!(q)?` passes it on as it is. A helper that takes a `Sql.Tx(db)` returns `Try(a, [Db(Sql.Error)])` too, or a union with its own `App(..)`: then the body calls it with `?` as well.

<!-- snippet: guide/snippets/transactions.roc#body -->
```roc
## The body gets `tx`, never the outer `conn`: every statement goes through `tx.run!`.
transfer! : Sql.Conn(Pg), Str, Str, I64 => Try({}, [Db(Sql.Error), App([Insufficient]), TooManyRetries(Sql.Error)])
transfer! = |conn, from, to, amount| conn.transaction!(
	{ isolation: Serializable },
	|tx| {
		balance = tx.run!(balance_of(from))?
		if (balance.first() ?? 0) < amount {
			Err(App(Insufficient))
		} else {
			_ = tx.run!(move(from, -amount))?
			_ = tx.run!(move(to, amount))?
			Ok({})
		}
	},
)

```

| Option (`Sql.TxOptions`) | Default | What it does |
| --- | --- | --- |
| `retries` | 3 | How many more times the body runs after a conflict |
| `isolation` | `Default` | `ReadCommitted`, `RepeatableRead`, `Serializable`: PostgreSQL's level on `BEGIN`. SQLite ignores it |
| `sqlite_mode` | `Immediate` | `Deferred`, `Exclusive`. PostgreSQL ignores it |
| `read_only` | `Bool.False` | `READ ONLY` on PostgreSQL; `BEGIN DEFERRED` with `PRAGMA query_only` on SQLite |

`atomic()` on a statement, and a write split into several statements, run in a savepoint inside a transaction.

## Do not use the outer `Conn` in the body

The body can see the outer `conn`, because Roc has no way to hide it. A statement on `conn` is not part of the transaction.

<!-- snippet: guide/snippets/transactions.roc#captured -->
```roc
## Wrong: the body uses the outer `conn`. That statement is not part of the
## transaction. It type-checks with no `map_err`, since `conn.run!` gives
## `[Db(Sql.Error)]` as `tx.run!` does, and it is still wrong. On PostgreSQL
## it fails with `Busy(InTransaction)`; on the SQLite drivers of basic-cli and
## basic-webserver it is not refused yet.
wrong! : Sql.Conn(Pg), Str => Try({}, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
wrong! = |conn, owner| conn.transaction!(
	{},
	|tx| {
		_ = tx.run!(move(owner, 1))?
		_ = conn.run!(log_line(owner))?
		Ok({})
	},
)

```

| Driver | What a statement on the outer `Conn` does in a body |
| --- | --- |
| PostgreSQL (`PgCli`, `PgServer`) | Fails with `Busy(InTransaction)`; not retried |
| SQLite on basic-cli (`SqliteCli`) | Not refused yet: it runs inside the transaction (one connection) |
| SQLite on basic-webserver (`SqliteServer`) | Not refused yet: it runs on another pooled connection, outside the transaction, and can wait for the transaction's lock |

The SQLite drivers refuse it when the platforms tell a driver that a connection is in a transaction (requested as basic-cli #560 and basic-webserver #272).

## A body that goes on after a failed statement

PostgreSQL and SQLite differ here:

| Engine | After a failed statement in a transaction |
| --- | --- |
| PostgreSQL | The transaction is aborted. A body that ignores the error and returns `Ok` gets `ROLLBACK` for its `COMMIT`: the result is `Err(Db(RolledBack))`, and nothing is written |
| SQLite | The transaction goes on; the other statements are written |

The portable way: put a statement that may fail in `tx.savepoint!`. On its error the transaction goes back to the savepoint (`ROLLBACK TO`) and can go on, on both engines. `savepoint!` needs the capability `savepoints`, which PostgreSQL, SQLite, MySQL and SQL Server have and DuckDB has not ([DuckDB](duckdb.md)).

<!-- snippet: guide/snippets/transactions.roc#savepoint -->
```roc
## A statement that may fail, in a savepoint: on its error the transaction
## goes back to the savepoint and can go on, on PostgreSQL and SQLite alike.
## Without the savepoint, PostgreSQL aborts the transaction and answers the
## `COMMIT` with `ROLLBACK`: the result is `Err(Db(RolledBack))`.
open_or_skip! : Sql.Conn(Pg), Str => Try(Bool, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
open_or_skip! = |conn, owner| conn.transaction!(
	{},
	|tx| {
		opened = tx.savepoint!(|s| s.run!(log_line(owner)))
		_ = tx.run!(move(owner, 0))?
		Ok(opened.is_ok())
	},
)

```

## Retries run the body again

A serialisation failure (`40001`), a deadlock (`40P01`), `SQLITE_BUSY` or `SQLITE_BUSY_SNAPSHOT`, at `BEGIN`, in the body or at `COMMIT`, rolls back and runs the whole body again, up to `retries` more times; then the result is `TooManyRetries(last error)`. The wait between runs is 10 ms, doubled each time, at most 1 s.

Everything in the body runs again: an HTTP call, a message, a log line. Keep such effects out of the body, or look at `tx.attempt()` (1 on the first run).

<!-- snippet: guide/snippets/transactions.roc#retry -->
```roc
## A serialisation failure or a deadlock runs the whole body again. Effects
## other than database work repeat too: keep them out of the body, or look
## at `tx.attempt()` (1 on the first run).
counted! : Sql.Conn(Pg), Str, (Str => {}) => Try(U64, [Db(Sql.Error), App([]), TooManyRetries(Sql.Error)])
counted! = |conn, owner, log!| conn.transaction!(
	{ isolation: Serializable, retries: 5 },
	|tx| {
		if tx.attempt() > 1 {
			log!("retry ${tx.attempt().to_str()} for ${owner}")
		}
		_ = tx.run!(move(owner, 1))?
		Ok(tx.attempt())
	},
)

```
