import sql.Dialect

## The pipe driver and the report of the cli apps (tests/e2e/cli_lite.roc,
## cli_pg.roc, cli_duck.roc, cli_my.roc, cli_ms.roc). They were one app,
## tests/e2e/cli.roc, whose build passed the job's 600 s (23 §27); each app
## now holds one engine's checks.
##
## The driver writes each request as one line of JSON and reads one line of
## JSON as its reply, so another process (tests/e2e.py, tests/relay_*.py)
## runs the statements on its connection `id`. A line is
## `{ conn, pinned, request }`: whether the request came through a
## transaction's `Pinned`. It takes the app's line exchange as a function,
## since this module has no platform.
CliPipe :: [].{

	## A driver over the line exchange `line!`: it writes one line (a
	## request) and reads one line (its answer), or fails with why.
	pipe_driver : U64, (Str => Try(Str, Str)) -> Dialect.Driver
	pipe_driver = |id, line!| {
		acquire!: |{}| Ok(CliPipe.pipe_connection(id, line!)),
		shutdown!: |{}| {},
	}

	## A request that does not come through a transaction's `Pinned` while
	## that connection is in a transaction is refused by the other process
	## with `InTransaction` (it asks its SQLite, `sqlite3_get_autocommit`):
	## the busy guard of 03 Q5 (14 F-7.1).
	pipe_connection : U64, (Str => Try(Str, Str)) -> Dialect.Connection
	pipe_connection = |id, line!| {
		connection : Dialect.Connection
		connection = {
			execute!: |request| exchange!(line!, { conn: id, pinned: Bool.False, request }),
			begin!: |text| {
				_ = exchange!(line!, { conn: id, pinned: Bool.False, request: { sql: text, params: [], columns: [], returns_rows: Bool.False } })?
				pinned : Dialect.Pinned
				pinned = { execute!: |request| exchange!(line!, { conn: id, pinned: Bool.True, request }) }
				Ok(pinned)
			},
			release!: |{}| {},
		}
		connection
	}

	## The line of one check's outcome: `ok    name` or `FAIL  name: why`.
	line : { name : Str, problem : Try({}, Str) } -> Str
	line = |o| match o.problem {
		Ok(_) => "ok    ${o.name}"
		Err(why) => "FAIL  ${o.name}: ${why}"
	}
}

## The reply of the other process: the reply, the failure it reports, or the
## refusal of the busy guard.
Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : (Str => Try(Str, Str)), { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line!, line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	line = line!(text) ? |why| Connection(why)
	answer : Try(Answer, _)
	answer = Json.parse(line)
	match answer {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}
