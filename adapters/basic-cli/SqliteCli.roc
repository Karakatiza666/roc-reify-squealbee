import pf.Sqlite
import sql.Dialect

## A `Dialect.Driver` over basic-cli's SQLite (0.28.1, which bundles SQLite
## 3.49): the connection of `Sql.connect!` for a database the application
## opened with `Sqlite.open!`.
##
## ```roc
## db = Sqlite.open!("app.db", {})?
## conn : Sql.Conn(Lite)
## conn = Sql.connect!(SqliteCli.driver(db))?
## ```
##
## A basic-cli `Sqlite.Db` is one connection, so it is the pinned connection of
## a transaction too: `begin!` sends the `BEGIN` text on it. The platform
## prepares each text once per connection and keeps it (at most 32).
##
## Each value binds as SQLite stores it: `Bool` as the integer 0 or 1, a
## `Typed` value as its text. A statement that returns rows runs with
## `query_all!` and the platform's whole-row decoder; one that returns none
## runs with `execute!`, and `affected` is SQLite's `changes()` after it.
## A failure reported by SQLite carries its extended result code, which
## `Dialect.sqlite_classify` reads (`2067`, a unique key).
##
## It has `script!` (on the connection and in a transaction): a script
## (`Sql.Unchecked.script`) runs with the platform's `execute_script!`, each
## statement in turn until one fails; the ones before it stay unless the
## text has its own `BEGIN` or the script runs in a transaction.
SqliteCli :: [].{

	## The driver of one open database.
	driver : Sqlite.Db -> Dialect.Driver
	driver = |db| {
		connection : Dialect.Connection
		connection = {
			execute!: |request| execute!(db, request),
			begin!: |text| {
				_ = execute!(db, { sql: text, params: [], columns: [], returns_rows: Bool.False })?
				pinned : Dialect.Pinned
				pinned = { execute!: |request| execute!(db, request), script!: |script| script!(db, script) }
				Ok(pinned)
			},
			release!: |{}| {},
			script!: |script| script!(db, script),
		}
		{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
	}
}

execute! : Sqlite.Db, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
execute! = |db, request| {
	query = Sqlite.Query.new(request.sql, request.params.map(value))
	if request.returns_rows {
		match db.query_all!(query, Sqlite.Decoder.row) {
			Ok(rows) => Ok({ rows: rows.map(row), affected: 0, tag: tag_of(request.sql) })
			Err(SqliteErr(e)) => Err(failure(e, request.sql))
			Err(BadRow(_)) => Err(Protocol("a text value of the result is not valid UTF-8"))
			Err(Interrupted) => Err(Connection("interrupted by a signal"))
			Err(Closed) => Err(Connection("the connection is closed"))
		}
	} else {
		match db.execute!(query) {
			Ok({}) => {
				affected = match db.query_one!(Sqlite.Query.new("SELECT changes()", []), Sqlite.Decoder.i64(0)) {
					Ok(n) => n.to_u64_try() ?? 0
					Err(_) => 0
				}
				Ok({ rows: [], affected, tag: tag_of(request.sql) })
			}
			# SQLite answers some statements that return no rows to the caller
			# with a row of its own: `ALTER TABLE .. ADD COLUMN` with a CHECK on
			# a table that has rows checks them with a query (SQLite 3.37 and
			# later). The platform refuses that in `execute!`; run it as a query
			# and drop the rows (15 F-8.6).
			Err(SqliteErr(ReturnsRows)) =>
				match db.query_all!(query, Sqlite.Decoder.row) {
					Ok(_) => Ok({ rows: [], affected: 0, tag: tag_of(request.sql) })
					Err(SqliteErr(e)) => Err(failure(e, request.sql))
					Err(BadRow(_)) => Err(Protocol("a text value of the result is not valid UTF-8"))
					Err(Interrupted) => Err(Connection("interrupted by a signal"))
					Err(Closed) => Err(Connection("the connection is closed"))
				}
			Err(SqliteErr(e)) => Err(failure(e, request.sql))
			Err(Interrupted) => Err(Connection("interrupted by a signal"))
			Err(Closed) => Err(Connection("the connection is closed"))
		}
	}
}

## A script (`Sql.Unchecked.script`, 03 R418): the platform's
## `execute_script!` runs each statement of the text in order and stops at
## the first that fails; the statements before it stay, unless the text has
## its own `BEGIN` or the script runs inside a transaction.
script! : Sqlite.Db, Str => Try({}, Dialect.DriverError)
script! = |db, text| match db.execute_script!(text) {
	Ok({}) => Ok({})
	Err(SqliteErr(e)) => Err(failure(e, text))
	Err(Interrupted) => Err(Connection("interrupted by a signal"))
	Err(Closed) => Err(Connection("the connection is closed"))
}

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

row : Sqlite.Row -> Dialect.Row
row = |r| r.column_names.map_with_index(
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

## A failure of SQLite, or of the platform's call, which names the statement.
failure : Sqlite.Err, Str -> Dialect.DriverError
failure = |e, sql| match e {
	Failed(f) => Server({ code: f.extended_code.to_str(), message: f.message })
	_ => Protocol("${e.to_str()}: ${sql}")
}

## The statement's first word, as a command tag (`INSERT`, `COMMIT`).
tag_of : Str -> Str
tag_of = |sql| match sql.split_first(" ") {
	Ok(parts) => parts.before
	Err(_) => sql
}
