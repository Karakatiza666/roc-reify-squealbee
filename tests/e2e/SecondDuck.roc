import sql.Dialect
import sql.Sql
import sql.Duckdb
import sql.Postgres

## The DuckDB checks of tests/e2e/dialects_duck.roc (`dialects_duck duck`, through
## tests/relay_duckdb.py --lib), run after the common checks on the same
## connection. Each check that fails gives one line: what it checked, and
## what it got. Its own module, so that the package of each engine edits
## only its own file (03 R423).
##
## Package M (03 R445 to R452): the fields of a server error's `info` that the
## classifier reads from DuckDB's messages (R397, R398) and
## `Sql.unique_columns` by a key's columns (R401); tables of schemas
## (R402, R403) with `verify!`; a native enum (R416); scripts (R419); list
## columns (R420); a captured `Sql.Numeric` (R407); the reply check by
## column types (R421).
SecondDuck :: [].{

	## What `Sql.Unchecked.script` does through the relay, which the common
	## check of a script expects: `Runs` when the relay's connection has
	## `script(text)` (the script's rows are then there), `RelayRefuses`
	## while it has none (the answer `relay-script`).
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = Runs

	## The failures of the engine's own checks.
	checks! : Sql.Conn(Duckdb.Db({})) => List(Str)
	checks! = |conn| {
		var $out = []
		$out = $out.concat(errors!(conn))
		$out = $out.concat(schemas!(conn))
		$out = $out.concat(scripts!(conn))
		$out = $out.concat(lists!(conn))
		$out = $out.concat(numerics!(conn))
		$out = $out.concat(varchars!(conn))
		$out = $out.concat(replies!(conn))
		$out = $out.concat(natives!(conn))
		$out = $out.concat(generated!(conn))
		$out
	}

	## The database type of the `U128` checks (`SecondDuck.u128!`): the same engine
	## with the plugin `Duckdb.u128`.
	U128App :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Duckdb.config([Duckdb.u128])
	}

	U128Db : Sql.Db(SecondDuck.U128App, Duckdb.Caps({ u128 : {} }))

	## The failures of the `U128` checks, on a connection of the same engine
	## with the plugin (tests/e2e/dialects_*.roc connect with it).
	u128! : Sql.Conn(SecondDuck.U128Db) => List(Str)
	u128! = |conn| u128_cases!(conn)
}

Duck : Duckdb.Db({})

## The failure of a check, or nothing.
check : Str, a, a -> List(Str) where [a.is_eq : a, a -> Bool]
check = |name, got, want| if (got == want) [] else ["${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}"]

## A statement of text.
exec! : Sql.Conn(Duck), Str => Try({}, [Db(Sql.Error)])
exec! = |conn, text| {
	p : Sql.Prepared(Duck, Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {})
}

## The rows of a read as text.
texts! : Sql.Conn(Duck), Str => Try(List(List(Str)), [Db(Sql.Error)])
texts! = |conn, text| {
	p : Sql.Prepared(Duck, Sql.Unchecked.Rows)
	p = Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell))))
}

## `info` fields of a failed statement: the class's tag, then the fields.
Seen : { class : Str, table : Str, column : Str, detail : Str, payload : Str }

seen : Try(a, [Db(Sql.Error)]) -> Try(Seen, Str)
seen = |r| match r {
	Ok(_) => Err("the statement did not fail")
	Err(Db(Server(e))) => {
		(class, payload, info) = match e {
			Unique(x) => ("Unique", x.constraint, x.info)
			ForeignKey(x) => ("ForeignKey", x.constraint, x.info)
			Check(x) => ("Check", x.constraint, x.info)
			NotNull(x) => ("NotNull", x.column, x.info)
			Other(i) => ("Other", "", i)
			_ => ("another class", "", Dialect.info_of({ code: "", message: Str.inspect(e) }))
		}
		Ok({ class, table: info.table, column: info.column, detail: info.detail, payload })
	}
	Err(Db(e)) => Err("not a server error: ${Str.inspect(e)}")
}

# ---------------------------------------------------------------------------
# Server errors (03 R397, R398, R401).

