# `MigrateCli import` on SQLite (03 R412 to R414, R469 to R476, R485), as
# tests/import/main.roc does on PostgreSQL, against the golden module
# LiteSchema.roc. One small app per engine, so that each build stays well
# under the job's 600 s (F-15j2.2).
#
#   dialects_lite lite DIR   basic-cli's SQLite (SqliteCli) on DIR/import.sqlite
#                            (which should not exist yet), through MigrateCli
#                            `import`, `plan` and `adopt`
#
# It makes the database of tests/import/fixture_sqlite.sql and runs the
# tool's `import`; the module it writes into DIR must be the golden file
# tests/import/LiteSchema.roc, which this app builds against. After
# tests/import/fixup_sqlite.sql, `verify!` of the golden module's schema
# finds no drift but what it cannot compare, `adopt` records the first file
# once, and a row is written and read back through the module's tables. The
# checks print one line each on stderr. Exits with an error when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Path
import sql.Sql
import cli_sql.SqliteCli
import cli_sql.MigrateCli
import ImportCommon
import LiteSchema
import "fixture_sqlite.sql" as lite_fixture : Str
import "fixup_sqlite.sql" as lite_fixup : Str

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	dir = match ImportCommon.words(args.map(|a| a.display()), ["lite"]) {
		["lite", d] => d
		_ => return Err(Exit(fail!("usage: dialects_lite lite DIR")))
	}
	finish!(lite!(dir))
}

lite_people : Sql.Prepared(LiteSchema.Db, List(LiteSchema.People))
lite_people = Sql.from(LiteSchema.people).order_by(|p| p.id, Asc).ready()

## The values of 0.0.6 through the module: a `U128` column (`Sqlite.u128`),
## a `varchar(12)`, a key with `AUTOINCREMENT` and a UUID key.
lite_wallet : U128 -> Sql.Prepared(LiteSchema.Db, List(Str))
lite_wallet = |v| Sql.from(LiteSchema.people).filter(|p| p.wallet == Ok(v)).select(|p| p.email).ready()

add_ticket : Str -> Sql.Prepared(LiteSchema.Db, Sql.GeneratedOf(LiteSchema.Tickets, I32))
add_ticket = |note| Sql.insert_new(LiteSchema.tickets, { note: Ok(note) }).returning_key().ready()

add_device : Str -> Sql.Prepared(LiteSchema.Db, Sql.GeneratedOf(LiteSchema.Devices, Sql.Uuid))
add_device = |label| LiteSchema.devices_new.insert({ label: label }).returning_key().ready()

