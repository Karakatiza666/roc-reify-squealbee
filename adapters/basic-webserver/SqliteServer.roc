import pf.Sqlite
import sql.Dialect

## A `Dialect.Driver` over basic-webserver's SQLite (0.22.0, which bundles
## SQLite 3.49): the connection of `Sql.connect!` for a pool the application
## opened with `Sqlite.open!` in `init!` and keeps in its context.
##
## ```roc
## conn : Sql.Conn(Lite)
## conn = Sql.connect!(SqliteServer.driver(context.db))?
## ```
##
## The platform's `Sqlite.Db` is a pool, and it pins a connection only inside
## a transaction (`Sqlite.begin!`). So:
## - a statement runs on whichever pooled connection the platform leases;
## - `begin!` (an `atomic()` statement) is a platform transaction: `BEGIN`,
##   `BEGIN IMMEDIATE` or `BEGIN EXCLUSIVE` chooses its mode, and the runner's
##   `COMMIT` and `ROLLBACK` finish it;
## - a statement that returns no rows outside a transaction runs in one of its
##   own, so that `changes()` is read on the connection that ran it;
## - the platform sets `PRAGMA foreign_keys = ON` on every pooled connection;
##   a session statement of `Sql.connect!` reaches only the connection that
##   ran it, so a plugin's `on_connect` cannot be relied on with a pool;
## - so `conn.migrate!` refuses each file that rebuilds a table here (foreign
##   keys are on in its transaction). Apply the SQLite migrations with the
##   `up` command of a basic-cli tool such as `examples/tasks/migrate.roc`
##   (one connection) before the server starts (03 R50); `conn.verify!`
##   works here.
##
## Parameters bind by name: the platform binds `?1` as the parameter named
## `?1`. Each query is bounded by `Sqlite.default_query_limits` (10,000 rows,
## 16 MB, 5 s); `driver_with` takes other limits. The platform reports a
## failure's primary result code and message only, so the extended code that
## `Dialect.sqlite_classify` reads is recovered from the message for
## constraints.
SqliteServer :: [].{

	## The driver of a pool, with the default query limits.
	driver : Sqlite.Db -> Dialect.Driver
	driver = |db| SqliteServer.driver_with(db, Sqlite.default_query_limits)

	## The driver of a pool, with these query limits.
	driver_with : Sqlite.Db, Sqlite.QueryLimits -> Dialect.Driver
	driver_with = |db, limits| {
		connection : Dialect.Connection
		connection = {
			execute!: |request| pooled!(db, limits, request),
			begin!: |text| {
				txn = Sqlite.begin!(db, mode_of(text)) ? failure
				Ok({ execute!: |request| pinned!(txn, limits, request) })
			},
			release!: |{}| {},
		}
		{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
	}
}

## The parameters of a statement, bound by name (`?1`, `?2`, ..), through the
## platform's parameter encoding.
Params :: List({ name : Str, value : Sqlite.Value }).{
	encoder_for : Sqlite.ParamsEncoding -> (Params, Sqlite.ParamsState -> Try(Sqlite.ParamsState, Sqlite.QueryError))
	encoder_for = |_| |Params.(bindings), state| Ok({ ..state, bindings: state.bindings.concat(bindings) })
}

## A whole result row, with its column names, through the platform's row
## parser: every column, of any type.
WholeRow :: { names : List(Str), values : List(Sqlite.Value) }.{
	parser_for : Sqlite.RowEncoding -> (Sqlite.RowState -> Try({ value : WholeRow, rest : Sqlite.RowState }, Sqlite.QueryError))
	parser_for = |_| |state| Ok({ value: WholeRow.({ names: state.columns, values: state.values }), rest: { ..state, next: state.columns.len(), current: NoCurrent } })

	cells : WholeRow -> Dialect.Row
	cells = |WholeRow.(r)| r.names.map_with_index(
		|name, i| {
			cell = match r.values.get(i) {
				Ok(Null) | Err(_) => Null
				Ok(Integer(n)) => Int(n)
				Ok(Real(f)) => Real(f)
				Ok(String(t)) => Text(t)
				Ok(Bytes(b)) => Bytes(b)
			}
			{ name, cell }
		},
	)
}

params_of : List(Dialect.Param) -> Params
params_of = |ps| Params.(ps.map_with_index(|p, i| { name: "?${(i + 1).to_str()}", value: value(p) }))

value : Dialect.Param -> Sqlite.Value
value = |p| match p {
	Null => Null
	Bool(b) => Integer(if (b) 1 else 0)
	Int(n) => Integer(n)
	Real(f) => Real(f)
	Text(t) => String(t)
	Bytes(b) => Bytes(b)
	Typed(t) => String(t.text)
}

## A statement on the pool. One that returns no rows runs in a transaction of
## its own, so that `changes()` is read on its connection.
pooled! : Sqlite.Db, Sqlite.QueryLimits, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
pooled! = |db, limits, request|
	if request.returns_rows {
		rows : List(WholeRow)
		rows = Sqlite.query_many!({ db, query: request.sql, params: params_of(request.params), limits }) ? failure
		Ok({ rows: rows.map(|r| r.cells()), affected: 0, tag: tag_of(request.sql) })
	} else {
		txn = Sqlite.begin!(db, Deferred) ? failure
		match pinned!(txn, limits, request) {
			Ok(reply) => {
				txn.commit!() ? failure
				Ok(reply)
			}
			Err(e) => {
				_ = txn.rollback!()
				Err(e)
			}
		}
	}

## A statement inside a platform transaction; `COMMIT` and `ROLLBACK` finish it.
pinned! : Sqlite.Transaction, Sqlite.QueryLimits, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
pinned! = |txn, limits, request| match request.sql {
	"COMMIT" => txn.commit!().map_ok(|_| { rows: [], affected: 0, tag: "COMMIT" }).map_err(failure)
	"ROLLBACK" => txn.rollback!().map_ok(|_| { rows: [], affected: 0, tag: "ROLLBACK" }).map_err(failure)
	_ =>
		if request.returns_rows {
			rows : List(WholeRow)
			rows = txn.query_many!({ query: request.sql, params: params_of(request.params), limits }) ? failure
			Ok({ rows: rows.map(|r| r.cells()), affected: 0, tag: tag_of(request.sql) })
		} else {
			txn.execute!({ query: request.sql, params: params_of(request.params) }) ? failure
			changed : List(WholeRow)
			changed = txn.query_many!({ query: "SELECT changes()", params: params_of([]), limits }) ? failure
			affected = match changed.first().map_ok(|r| r.cells()) {
				Ok([{ cell: Int(n), .. }]) => n.to_u64_try() ?? 0
				_ => 0
			}
			Ok({ rows: [], affected, tag: tag_of(request.sql) })
		}
}

mode_of : Str -> Sqlite.TransactionMode
mode_of = |text|
	if text.contains("IMMEDIATE") {
		Immediate
	} else if text.contains("EXCLUSIVE") {
		Exclusive
	} else {
		Deferred
	}

## A platform failure as the driver's error. A constraint failure gets the
## extended result code its message names (`2067` for a unique key, 05 §10.1).
failure : Sqlite.QueryError -> Dialect.DriverError
failure = |e| match e {
	SqliteErr(code, message) => Server({ code: code_of(code, message), message })
	PoolSaturated => Timeout("no pooled SQLite connection became free in time")
	QueryTimedOut => Timeout("the statement ran longer than its time limit")
	other => Protocol(Str.inspect(other))
}

code_of : Sqlite.ErrCode, Str -> Str
code_of = |code, message| match code {
	Constraint =>
		if message.starts_with("UNIQUE constraint failed") {
			"2067"
		} else if message.starts_with("FOREIGN KEY constraint failed") {
			"787"
		} else if message.starts_with("CHECK constraint failed") {
			"275"
		} else if message.starts_with("NOT NULL constraint failed") {
			"1299"
		} else {
			"19"
		}
	Busy => "5"
	Locked => "6"
	_ => Str.inspect(code)
}

## The statement's first word, as a command tag (`INSERT`, `COMMIT`).
tag_of : Str -> Str
tag_of = |sql| match sql.split_first(" ") {
	Ok(parts) => parts.before
	Err(_) => sql
}