errors! : Sql.Conn(Duck) => List(Str)
errors! = |conn| {
	made = [
		"CREATE TABLE ep (id BIGINT PRIMARY KEY, email VARCHAR UNIQUE, age BIGINT CHECK (age > 0), n VARCHAR NOT NULL)",
		"CREATE TABLE ec (p BIGINT REFERENCES ep (id))",
		"INSERT INTO ep VALUES (1, 'x@y', 5, 'a')",
	].map_try!(|s| exec!(conn, s))
	dup = exec!(conn, "INSERT INTO ep VALUES (1, 'z@y', 5, 'a')")
	dup_email = exec!(conn, "INSERT INTO ep VALUES (2, 'x@y', 5, 'a')")
	fk = exec!(conn, "INSERT INTO ec VALUES (9)")
	chk = exec!(conn, "INSERT INTO ep VALUES (3, 'q@y', -1, 'a')")
	nn = exec!(conn, "INSERT INTO ep (id, email, age) VALUES (4, 'r@y', 1)")
	[]
		.concat(check("error detail: the tables", made.map_ok(|_| {}), Ok({})))
		.concat(check("error detail: a repeated primary key", seen(dup), Ok({ class: "Unique", table: "", column: "id", detail: "Duplicate key \"id: 1\"", payload: "" })))
		.concat(check("error detail: a repeated unique", seen(dup_email), Ok({ class: "Unique", table: "", column: "email", detail: "Duplicate key \"email: x@y\"", payload: "" })))
		.concat(check("error detail: a foreign key", seen(fk), Ok({ class: "ForeignKey", table: "", column: "id", detail: "Violates foreign key constraint because key \"id: 9\" does not exist in the referenced table", payload: "" })))
		.concat(check("error detail: a check", seen(chk), Ok({ class: "Check", table: "ep", column: "", detail: "CHECK((age > 0))", payload: "" })))
		.concat(check("error detail: a not-null column", seen(nn), Ok({ class: "NotNull", table: "ep", column: "n", detail: "", payload: "n" })))
}

# ---------------------------------------------------------------------------
# Tables of schemas (03 R402, R403), `verify!`, and `unique_columns` by columns.

Acct : { id : I64, email : Str }

Entry : { id : I64, code : Str, acct : I64 }

app_accts : Sql.Table(Duck, Acct)
app_accts = Sql.table_in("app", "accts")

audit_accts : Sql.Table(Duck, Entry)
audit_accts = Sql.table_in("audit", "accts")

## Two tables of one name in two schemas, with keys of other columns, and
## a table of the session's schema.
accts_schema : List(Sql.Defined(Duck))
accts_schema = [
	app_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
	audit_accts.define().identity(|a| a.id).unique(|a| a.code).done(),
	plain_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
]

## The same columns as `app.accts`, in the session's schema.
plain_accts : Sql.Table(Duck, Acct)
plain_accts = Sql.table("plain_accts")

schemas! : Sql.Conn(Duck) => List(Str)
schemas! = |conn| {
	made = conn.run!(Sql.create(accts_schema))
	add_app : Sql.Prepared(Duck, Sql.Written)
	add_app = app_accts_new.insert({ email: "ann@x" }).ready()
	add_audit : Sql.Prepared(Duck, Sql.Written)
	add_audit = audit_accts_new.insert({ code: "c1", acct: 1 }).ready()
	wrote = [conn.run!(add_app), conn.run!(add_audit)].map_try(|r| r.map_ok(|w| w.affected))
	joined : Sql.Prepared(Duck, List({ email : Str, code : Str }))
	joined = Sql.from(app_accts).join(audit_accts, |a, e| a.id == e.acct).select(|(a, e)| { email: a.email, code: e.code }).ready()
	read = conn.run!(joined)
	clean = conn.verify!(accts_schema).map_ok(of_schemas)
	# `unique_columns`: DuckDB names the key's columns only; the column
	# `email` is a key of `app.accts` and of `plain_accts`, `code` of `audit.accts` alone.
	again! = |w| match conn.run!(w) {
		Ok(_) => Err(NotInSchema("the write did not fail"))
		Err(Db(e)) => Sql.unique_columns(accts_schema, e)
	}
	repeat_code : Sql.Prepared(Duck, Sql.Written)
	repeat_code = audit_accts_new.insert({ code: "c1", acct: 1 }).ready()
	by_code = again!(repeat_code)
	by_email = again!(add_app)
	# Drift: a column added by hand to `audit.accts` is reported; a table of a
	# schema the definitions do not name is not.
	hand = ["ALTER TABLE audit.accts ADD COLUMN extra BIGINT", "CREATE SCHEMA other", "CREATE TABLE other.t (a BIGINT)"].map_try!(|s| exec!(conn, s))
	drift = conn.verify!(accts_schema).map_ok(of_schemas)
	[]
		.concat(check("schemas: Sql.create of tables of two schemas", made, Ok({})))
		.concat(check("schemas: a row in each, the identity from the schema's sequence", wrote, Ok([1, 1])))
		.concat(check("schemas: a join of tables of two schemas", read, Ok([{ email: "ann@x", code: "c1" }])))
		.concat(check("schemas: verify! of a fresh database", clean, Ok([])))
		.concat(check("schemas: unique_columns by the key's columns (one key)", by_code, Ok({ table: "audit.accts", columns: ["code"] })))
		.concat(check("schemas: unique_columns by the key's columns (two tables have it)", by_email, Err(Unnamed)))
		.concat(check("schemas: drift by hand", hand.map_ok(|_| {}), Ok({})))
		.concat(check("schemas: verify! reports a column of audit.accts, not the schema other", drift, Ok([ExtraColumn({ table: "audit.accts", column: "extra" })])))
}

