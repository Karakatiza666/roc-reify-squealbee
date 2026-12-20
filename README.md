# roc-reify-squealbee

A typed query builder for PostgreSQL (15 and newer) and SQLite (3.37 and newer), with drivers for both, for the `reify` fork of Roc. It also writes the SQL, the types and the migrations of DuckDB 2.0.1, MySQL 8.4 and SQL Server 2022, for a driver of your own. You write queries as plain Roc lambdas over plain records. The compiler gives each lambda to a translator, which writes the SQL for the one dialect that the table's type names, at compile time. Run-time values are always bound parameters. Dialects and plugins are open: a third party adds a dialect, a function, a column type or a statement transform with no change to the package.

Version 0.0.6.

## Example

<!-- snippet: guide/snippets/readme_example.roc#example -->
```roc
# A function's type annotation is optional: the commented one can be left out.
Pg : Postgres.Db({})

# Each row names itself in its key, so `p.author == a.id` is checked: an
# author's key is never a post's. `parser_for : _` lets a read return the row.
Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

# top_posts : I32, U64 -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
top_posts = |min, n|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.score >= min)
		.order_by(|(p, _)| p.score, Desc)
		.limit(n)
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

```

## Tutorial

New to squealbee? The [tutorial](tutorial/README.md) is seven short apps that run on in-memory SQLite, with no server. Each one adds one idea, from a first table to transactions.

## The guide

