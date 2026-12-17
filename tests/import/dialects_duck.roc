# `MigrateCli import` on DuckDB (03 R412 to R414, R469 to R476, R485): the
# checks of tests/import/ImportCommon.roc and DuckDB's own, against the
# golden module DuckSchema.roc. One small app per engine, so that each build
# stays well under the job's 600 s (F-15j2.2).
#
#   dialects_duck duck DIR   DuckDB in pipe mode (tests/relay_duckdb.py --lib)
#
# It makes the database of tests/import/fixture_duckdb.sql, reads its
# catalog (the schema `app` too) with the importer's requests
# (`MigrateCli.import_requests`) and writes the module
# (`MigrateCli.import_module`) into DIR. The module must be the golden file
# tests/import/DuckSchema.roc, which this app builds against: after
# tests/import/fixup_duckdb.sql, `verify!` of the golden module's schema
# finds no drift but what it cannot compare, `adopt!` records the first file
# once, and a row is written and read back through the module's tables.
# stdout carries the requests; the checks print one line each on stderr.
# Exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.OsStr
import pf.Path
import sql.Sql
import cli_sql.MigrateCli
import ImportCommon
import DuckSchema
import "fixture_duckdb.sql" as duck_fixture : Str
import "fixup_duckdb.sql" as duck_fixup : Str

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	dir = match ImportCommon.words(args.map(|a| a.display()), ["duck"]) {
		["duck", d] => d
		_ => return Err(Exit(fail!("usage: dialects_duck duck DIR")))
	}
	conn : Sql.Conn(DuckSchema.Db)
	conn = Sql.connect!(ImportCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	made = ImportCommon.run_script!(conn, duck_fixture)
	found = imported!(conn, dir)
	fixed = ImportCommon.run_script!(conn, duck_fixup)
	common = ImportCommon.after_fixup!(conn, DuckSchema.schema, made, found, fixed)
	wrote = conn.run!(DuckSchema.people_new.insert({ email: "a@x", name: "a", mood: DuckSchema.Mood.from_tag(Happy), balance: Sql.Numeric.from_i64(3), tags: ["t"], f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	read = conn.run!(duck_people).map_ok(|ps| ps.map(|p| (p.email, p.mood == DuckSchema.Mood.from_tag(Happy), p.level, p.title))).map_err(Str.inspect)
	wallet_max = 340282366920938463463374607431768211455
	wallet_written = conn.run!(DuckSchema.people_new.insert({ email: "c@x", name: "c", mood: DuckSchema.Mood.from_tag(Sad), balance: Sql.Numeric.from_i64(1), tags: [], f32: 0.5, wallet: wallet_max, nick: "twelve chars" }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	wallet_read = conn.run!(duck_wallet(wallet_max)).map_err(Str.inspect)
	nick_too_long = conn.run!(DuckSchema.people_new.insert({ email: "d@x", name: "d", mood: DuckSchema.Mood.from_tag(Sad), balance: Sql.Numeric.from_i64(1), tags: [], f32: 0.5, nick: "thirteen char" }).ready()).map_ok(|_| {}).map_err(|_| Refused)
	badge_keys = (conn.run!(add_badge("a")).map_ok(|k| k.value()), conn.run!(add_badge("b")).map_ok(|k| k.value()))
	device_keys = match (conn.run!(add_device("a")), conn.run!(add_device("b"))) {
		(Ok(a), Ok(b)) => Ok(a != b)
		(Err(e), _) | (_, Err(e)) => Err(Str.inspect(e))
	}
	setup_twice = conn.run!(duck_setup).map_ok(|_| {}).map_err(Str.inspect)
	finish!(
		common
			.append(ImportCommon.check("duckdb: a row is written through the module", wrote, Ok({})))
			.append(ImportCommon.check("duckdb: and read back (enum, U8, default)", read, Ok([("a@x", Bool.True, Ok(200), "untitled")])))
			.append(ImportCommon.check("duckdb: a UHUGEINT column is a U128 (Duckdb.u128): 2^128 - 1 is written and found", (wallet_written, wallet_read), (Ok({}), Ok(["c@x"]))))
			.append(ImportCommon.check("duckdb: a VARCHAR with the check length(c) <= 12 is varchar(12): 13 characters are refused", nick_too_long, Err(Refused)))
			.append(ImportCommon.check("duckdb: an INTEGER identity is a Sql.GeneratedOf(Row, I32): keys 1, 2", badge_keys, (Ok(1), Ok(2))))
			.append(ImportCommon.check("duckdb: a UUID key with a new UUID default is made by the database", device_keys, Ok(Bool.True)))
			.append(ImportCommon.check("duckdb: the setup statements run on a database that has the enum (CREATE TYPE IF NOT EXISTS)", setup_twice, Ok({}))),
	)
}

## The values of 0.0.6 through the module: a `U128` column (`Duckdb.u128`), a
## `varchar(12)`, an `INTEGER` identity and a UUID key.
duck_wallet : U128 -> Sql.Prepared(DuckSchema.Db, List(Str))
duck_wallet = |v| Sql.from(DuckSchema.people).filter(|p| p.wallet == Ok(v)).select(|p| p.email).ready()

add_badge : Str -> Sql.Prepared(DuckSchema.Db, Sql.GeneratedOf(DuckSchema.Badges, I32))
add_badge = |label| Sql.insert_new(DuckSchema.badges, { label: label }).returning_key().ready()

add_device : Str -> Sql.Prepared(DuckSchema.Db, Sql.GeneratedOf(DuckSchema.Devices, Sql.Uuid))
add_device = |label| DuckSchema.devices_new.insert({ label: label }).returning_key().ready()

## The setup statements of the module's config, run on a database that has the enum (27 F-27.16).
duck_setup : Sql.Prepared(DuckSchema.Db, {})
duck_setup = Sql.setup({})

duck_people : Sql.Prepared(DuckSchema.Db, List(DuckSchema.People))
duck_people = Sql.from(DuckSchema.people).order_by(|p| p.id, Asc).ready()

## Runs the importer's requests, writes the module into `dir`, and says
## whether it is the golden file tests/import/DuckSchema.roc.
imported! : Sql.Conn(DuckSchema.Db), Str => Try(Str, Str)
imported! = |conn, dir| {
	replies = ImportCommon.replies!(conn, MigrateCli.import_requests("duckdb", ["app"])?)?
	out = MigrateCli.import_module("duckdb", "DuckSchema", ["app"], replies)?
	written = "${dir}/DuckSchema.roc"
	Path.unix(written).write_bytes!(out.text.to_utf8()).map_err(Str.inspect)?
	ImportCommon.golden(out.text, Path.unix("tests/import/DuckSchema.roc").read_utf8!() ?? "(no golden file)", written)
}

## Prints the report on stderr; an error when a check failed.
finish! : List((Str, Try({}, Str))) => Try({}, [Exit(I32)])
finish! = |outcomes| {
	{ lines, failed } = ImportCommon.report(outcomes)
	for text in lines {
		_ = Stderr.line!(text)
	}
	if (failed == 0) Ok({}) else Err(Exit(1))
}

## One request out on stdout, its answer in from stdin.
line! : Str => Try(Str, Str)
line! = |text| {
	Stdout.line!(text) ? |_| "cannot write the request"
	Ok(Stdin.line!() ? |_| "the engine closed the pipe")
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}