# ---------------------------------------------------------------------------
# Scripts (03 R419): a failing second statement keeps the first; inside a
# transaction, the error aborts it and nothing stays.

scripts! : Sql.Conn(Duck) => List(Str)
scripts! = |conn| {
	script : Str -> Sql.Prepared(Duck, {})
	script = |text| Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))
	made = exec!(conn, "CREATE TABLE sc (a BIGINT PRIMARY KEY)")
	failing = conn.run!(script("INSERT INTO sc VALUES (1); INSERT INTO sc VALUES (1); INSERT INTO sc VALUES (2)"))
	after_fail = texts!(conn, "SELECT a FROM sc ORDER BY a")
	in_tx = conn.transaction!(
		{},
		|tx| {
			_ = tx.run!(script("INSERT INTO sc VALUES (5); INSERT INTO sc VALUES (6)"))?
			_ = tx.run!(script("INSERT INTO sc VALUES (7); INSERT INTO sc VALUES (1)"))?
			Ok({})
		},
	)
	after_tx = texts!(conn, "SELECT a FROM sc ORDER BY a")
	tx_ok = conn.transaction!({}, |tx| tx.run!(script("INSERT INTO sc VALUES (8); INSERT INTO sc VALUES (9)")))
	after_ok = texts!(conn, "SELECT a FROM sc ORDER BY a")
	own = conn.run!(script("BEGIN; INSERT INTO sc VALUES (20); INSERT INTO sc VALUES (1); COMMIT"))
	after_own = texts!(conn, "SELECT count(*) FROM sc WHERE a = 20")
	[]
		.concat(check("scripts: the table", made, Ok({})))
		.concat(check("scripts: a failing second statement is the server's error", seen(failing).map_ok(|s| s.class), Ok("Unique")))
		.concat(check("scripts: the statement before the error stays", after_fail, Ok([["1"]])))
		.concat(check("scripts: a script that fails inside a transaction", in_tx.is_err(), Bool.True))
		.concat(check("scripts: nothing of the failed transaction stays", after_tx, Ok([["1"]])))
		.concat(check("scripts: a script inside a transaction", tx_ok, Ok({})))
		.concat(check("scripts: its rows", after_ok, Ok([["1"], ["8"], ["9"]])))
		.concat(check("scripts: a script with its own BEGIN that fails", seen(own).map_ok(|s| s.class), Ok("Unique")))
		.concat(check("scripts: its transaction is rolled back, and the connection is usable", after_own, Ok([["0"]])))
}

# ---------------------------------------------------------------------------
# List columns (03 R420): written by the builder, read back whole.

Lists : { id : I64, ns : List(I64), ss : List(Str), bs : List(Bool), fs : List(F64), ds : List(Sql.Date), maybe : Try(List(Str), [Null]) }

lists : Sql.Table(Duck, Lists)
lists = Sql.table("lists")

lists_schema : List(Sql.Defined(Duck))
lists_schema = [lists.define().primary_key(|l| l.id).done()]

day : Str -> Sql.Date
day = |text| Sql.Date.from_str(text) ?? Sql.Date.from_days(0)

list_rows : List(Lists)
list_rows = [
	{ id: 1, ns: [1, -2, 9007199254740993], ss: ["a", "c,d", "e\"f", "é", "x\ny", "[x]", "null"], bs: [Bool.True, Bool.False], fs: [1.5, -2.25], ds: [day("2024-02-29"), day("1969-12-31")], maybe: Ok(["m"]) },
	{ id: 2, ns: [], ss: [""], bs: [], fs: [], ds: [], maybe: Err(Null) },
]

lists! : Sql.Conn(Duck) => List(Str)
lists! = |conn| {
	made = conn.run!(Sql.create(lists_schema))
	add : Sql.Prepared(Duck, Sql.Written)
	add = Sql.insert_many(lists, list_rows).ready()
	wrote = conn.run!(add).map_ok(|w| w.affected)
	all : Sql.Prepared(Duck, List(Lists))
	all = Sql.from(lists).order_by(|l| l.id, Asc).select(|l| l).ready()
	[]
		.concat(check("lists: the table", made, Ok({})))
		.concat(check("lists: two rows written", wrote, Ok(2)))
		.concat(check("lists: read back whole", conn.run!(all), Ok(list_rows)))
}

# ---------------------------------------------------------------------------
# A captured `Sql.Numeric` is `DECIMAL(38, 18)` (03 R407): a value that does
# not fit is a bind error before anything is sent; a list column of
# `DECIMAL(38, 18)` takes a captured list (the list branch of `numeric_any`).

