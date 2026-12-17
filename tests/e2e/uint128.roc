# `Postgres.uint128` on PostgreSQL through the driver of basic-cli (`PgCli`), 27
# R544: the type uint16 of the extension pg-uint128.
# A small app of its own, so that its build stays short next to the cli apps.
#
#   uint128    PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD): the
#              database sqlb_uint128, made again
# Needs a server with the extension installed: scripts/uint128_local.sh runs it
# on the container of the image that UINT128_IMAGE names, and skips without it.
#
# Prints one line per check and exits with an error when one fails.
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

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([Postgres.uint128])
}

## A failure line, or none.
check : Str, a, a -> List(Str) where [a.is_eq : a, a -> Bool]
check = |name, got, want| if (got == want) [] else ["${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}"]

# ------------------------------------------------------------ U128 (27 R544)

Wide : Sql.Db(App, Postgres.Caps({ uint128 : {} }))

U128Coin : { id : I64, amount : U128, spare : Try(U128, [Null]) }

u128_coins : Sql.Table(Wide, U128Coin)
u128_coins = Sql.table("u128_coins")

u128_coins_def : Sql.Defined(Wide)
u128_coins_def = u128_coins.define().identity(|c| c.id).done()

u128_coins_new = u128_coins.without(|{ id: _, ..r }| r)

u128_add : U128, Try(U128, [Null]) -> Sql.Prepared(Wide, Sql.Written)
u128_add = |amount, spare| u128_coins_new.insert({ amount, spare }).ready()

u128_amounts : Sql.Prepared(Wide, List(U128))
u128_amounts = Sql.from(u128_coins).order_by(|c| c.amount, Asc).select(|c| c.amount).ready()

## The ids with `amount >= min`, the smallest amount first.
u128_at_least : U128 -> Sql.Prepared(Wide, List(I64))
u128_at_least = |min| Sql.from(u128_coins).filter(|c| c.amount >= min).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_at_most : U128 -> Sql.Prepared(Wide, List(I64))
u128_at_most = |max| Sql.from(u128_coins).filter(|c| c.amount <= max).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_below : U128 -> Sql.Prepared(Wide, List(I64))
u128_below = |max| Sql.from(u128_coins).filter(|c| c.amount < max).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_exactly : U128 -> Sql.Prepared(Wide, List(I64))
u128_exactly = |v| Sql.from(u128_coins).filter(|c| c.amount == v).select(|c| c.id).ready()

## A number in the lambda: `1` is written as the column's type holds it.
u128_over_one : Sql.Prepared(Wide, List(I64))
u128_over_one = Sql.from(u128_coins).filter(|c| c.amount > 1).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_with_spare : U128 -> Sql.Prepared(Wide, List(I64))
u128_with_spare = |v| Sql.from(u128_coins).filter(|c| c.spare == Ok(v)).select(|c| c.id).ready()

## A statement of text.
raw! : Sql.Conn(Wide), Str => Try({}, [Db(Sql.Error)])
raw! = |conn, text| {
	p : Sql.Prepared(Wide, Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {})
}

## `U128` on the live engine: 0, 1, 2^64 and 2^128 - 1 round trip and sort as
## numbers; `==`, `<`, `<=` and `>=` (a captured value, and a number in the
## lambda) pick the rows; the column refuses what it holds no `U128` of;
## `verify!` reads the column back equal to the definition.
u128_cases! : Sql.Conn(Wide) => List(Str)
u128_cases! = |conn| {
	made = conn.run!(Sql.create([u128_coins_def])).map_ok(|_| {}).map_err(Str.inspect)
	wrote = [
		conn.run!(u128_add(340282366920938463463374607431768211455, Err(Null))),
		conn.run!(u128_add(0, Err(Null))),
		conn.run!(u128_add(18446744073709551616, Ok(5))),
		conn.run!(u128_add(1, Err(Null))),
	]
		.map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	refused0 = raw!(conn, "INSERT INTO u128_coins (amount) VALUES (-1)")
	refused1 = raw!(conn, "INSERT INTO u128_coins (amount) VALUES (340282366920938463463374607431768211456)")
	drift = conn.verify!([u128_coins_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	check("u128: Sql.create", made, Ok({}))
		.concat(check("u128: four rows written", wrote, List.repeat(Ok({}), 4)))
		.concat(check("u128: 0, 1, 2^64 and 2^128 - 1 read back in numeric order", conn.run!(u128_amounts).map_err(Str.inspect), Ok([0, 1, 18446744073709551616, 340282366920938463463374607431768211455])))
		.concat(check("u128: >= a captured 2^64", conn.run!(u128_at_least(18446744073709551616)).map_err(Str.inspect), Ok([3, 1])))
		.concat(check("u128: <= a captured 1", conn.run!(u128_at_most(1)).map_err(Str.inspect), Ok([2, 4])))
		.concat(check("u128: < a captured 2^128 - 1", conn.run!(u128_below(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([2, 4, 3])))
		.concat(check("u128: == a captured 2^128 - 1", conn.run!(u128_exactly(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([1])))
		.concat(check("u128: > a number in the lambda", conn.run!(u128_over_one).map_err(Str.inspect), Ok([3, 1])))
		.concat(check("u128: a nullable column compared with a captured value", conn.run!(u128_with_spare(5)).map_err(Str.inspect), Ok([3])))
		.concat(check("u128: the column refuses a negative value", refused0.is_err(), Bool.True))
		.concat(check("u128: the column refuses 2^128", refused1.is_err(), Bool.True))
		.concat(check("u128: verify! is clean", drift, Ok([])))
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |_args| {
	base = pg_config!({})
	admin : Sql.Conn(Wide)
	admin = Sql.connect!(PgCli.driver(base)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("DROP DATABASE IF EXISTS sqlb_uint128")) ? |e| Exit(fail!("DROP DATABASE: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("CREATE DATABASE sqlb_uint128")) ? |e| Exit(fail!("CREATE DATABASE: ${Str.inspect(e)}"))
	admin.close!()
	conn : Sql.Conn(Wide)
	conn = Sql.connect!(PgCli.driver({ ..base, database: "sqlb_uint128" })) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	failures = u128_cases!(conn)
	conn.close!()
	for why in failures {
		_ = Stdout.line!("FAIL  uint128: ${why}")
	}
	if failures.is_empty() {
		_ = Stdout.line!("all uint128 checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${failures.len().to_str()} uint128 checks failed")))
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
