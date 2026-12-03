import sql.Dialect
import sql.Sql

## The part of the import apps that every engine shares (03 R472, R485):
## the checks after the fixture, the import and the fix-up, the scripts, the
## importer's requests, the report, and the pipe driver of the relays. One
## app per engine imports it with its own golden module
## (tests/import/dialects_lite.roc with LiteSchema.roc, dialects_duck.roc
## with DuckSchema.roc, dialects_my.roc with MySchema.roc, dialects_ms.roc
## with MsSchema.roc), so that each build stays well under the job's 600 s
## (F-15j2.2). It takes the app's file and line functions as arguments,
## since this module has no platform.
ImportCommon :: [].{

	## The mode words of the arguments: from the first that is one of
	## `modes` on, after whatever comes before it (the program's path).
	words : List(Str), List(Str) -> List(Str)
	words = |all, modes| match all.find_first_index(|a| modes.contains(a)) {
		Ok(i) => all.drop_first(i)
		Err(_) => []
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

	## Runs the importer's requests and gives the rows of their replies, in
	## order, for `MigrateCli.import_module`.
	replies! : Sql.Conn(Sql.Db(d, c)), List(Str) => Try(List(List(Dialect.Row)), Str) where [d.Sql.Dialect]
	replies! = |conn, requests| {
		var $replies = []
		for text in requests {
			got = conn.run!(raw_rows(text)).map_err(|e| "${text}: ${Str.inspect(e)}")?
			$replies = $replies.append(got.rows)
		}
		Ok($replies)
	}

	## Whether the module written is the golden file: `golden` is the text of
	## tests/import/<module>.roc, `written` the path the module went to.
	golden : Str, Str, Str -> Try(Str, Str)
	golden = |text, golden_text, written| if (text == golden_text) Ok("the golden file") else Ok("not the golden file: see ${written}")

	## The lines of the report, one per check and a last one, and the number
	## of checks that failed.
	report : List((Str, Try({}, Str))) -> { lines : List(Str), failed : U64 }
	report = |outcomes| {
		var $lines = []
		var $failed = 0.U64
		for (name, result) in outcomes {
			match result {
				Ok({}) => {
					$lines = $lines.append("ok    ${name}")
				}
				Err(why) => {
					$failed = $failed + 1
					$lines = $lines.append("FAIL  ${name}: ${why}")
				}
			}
		}
		last = if ($failed == 0) "all import checks passed (${outcomes.len().to_str()})" else "${$failed.to_str()} import checks failed"
		{ lines: $lines.append(last), failed: $failed }
	}

	## A check: `Ok({})` when `got` is `want`.
	check : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
	check = |name, got, want| equal(name, got, want)

	## A driver over a line exchange (tests/relay_common.py): `line!` writes
	## one line of JSON (a request) and reads one line of JSON (its answer),
	## or fails with why. A script is a line of its own,
	## `{"conn", "pinned", "script"}`.
	pipe_driver : U64, (Str => Try(Str, Str)) -> Dialect.Driver
	pipe_driver = |id, line!| {
		acquire!: |{}| Ok(pipe_connection(id, line!)),
		shutdown!: |{}| {},
	}
}

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))

raw_rows : Str -> Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows) where [d.Sql.Dialect]
raw_rows = |text| Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))

pipe_connection : U64, (Str => Try(Str, Str)) -> Dialect.Connection
pipe_connection = |id, line!| {
	connection : Dialect.Connection
	connection = {
		execute!: |request| exchange!(line!, { conn: id, pinned: Bool.False, request }),
		begin!: |text| {
			_ = exchange!(line!, { conn: id, pinned: Bool.False, request: { sql: text, params: [], columns: [], returns_rows: Bool.False } })?
			pinned : Dialect.Pinned
			pinned = {
				execute!: |request| exchange!(line!, { conn: id, pinned: Bool.True, request }),
				script!: |text2| script!(line!, { conn: id, pinned: Bool.True, script: text2 }),
			}
			Ok(pinned)
		},
		release!: |{}| {},
		script!: |text| script!(line!, { conn: id, pinned: Bool.False, script: text }),
	}
	connection
}

Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : (Str => Try(Str, Str)), { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line!, line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	answer!(line!, text)
}

script! : (Str => Try(Str, Str)), { conn : U64, pinned : Bool, script : Str } => Try({}, Dialect.DriverError)
script! = |line!, line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("the script has no JSON form")
	answer!(line!, text).map_ok(|_| {})
}

answer! : (Str => Try(Str, Str)), Str => Try(Dialect.Reply, Dialect.DriverError)
answer! = |line!, text| {
	line = line!(text) ? |why| Connection(why)
	parsed : Try(Answer, _)
	parsed = Json.parse(line)
	match parsed {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