Price : { id : I64, p : Sql.Numeric }

prices : Sql.Table(Duck, Price)
prices = Sql.table("prices")

Prices : { id : I64, ps : List(Sql.Numeric) }

price_lists : Sql.Table(Duck, Prices)
price_lists = Sql.table("price_lists")

num : Str -> Sql.Numeric
num = |text| Sql.Numeric.from_str(text) ?? Sql.Numeric.from_i64(0)

numerics! : Sql.Conn(Duck) => List(Str)
numerics! = |conn| {
	made = ["CREATE TABLE prices (id BIGINT PRIMARY KEY, p DECIMAL(20, 3) NOT NULL)", "INSERT INTO prices VALUES (1, 1.500), (2, 2.250)", "CREATE TABLE price_lists (id BIGINT PRIMARY KEY, ps DECIMAL(38, 18)[] NOT NULL)"].map_try!(|s| exec!(conn, s))
	above : Sql.Numeric -> Sql.Prepared(Duck, List(I64))
	above = |k| Sql.from(prices).filter(|x| x.p > k).select(|x| x.id).ready()
	fits = conn.run!(above(num("1.9999999999999999")))
	too_fine = conn.run!(above(num("1.0000000000000000001")))
	too_wide = conn.run!(above(num("123456789012345678901")))
	scaled : Sql.Numeric -> Sql.Prepared(Duck, List(Sql.Numeric))
	scaled = |k| Sql.from(prices).order_by(|x| x.id, Asc).select(|x| x.p * k).ready()
	product = conn.run!(scaled(num("1.10")))
	add : Sql.Prepared(Duck, Sql.Written)
	add = Sql.insert(price_lists, { id: 1, ps: [num("1.5"), num("-0.000000000000000001")] }).ready()
	wrote = conn.run!(add).map_ok(|w| w.affected)
	back : Sql.Prepared(Duck, List(List(Sql.Numeric)))
	back = Sql.from(price_lists).select(|x| x.ps).ready()
	[]
		.concat(check("numeric: the tables", made.map_ok(|_| {}), Ok({})))
		.concat(check("numeric: a captured value with 16 places", fits, Ok([2])))
		.concat(check("numeric: 19 places do not fit DECIMAL(38, 18)", bind_text(too_fine).map_ok(|m| m.contains("does not fit DECIMAL(38, 18)")), Ok(Bool.True)))
		.concat(check("numeric: 21 integer digits do not fit DECIMAL(38, 18)", bind_text(too_wide).map_ok(|m| m.contains("does not fit DECIMAL(38, 18)")), Ok(Bool.True)))
		# The product's scale is the column's 3 and the captured form's 18 (F-15m.1): equal values, not equal texts.
		.concat(check("numeric: a column times a captured value, by value", product.map_ok(|ps| ps == [num("1.65"), num("2.475")]), Ok(Bool.True)))
		.concat(check("numeric: its text has the scale 21", product.map_ok(|ps| ps.map(|x| x.to_str())), Ok(["1.650000000000000000000", "2.475000000000000000000"])))
		.concat(check("numeric: a captured list into DECIMAL(38, 18)[]", wrote, Ok(1)))
		.concat(check("numeric: the list read back", conn.run!(back).map_ok(|ls| ls == [[num("1.5"), num("-0.000000000000000001")]]), Ok(Bool.True)))
}

## The message of a bind error.
bind_text : Try(a, [Db(Sql.Error)]) -> Try(Str, Str)
bind_text = |r| match r {
	Err(Db(Bind(b))) => Ok(b.message)
	Err(Db(e)) => Err(Str.inspect(e))
	Ok(_) => Err("the statement ran")
}

# ---------------------------------------------------------------------------
# The reply check (03 R421): the relay gives the result's column types, so an
# integer field against a text column is a `Decode` error, also with no rows.

replies! : Sql.Conn(Duck) => List(Str)
replies! = |conn| {
	q : Sql.Prepared(Duck, List({ a : I64 }))
	q = Sql.Unchecked.query(Sql.Unchecked.pieces([Text("SELECT 'x' AS a WHERE false")]))
	good : Sql.Prepared(Duck, List({ a : I64 }))
	good = Sql.Unchecked.query(Sql.Unchecked.pieces([Text("SELECT 7::BIGINT AS a WHERE false")]))
	[]
		.concat(check("reply check: an integer field, a VARCHAR column, no rows", conn.run!(q), Err(Db(Decode({ column: "a", expected: "an integer", found: "a column of type VARCHAR" })))))
		.concat(check("reply check: an integer field, a BIGINT column, no rows", conn.run!(good), Ok([])))
}

# ---------------------------------------------------------------------------
# A native enum (03 R416): `Postgres.native_types` on DuckDB, `CREATE TYPE ..
# AS ENUM`. Its own database type, on a driver over the connection given
# (requests without a transaction).

