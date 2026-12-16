# Setup

## What you need

| Item | Version |
| --- | --- |
| Compiler | The `reify` fork of Roc, [Karakatiza666/roc](https://github.com/Karakatiza666/roc), nightly `nightly-reify-2026-12-16-874f20a` (the file `.roc-version`). The upstream compiler cannot build the package: the translator needs the fork's `Code` reflection |
| Platform | basic-cli 0.29.0 or basic-webserver 0.22.0 (the adapters), or your own driver |
| Database | PostgreSQL 15 or newer; SQLite 3.37 or newer (`json1` is optional, [SQLite](sqlite.md)); DuckDB 2.0.1 with a driver of your own ([DuckDB](duckdb.md)); MySQL 8.4 with a driver of your own ([MySQL](mysql.md)); SQL Server 2022 with a driver of your own ([SQL Server](mssql.md)). The package has no driver for DuckDB, MySQL and SQL Server ([Dialects and drivers](dialects.md)) |

## The packages

The release has five bundles. Each is a `.tar.zst` file on a GitHub release. The file name holds the bundle's hash, so a URL names one exact content.

| Bundle | Release | What it has | Import it when |
| --- | --- | --- | --- |
| `squealbee-<hash>.tar.zst` | roc-reify-squealbee 0.0.5 | `Sql`, `Dialect`, `Ast`, and the dialects `Postgres`, `Sqlite`, `Duckdb`, `Mysql`, `Mssql` | Always |
| `basic-cli-<hash>.tar.zst` | roc-reify-squealbee 0.0.5 | `SqliteCli`, `PgCli` | Your app is on basic-cli |
| `basic-webserver-<hash>.tar.zst` | roc-reify-squealbee 0.0.5 | `SqliteServer`, `PgServer` | Your app is on basic-webserver |
| `pg-session-<hash>.tar.zst` | roc-reify-squealbee 0.0.5 | `PgSession`, the part of the PostgreSQL drivers that both platforms share | Never directly: the adapters import it |
| `<hash>.tar.zst` | [roc-postgres-wire](https://github.com/Karakatiza666/roc-postgres-wire) 0.0.5 | `PgWire`, `Scram`, `Md5`: the PostgreSQL protocol with no platform | Only when your code calls `PgWire` itself. The adapters import it |

The bundles name each other by URL, so your header names only the bundles that your code imports. The compiler gets the others. Copy the URLs from the release page. This is the header of an app on basic-cli:

<!-- snippet: guide/snippets/bundle_header.txt -->
```roc
app [main!] {
	cli_sql: "https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/0.0.5/basic-cli-Eyjwa6B6d3FKoDNQkKW57Gxsd65XB5DjJtWJikNh8buL.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/0.0.5/squealbee-CLJbXoKNJM9FfvFUipWJp3mu1rANutGzL8BcKV463HvN.tar.zst",
}
```

The `roc:` entry names the compiler that the file is written for. A different compiler still builds the app, with a warning ("roc version mismatch"); `roc fmt` rewrites the pin to the version that runs it. The entry is for apps: the packages in this repository have none, because the app's pin is the one that counts.

The rest of that app (`scripts/bundle_test.sh` builds it with this header against the bundles):

<!-- snippet: guide/snippets/bundle_app.roc#body -->
```roc
# The header above is for this repository. An app outside it names the
# release bundles (guide/snippets/bundle_header.txt), and
# scripts/bundle_test.sh builds this file with that header.
import pf.OsStr
import pf.Sqlite
import pf.Stdout
import sql.Sql
import sql.Sqlite as Lite
import cli_sql.SqliteCli

Db : Lite.Db({})

Note := { id : Sql.Key(Note), body : Str }.{
	parser_for : _
}

notes : Sql.Table(Db, Note)
notes = Sql.table("notes")

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	db = Sqlite.open_in_memory!()?
	conn : Sql.Conn(Db)
	conn = Sql.connect!(SqliteCli.driver(db))?
	_ = conn.run!(Sql.create([notes.define().identity(|n| n.id).done()]))?
	_ = conn.run!(Sql.insert_new(notes, { body: "from the bundles" }).ready())?
	bodies = conn.run!(Sql.from(notes).select(|n| n.body).ready())?
	conn.close!()
	Stdout.line!(Str.join_with(bodies, ", "))
}
```

The compiler loads `http://` URLs only from `127.0.0.1`, `localhost` and `[::1]`, and `https://` URLs from any host. It keeps each bundle in its cache by hash.

## Database types

A database type names the dialect and the capabilities (`Postgres.Db({})`, `Sqlite.Db({})`). Each table handle names its database type, so the compiler knows the dialect of every statement.

<!-- snippet: guide/snippets/connect_cli.roc#types -->
```roc
## One database type for each database. The type names the dialect, so a
## statement of one database cannot run on a connection of the other.
Pg : Postgres.Db({})

Db : Lite.Db({})

Note := { id : Sql.Key(Note), body : Str }.{
	parser_for : _
}

pg_notes : Sql.Table(Pg, Note)
pg_notes = Sql.table("notes")

lite_notes : Sql.Table(Db, Note)
lite_notes = Sql.table("notes")

```

## Connect and run

On basic-cli, open SQLite with the platform and give the database to `SqliteCli.driver`:

<!-- snippet: guide/snippets/connect_cli.roc#sqlite -->
```roc
# `?` merges the database's errors, tagged `Db(..)`, with the platform's.
db = Sqlite.open_in_memory!()?
lite : Sql.Conn(Db)
lite = Sql.connect!(SqliteCli.driver(db))?
_ = lite.run!(Sql.create([lite_notes.define().identity(|n| n.id).done()]))?
_ = lite.run!(Sql.insert_new(lite_notes, { body: "first" }).ready())?
bodies = lite.run!(Sql.from(lite_notes).select(|n| n.body).ready())?
lite.close!()
```

PostgreSQL through `PgCli` (see [the PostgreSQL driver](postgres.md) for the limits):

<!-- snippet: guide/snippets/connect_cli.roc#postgres -->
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

A config can also come from a connection URL such as `DATABASE_URL` (`postgresql://app:secret@127.0.0.1:5432/app`): `PgCli.from_url(url)` and `PgServer.from_url(url)` ([From a URL](postgres.md#from-a-url)).

On basic-webserver, see [basic-webserver](basic-webserver.md).

## Notes on this compiler

| Write | Not | Why |
| --- | --- | --- |
| `{ owner: owner }` | `{ owner }` | This compiler reads a one-field record that names only the field (`{ owner }`) as a block that returns `owner`, not as a record (fork issue [Karakatiza666/roc#14](https://github.com/Karakatiza666/roc/issues/14)). A record with two or more fields can use the short form: `{ user, database }` |
| `checked()`, or `to_sql()` read in a match, of a statement that captures a typed key | `Str.inspect(q.checked())` | With nominal rows, the compiler can crash (a segmentation fault in `boxy_lowering`) on a program that calls `checked()` or `Str.inspect(q.to_sql())` on such a statement (fork issue [Karakatiza666/roc#18](https://github.com/Karakatiza666/roc/issues/18)). `conn.run!(q)` is not affected. If `roc check` crashes, read the steps in a `match` (`Ok(steps) => ..`) |
| `.map_err(\|e\| Db(e))` | `.map_err(Db)` | A tag is not a function on this compiler |
| `conn.run!(p)?` in `main!` | `conn.run!(p) ? \|e\| Db(e)` | Since 0.0.2 every function that can fail with a `Sql.Error` gives it tagged, `[Db(Sql.Error)]`, so `?` joins it to the other errors of `main!` as it is ([errors](errors.md#run-time-errors)). Do not tag it again |

<!-- snippet: guide/snippets/record_field.roc#field -->
```roc
add : Str -> Sql.Prepared(Pg, Sql.Written)
add = |owner| Sql.insert_new(visits, { owner: owner }).ready()

```

The type errors and the build-time checks are in [errors](errors.md).
