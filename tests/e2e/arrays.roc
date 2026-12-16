# List columns (PostgreSQL arrays) read back through the driver of basic-cli
# (`PgCli`), 03 R300. A small app of its own, so that its build stays short
# next to the cli apps (tests/e2e/cli_*.roc).
#
#   arrays     PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD): the
#              database sqlb_arrays, made again
#
# A table with `BIGINT[]`, `TEXT[]`, `BOOLEAN[]`, `DOUBLE PRECISION[]` and
# `DATE[]` columns, written by the builder and read back whole, also with a
# filter that does not look into the lists. Raw queries read the element types
# the builder cannot write in one table (quotes, `NULL` elements, numerics,
# times, UUIDs), and the arrays that have no JSON form are `Decode` errors that
# name the column. Prints one line per check and exits with an error when one
# fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.OsStr
import pf.Env
import sql.Sql
import sql.Postgres
import cli_sql.PgCli

Pg : Postgres.Db({})

Bag : { id : I64, nums : List(I64), names : List(Str), flags : List(Bool), reals : List(F64), days : List(Sql.Date), maybe : Try(List(Str), [Null]) }

NewBag : { nums : List(I64), names : List(Str), flags : List(Bool), reals : List(F64), days : List(Sql.Date), maybe : Try(List(Str), [Null]) }

bags : Sql.Table(Pg, Bag)
bags = Sql.table("bags")

bags_def : Sql.Defined(Pg)
bags_def = bags.define().identity(|b| b.id).done()

add : NewBag -> Sql.Prepared(Pg, Sql.Written)
add = |b| bags_new.insert(b).ready()

all_bags : Sql.Prepared(Pg, List(Bag))
all_bags = Sql.from(bags).order_by(|b| b.id, Asc).ready()

## A filter that does not look into the lists.
bag_by_id : I64 -> Sql.Prepared(Pg, List({ id : I64, names : List(Str) }))
bag_by_id = |id| Sql.from(bags).filter(|b| b.id == id).select(|b| { id: b.id, names: b.names }).ready()

## An update that writes captured lists (a captured list of other items than integers and `Str` has no parameter form yet).
rename : I64, List(Str), List(I64) -> Sql.Prepared(Pg, Sql.Written)
rename = |id, names, nums| Sql.update(bags, |b| b.id == id, |b| { ..b, names: names, nums: nums }).ready()

quoted : Sql.Prepared(Pg, List(List(Try(Str, [Null]))))
quoted = Sql.Unchecked.query("SELECT ARRAY['a b', 'q\"x', 'back\\slash', NULL, 'NULL', 'x,y', '', '{}', 'tab\tnl\n', 'é✓']::text[] AS value")

numerics : Sql.Prepared(Pg, List(List(Sql.Numeric)))
numerics = Sql.Unchecked.query("SELECT ARRAY[1.50, -0.001, 123456789012345678901234567890]::numeric[] AS value")

times : Sql.Prepared(Pg, List({ t : List(Sql.Time), ts : List(Sql.Timestamp), u : List(Sql.Uuid), tz : List(Postgres.Timestamptz) }))
times = Sql.Unchecked.query("SELECT ARRAY['10:30:00.25']::time[] AS t, ARRAY['2024-02-29 10:00:00']::timestamp[] AS ts, ARRAY['a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11']::uuid[] AS u, ARRAY['2024-02-29 10:00:00+02']::timestamptz[] AS tz")

small : Sql.Prepared(Pg, List({ i2 : List(I64), i4 : List(I64), f4 : List(F64), vc : List(Str), bp : List(Str) }))
small = Sql.Unchecked.query("SELECT ARRAY[1, -2]::smallint[] AS i2, ARRAY[3]::integer[] AS i4, ARRAY[0.5]::real[] AS f4, ARRAY['v']::varchar[] AS vc, ARRAY['c']::char(2)[] AS bp")

null_element : Sql.Prepared(Pg, List({ xs : List(I64) }))
null_element = Sql.Unchecked.query("SELECT ARRAY[1, NULL]::bigint[] AS xs")

two_dims : Sql.Prepared(Pg, List({ xs : List(I64) }))
two_dims = Sql.Unchecked.query("SELECT ARRAY[[1, 2], [3, 4]]::bigint[] AS xs")

nan : Sql.Prepared(Pg, List({ xs : List(F64) }))
nan = Sql.Unchecked.query("SELECT ARRAY[1.5, 'NaN']::float8[] AS xs")

Outcome : { name : Str, problem : Try({}, Str) }

equal : Str, a, a -> Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

date : I64, I64, I64 -> Sql.Date
date = |y, m, d| Sql.Date.from_ymd(y, m, d) ?? crash "a date"