Mood :: [Calm, Happy].{
	from_tag : [Calm, Happy] -> Mood
	from_tag = |t| Mood.(t)

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	to_str : Mood -> Str
	to_str = |Mood.(t)| match t {
		Calm => "Calm"
		Happy => "Happy"
	}

	from_str : Str -> Try(Mood, [NotALabel(Str)])
	from_str = |text| match text {
		"Calm" => Ok(Mood.(Calm))
		"Happy" => Ok(Mood.(Happy))
		_ => Err(NotALabel(text))
	}

	to_inspect : Mood -> Str
	to_inspect = |m| m.to_str()

	encoder_for : Sql.BindFormat -> (Mood, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : Mood, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
	parser_for = |encoding| |state| {
		got = encoding.parse_str(state)?
		match Mood.from_str(got.value) {
			Ok(v) => Ok({ value: v, rest: got.rest })
			Err(_) => Err(encoding.invalid_value(state))
		}
	}
}

mood_proxy : Code.Proxy(Mood)
mood_proxy = Code.proxy()

native_config : Sql.Config
native_config = Duckdb.config([Postgres.native_types([Postgres.native_type(mood_proxy, "mood", Code.prim(Mood.is_eq))], ["CREATE TYPE IF NOT EXISTS mood AS ENUM ('Calm', 'Happy')"])])

NativeDuck :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| native_config
}

Native : Sql.Db(NativeDuck, Duckdb.Caps({ native_types : {} }))

Feeling : { id : I64, mood : Mood, maybe : Try(Mood, [Null]) }

feelings : Sql.Table(Native, Feeling)
feelings = Sql.table("feelings")

feelings_schema : List(Sql.Defined(Native))
feelings_schema = [feelings.define().primary_key(|f| f.id).done()]

natives! : Sql.Conn(Duck) => List(Str)
natives! = |outer| {
	conn : Sql.Conn(Native)
	conn = match Sql.connect!(over(outer)) {
		Ok(c) => c
		Err(e) => return ["native enum: cannot connect: ${Str.inspect(e)}"]
	}
	# `Sql.create` runs the setup statement again (27 R543): it is safe to run twice.
	setup : Sql.Prepared(Native, {})
	setup = Sql.setup({})
	made = match conn.run!(setup) {
		Ok(_) => conn.run!(Sql.create(feelings_schema))
		Err(e) => Err(e)
	}
	add : Mood, Try(Mood, [Null]) -> Sql.Prepared(Native, Sql.Written)
	add = |m, maybe| Sql.insert(feelings, { id: if (m == Mood.from_tag(Calm)) 1 else 2, mood: m, maybe }).ready()
	wrote = [conn.run!(add(Mood.from_tag(Calm), Err(Null))), conn.run!(add(Mood.from_tag(Happy), Ok(Mood.from_tag(Calm))))].map_try(|r| r.map_ok(|w| w.affected))
	by_mood : Mood -> Sql.Prepared(Native, List(I64))
	by_mood = |m| Sql.from(feelings).filter(|f| f.mood == m).select(|f| f.id).ready()
	all : Sql.Prepared(Native, List(Feeling))
	all = Sql.from(feelings).order_by(|f| f.id, Asc).select(|f| f).ready()
	bad : Sql.Prepared(Native, Sql.Written)
	bad = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text("INSERT INTO feelings VALUES (3, 'Sad', NULL)")]))
	bad_code = match conn.run!(bad) {
		Err(Db(Server(s))) => Ok(s.info().code)
		Err(Db(e)) => Err(Str.inspect(e))
		Ok(_) => Err("the write did not fail")
	}
	[]
		.concat(check("native enum: the type and the table", made, Ok({})))
		.concat(check("native enum: two rows", wrote, Ok([1, 1])))
		.concat(check("native enum: a captured label in a filter", conn.run!(by_mood(Mood.from_tag(Happy))), Ok([2])))
		.concat(check("native enum: read back", conn.run!(all), Ok([{ id: 1, mood: Mood.from_tag(Calm), maybe: Err(Null) }, { id: 2, mood: Mood.from_tag(Happy), maybe: Ok(Mood.from_tag(Calm)) }])))
		.concat(check("native enum: a label the type does not have", bad_code, Ok("Conversion Error")))
		.concat(check("native enum: verify! sees the type's name, no drift", conn.verify!(feelings_schema).map_ok(|ds| ds.drop_if(is_extra_table)), Ok([])))
}

## A driver over a connection of another database type: each request runs
## as an unchecked statement with its values. `begin!` sends no `BEGIN`
## (the relay would then hold its connection) and answers `COMMIT` and
## `ROLLBACK` itself: the statements of a "transaction" are not atomic.
over : Sql.Conn(Duck) -> Dialect.Driver
over = |outer| {
	acquire!: |{}| Ok(over_connection(outer)),
	shutdown!: |{}| {},
}