## SQLite through the tool's commands, as tests/import/main.roc on PostgreSQL.
lite! : Str => List((Str, Try({}, Str)))
lite! = |dir| {
	file = "${dir}/import.sqlite"
	open! = |{}| {
		db = Sqlite.open!(Path.utf8(file), {}).map_err(|e| "cannot open SQLite ${file}: ${Str.inspect(e)}")?
		Sql.connect!(SqliteCli.driver(db)).map_err(Str.inspect)
	}
	conn : Sql.Conn(LiteSchema.Db)
	conn = match open!({}) {
		Ok(c) => c
		Err(why) => return [("sqlite: connect", Err(why))]
	}
	made = ImportCommon.run_script!(conn, lite_fixture)
	tool : MigrateCli.Tool(LiteSchema.Db)
	tool = {
		folder: "${dir}/db",
		module_file: "${dir}/Migrations.roc",
		schema: LiteSchema.schema,
		snapshot: "",
		files: [],
		connect!: |_| open!({}),
	}
	cmd! = |words| MigrateCli.main!(words.map(OsStr.from_str), tool).map_err(|_| Failed)
	no_schemas = cmd!(["import", "${dir}/Other.roc", "--schema", "app"])
	imported = cmd!(["import", "${dir}/LiteSchema.roc"])
	written = Path.unix("${dir}/LiteSchema.roc").read_utf8!() ?? "(none)"
	golden = Path.unix("tests/import/LiteSchema.roc").read_utf8!() ?? "(no golden file)"
	plain_cmd = cmd!(["import", "${dir}/PlainSchema.roc", "--plain-keys"])
	plain_text = Path.unix("${dir}/PlainSchema.roc").read_utf8!() ?? ""
	# `--plain-keys` (26 R526): the golden module with alias rows and plain key columns.
	# A key that the database makes through a default (the UUID) is `primary_key` with `default_uuid` then.
	plain_want = golden
		.replace_each("People := {", "People : {")
		.replace_each("Devices := {", "Devices : {")
		.replace_each("Tickets := {", "Tickets : {")
		.replace_each("Sql.Key(LiteSchema.People)", "I64")
		.replace_each("Sql.GeneratedOf(LiteSchema.Tickets, I32)", "I32")
		.replace_each("Sql.GeneratedOf(LiteSchema.Devices, Sql.Uuid)", "Sql.Uuid")
		.replace_each(".identity(|r| r.id).default_uuid(|r| r.secret)", ".primary_key(|r| r.id).default_uuid(|r| r.id).default_uuid(|r| r.secret)")
		.replace_each("NewDevices : { secret ?:", "NewDevices : { id ?: Sql.Uuid, secret ?:")
		.replace_each(" }.{\n\t\tparser_for : _\n\t}\n", " }\n")
	plain = (plain_cmd, plain_text.replace_each("PlainSchema", "LiteSchema") == plain_want)
	planned = cmd!(["plan", "init"])
	drifted = cmd!(["adopt", "0001_init"])
	fixed = ImportCommon.run_script!(conn, lite_fixup)
	drift = conn.verify!(LiteSchema.schema).map_ok(|ds| Sql.kept_drift(ds, []).other.map(Sql.drift_text)).map_err(Str.inspect)
	adopted = cmd!(["adopt", "0001_init"])
	twice = cmd!(["adopt", "0001_init"])
	file_text = Path.unix("${dir}/db/migrations/0001_init.sql").read_utf8!() ?? ""
	migrated = match Sql.migration("0001_init", file_text) {
		Ok(m) => conn.migrate!([m]).map_ok(|a| (a.ran, a.adopted)).map_err(Str.inspect)
		Err(e) => Err(Str.inspect(e))
	}
	wrote = conn.run!(LiteSchema.people_new.insert({ email: "a@x", name: "a", score: -5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	too_big = conn.run!(Sql.Unchecked.execute("INSERT INTO people (email, name, score, level) VALUES ('b@x', 'b', 1, 256)")).map_ok(|_| {}).map_err(|_| Refused)
	read = conn.run!(lite_people).map_ok(|ps| ps.map(|p| (p.email, p.active, p.score, p.level, p.title, p.n))).map_err(Str.inspect)
	wallet_max = 340282366920938463463374607431768211455
	wallet_written = conn.run!(LiteSchema.people_new.insert({ email: "c@x", name: "c", score: 1, wallet: wallet_max, nick: "twelve chars" }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	wallet_read = conn.run!(lite_wallet(wallet_max)).map_err(Str.inspect)
	nick_too_long = conn.run!(LiteSchema.people_new.insert({ email: "d@x", name: "d", score: 1, nick: "thirteen char" }).ready()).map_ok(|_| {}).map_err(|_| Refused)
	short_blob = conn.run!(Sql.Unchecked.execute("INSERT INTO people (email, name, score, wallet) VALUES ('e@x', 'e', 1, x'00')")).map_ok(|_| {}).map_err(|_| Refused)
	ticket_keys = (conn.run!(add_ticket("a")).map_ok(|k| k.value()), conn.run!(add_ticket("b")).map_ok(|k| k.value()))
	device_keys = match (conn.run!(add_device("a")), conn.run!(add_device("b"))) {
		(Ok(a), Ok(b)) => Ok(a != b)
		(Err(e), _) | (_, Err(e)) => Err(Str.inspect(e))
	}
	conn.close!()
	[
		ImportCommon.check("sqlite: the fixture is made", made, Ok({})),
		ImportCommon.check("sqlite: `--schema` is refused (SQLite has no schemas here)", no_schemas, Err(Failed)),
		ImportCommon.check("sqlite: the tool writes the module", imported, Ok({})),
		ImportCommon.check("sqlite: the module is the golden file (tests/import/LiteSchema.roc)", written == golden, Bool.True),
		ImportCommon.check("sqlite: `--plain-keys` writes alias rows and plain keys", plain, (Ok({}), Bool.True)),
		ImportCommon.check("sqlite: plan init writes the first file", planned, Ok({})),
		ImportCommon.check("sqlite: adopt refuses while the database differs from the schema", drifted, Err(Failed)),
		ImportCommon.check("sqlite: the fix-up script runs", fixed, Ok({})),
		ImportCommon.check("sqlite: after the fix-up, verify! finds no drift but what it cannot compare", drift, Ok([])),
		ImportCommon.check("sqlite: adopt records the first file", adopted, Ok({})),
		ImportCommon.check("sqlite: a second adopt refuses", twice, Err(Failed)),
		ImportCommon.check("sqlite: migrate! runs nothing of the adopted file", migrated, Ok(([], []))),
		ImportCommon.check("sqlite: a row is written through the module", wrote, Ok({})),
		ImportCommon.check("sqlite: the U8 column keeps its check (256 is refused)", too_big, Err(Refused)),
		ImportCommon.check("sqlite: a 16-byte BLOB is a U128 (Sqlite.u128): 2^128 - 1 is written and found", (wallet_written, wallet_read), (Ok({}), Ok(["c@x"]))),
		ImportCommon.check("sqlite: and a BLOB of one byte is refused by its check", short_blob, Err(Refused)),
		ImportCommon.check("sqlite: a TEXT with the check length(c) <= 12 is varchar(12): 13 characters are refused", nick_too_long, Err(Refused)),
		ImportCommon.check("sqlite: AUTOINCREMENT over an I32 range is identity_never_reused: keys 1, 2", ticket_keys, (Ok(1), Ok(2))),
		ImportCommon.check("sqlite: a UUID key with the new-UUID default is made by the database", device_keys, Ok(Bool.True)),
		ImportCommon.check("sqlite: and read back (Bool, I32, U8, defaults)", read, Ok([("a@x", Bool.True, -5, Ok(200), "untitled", -1)])),
	]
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

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}
