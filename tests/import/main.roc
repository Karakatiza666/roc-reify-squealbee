# `MigrateCli import` and `adopt`, and native enum and domain columns, on
# PostgreSQL through the driver of basic-cli (03 R305, R306). An app of its
# own, so that its build stays short next to the cli apps (tests/e2e/cli_*.roc).
#
#   main DIR   PostgreSQL at PGHOST:PGPORT (PGUSER, PGPASSWORD): the database
#              sqlb_import, made again from tests/import/fixture.sql; the
#              tool writes its module and plan in DIR (an empty folder)
#
# Schema.roc next to this file is the module that `import` writes for the
# fixture (the golden file): the run compares the text it writes with it,
# and this app builds against it. Then `plan init`; `adopt` refuses while
# the database differs from the schema; tests/import/fixup.sql makes them
# agree; `adopt` records the file, a second `adopt` refuses, and `migrate!`
# runs nothing. Reads and writes of the enum and domain columns go through
# the builder. Prints one line per check and exits with an error when one
# fails.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.OsStr
import pf.Env
import pf.Path
import sql.Sql
import sql.Postgres
import cli_sql.PgCli
import cli_sql.MigrateCli
import Schema
import "fixture.sql" as fixture : Str
import "fixup.sql" as fixup : Str

Db : Schema.Db

## The people of a mood, a captured value bound as `$1::mood`.
in_mood : Schema.Mood -> Sql.Prepared(Db, List(Str))
in_mood = |m| Sql.from(Schema.people).filter(|p| p.mood == m).order_by(|p| p.email, Asc).select(|p| p.email).ready()

add_person : Str, Schema.Mood, Schema.PositiveInt -> Sql.Prepared(Db, Sql.Written)
add_person = |email, mood, age| Schema.people_new.insert({ email, name: "n", mood, age, balance: Sql.Numeric.from_i64(1), tags: ["a"], joined: Postgres.Timestamptz.from_micros(0) }).ready()

add_ageless : Str, Schema.Mood -> Sql.Prepared(Db, Sql.Written)
add_ageless = |email, mood| Schema.people_new.insert({ email, name: "n", mood, balance: Sql.Numeric.from_i64(1), tags: ["a"], joined: Postgres.Timestamptz.from_micros(0) }).ready()

add_task : Sql.Key(Schema.People), I32, Schema.AppTaskState -> Sql.Prepared(Db, Sql.Written)
add_task = |owner, seq, state| Schema.app_tasks_new.insert({ owner, seq, state }).ready()

everyone : Sql.Prepared(Db, List(Schema.People))
everyone = Sql.from(Schema.people).order_by(|p| p.id, Asc).ready()

tasks_in : Schema.AppTaskState -> Sql.Prepared(Db, List(Schema.AppTasks))
tasks_in = |s| Sql.from(Schema.app_tasks).filter(|t| t.state == s).order_by(|t| t.seq, Asc).ready()

Outcome : { name : Str, problem : Try({}, Str) }

equal : Str, a, a -> Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