over_connection : Sql.Conn(Duck) -> Dialect.Connection
over_connection = |outer| {
	execute!: |request| relayed!(outer, request),
	begin!: |_| {
		pinned : Dialect.Pinned
		pinned = { execute!: |request| if (["COMMIT", "ROLLBACK"].contains(request.sql)) Ok({ rows: [], affected: 0, tag: request.sql }) else relayed!(outer, request) }
		Ok(pinned)
	},
	release!: |{}| {},
}

## The drift without the tables of the session's schema that the other
## checks of this app made (by name), so that a table of another schema shows.
of_schemas : List(Sql.Drift) -> List(Sql.Drift)
of_schemas = |ds| ds.drop_if(
	|d| match d {
		ExtraTable(name) => ["dl", "ep", "ec", "sc", "lists", "prices", "price_lists"].contains(name)
		_ => Bool.False
	},
)

is_extra_table : Sql.Drift -> Bool
is_extra_table = |d| match d {
	ExtraTable(_) => Bool.True
	_ => Bool.False
}

relayed! : Sql.Conn(Duck), Dialect.Request => Try(Dialect.Reply, Dialect.DriverError)
relayed! = |outer, request| {
	raw = Sql.Unchecked.pieces(with_values(request.sql, request.params))
	if request.returns_rows {
		p : Sql.Prepared(Duck, Sql.Unchecked.Rows)
		p = Sql.Unchecked.rows(raw)
		r = outer.run!(p).map_err(driver_error)?
		Ok({ rows: r.rows, affected: 0, tag: "SELECT" })
	} else {
		p : Sql.Prepared(Duck, Sql.Written)
		p = Sql.Unchecked.execute(raw)
		w = outer.run!(p).map_err(driver_error)?
		Ok({ rows: [], affected: w.affected, tag: "" })
	}
}

## The text with each `$N` as the value N.
with_values : Str, List(Dialect.Param) -> List(Sql.Unchecked.Piece)
with_values = |sql, params| {
	var $out = []
	var $text = ""
	var $rest = sql
	for _ in (0.U64).until(1000) {
		match $rest.split_first("$") {
			Err(_) => break
			Ok(x) => {
				digits = leading_digits(x.after.to_utf8())
				n = Str.from_utf8(digits) ?? ""
				match U64.from_str(n) {
					Ok(k) if k >= 1 => {
						$out = $out.append(Text(Str.concat($text, x.before))).append(Value(params.get(k - 1) ?? Null))
						$text = ""
						$rest = x.after.drop_first_bytes(digits.len()) ?? ""
					}
					_ => {
						$text = "${$text}${x.before}$"
						$rest = x.after
					}
				}
			}
		}
	}
	$out.append(Text(Str.concat($text, $rest)))
}

## The ASCII digits a text starts with (at most 4).
leading_digits : List(U8) -> List(U8)
leading_digits = |bytes| {
	var $out = []
	for b in bytes.take_first(4) {
		if b < 48 or b > 57 {
			break
		}
		$out = $out.append(b)
	}
	$out
}

## A failure of the connection given, as this driver's.
driver_error : [Db(Sql.Error)] -> Dialect.DriverError
driver_error = |Db(e)| match e {
	Server(s) => {
		i = s.info()
		f : Dialect.ServerFailure
		f = { code: i.code, message: i.message }
		Server(f)
	}
	_ => Protocol(Str.inspect(e))
}

app_accts_new = app_accts.without(|{ id: _, ..r }| r)

audit_accts_new = audit_accts.without(|{ id: _, ..r }| r)

# ------------------------------------------------------------ Def.varchar

VarcharLabel : { id : I64, code : Str, note ?: Str }

varchar_labels : Sql.Table(Duck, VarcharLabel)
varchar_labels = Sql.table("varchar_labels")

varchar_labels_def : Sql.Defined(Duck)
varchar_labels_def = varchar_labels.define().identity(|l| l.id).varchar(|l| l.code, 12).varchar(|l| l.?note, 5).unique(|l| l.code).done()

