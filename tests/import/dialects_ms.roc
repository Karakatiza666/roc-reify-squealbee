# `MigrateCli import` on SQL Server (03 R412 to R414, R469 to R476, R485):
# the checks of tests/import/ImportCommon.roc and SQL Server's own, against
# the golden module MsSchema.roc. One small app per engine, so that each
# build stays well under the job's 600 s (F-15j2.2).
#
#   dialects_ms ms DIR   SQL Server in pipe mode (tests/relay_mssql.py)
#
# It makes the database of tests/import/fixture_mssql.sql, reads its catalog
# (the schema `app` too) with the importer's requests
# (`MigrateCli.import_requests`) and writes the module
# (`MigrateCli.import_module`) into DIR. The module must be the golden file
# tests/import/MsSchema.roc, which this app builds against: after
# tests/import/fixup_mssql.sql, `verify!` of the golden module's schema finds
# no drift but what it cannot compare, `adopt!` records the first file once,
# and a row is written and read back through the module's tables. stdout
# carries the requests; the checks print one line each on stderr. Exits
# with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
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
import MsSchema
import "fixture_mssql.sql" as ms_fixture : Str
import "fixup_mssql.sql" as ms_fixup : Str

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	dir = match ImportCommon.words(args.map(|a| a.display()), ["ms"]) {
		["ms", d] => d
		_ => return Err(Exit(fail!("usage: dialects_ms ms DIR")))
	}
	conn : Sql.Conn(MsSchema.Db)
	conn = Sql.connect!(ImportCommon.pipe_driver(0, line!)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	made = ImportCommon.run_script!(conn, ms_fixture)
	found = imported!(conn, dir)
	fixed = ImportCommon.run_script!(conn, ms_fixup)
	common = ImportCommon.after_fixup!(conn, MsSchema.schema, made, found, fixed)
	wrote = conn.run!(Sql.insert(MsSchema.people, { email: "a@x", name: "a", balance: Sql.Numeric.from_i64(3), f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	read = conn.run!(ms_people).map_ok(|ps| ps.map(|p| (p.email, p.active, p.level, p.n))).map_err(Str.inspect)
	finish!(
		common
			.append(ImportCommon.check("mssql: a row is written through the module", wrote, Ok({})))
			.append(ImportCommon.check("mssql: and read back (Bool, U8, defaults)", read, Ok([("a@x", Bool.True, Ok(200), -1)]))),
	)
}

ms_people : Sql.Prepared(MsSchema.Db, List(MsSchema.People))
ms_people = Sql.from(MsSchema.people).order_by(|p| p.id, Asc).ready()

## Runs the importer's requests, writes the module into `dir`, and says
## whether it is the golden file tests/import/MsSchema.roc.
imported! : Sql.Conn(MsSchema.Db), Str => Try(Str, Str)
imported! = |conn, dir| {
	replies = ImportCommon.replies!(conn, MigrateCli.import_requests("mssql", ["app"])?)?
	out = MigrateCli.import_module("mssql", "MsSchema", ["app"], replies)?
	written = "${dir}/MsSchema.roc"
	Path.unix(written).write_bytes!(out.text.to_utf8()).map_err(Str.inspect)?
	ImportCommon.golden(out.text, Path.unix("tests/import/MsSchema.roc").read_utf8!() ?? "(no golden file)", written)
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
