# `MigrateCli import` on MySQL (03 R412 to R414, R469 to R476, R485): the
# checks of tests/import/ImportCommon.roc and MySQL's own, against the golden
# module MySchema.roc. One small app per engine, so that each build stays
# well under the job's 600 s (F-15j2.2).
#
#   dialects_my my DIR   MySQL in pipe mode (tests/relay_mysql.py)
#
# It makes the database of tests/import/fixture_mysql.sql, reads its catalog
# with the importer's requests (`MigrateCli.import_requests`) and writes the
# module (`MigrateCli.import_module`) into DIR. The module must be the golden
# file tests/import/MySchema.roc, which this app builds against: after
# tests/import/fixup_mysql.sql, `verify!` of the golden module's schema finds
# no drift but what it cannot compare (the nullable U8 column `level` too,
# F-15j2.1), `adopt!` records the first file once, and a row is written and
# read back through the module's tables. stdout carries the requests; the
# checks print one line each on stderr. Exits with an error when one fails.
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
import MySchema
import "fixture_mysql.sql" as my_fixture : Str
import "fixup_mysql.sql" as my_fixup : Str

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	dir = match ImportCommon.words(args.map(|a| a.display()), ["my"]) {
		["my", d] => d
		_ => return Err(Exit(fail!("usage: dialects_my my DIR")))
	}
	conn : Sql.Conn(MySchema.Db)
	conn = Sql.connect!(ImportCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	made = ImportCommon.run_script!(conn, my_fixture)
	found = imported!(conn, dir)
	fixed = ImportCommon.run_script!(conn, my_fixup)
	common = ImportCommon.after_fixup!(conn, MySchema.schema, made, found, fixed)
	in_progress = MySchema.State.from_str("in_progress") ?? crash "a label"
	wrote = conn.run!(MySchema.people_new.insert({ email: "a@x", name: "a", mood: MySchema.Mood.from_tag(Happy), state: in_progress, balance: Sql.Numeric.from_i64(3), f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	read = conn.run!(my_people).map_ok(|ps| ps.map(|p| (p.email, p.mood == MySchema.Mood.from_tag(Happy), p.state.map_ok(|s| s.to_str()), p.active, p.title))).map_err(Str.inspect)
	wallet_max = 340282366920938463463374607431768211455
	wallet_written = conn.run!(MySchema.people_new.insert({ email: "c@x", name: "c", mood: MySchema.Mood.from_tag(Sad), balance: Sql.Numeric.from_i64(1), f32: 0.5, wallet: wallet_max, nick: "twelve chars" }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	wallet_read = conn.run!(my_wallet(wallet_max)).map_err(Str.inspect)
	wallet_too_big = conn.run!(Sql.Unchecked.execute("INSERT INTO people (email, name, mood, balance, f32, wallet) VALUES ('e@x', 'e', 'Sad', 1, 1, -1)")).map_ok(|_| {}).map_err(|_| Refused)
	nick_too_long = conn.run!(MySchema.people_new.insert({ email: "d@x", name: "d", mood: MySchema.Mood.from_tag(Sad), balance: Sql.Numeric.from_i64(1), f32: 0.5, nick: "thirteen char" }).ready()).map_ok(|_| {}).map_err(|_| Refused)
	badge_keys = (conn.run!(add_badge("a")).map_ok(|k| k.value()), conn.run!(add_badge("b")).map_ok(|k| k.value()))
	devices_written = [conn.run!(add_device("a")), conn.run!(add_device("b"))].map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	secrets = conn.run!(device_secrets).map_ok(|ss| (ss.len(), ss.first() != ss.last())).map_err(Str.inspect)
	finish!(
		common
			.append(ImportCommon.check("mysql: a row is written through the module", wrote, Ok({})))
			.append(ImportCommon.check("mysql: and read back (two enums, Bool, defaults)", read, Ok([("a@x", Bool.True, Ok("in_progress"), Bool.True, "untitled")])))
			.append(ImportCommon.check("mysql: a DECIMAL(39, 0) with its check is a U128 (Mysql.u128): 2^128 - 1 is written and found", (wallet_written, wallet_read), (Ok({}), Ok(["c@x"]))))
			.append(ImportCommon.check("mysql: and the check refuses a negative value", wallet_too_big, Err(Refused)))
			.append(ImportCommon.check("mysql: a VARCHAR(12) is varchar(12): 13 characters are refused", nick_too_long, Err(Refused)))
			.append(ImportCommon.check("mysql: an INT identity is a Sql.GeneratedOf(Row, I32): keys 1, 2", badge_keys, (Ok(1), Ok(2))))
			.append(ImportCommon.check("mysql: a CHAR(36) key with the default UUID() is written default_uuid: rows are made with new UUIDs", (devices_written, secrets), ([Ok({}), Ok({})], Ok((2, Bool.True))))),
	)
}

## The values of 0.0.6 through the module: a `U128` column (`Mysql.u128`, a
## `DECIMAL(39, 0)` with its check), a `varchar(12)`, an `INT` identity and a
## UUID key that the app may give (MySQL cannot give a new one back).
my_wallet : U128 -> Sql.Prepared(MySchema.Db, List(Str))
my_wallet = |v| Sql.from(MySchema.people).filter(|p| p.wallet == Ok(v)).select(|p| p.email).ready()

add_badge : Str -> Sql.Prepared(MySchema.Db, Sql.GeneratedOf(MySchema.Badges, I32))
add_badge = |label| Sql.insert_new(MySchema.badges, { label: label }).returning_key().ready()

add_device : Str -> Sql.Prepared(MySchema.Db, Sql.Written)
add_device = |label| MySchema.devices_new.insert({ label: label }).ready()

device_secrets : Sql.Prepared(MySchema.Db, List(Sql.Uuid))
device_secrets = Sql.from(MySchema.devices).select(|d| d.secret).ready()

my_people : Sql.Prepared(MySchema.Db, List(MySchema.People))
my_people = Sql.from(MySchema.people).order_by(|p| p.id, Asc).ready()

## Runs the importer's requests, writes the module into `dir`, and says
## whether it is the golden file tests/import/MySchema.roc.
imported! : Sql.Conn(MySchema.Db), Str => Try(Str, Str)
imported! = |conn, dir| {
	replies = ImportCommon.replies!(conn, MigrateCli.import_requests("mysql", [])?)?
	out = MigrateCli.import_module("mysql", "MySchema", [], replies)?
	written = "${dir}/MySchema.roc"
	Path.unix(written).write_bytes!(out.text.to_utf8()).map_err(Str.inspect)?
	ImportCommon.golden(out.text, Path.unix("tests/import/MySchema.roc").read_utf8!() ?? "(no golden file)", written)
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