## A read's outcome as text: read, or the error with its column.
outcome : Try(a, [Db(Sql.Error)]) -> Str
outcome = |r| match r {
	Ok(_) => "read"
	Err(Db(Decode(d))) => "decode ${d.column}: ${d.found}"
	Err(Db(e)) => Str.inspect(e)
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	base = pg_config!({})
	admin : Sql.Conn(Pg)
	admin = Sql.connect!(PgCli.driver(base)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("DROP DATABASE IF EXISTS sqlb_arrays")) ? |e| Exit(fail!("DROP DATABASE: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("CREATE DATABASE sqlb_arrays")) ? |e| Exit(fail!("CREATE DATABASE: ${Str.inspect(e)}"))
	admin.close!()
	conn : Sql.Conn(Pg)
	conn = Sql.connect!(PgCli.driver({ ..base, database: "sqlb_arrays" })) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	made = conn.run!(Sql.create([bags_def])).map_err(Str.inspect)
	first = { nums: [1, -2, 9_007_199_254_740_993], names: ["a", "b c", "q\"x", "back\\slash", "NULL", "", "{}"], flags: [Bool.True, Bool.False], reals: [1.5, -0.25, 1.0e100], days: [date(2024, 2, 29), date(1, 1, 1)], maybe: Ok(["m"]) }
	second = { nums: [], names: [], flags: [], reals: [], days: [], maybe: Err(Null) }
	written = [conn.run!(add(first)), conn.run!(add(second))].map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	read = conn.run!(all_bags).map_ok(|bs| bs.map(|b| { nums: b.nums, names: b.names, flags: b.flags, reals: b.reals, days: b.days.map(|d| d.to_str()), maybe: b.maybe })).map_err(Str.inspect)
	by_id = conn.run!(bag_by_id(1)).map_err(Str.inspect)
	renamed = conn.run!(rename(2, ["x", "y z"], [7])).map_ok(|_| {}).map_err(Str.inspect)
	after = conn.run!(all_bags).map_ok(|bs| bs.map(|b| (b.id, b.names, b.nums))).map_err(Str.inspect)
	outcomes = [
		equal("arrays: the table is created", made, Ok({})),
		equal("arrays: the rows are written", written, [Ok({}), Ok({})]),
		equal(
			"arrays: BIGINT[], TEXT[], BOOLEAN[], DOUBLE PRECISION[], DATE[] read back whole, empty and NULL lists too",
			read,
			Ok([{ nums: first.nums, names: first.names, flags: first.flags, reals: first.reals, days: ["2024-02-29", "0001-01-01"], maybe: first.maybe }, { nums: [], names: [], flags: [], reals: [], days: [], maybe: Err(Null) }]),
		),
		equal("arrays: a filter that does not look into the lists", by_id, Ok([{ id: 1, names: first.names }])),
		equal("arrays: an update writes captured lists", renamed, Ok({})),
		equal("arrays: the updated lists read back", after, Ok([(1, first.names, first.nums), (2, ["x", "y z"], [7])])),
		equal("arrays: quotes, `,`, `\\`, NULL and \"NULL\" elements of TEXT[]", conn.run!(quoted).map_err(Str.inspect), Ok([[Ok("a b"), Ok("q\"x"), Ok("back\\slash"), Err(Null), Ok("NULL"), Ok("x,y"), Ok(""), Ok("{}"), Ok("tab\tnl\n"), Ok("é✓")]])),
		equal("arrays: NUMERIC[] keeps each element's digits", conn.run!(numerics).map_ok(|xs| xs.map(|x| x.map(|n| n.to_str()))).map_err(Str.inspect), Ok([["1.50", "-0.001", "123456789012345678901234567890"]])),
		equal("arrays: TIME[], TIMESTAMP[], UUID[], TIMESTAMPTZ[]", conn.run!(times).map_ok(|rs| rs.map(|r| (r.t.map(|x| x.to_str()), r.ts.map(|x| x.to_str()), r.u.map(|x| x.to_str()), r.tz.len()))).map_err(Str.inspect), Ok([(["10:30:00.250000"], ["2024-02-29T10:00:00.000000Z"], ["a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11"], 1)])),
		equal("arrays: SMALLINT[], INTEGER[], REAL[], VARCHAR[], CHAR(2)[]", conn.run!(small).map_err(Str.inspect), Ok([{ i2: [1, -2], i4: [3], f4: [0.5], vc: ["v"], bp: ["c "] }])),
		# The element's error names the element's column `value`, not the list's (22 F-14h.8, Later).
		equal("arrays: a NULL element of a List(I64) is a Decode error", outcome(conn.run!(null_element)), "decode value: NULL"),
		equal("arrays: a two-dimensional array is a Decode error naming the column", outcome(conn.run!(two_dims)), "decode xs: text that is not a JSON array"),
		equal("arrays: a float NaN element is a Decode error naming the column", outcome(conn.run!(nan)), "decode xs: text that is not a JSON array"),
	]
	var $failed = 0.U64
	for o in outcomes {
		_ = match o.problem {
			Ok(_) => Stdout.line!("ok    ${o.name}")
			Err(why) => Stdout.line!("FAIL  ${o.name}: ${why}")
		}
		if o.problem.is_err() {
			$failed = $failed + 1
		}
	}
	conn.close!()
	if $failed == 0 {
		_ = Stdout.line!("all array checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} array checks failed")))
	}
}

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

bags_new = bags.without(|{ id: _, ..r }| r)