## `Def.varchar` on the live engine: a text of the column's length is kept, one
## character more is refused, and `verify!` reads the lengths back equal to the
## definition.
varchars! : Sql.Conn(Duck) => List(Str)
varchars! = |conn| {
	made = conn.run!(Sql.create([varchar_labels_def])).map_ok(|_| {}).map_err(Str.inspect)
	fits = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('abcdefghijkl', 'abcde')").map_err(Str.inspect)
	too_long = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('abcdefghijklm', NULL)")
	too_long_note = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('a', 'abcdef')")
	drift = conn.verify!([varchar_labels_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	check("varchar: Sql.create", made, Ok({}))
		.concat(check("varchar: a text of the length is kept", fits, Ok({})))
		.concat(check("varchar: a code one character too long is refused", too_long.is_err(), Bool.True))
		.concat(check("varchar: a note one character too long is refused", too_long_note.is_err(), Bool.True))
		.concat(check("varchar: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------ generated keys and values

GenDevice := { id : Sql.GeneratedOf(GenDevice, Sql.Uuid), label : Str }.{
	parser_for : _
}

GenBadge := { id : Sql.GeneratedOf(GenBadge, I32), name : Str }.{
	parser_for : _
}

GenToken := { id : Sql.Key(GenToken), n : I64, secret : Sql.Uuid }.{
	parser_for : _
}

gen_devices : Sql.Table(Duck, GenDevice)
gen_devices = Sql.table("gen_devices")

gen_badges : Sql.Table(Duck, GenBadge)
gen_badges = Sql.table("gen_badges")

gen_tokens : Sql.Table(Duck, GenToken)
gen_tokens = Sql.table("gen_tokens")

gen_schema : List(Sql.Defined(Duck))
gen_schema = [
	gen_devices.define().identity(|d| d.id).done(),
	gen_badges.define().identity(|b| b.id).done(),
	gen_tokens.define().identity_never_reused(|t| t.id).default_uuid(|t| t.secret).done(),
]

add_gen_device : Str -> Sql.Prepared(Duck, Sql.GeneratedOf(GenDevice, Sql.Uuid))
add_gen_device = |l| Sql.insert_new(gen_devices, { label: l }).returning_key().ready()

gen_device_keys : Sql.Prepared(Duck, List(Sql.GeneratedOf(GenDevice, Sql.Uuid)))
gen_device_keys = Sql.from(gen_devices).select(|d| { id: d.id, label: d.label }).order_by(|r| r.label, Asc).ready().map(|rows| rows.map(|r| r.id))

add_gen_badge : Str -> Sql.Prepared(Duck, Sql.GeneratedOf(GenBadge, I32))
add_gen_badge = |name| Sql.insert_new(gen_badges, { name: name }).returning_key().ready()

## An insert that leaves out the key and the secret: the database makes both.
gen_tokens_new = gen_tokens.without(|{ id: _, secret: _, ..r }| r)

add_gen_token : I64 -> Sql.Prepared(Duck, Sql.Written)
add_gen_token = |n| gen_tokens_new.insert({ n: n }).ready()

gen_token_rows : Sql.Prepared(Duck, List((I64, Sql.Uuid)))
gen_token_rows = Sql.from(gen_tokens).select(|t| { id: t.id, secret: t.secret }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id.value(), r.secret)))

## The keys and values that DuckDB makes (27 R538, R539): a UUID key and an `I32` key read
## back with `returning_key`, a new UUID in a column, the key of a deleted last
## row not given again (`identity_never_reused`), and `verify!` clean on the
## tables that `Sql.create` made.
generated! : Sql.Conn(Duck) => List(Str)
generated! = |conn| {
	made = conn.run!(Sql.create(gen_schema)).map_ok(|_| {}).map_err(Str.inspect)
	first = conn.run!(add_gen_device("a")).map_err(Str.inspect)
	second = conn.run!(add_gen_device("b")).map_err(Str.inspect)
	returned = match (first, second) {
		(Ok(a), Ok(b)) => Ok([a, b])
		(Err(x), _) | (_, Err(x)) => Err(x)
	}
	stored = conn.run!(gen_device_keys).map_err(Str.inspect)
	badge_keys = (conn.run!(add_gen_badge("x")).map_ok(|k| k.value()), conn.run!(add_gen_badge("y")).map_ok(|k| k.value()))
	_ = conn.run!(add_gen_token(1))
	_ = conn.run!(add_gen_token(2))
	_ = conn.run!(Sql.delete(gen_tokens, |t| t.n == 2).ready())
	_ = conn.run!(add_gen_token(3))
	tokens = conn.run!(gen_token_rows).map_err(Str.inspect)
	token_ids = tokens.map_ok(|rows| rows.map(|(id, _)| id))
	secrets_differ = tokens.map_ok(|rows| rows.len() == 2 and rows.first().map_ok(|(_, s)| s) != rows.last().map_ok(|(_, s)| s))
	drift = conn.verify!(gen_schema).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	check("generated: Sql.create", made, Ok({}))
		.concat(check("generated: returning_key gives the UUID keys of the rows", returned, stored))
		.concat(check("generated: the I32 keys of two inserts", badge_keys, (Ok(1), Ok(2))))
		.concat(check("generated: the key of a deleted last row is not given again", token_ids, Ok([1, 3])))
		.concat(check("generated: two new UUIDs in a column", secrets_differ, Ok(Bool.True)))
		.concat(check("generated: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------------------ U128 (27 R544)

Wide : SecondDuck.U128Db

U128Coin : { id : I64, amount : U128, spare : Try(U128, [Null]) }

u128_coins : Sql.Table(Wide, U128Coin)
u128_coins = Sql.table("u128_coins")

u128_coins_def : Sql.Defined(Wide)
u128_coins_def = u128_coins.define().identity(|c| c.id).done()

u128_coins_new = u128_coins.without(|{ id: _, ..r }| r)

u128_add : U128, Try(U128, [Null]) -> Sql.Prepared(Wide, Sql.Written)
u128_add = |amount, spare| u128_coins_new.insert({ amount, spare }).ready()

u128_amounts : Sql.Prepared(Wide, List(U128))
u128_amounts = Sql.from(u128_coins).order_by(|c| c.amount, Asc).select(|c| c.amount).ready()

## The ids with `amount >= min`, the smallest amount first.
u128_at_least : U128 -> Sql.Prepared(Wide, List(I64))
u128_at_least = |min| Sql.from(u128_coins).filter(|c| c.amount >= min).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_at_most : U128 -> Sql.Prepared(Wide, List(I64))
u128_at_most = |max| Sql.from(u128_coins).filter(|c| c.amount <= max).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_below : U128 -> Sql.Prepared(Wide, List(I64))
u128_below = |max| Sql.from(u128_coins).filter(|c| c.amount < max).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_exactly : U128 -> Sql.Prepared(Wide, List(I64))
u128_exactly = |v| Sql.from(u128_coins).filter(|c| c.amount == v).select(|c| c.id).ready()

## A number in the lambda: `1` is written as the column's type holds it.
u128_over_one : Sql.Prepared(Wide, List(I64))
u128_over_one = Sql.from(u128_coins).filter(|c| c.amount > 1).order_by(|c| c.amount, Asc).select(|c| c.id).ready()

u128_with_spare : U128 -> Sql.Prepared(Wide, List(I64))
u128_with_spare = |v| Sql.from(u128_coins).filter(|c| c.spare == Ok(v)).select(|c| c.id).ready()

## A statement of text.
raw! : Sql.Conn(Wide), Str => Try({}, [Db(Sql.Error)])
raw! = |conn, text| {
	p : Sql.Prepared(Wide, Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {})
}

## `U128` on the live engine: 0, 1, 2^64 and 2^128 - 1 round trip and sort as
## numbers; `==`, `<`, `<=` and `>=` (a captured value, and a number in the
## lambda) pick the rows; the column refuses what it holds no `U128` of;
## `verify!` reads the column back equal to the definition.
u128_cases! : Sql.Conn(Wide) => List(Str)
u128_cases! = |conn| {
	made = conn.run!(Sql.create([u128_coins_def])).map_ok(|_| {}).map_err(Str.inspect)
	wrote = [
		conn.run!(u128_add(340282366920938463463374607431768211455, Err(Null))),
		conn.run!(u128_add(0, Err(Null))),
		conn.run!(u128_add(18446744073709551616, Ok(5))),
		conn.run!(u128_add(1, Err(Null))),
	]
		.map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	refused0 = raw!(conn, "INSERT INTO u128_coins (amount) VALUES (-1)")
	refused1 = raw!(conn, "INSERT INTO u128_coins (amount) VALUES (340282366920938463463374607431768211456)")
	drift = conn.verify!([u128_coins_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	check("u128: Sql.create", made, Ok({}))
		.concat(check("u128: four rows written", wrote, List.repeat(Ok({}), 4)))
		.concat(check("u128: 0, 1, 2^64 and 2^128 - 1 read back in numeric order", conn.run!(u128_amounts).map_err(Str.inspect), Ok([0, 1, 18446744073709551616, 340282366920938463463374607431768211455])))
		.concat(check("u128: >= a captured 2^64", conn.run!(u128_at_least(18446744073709551616)).map_err(Str.inspect), Ok([3, 1])))
		.concat(check("u128: <= a captured 1", conn.run!(u128_at_most(1)).map_err(Str.inspect), Ok([2, 4])))
		.concat(check("u128: < a captured 2^128 - 1", conn.run!(u128_below(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([2, 4, 3])))
		.concat(check("u128: == a captured 2^128 - 1", conn.run!(u128_exactly(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([1])))
		.concat(check("u128: > a number in the lambda", conn.run!(u128_over_one).map_err(Str.inspect), Ok([3, 1])))
		.concat(check("u128: a nullable column compared with a captured value", conn.run!(u128_with_spare(5)).map_err(Str.inspect), Ok([3])))
		.concat(check("u128: the column refuses a negative value", refused0.is_err(), Bool.True))
		.concat(check("u128: the column refuses 2^128", refused1.is_err(), Bool.True))
		.concat(check("u128: verify! is clean", drift, Ok([])))
}
