# At most one row (`ready_single`, 03 R297), raw rows (`Sql.Unchecked.rows`,
# R301) and the reply check of `Sql.Unchecked.query` (R302) on a real engine.
# A small app of its own, so that its build stays short next to
# tests/e2e/cli.roc.
#
#   rows lite    SQLite in memory (basic-cli's): no reply columns, so only
#                duplicate names are checked, and an empty reply has no columns
#   rows pg      PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD), database
#                `postgres`, in a temporary table: the reply columns too
#
# Prints one line per check and exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Env
import sql.Sql
import sql.Sqlite as Lite
import sql.Postgres
import cli_sql.SqliteCli
import cli_sql.PgCli

Lt : Lite.Db({})

Pg : Postgres.Db({})

Tagged : { k : I64, tag : Str }

tagged : {} -> Sql.Table(db, Tagged, Tagged)
tagged = |{}| Sql.table("rw")

single_tag = |t| Sql.from(tagged({})).filter(|x| x.tag == t).ready_single()

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	mode = args.map(|a| a.display()).find_first(|a| ["lite", "pg"].contains(a)) ?? ""
	outcomes = match mode {
		"lite" => {
			db = Sqlite.open_in_memory!() ? |e| Exit(fail!("cannot open SQLite: ${Str.inspect(e)}"))
			conn : Sql.Conn(Lt)
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TABLE rw (k INTEGER PRIMARY KEY, tag TEXT NOT NULL)"))
			checks!(conn, Bool.False)
		}
		"pg" => {
			conn : Sql.Conn(Pg)
			conn = Sql.connect!(PgCli.driver(pg_config!({}))) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			_ = conn.run!(Sql.Unchecked.execute("CREATE TEMP TABLE rw (k int8 PRIMARY KEY, tag text NOT NULL)"))
			checks!(conn, Bool.True)
		}
		_ => return Err(Exit(fail!("usage: rows lite | pg")))
	}
	var $failed = 0
	for (name, result) in outcomes {
		match result {
			Ok({}) => {
				_ = Stdout.line!("ok    ${name}")
			}
			Err(why) => {
				$failed = $failed + 1
				_ = Stdout.line!("FAIL  ${name}: ${why}")
			}
		}
	}
	if $failed == 0 {
		_ = Stdout.line!("all rows checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} rows checks failed")))
	}
}

## The checks on one engine; `typed` when its driver gives the reply columns.
checks! : Sql.Conn(Sql.Db(d, c)), Bool => List((Str, Try({}, Str))) where [d.Sql.Dialect]
checks! = |conn, typed| {
	var $out = []
	filled : Sql.Prepared(Sql.Db(d, c), Sql.Written)
	filled = Sql.Unchecked.execute("INSERT INTO rw (k, tag) VALUES (1, 'a'), (2, 'b'), (3, 'b'), (4, 'b')")
	_ = conn.run!(filled)

	# ready_single: no row, one row, three rows (the engine stops at two).
	$out = $out.append(equal("ready_single, no row", conn.run!(single_tag("z")), Ok(Err(NotFound))))
	$out = $out.append(equal("ready_single, one row", conn.run!(single_tag("a")), Ok(Ok({ k: 1, tag: "a" }))))
	$out = $out.append(equal("ready_single, three rows", conn.run!(single_tag("b")), Ok(Err(MoreThanOne))))

	# Raw rows: the columns in order, the cells as text, a row read into a type.
	dump : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	dump = Sql.Unchecked.rows("SELECT k, tag, NULL AS n FROM rw ORDER BY k")
	raw = conn.run!(dump)
	$out = $out.append(equal("raw rows: the columns", raw.map_ok(|r| r.columns), Ok(["k", "tag", "n"])))
	$out = $out.append(equal("raw rows: the last row as text", raw.map_ok(|r| (r.rows.last() ?? []).map(|x| Sql.Unchecked.cell_text(x.cell))), Ok(["4", "b", ""])))
	first : Try(Try(Tagged, Sql.Error), Sql.Error)
	first = raw.map_ok(|r| Sql.Unchecked.read(r.rows.first() ?? []))
	$out = $out.append(equal("raw rows: a row read into a type", first, Ok(Ok({ k: 1, tag: "a" }))))
	none : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
	none = Sql.Unchecked.rows("SELECT k, tag FROM rw WHERE k < 0")
	want_columns = if (typed) ["k", "tag"] else []
	$out = $out.append(equal("raw rows: no rows", conn.run!(none), Ok({ columns: want_columns, rows: [] })))

	# The reply check: two columns of one name, on every driver.
	two : Sql.Prepared(Sql.Db(d, c), List({ k : I64 }))
	two = Sql.Unchecked.query("SELECT k, k FROM rw")
	$out = $out.append(equal("two columns of one name", conn.run!(two), Err(Decode({ column: "k", expected: "one column of this name", found: "2 columns" }))))

	# With no rows: refused where the driver gives the columns' types, else `Ok([])`.
	empty : Sql.Prepared(Sql.Db(d, c), List({ k : Str }))
	empty = Sql.Unchecked.query("SELECT k FROM rw WHERE k < 0")
	want = if (typed) Err(Decode({ column: "k", expected: "text", found: "a column of type int8" })) else Ok([])
	$out = $out.append(equal("an empty reply whose column has another type", conn.run!(empty), want))
	$out
}

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

## The server: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres),
## PGPASSWORD (empty), database `postgres`.
pg_config! : {} => PgCli.Config
pg_config! = |{}| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: "postgres",
		password: env!("PGPASSWORD", ""),
	}
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}
