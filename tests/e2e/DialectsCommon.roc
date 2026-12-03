import sql.Dialect
import sql.Sql

## The part of the dialects apps that every engine shares (03 R422, R480):
## the common checks (`ping!`, the busy guard, raw rows, a script), the
## report of the checks, and the pipe driver of the relays. One app per
## engine imports it with its own engine module (tests/e2e/dialects_lite.roc
## with SecondLite.roc, dialects_duck.roc with SecondDuck.roc,
## dialects_my.roc with SecondMy.roc, dialects_ms.roc with SecondMs.roc), so
## that each build stays well under the job's 600 s (F-15n.6, F-15o.1).
##
## The pipe driver gives every optional part of the relays' protocol
## (tests/relay_common.py): a script is its own request line (`script!`),
## and a reply's `columns` and a failure's optional fields are read when
## present (`Json.parse` fills a present `?:` field, 03 R435). It takes the
## app's line exchange as a function, since this module has no platform.
DialectsCommon :: [].{

	## The mode words of the arguments: from the first that is one of
	## `modes` on, after whatever comes before it (the program's path).
	words : List(Str), List(Str) -> List(Str)
	words = |all, modes| match all.find_first_index(|a| modes.contains(a)) {
		Ok(i) => all.drop_first(i)
		Err(_) => []
	}

	## The common checks (03 R422): `ping!`, the busy guard, raw rows and a
	## script, on one connection whose database has no table `dl` yet; `ddl`
	## makes it, with an integer key `a` and a text `b`.
	##
	## `captured` is what a `Conn` captured by a transaction's body does on
	## this transport (14 F-7.1): the driver refuses it (`Busy(InTransaction)`,
	## the relays' busy guard), or it runs on the transaction's own
	## connection (basic-cli's SQLite is one connection). `scripts` is what
	## `Sql.Unchecked.script` does: it runs; the driver has no `script!`
	## (`Unsupported`); or the relay has no `script(text)` and answers
	## `relay-script`. `select_one` is what `ping!`'s fallback, `SELECT 1`,
	## gives: it answers, or the transport fails it with the code given.
	common! : Sql.Conn(Sql.Db(d, c)), Str, [Refused, Inside], [Runs, Unsupported, RelayRefuses], [Answers, Fails(Str)] => List((Str, Try({}, Str))) where [d.Sql.Dialect]
	common! = |conn, ddl, captured, scripts, select_one| {
		var $out = []

		# ping!: no `status!` in these drivers, so `SELECT 1` (03 R328).
		$out = $out.append(pinged("ping!", conn.ping!(), select_one))
		seen : Try(Try({}, [Db(Sql.Error)]), [Db(Sql.Error), App({}), TooManyRetries(Sql.Error)])
		seen = conn.transaction!({}, |_tx| Ok(conn.ping!()))
		want_seen = match captured {
			Refused => Ok(Err(Db(Busy(InTransaction))))
			Inside => Ok(Ok({}))
		}
		$out = $out.append(equal("ping! of a Conn captured by a transaction's body (${Str.inspect(captured)})", seen, want_seen))
		$out = $out.append(pinged("ping! after the transaction", conn.ping!(), select_one))

		# Raw rows (03 R301): the names of a two-column read and its cells as text.
		made : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		made = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(ddl)]))
		$out = $out.append(equal("the table", conn.run!(made).map_ok(|_| {}), Ok({})))
		filled : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		filled = Sql.Unchecked.execute("INSERT INTO dl (a, b) VALUES (1, 'x'), (2, 'y;z')")
		$out = $out.append(equal("two rows written", conn.run!(filled), Ok({ affected: 2 })))
		dump : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
		dump = Sql.Unchecked.rows("SELECT a, b FROM dl ORDER BY a")
		raw = conn.run!(dump)
		$out = $out.append(equal("raw rows: the columns", raw.map_ok(|r| r.columns), Ok(["a", "b"])))
		$out = $out.append(equal("raw rows: the cells as text", raw.map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell)))), Ok([["1", "x"], ["2", "y;z"]])))

		# A script: a `;` inside a string literal, then a second statement.
		two : Sql.Prepared(Sql.Db(d, c), {})
		two = Sql.Unchecked.script("INSERT INTO dl (a, b) VALUES (10, 'p;q'); INSERT INTO dl (a, b) VALUES (11, 'r')")
		ran = conn.run!(two)
		after : Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows)
		after = Sql.Unchecked.rows("SELECT b FROM dl WHERE a >= 10 ORDER BY a")
		left = conn.run!(after).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell))))
		$out = match scripts {
			Runs =>
				$out
					.append(equal("a script of two statements runs", ran, Ok({})))
					.append(equal("a script: both rows are there", left, Ok([["p;q"], ["r"]])))
			Unsupported =>
				$out
					.append(("a script without the driver's script! is Unsupported", if (is_unsupported(ran)) Ok({}) else Err("got ${Str.inspect(ran)}")))
					.append(equal("a refused script writes nothing", left, Ok([])))
			RelayRefuses => {
				# The relay's answer carries an optional field (`hint`), which
				# the pipe driver reads into the server error's `info`.
				info = match ran {
					Err(Db(Server(s))) => Ok((s.info().code, s.info().hint))
					Err(Db(e)) => Err("not a server error: ${Str.inspect(e)}")
					Ok(_) => Err("the script ran")
				}
				$out
					.append(equal("a script the relay does not run: its code and hint", info, Ok(("relay-script", "a relay runs a script when its connection has script(text)"))))
					.append(equal("a refused script writes nothing", left, Ok([])))
			}
		}
		$out
	}

	## The engine module's failures as checks: one passing line when it has none.
	own : Str, List(Str) -> List((Str, Try({}, Str)))
	own = |engine, failures| if (failures.is_empty()) [("${engine}: the engine's own checks", Ok({}))] else failures.map(|why| ("${engine}", Err(why)))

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
		last = if ($failed == 0) "all dialects checks passed (${outcomes.len().to_str()})" else "${$failed.to_str()} dialects checks failed"
		{ lines: $lines.append(last), failed: $failed }
	}

	## A driver over a line exchange (tests/relay_common.py, tests/e2e.py):
	## `line!` writes one line of JSON (a request) and reads one line of JSON
	## (its answer), or fails with why. A script is a line of its own,
	## `{"conn", "pinned", "script"}`.
	pipe_driver : U64, (Str => Try(Str, Str)) -> Dialect.Driver
	pipe_driver = |id, line!| {
		acquire!: |{}| Ok(pipe_connection(id, line!)),
		shutdown!: |{}| {},
	}
}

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

## The answer of the relay: the reply (with its `columns` when the relay
## gives them), the failure with every field the relay gives, or the refusal
## of the busy guard.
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

## A check of `ping!`'s result: `Ok({})`, or the server error of the code
## the transport is known to fail `SELECT 1` with.
pinged : Str, Try({}, [Db(Sql.Error)]), [Answers, Fails(Str)] -> (Str, Try({}, Str))
pinged = |name, got, select_one| match select_one {
	Answers => equal(name, got, Ok({}))
	Fails(code) => {
		seen_code = match got {
			Err(Db(Server(s))) => s.info().code
			Err(Db(_)) => ""
			Ok(_) => ""
		}
		("${name} (SELECT 1 fails through this transport with ${code})", if (seen_code == code) Ok({}) else Err("got ${Str.inspect(got)}"))
	}
}

is_unsupported : Try({}, [Db(Sql.Error)]) -> Bool
is_unsupported = |r| match r {
	Err(Db(Unsupported(_))) => Bool.True
	_ => Bool.False
}

equal : Str, a, a -> (Str, Try({}, Str)) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| (name, if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}"))