The [guide index](guide/README.md) lists every section of every page. The [API reference](https://karakatiza666.github.io/roc-reify-squealbee/) gives each function and type of the five packages, from their doc comments (`roc docs`); the workflow `.github/workflows/docs.yml` builds it from `main`, and `scripts/api_docs.sh` builds the same pages locally, into `.tmp/api-docs/`.

| Page | Topics |
| --- | --- |
| [Setup](guide/setup.md) | The compiler, the bundles and their URLs, database types, connect, notes on this compiler |
| [Queries](guide/queries.md) | Reads, joins, aggregates, subqueries, run-time values, shared bases, dynamic statements, raw SQL (`Sql.Unchecked`) |
| [Writes](guide/writes.md) | Insert, upsert, update, delete, returning |
| [Keys and foreign keys](guide/keys.md) | Typed keys (`Sql.Key(Author)`), generated and given keys, the type of a key column, foreign keys and their actions, composite keys, many to many |
| [Types](guide/types.md) | Column types for each dialect, `Postgres.Timestamptz`, `Sql.Numeric` on each dialect, native enum columns, lists, dates on SQLite |
| [Transactions](guide/transactions.md) | `transaction!`, savepoints, retries, the outer `Conn` |
| [Migrations](guide/migrations.md) | Snapshot and files, the CI check, deploy, `no-transaction` sections, plugin setup |
| [Plugins](guide/plugins.md) | Plugin fields, shapes, the schema module, setup statements, config checks |
| [SQLite](guide/sqlite.md) | What differs on SQLite: the capabilities `json1` and `right_join`, no `Dec`, no `DEFAULT` in `VALUES`, the guard of an upsert with a repeated key, rebuild migrations, server errors, scripts, no `Sql.Numeric` |
| [Dialects and drivers](guide/dialects.md) | No driver for DuckDB, MySQL and SQL Server: a driver of your own or `to_sql()`; the 17 gaps of release 0.0.2 on each dialect; what a dialect of your own gives (`Spec`, `Adapter`, `Migrations`) |
| [PostgreSQL driver](guide/postgres.md) | TLS, login methods, SCRAM, errors, timeouts, the busy guard, drivers of your own |
| [DuckDB](guide/duckdb.md) | What differs on DuckDB 2.0.1: one writer process, no savepoints, aborted transactions, foreign key actions, identity as a sequence, upserts, migrations that copy a table, server errors, schemas, `DECIMAL`, lists, enums, scripts |
| [MySQL](guide/mysql.md) | What differs on MySQL 8.4: `Sql.create` and not `Sql.schema_text`, no `RETURNING`, `on_duplicate_key` on any unique key, binary text, long key values, DDL that is not transactional and what to do after a failed section, server errors, schemas as databases, `DECIMAL`, `Mysql.enum_type`, scripts |
| [SQL Server](guide/mssql.md) | What differs on SQL Server 2022: trailing spaces in text comparison (the one exception), `OUTPUT` and `MERGE`, identity as a sequence, no read-only transaction, transactional migrations with `sp_getapplock`, server errors, schemas, `DECIMAL`, scripts |
| [basic-webserver](guide/basic-webserver.md) | One `Conn` per request, 64 streams, `max_handlers`, crashes, the nonce |
| [Errors](guide/errors.md) | Every build-time error with its message and fix; the run-time errors |

Each Roc block in this README and in the guide is a file under `guide/snippets/` (or a cut of one). `scripts/all_tests.sh` compiles each file and fails when the text here differs from it.

## Known limits

Read these before you use the package.

| Limit | What it means for you | More |
| --- | --- | --- |
| Needs the `reify` fork of Roc | The upstream compiler cannot build the package. Use the pinned fork nightly, `nightly-reify-2026-12-16-874f20a` (`.roc-version`) | [Setup](guide/setup.md) |
| No TLS for PostgreSQL | Every byte to PostgreSQL is plain text. Use the driver only on the same host, on a private network that you control, or through a local TLS tunnel (`stunnel`, `ssh -L`, a cloud SQL proxy). Services that require TLS refuse the connection | [PostgreSQL driver](guide/postgres.md#no-tls) |
| No PostgreSQL pool on basic-webserver | Each request makes its own `Conn`: one login per request (about 5 ms on localhost). At most 64 open streams per process: the 65th connect is a `CapacityExhausted` error, which you answer with HTTP 503 | [basic-webserver](guide/basic-webserver.md) |
| A handler crash ends the basic-webserver process | A Roc `crash` in any handler stops the whole server. Return errors as values, and run the server under a supervisor that restarts it | [basic-webserver](guide/basic-webserver.md#a-crash-ends-the-whole-server) |
| No busy guard on the platforms' SQLite drivers | A transaction body that uses the outer `Conn` is refused on PostgreSQL (`Busy(InTransaction)`), but not yet on `SqliteCli` and `SqliteServer`. It waits for platform changes (basic-cli #560, basic-webserver #272) | [Transactions](guide/transactions.md#do-not-use-the-outer-conn-in-the-body) |
| SQLite rebuild migrations on basic-webserver | The pool keeps foreign keys on, so a migration that rebuilds a table is refused there. Apply SQLite migrations with the basic-cli tool before the server starts | [Migrations](guide/migrations.md#sqlite-on-basic-webserver) |
| PostgreSQL on basic-webserver: the driver's own wait is 30 s | The driver sends a cancel request when a read waits the platform's fixed 30 s. Give the config a `statement_timeout` under 30 s, so that the server ends a long statement first | [PostgreSQL driver](guide/postgres.md#statement-timeouts-and-cancel-requests) |
| PostgreSQL text order follows the database's locale | `ORDER BY` and `<` on text sort as in Roc (by bytes) only in a database made with the `C` locale. Equality is exact on any default collation | [PostgreSQL driver](guide/postgres.md#text-order-follows-the-databases-collation) |
| SCRAM without SASLprep | Use an ASCII password for PostgreSQL logins | [PostgreSQL driver](guide/postgres.md#scram-passwords) |


## Development

| Item | Value |
| --- | --- |
| Compiler | the `reify` branch of [Karakatiza666/roc](https://github.com/Karakatiza666/roc) at `874f20a2fe` (`nightly-reify-2026-12-16-874f20a`), pinned in `.roc-version` |
| Engines in CI | PostgreSQL 15; PostgreSQL 15 with pgvector; SQLite 3.37.2 built without JSON1; the current SQLite; the SQLite of basic-cli 0.29.0 and basic-webserver 0.22.0; DuckDB 2.0.1; MySQL 8.4. SQL Server 2022 runs in `scripts/ci_local.sh` only |
| Tests | `scripts/all_tests.sh`; the CI steps on this machine: `scripts/ci_local.sh [--budget]` |
| API reference | `scripts/api_docs.sh [OUT]`: `roc docs` for each of the five packages, and an index page |
| Bundles | `scripts/bundle.sh` builds the five release bundles, with the `package.toml` (description, tags) of each package of this repository; `scripts/bundle_test.sh` serves them on `127.0.0.1` and builds the consumers against their URLs |

Inside this repository the packages import each other by relative path (`"../../src/main.roc"`). `scripts/bundle.sh` replaces each relative path with the dependency's release URL in a copy, then bundles it.

## Layout

| Path | What |
| --- | --- |
| `src/` | The package (`Sql`, `Dialect`, `Ast`, the dialects `Postgres`, `Sqlite`, `Duckdb`, `Mysql`, `Mssql`; internal: `Translate`, `Builtins`, `Render`, `Schema`, `Migrate`, `Bind`, `Batch`, `Decode`, `Clock`). `src/internal.roc` is a second header for the tests |
| `adapters/` | The drivers: `basic-cli/` (`SqliteCli`, `PgCli`), `basic-webserver/` (`SqliteServer`, `PgServer`), `postgres/` (`PgSession`, and the driver's tests) |
| `postgres-wire/` | roc-postgres-wire, the PostgreSQL protocol, a package of its own with its own README, tests and scripts |
| `external/` | Plugins and a dialect outside the package, with their own tests: what a third party writes |
| `examples/` | one folder for each example, each with its own README: `sql-tour/` (the query API, printed as the SQL of all five dialects), `shop/` (a JSON API on PostgreSQL and basic-webserver), `tasks/` (a command-line app on SQLite and basic-cli); the apps with their migration tool and files. See [examples/README.md](examples/README.md) |
| `guide/` | The user guide ([index](guide/README.md)) and its snippets |
| `docs/design/` | The design (`05-design.md`), the user's decisions (`03-decisions.md`), and the findings of each phase |
| `tests/` | The test harness and its cases: differential, DDL, writes, runner, migrations, must-not-compile; the end-to-end apps of both platforms (`e2e/`, `search/`) |
| `scripts/` | Tests, budget, CI, bundles, a private PostgreSQL 15 and SQLite 3.37.2 for local runs. Each heavy job runs in a memory-capped scope (`scripts/capped.sh`) |
| `proto/` | A frozen copy of the design prototype, used by the budget programs |

## License

The Universal Permissive License (UPL), Version 1.0. See `LICENSE`.
