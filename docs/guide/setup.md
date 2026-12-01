# Setup

## What you need

| Item | Version |
| --- | --- |
| Compiler | The `reify` fork of Roc, [Karakatiza666/roc](https://github.com/Karakatiza666/roc), nightly `nightly-reify-2026-11-27-088b758` (the file `.roc-version`). The upstream compiler cannot build the package: the translator needs the fork's `Code` reflection |
| Platform | basic-cli 0.28.1 or basic-webserver 0.22.0 (the adapters), or your own driver |
| Database | PostgreSQL 15 or newer; SQLite 3.37 or newer (`json1` is optional, [SQLite](sqlite.md)); DuckDB 2.0.1 with a driver of your own ([DuckDB](duckdb.md)); MySQL 8.4 with a driver of your own ([MySQL](mysql.md)); SQL Server 2022 with a driver of your own ([SQL Server](mssql.md)). The package has no driver for DuckDB, MySQL and SQL Server ([Dialects and drivers](dialects.md)) |

## The packages

The release has five bundles. Each is a `.tar.zst` file on a GitHub release. The file name holds the bundle's hash, so a URL names one exact content.

| Bundle | Release | What it has | Import it when |
| --- | --- | --- | --- |
| `squealbee-<hash>.tar.zst` | roc-reify-squealbee 0.0.1 | `Sql`, `Dialect`, `Ast`, and the dialects `Postgres`, `Sqlite`, `Duckdb`, `Mysql`, `Mssql` | Always |
| `basic-cli-<hash>.tar.zst` | roc-reify-squealbee 0.0.1 | `SqliteCli`, `PgCli` | Your app is on basic-cli |
| `basic-webserver-<hash>.tar.zst` | roc-reify-squealbee 0.0.1 | `SqliteServer`, `PgServer` | Your app is on basic-webserver |
| `pg-session-<hash>.tar.zst` | roc-reify-squealbee 0.0.1 | `PgSession`, the part of the PostgreSQL drivers that both platforms share | Never directly: the adapters import it |
| `<hash>.tar.zst` | [roc-postgres-wire](https://github.com/Karakatiza666/roc-postgres-wire) 0.0.1 | `PgWire`, `Scram`, `Md5`: the PostgreSQL protocol with no platform | Only when your code calls `PgWire` itself. The adapters import it |

The bundles name each other by URL, so your header names only the bundles that your code imports. The compiler gets the others. Copy the URLs from the release page. This is the header of an app on basic-cli:

<!-- snippet: docs/guide/snippets/bundle_header.txt -->
```roc
app [main!] {
	cli_sql: "https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/0.0.1/basic-cli-HVaiNnLr1VtCnsuwHqMnH6frfemT3kK6gZ5UuQBSskJo.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/0.0.1/squealbee-355cCJM6WMVxXtTFCz68V36TQer3q1QBJZJY6YE15mn7.tar.zst",
}
```

The rest of that app (`scripts/bundle_test.sh` builds it with this header against the bundles):

<!-- snippet: docs/guide/snippets/bundle_app.roc#body -->
```roc
# The header above is for this repository. An app outside it names the
# release bundles (docs/guide/snippets/bundle_header.txt), and
# scripts/bundle_test.sh builds this file with that header.
import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

Note : { id : I64, body : Str }

NewNote : { body : Str }

notes : Sql.Table(Db, Note, NewNote)
notes = Sql.table("notes")

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Db(e)
	_ = conn.run!(Sql.create([notes.define().identity(|n| n.id).done()])) ? |e| Db(e)
	_ = conn.run!(Sql.insert(notes, { body: "from the bundles" }).ready()) ? |e| Db(e)
	bodies = conn.run!(Sql.from(notes).select(|n| n.body).ready()) ? |e| Db(e)
	conn.close!()
	Stdout.line!(Str.join_with(bodies, ", "))
}
```

The compiler loads `http://` URLs only from `127.0.0.1`, `localhost` and `[::1]`, and `https://` URLs from any host. It keeps each bundle in its cache by hash.

## Database types

A database type names the dialect and the capabilities (`Postgres.Db({})`, `Sqlite.Db({})`). Each table handle names its database type, so the compiler knows the dialect of every statement.

<!-- snippet: docs/guide/snippets/connect_cli.roc#types -->
```roc
## One database type for each database. The type names the dialect, so a
## statement of one database cannot run on a connection of the other.
Pg : Postgres.Db({})

Db : Lite.Db({})

Note : { id : I64, body : Str }

NewNote : { body : Str }

pg_notes : Sql.Table(Pg, Note, NewNote)
pg_notes = Sql.table("notes")

lite_notes : Sql.Table(Db, Note, NewNote)
lite_notes = Sql.table("notes")

```

## Connect and run

On basic-cli, open SQLite with the platform and give the database to `SqliteCli.driver`:

<!-- snippet: docs/guide/snippets/connect_cli.roc#sqlite -->
```roc
# Each `?` gives the error a tag: `Sql.Error` is not a tag union.
db = Sqlite.open_in_memory!()?
lite : Sql.Conn(Db)
lite = Sql.connect!(SqliteCli.driver(db)) ? |e| Db(e)
_ = lite.run!(Sql.create([lite_notes.define().identity(|n| n.id).done()])) ? |e| Db(e)
_ = lite.run!(Sql.insert(lite_notes, { body: "first" }).ready()) ? |e| Db(e)
bodies = lite.run!(Sql.from(lite_notes).select(|n| n.body).ready()) ? |e| Db(e)
lite.close!()
```

PostgreSQL through `PgCli` (see [the PostgreSQL driver](postgres.md) for the limits):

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

A config can also come from a connection URL such as `DATABASE_URL` (`postgresql://app:secret@127.0.0.1:5432/app`): `PgCli.from_url(url)` and `PgServer.from_url(url)` ([From a URL](postgres.md#from-a-url)).

On basic-webserver, see [basic-webserver](basic-webserver.md).

## Notes on this compiler

| Write | Not | Why |
| --- | --- | --- |
| `{ owner: owner }` | `{ owner }` | This compiler reads a one-field record that names only the field (`{ owner }`) as a block that returns `owner`, not as a record (fork issue [Karakatiza666/roc#14](https://github.com/Karakatiza666/roc/issues/14)). A record with two or more fields can use the short form: `{ user, database }` |
| `.map_err(\|e\| Db(e))` | `.map_err(Db)` | A tag is not a function on this compiler |
| `conn.run!(p) ? \|e\| Db(e)` | `conn.run!(p)?` in `main!` | `Sql.Error` is a nominal type, not a tag union, so `?` cannot join it to the other errors of `main!`. Give it a tag |

<!-- snippet: docs/guide/snippets/record_field.roc#field -->
```roc
add : Str -> Sql.Prepared(Pg, Sql.Written)
add = |owner| Sql.insert(visits, { owner: owner }).ready()

```

The type errors and the build-time checks are in [errors](errors.md).
