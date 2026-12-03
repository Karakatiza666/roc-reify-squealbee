# `MigrateCli import` on SQLite, DuckDB, MySQL and SQL Server (03 R412 to
# R414, R469 to R476). An app of its own, so that its build stays short.
#
#   dialects lite DIR   basic-cli's SQLite (SqliteCli) on DIR/import.sqlite
#                       (which should not exist yet), through MigrateCli
#                       `import`, `plan` and `adopt`, as tests/import/main.roc
#                       does on PostgreSQL
#   dialects duck DIR   DuckDB in pipe mode (tests/relay_duckdb.py --lib)
#   dialects my DIR     MySQL in pipe mode (tests/relay_mysql.py)
#   dialects ms DIR     SQL Server in pipe mode (tests/relay_mssql.py)
#
# Each mode makes the database of tests/import/fixture_<engine>.sql, reads
# its catalog with the importer's requests (`MigrateCli.import_requests`)
# and writes the module (`MigrateCli.import_module`) into DIR. The module
# must be the golden file tests/import/<Lite|Duck|My|Ms>Schema.roc, which
# this app builds against: after tests/import/fixup_<engine>.sql, `verify!`
# of the golden module's schema finds no drift but what it cannot compare,
# `adopt!` records the first file once, and a row is written and read back
# through the module's tables. In pipe mode stdout carries the requests (the
# MigrateCli commands print there, so the relay modes call the pure
# functions); the checks print one line each on stderr. Exits with an error
# when one fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Sqlite
import pf.OsStr
import pf.Path
import sql.Dialect
import sql.Sql
import cli_sql.SqliteCli
import cli_sql.MigrateCli
import LiteSchema
import DuckSchema
import MySchema
import MsSchema
import "fixture_sqlite.sql" as lite_fixture : Str
import "fixup_sqlite.sql" as lite_fixup : Str
import "fixture_duckdb.sql" as duck_fixture : Str
import "fixup_duckdb.sql" as duck_fixup : Str
import "fixture_mysql.sql" as my_fixture : Str
import "fixup_mysql.sql" as my_fixup : Str
import "fixture_mssql.sql" as ms_fixture : Str
import "fixup_mssql.sql" as ms_fixup : Str

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	all = args.map(|a| a.display())
	words = match all.find_first_index(|a| ["lite", "duck", "my", "ms"].contains(a)) {
		Ok(i) => all.drop_first(i)
		Err(_) => []
	}
	outcomes = match words {
		["lite", dir] => lite!(dir)
		["duck", dir] => {
			conn : Sql.Conn(DuckSchema.Db)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			made = run_script!(conn, duck_fixture)
			found = imported!(conn, "duckdb", "DuckSchema", ["app"], dir)
			fixed = run_script!(conn, duck_fixup)
			common = after_fixup!(conn, DuckSchema.schema, made, found, fixed)
			wrote = conn.run!(Sql.insert(DuckSchema.people, { email: "a@x", name: "a", mood: DuckSchema.Mood.from_tag(Happy), balance: Sql.Numeric.from_i64(3), tags: ["t"], f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
			read = conn.run!(duck_people).map_ok(|ps| ps.map(|p| (p.email, p.mood == DuckSchema.Mood.from_tag(Happy), p.level, p.title))).map_err(Str.inspect)
			common
				.append(equal("duckdb: a row is written through the module", wrote, Ok({})))
				.append(equal("duckdb: and read back (enum, U8, default)", read, Ok([("a@x", Bool.True, Ok(200), "untitled")])))
		}
		["my", dir] => {
			conn : Sql.Conn(MySchema.Db)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			made = run_script!(conn, my_fixture)
			found = imported!(conn, "mysql", "MySchema", [], dir)
			fixed = run_script!(conn, my_fixup)
			common = after_fixup!(conn, MySchema.schema, made, found, fixed)
			in_progress = MySchema.State.from_str("in_progress") ?? crash "a label"
			wrote = conn.run!(Sql.insert(MySchema.people, { email: "a@x", name: "a", mood: MySchema.Mood.from_tag(Happy), state: in_progress, balance: Sql.Numeric.from_i64(3), f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
			read = conn.run!(my_people).map_ok(|ps| ps.map(|p| (p.email, p.mood == MySchema.Mood.from_tag(Happy), p.state.map_ok(|s| s.to_str()), p.active, p.title))).map_err(Str.inspect)
			common
				.append(equal("mysql: a row is written through the module", wrote, Ok({})))
				.append(equal("mysql: and read back (two enums, Bool, defaults)", read, Ok([("a@x", Bool.True, Ok("in_progress"), Bool.True, "untitled")])))
		}
		["ms", dir] => {
			conn : Sql.Conn(MsSchema.Db)
			conn = Sql.connect!(pipe_driver(0)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
			made = run_script!(conn, ms_fixture)
			found = imported!(conn, "mssql", "MsSchema", ["app"], dir)
			fixed = run_script!(conn, ms_fixup)
			common = after_fixup!(conn, MsSchema.schema, made, found, fixed)
			wrote = conn.run!(Sql.insert(MsSchema.people, { email: "a@x", name: "a", balance: Sql.Numeric.from_i64(3), f32: 1.5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
			read = conn.run!(ms_people).map_ok(|ps| ps.map(|p| (p.email, p.active, p.level, p.n))).map_err(Str.inspect)
			common
				.append(equal("mssql: a row is written through the module", wrote, Ok({})))
				.append(equal("mssql: and read back (Bool, U8, defaults)", read, Ok([("a@x", Bool.True, Ok(200), -1)])))
		}
		_ => return Err(Exit(fail!("usage: dialects lite DIR | duck DIR | my DIR | ms DIR")))
	}
	var $failed = 0.U64
	for (name, result) in outcomes {
		match result {
			Ok({}) => say!("ok    ${name}")
			Err(why) => {
				$failed = $failed + 1
				say!("FAIL  ${name}: ${why}")
			}
		}
	}
	if $failed == 0 {
		say!("all import checks passed (${outcomes.len().to_str()})")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} import checks failed")))
	}
}

duck_people : Sql.Prepared(DuckSchema.Db, List(DuckSchema.People))
duck_people = Sql.from(DuckSchema.people).order_by(|p| p.id, Asc).ready()

my_people : Sql.Prepared(MySchema.Db, List(MySchema.People))
my_people = Sql.from(MySchema.people).order_by(|p| p.id, Asc).ready()

ms_people : Sql.Prepared(MsSchema.Db, List(MsSchema.People))
ms_people = Sql.from(MsSchema.people).order_by(|p| p.id, Asc).ready()

lite_people : Sql.Prepared(LiteSchema.Db, List(LiteSchema.People))
lite_people = Sql.from(LiteSchema.people).order_by(|p| p.id, Asc).ready()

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
	made = run_script!(conn, lite_fixture)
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
	planned = cmd!(["plan", "init"])
	drifted = cmd!(["adopt", "0001_init"])
	fixed = run_script!(conn, lite_fixup)
	drift = conn.verify!(LiteSchema.schema).map_ok(|ds| Sql.kept_drift(ds, []).other.map(Sql.drift_text)).map_err(Str.inspect)
	adopted = cmd!(["adopt", "0001_init"])
	twice = cmd!(["adopt", "0001_init"])
	file_text = Path.unix("${dir}/db/migrations/0001_init.sql").read_utf8!() ?? ""
	migrated = match Sql.migration("0001_init", file_text) {
		Ok(m) => conn.migrate!([m]).map_ok(|a| (a.ran, a.adopted)).map_err(Str.inspect)
		Err(e) => Err(Str.inspect(e))
	}
	wrote = conn.run!(Sql.insert(LiteSchema.people, { email: "a@x", name: "a", score: -5, level: 200 }).ready()).map_ok(|_| {}).map_err(Str.inspect)
	too_big = conn.run!(Sql.Unchecked.execute("INSERT INTO people (email, name, score, level) VALUES ('b@x', 'b', 1, 256)")).map_ok(|_| {}).map_err(|_| Refused)
	read = conn.run!(lite_people).map_ok(|ps| ps.map(|p| (p.email, p.active, p.score, p.level, p.title, p.n))).map_err(Str.inspect)
	conn.close!()
	[
		equal("sqlite: the fixture is made", made, Ok({})),
		equal("sqlite: `--schema` is refused (SQLite has no schemas here)", no_schemas, Err(Failed)),
		equal("sqlite: the tool writes the module", imported, Ok({})),
		equal("sqlite: the module is the golden file (tests/import/LiteSchema.roc)", written == golden, Bool.True),
		equal("sqlite: plan init writes the first file", planned, Ok({})),
		equal("sqlite: adopt refuses while the database differs from the schema", drifted, Err(Failed)),
		equal("sqlite: the fix-up script runs", fixed, Ok({})),
		equal("sqlite: after the fix-up, verify! finds no drift but what it cannot compare", drift, Ok([])),
		equal("sqlite: adopt records the first file", adopted, Ok({})),
		equal("sqlite: a second adopt refuses", twice, Err(Failed)),
		equal("sqlite: migrate! runs nothing of the adopted file", migrated, Ok(([], []))),
		equal("sqlite: a row is written through the module", wrote, Ok({})),
		equal("sqlite: the U8 column keeps its check (256 is refused)", too_big, Err(Refused)),
		equal("sqlite: and read back (Bool, I32, U8, defaults)", read, Ok([("a@x", Bool.True, -5, Ok(200), "untitled", -1)])),
	]
}

## The checks after the fixture, the import and the fix-up on a relay
## engine: the module is the golden file, `verify!` of its schema finds no
## drift but what it cannot compare, and `adopt!` records the first file once.
after_fixup! : Sql.Conn(Sql.Db(d, c)), List(Sql.Defined(Sql.Db(d, c))), Try({}, Str), Try(Str, Str), Try({}, Str) => List((Str, Try({}, Str))) where [d.Sql.Dialect]
after_fixup! = |conn, schema, made, found, fixed| {
	D : d
	dialect = D.sql_config({}).spec().name
	drift = conn.verify!(schema).map_ok(|ds| Sql.kept_drift(ds, []).other.map(Sql.drift_text)).map_err(Str.inspect)
	first = match Sql.plan("", schema) {
		Ok(p) => Sql.migration("0001_init", p.to_file("0001_init", KeepData)).map_err(Str.inspect)
		Err(e) => Err(Str.inspect(e))
	}
	adopted = match first {
		Ok(m) => conn.adopt!(m).map_err(Str.inspect)
		Err(e) => Err(e)
	}
	twice = match first {
		Ok(m) => conn.adopt!(m).map_err(|_| Refused)
		Err(_) => Ok({})
	}
	[
		equal("${dialect}: the fixture is made", made, Ok({})),
		equal("${dialect}: the module is the golden file", found, Ok("the golden file")),
		equal("${dialect}: the fix-up script runs", fixed, Ok({})),
		equal("${dialect}: after the fix-up, verify! finds no drift but what it cannot compare", drift, Ok([])),
		equal("${dialect}: adopt! records the first file", adopted, Ok({})),
		equal("${dialect}: a second adopt! refuses", twice, Err(Refused)),
	]
}

## Runs a script of the fixture or the fix-up.
run_script! : Sql.Conn(Sql.Db(d, c)), Str => Try({}, Str) where [d.Sql.Dialect]
run_script! = |conn, text| conn.run!(Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))).map_ok(|_| {}).map_err(Str.inspect)

## Runs the importer's requests, writes the module into `dir`, and says
## whether it is the golden file tests/import/<module_name>.roc.
imported! : Sql.Conn(Sql.Db(d, c)), Str, Str, List(Str), Str => Try(Str, Str) where [d.Sql.Dialect]
imported! = |conn, dialect, module_name, schemas, dir| {
	requests = MigrateCli.import_requests(dialect, schemas)?
	var $replies = []
	for text in requests {
		got = conn.run!(raw_rows(text)).map_err(|e| "${text}: ${Str.inspect(e)}")?
		$replies = $replies.append(got.rows)
	}
	out = MigrateCli.import_module(dialect, module_name, schemas, $replies)?
	Path.unix("${dir}/${module_name}.roc").write_bytes!(out.text.to_utf8()).map_err(Str.inspect)?
	golden = Path.unix("tests/import/${module_name}.roc").read_utf8!() ?? "(no golden file)"
	if (out.text == golden) Ok("the golden file") else Ok("not the golden file: see ${dir}/${module_name}.roc")
}

raw_rows : Str -> Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows) where [d.Sql.Dialect]
raw_rows = |text| Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

say! : Str => {}
say! = |text| {
	_ = Stderr.line!(text)
	{}
}

## Prints the reason; the exit code.
fail! : Str => I32
fail! = |why| {
	_ = Stderr.line!(why)
	1
}

## A driver over stdin and stdout (tests/relay_common.py), as in
## tests/e2e/dialects.roc: each request is one line of JSON out, each answer
## one line of JSON in; a script is a line of its own.
pipe_driver : U64 -> Dialect.Driver
pipe_driver = |id| {
	acquire!: |{}| Ok(pipe_connection(id)),
	shutdown!: |{}| {},
}

pipe_connection : U64 -> Dialect.Connection
pipe_connection = |id| {
	execute!: |request| exchange!({ conn: id, pinned: Bool.False, request }),
	begin!: |text| {
		_ = exchange!({ conn: id, pinned: Bool.False, request: { sql: text, params: [], columns: [], returns_rows: Bool.False } })?
		pinned : Dialect.Pinned
		pinned = {
			execute!: |request| exchange!({ conn: id, pinned: Bool.True, request }),
			script!: |text2| script!({ conn: id, pinned: Bool.True, script: text2 }),
		}
		Ok(pinned)
	},
	release!: |{}| {},
	script!: |text| script!({ conn: id, pinned: Bool.False, script: text }),
}

Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	answer!(text)
}

script! : { conn : U64, pinned : Bool, script : Str } => Try({}, Dialect.DriverError)
script! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("the script has no JSON form")
	answer!(text).map_ok(|_| {})
}

answer! : Str => Try(Dialect.Reply, Dialect.DriverError)
answer! = |text| {
	Stdout.line!(text) ? |_| Connection("cannot write the request")
	line = Stdin.line!() ? |_| Connection("the engine closed the pipe")
	parsed : Try(Answer, _)
	parsed = Json.parse(line)
	match parsed {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