server_code : Try(a, [Db(Sql.Error)]) -> Str
server_code = |r| match r {
	Ok(_) => "ok"
	Err(Db(Server(s))) => s.info().code
	Err(Db(e)) => Str.inspect(e)
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	dir = match args.map(|a| a.to_str_try() ?? "") {
		[.., d] if d != "" and !d.ends_with("/import") => d
		_ => return Err(Exit(fail!("usage: main DIR")))
	}
	base = pg_config!({})
	admin : Sql.Conn(Postgres.Db({}))
	admin = Sql.connect!(PgCli.driver(base)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("DROP DATABASE IF EXISTS sqlb_import")) ? |e| Exit(fail!("DROP DATABASE: ${Str.inspect(e)}"))
	_ = admin.run!(Sql.Unchecked.execute("CREATE DATABASE sqlb_import")) ? |e| Exit(fail!("CREATE DATABASE: ${Str.inspect(e)}"))
	admin.close!()
	at = { ..base, database: "sqlb_import" }
	conn : Sql.Conn(Db)
	conn = Sql.connect!(PgCli.driver(at)) ? |e| Exit(fail!("cannot connect: ${Str.inspect(e)}"))
	made = conn.run!(Sql.Unchecked.script(Sql.Unchecked.Script.from_text(fixture))).map_ok(|_| {}).map_err(Str.inspect)
	tool : MigrateCli.Tool(Db)
	tool = {
		folder: "${dir}/db",
		module_file: "${dir}/Migrations.roc",
		schema: Schema.schema,
		snapshot: "",
		files: [],
		connect!: |_| Sql.connect!(PgCli.driver(at)).map_err(Str.inspect),
	}
	cmd! = |words| MigrateCli.main!(words.map(OsStr.from_str), tool).map_err(|_| Failed)
	imported = cmd!(["import", "${dir}/Schema.roc", "--schema", "app"])
	written = Path.unix("${dir}/Schema.roc").read_utf8!() ?? "(none)"
	golden = Path.unix("tests/import/Schema.roc").read_utf8!() ?? "(no golden file)"
	again = cmd!(["import", "${dir}/Schema.roc", "--schema", "app"])
	planned = cmd!(["plan", "init"])
	drifted = cmd!(["adopt", "0001_init"])
	fixed = conn.run!(Sql.Unchecked.script(Sql.Unchecked.Script.from_text(fixup))).map_ok(|_| {}).map_err(Str.inspect)
	drift = conn.verify!(Schema.schema).map_ok(|ds| Sql.kept_drift(ds, []).other.map(Sql.drift_text)).map_err(Str.inspect)
	adopted = cmd!(["adopt", "0001_init"])
	twice = cmd!(["adopt", "0001_init"])
	file_text = Path.unix("${dir}/db/migrations/0001_init.sql").read_utf8!() ?? ""
	migrated = match Sql.migration("0001_init", file_text) {
		Ok(m) => conn.migrate!([m]).map_ok(|a| (a.ran, a.adopted)).map_err(Str.inspect)
		Err(e) => Err(Str.inspect(e))
	}
	people_written = [
		conn.run!(add_person("a@x", Schema.Mood.from_tag(Happy), Schema.PositiveInt.from_value(30))),
		conn.run!(add_ageless("b@x", Schema.Mood.from_tag(Sad))),
		conn.run!(add_ageless("c@x", Schema.Mood.from_tag(Happy))),
	]
		.map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	zero_age = server_code(conn.run!(add_person("d@x", Schema.Mood.from_tag(Calm), Schema.PositiveInt.from_value(0))))
	happy = conn.run!(in_mood(Schema.Mood.from_tag(Happy))).map_err(Str.inspect)
	read = conn.run!(everyone).map_ok(|ps| ps.map(|p| (p.email, p.mood == Schema.Mood.from_tag(Happy), p.age.map_ok(|a| a == Schema.PositiveInt.from_value(30))))).map_err(Str.inspect)
	in_progress = Schema.AppTaskState.from_str("in_progress") ?? crash "a label"
	first_id = match conn.run!(everyone) {
		Ok([p, ..]) => p.id
		_ => Sql.Key.of(0)
	}
	task_written = conn.run!(add_task(first_id, 1, in_progress)).map_ok(|_| {}).map_err(Str.inspect)
	tasks = conn.run!(tasks_in(in_progress)).map_ok(|ts| ts.map(|t| (t.seq, t.state.to_str()))).map_err(Str.inspect)
	outcomes = [
		equal("import: the fixture is made", made, Ok({})),
		equal("import: the tool writes the module", imported, Ok({})),
		equal("import: the module is the golden file (tests/import/Schema.roc)", written == golden, Bool.True),
		equal("import: a second import refuses to write over the module", again, Err(Failed)),
		equal("import: plan init writes the first file", planned, Ok({})),
		equal("import: adopt refuses while the database differs from the schema", drifted, Err(Failed)),
		equal("import: the fix-up script runs", fixed, Ok({})),
		equal("import: after the fix-up, verify! finds no drift but what it cannot compare", drift, Ok([])),
		equal("import: adopt records the first file", adopted, Ok({})),
		equal("import: a second adopt refuses", twice, Err(Failed)),
		equal("import: migrate! runs nothing of the adopted file", migrated, Ok(([], []))),
		equal("import: rows with an enum and a domain value are written", people_written, List.repeat(Ok({}), 3)),
		equal("import: the domain's CHECK refuses 0 (23514)", zero_age, "23514"),
		equal("import: a captured enum value filters ($1::mood)", happy, Ok(["a@x", "c@x"])),
		equal("import: enum and domain values read back", read, Ok([("a@x", Bool.True, Ok(Bool.True)), ("b@x", Bool.False, Err(Null)), ("c@x", Bool.True, Err(Null))])),
		equal("import: an enum whose label is not a tag name is written", task_written, Ok({})),
		equal("import: and read back by a captured value", tasks, Ok([(1, "in_progress")])),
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
		_ = Stdout.line!("all import checks passed")
		Ok({})
	} else {
		Err(Exit(fail!("${$failed.to_str()} import checks failed")))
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
