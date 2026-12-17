import sql.Sql
import sql.Mysql
import sql.Postgres

## The MySQL checks of tests/e2e/dialects_my.roc (`dialects_my my`, through
## tests/relay_mysql.py), run after the common checks on the same
## connection. Each check that fails gives one line: what it checked, and
## what it got. Its own module, so that the package of each engine edits
## only its own file (03 R423).
##
## | Part | What it checks |
## | --- | --- |
## | errors | 1062, 1452, 1451, 3819, 1048, 1364 and 1406 give their class and the `info` fields of the message (03 R397, R398) |
## | schemas | tables of a second database (`Sql.table_in`, 03 R402, R404): `Sql.create`, writes, a join, `verify!` (a drift in that database, not in an unrelated one), `unique_columns`, a move with `renaming_table` |
## | decimals | `DECIMAL(65, 30)` and `DECIMAL(30, 2)` round trip; a captured value that does not fit `DECIMAL(65, 30)` is a bind error (03 R406, R407) |
## | enums | `Mysql.enum_type`: a column, a captured label, a bad label (1265), `verify!` (03 R417) |
## | scripts | three statements with a `;` in a literal; a failing second statement keeps the first; a script in a transaction rolls back (03 R419) |
## | reply check | an empty reply whose column has another type (03 R421) |
SecondMy :: [].{

	## What `Sql.Unchecked.script` does through the relay, which the common
	## check of a script expects: `Runs` when the relay's connection has
	## `script(text)` (the script's rows are then there), `RelayRefuses`
	## while it has none (the answer `relay-script`).
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = Runs

	## Two labels of an inline enum column, `ENUM('Calm','Happy')`.
	Mood :: [Calm, Happy].{
		from_tag : [Calm, Happy] -> Mood
		from_tag = |t| Mood.(t)

		tag : Mood -> [Calm, Happy]
		tag = |Mood.(t)| t

		to_str : Mood -> Str
		to_str = |Mood.(t)| match t {
			Calm => "Calm"
			Happy => "Happy"
		}

		is_eq : Mood, Mood -> Bool
		is_eq = |Mood.(a), Mood.(b)| a == b

		encoder_for : Sql.BindFormat -> (Mood, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Mood, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match got.value {
				"Calm" => Ok({ value: Mood.(Calm), rest: got.rest })
				"Happy" => Ok({ value: Mood.(Happy), rest: got.rest })
				_ => Err(encoding.invalid_value(state))
			}
		}
	}

	mood : Code.Proxy(SecondMy.Mood)
	mood = Code.proxy()

	native_config : Sql.Config
	native_config = Mysql.config([Postgres.native_types([Mysql.enum_type(SecondMy.mood, ["Calm", "Happy"], Code.prim(SecondMy.Mood.is_eq))], [])])

	## MySQL with the enum of `Mood`.
	Native :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| SecondMy.native_config
	}

	## The database type of these checks (tests/e2e/dialects_my.roc connects with it).
	Db : Sql.Db(SecondMy.Native, Mysql.Caps({ native_types : {} }))

	## The failures of the engine's own checks.
	checks! : Sql.Conn(SecondMy.Db) => List(Str)
	checks! = |conn| errors!(conn).concat(schemas!(conn)).concat(decimals!(conn)).concat(varchars!(conn)).concat(enums!(conn)).concat(scripts!(conn)).concat(reply_check!(conn)).concat(generated!(conn)).concat(retyped_keys!(conn))

	## The database type of the `U128` checks (`SecondMy.u128!`): the same engine
	## with the plugin `Mysql.u128`.
	U128App :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Mysql.config([Mysql.u128])
	}

	U128Db : Sql.Db(SecondMy.U128App, Mysql.Caps({ u128 : {} }))

	## The failures of the `U128` checks, on a connection of the same engine
	## with the plugin (tests/e2e/dialects_*.roc connect with it).
	u128! : Sql.Conn(SecondMy.U128Db) => List(Str)
	u128! = |conn| u128_cases!(conn)
}

My : SecondMy.Db

## The second database of the schema checks, and one they must not report.
second : Str
second = "reify_n_second"

## A failure line, or none.
check : Str, a, a -> List(Str) where [a.is_eq : a, a -> Bool]
check = |name, got, want| if (got == want) [] else ["${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}"]

exec! : Sql.Conn(My), Str => Try({}, [Db(Sql.Error)])
exec! = |conn, text| {
	p : Sql.Prepared(My, Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {})
}

texts! : Sql.Conn(My), Str => Try(List(List(Str)), [Db(Sql.Error)])
texts! = |conn, text| {
	p : Sql.Prepared(My, Sql.Unchecked.Rows)
	p = Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell))))
}

## The drift that `verify!` finds, without the tables of the session's
## database that the other checks made (`dl`, `my_p`, ..).
drift! : Sql.Conn(My), List(Sql.Defined(My)) => Try(List(Str), [Db(Sql.Error)])
drift! = |conn, ds| {
	others = ["gen_badges", "gen_tokens", "dl", "my_c", "my_p", "my_prices", "my_feelings", "my_s", "my_accts", "my_items", "my_moved", "varchar_labels"]
	conn.verify!(ds).map_ok(|found| found.map(Sql.drift_text).drop_if(|line| others.any(|t| line == "the table `${t}` is not in the schema")))
}

## A server error's class with its name, and the `info` fields of the
## message (03 R397).
Seen : { class : Str, code : Str, schema : Str, table : Str, column : Str, constraint : Str, detail : Str }

seen : Try({}, [Db(Sql.Error)]) -> Seen
seen = |r| {
	none = { class: "", code: "", schema: "", table: "", column: "", constraint: "", detail: "" }
	match r {
		Ok(_) => { ..none, class: "ran" }
		Err(Db(e)) => {
			class = match e {
				Server(Unique({ constraint, .. })) => "Unique ${constraint}"
				Server(ForeignKey({ constraint, .. })) => "ForeignKey ${constraint}"
				Server(Check({ constraint, .. })) => "Check ${constraint}"
				Server(NotNull({ column, .. })) => "NotNull ${column}"
				Server(Other(_)) => "Other"
				other => Str.inspect(other)
			}
			match e {
				Server(s) => {
					i = s.info()
					{ class, code: i.code, schema: i.schema, table: i.table, column: i.column, constraint: i.constraint, detail: i.detail }
				}
				_ => { ..none, class }
			}
		}
	}
}

# ------------------------------------------------------------------ errors

errors! : Sql.Conn(My) => List(Str)
errors! = |conn| {
	_ = exec!(conn, "DROP TABLE IF EXISTS my_c")
	_ = exec!(conn, "DROP TABLE IF EXISTS my_p")
	made = [
		exec!(conn, "CREATE TABLE my_p (id BIGINT PRIMARY KEY, email VARCHAR(20) NOT NULL, age INT NOT NULL, CONSTRAINT my_p_email_key UNIQUE (email), CONSTRAINT my_p_age_check CHECK (age > 0))"),
		exec!(conn, "CREATE TABLE my_c (id BIGINT PRIMARY KEY, p_id BIGINT NOT NULL, CONSTRAINT my_c_p_fkey FOREIGN KEY (p_id) REFERENCES my_p (id))"),
		exec!(conn, "INSERT INTO my_p VALUES (1, 'x@y', 5)"),
		exec!(conn, "INSERT INTO my_c VALUES (1, 1)"),
	]
	db = (texts!(conn, "SELECT DATABASE()") ?? []).first().map_ok(|r| r.first() ?? "") ?? ""
	none = { class: "", code: "", schema: "", table: "", column: "", constraint: "", detail: "" }
	check("errors: the tables", made, List.repeat(Ok({}), 4))
		.concat(check("errors: 1062", seen(exec!(conn, "INSERT INTO my_p VALUES (2, 'x@y', 5)")), { ..none, class: "Unique my_p_email_key", code: "1062", table: "my_p", constraint: "my_p_email_key", detail: "Duplicate entry 'x@y'" }))
		.concat(check("errors: 1062 of the primary key", seen(exec!(conn, "INSERT INTO my_p VALUES (1, 'z', 5)")), { ..none, class: "Unique my_p.PRIMARY", code: "1062", table: "my_p", constraint: "PRIMARY", detail: "Duplicate entry '1'" }))
		.concat(check("errors: 1452", seen(exec!(conn, "INSERT INTO my_c VALUES (2, 9)")), { ..none, class: "ForeignKey my_c_p_fkey", code: "1452", schema: db, table: "my_c", column: "p_id", constraint: "my_c_p_fkey" }))
		.concat(check("errors: 1451", seen(exec!(conn, "DELETE FROM my_p WHERE id = 1")), { ..none, class: "ForeignKey my_c_p_fkey", code: "1451", schema: db, table: "my_c", column: "p_id", constraint: "my_c_p_fkey" }))
		.concat(check("errors: 3819", seen(exec!(conn, "INSERT INTO my_p VALUES (3, 'c', 0)")), { ..none, class: "Check my_p_age_check", code: "3819", constraint: "my_p_age_check" }))
		.concat(check("errors: 1048", seen(exec!(conn, "INSERT INTO my_p VALUES (4, NULL, 1)")), { ..none, class: "NotNull email", code: "1048", column: "email" }))
		.concat(check("errors: 1364", seen(exec!(conn, "INSERT INTO my_p (id, age) VALUES (5, 1)")), { ..none, class: "NotNull email", code: "1364", column: "email" }))
		.concat(check("errors: 1406", seen(exec!(conn, "INSERT INTO my_p VALUES (6, '${Str.repeat("e", 21)}', 1)")), { ..none, class: "Other", code: "1406", column: "email" }))
}

# ------------------------------------------------------------------ schemas

Acct : { id : I64, email : Str }

Note : { id : I64, acct : I64, text : Str }

Item : { id : I64, acct : I64 }

accts : Sql.Table(My, Acct)
accts = Sql.table("my_accts")

other_accts : Sql.Table(My, Acct)
other_accts = Sql.table_in("reify_n_second", "my_accts")

other_notes : Sql.Table(My, Note)
other_notes = Sql.table_in("reify_n_second", "my_notes")

items : Sql.Table(My, Item)
items = Sql.table("my_items")

moved_here : Sql.Table(My, Acct)
moved_here = Sql.table("my_moved")

moved_there : Sql.Table(My, Acct)
moved_there = Sql.table_in("reify_n_second", "my_moved")

acct_def : Sql.Table(My, Acct) -> Sql.Defined(My)
acct_def = |t| t.define().identity(|a| a.id).unique(|a| a.email).done()

## A table of each database, a foreign key inside the second, and one from
## the session's database to the second.
defs : List(Sql.Defined(My))
defs = [
	acct_def(accts),
	acct_def(other_accts),
	other_notes.define().identity(|n| n.id).references(|n| n.acct, other_accts, |a| a.id, Cascade).done(),
	items.define().identity(|i| i.id).references(|i| i.acct, other_accts, |a| a.id, Cascade).done(),
]

notes_of : Sql.Prepared(My, List({ email : Str, text : Str }))
notes_of = Sql.from(other_notes).join(other_accts, |n, a| n.acct == a.id).select(|(n, a)| { email: a.email, text: n.text }).ready()

## The statements of the move of `my_moved` to the second database.
move_statements : {} -> Try(List(Str), [Db(Sql.Error)])
move_statements = |{}| {
	p = Sql.plan(Sql.schema_text([acct_def(moved_here)]), [acct_def(moved_there)])?
	q = p.renaming_table("my_moved", "reify_n_second.my_moved")?
	Ok(q.statements(KeepData).join())
}

schemas! : Sql.Conn(My) => List(Str)
schemas! = |conn| {
	# The server is shared: the databases of this check are made again.
	for text in ["DROP DATABASE IF EXISTS reify_n_second", "DROP DATABASE IF EXISTS reify_n_unrelated", "DROP TABLE IF EXISTS my_items", "DROP TABLE IF EXISTS my_accts", "DROP TABLE IF EXISTS my_moved"] {
		_ = exec!(conn, text)
	}
	created = conn.run!(Sql.create(defs))
	written = [
		conn.run!(other_accts_new.insert({ email: "o@x" }).ready()).map_ok(|_| {}),
		conn.run!(accts_new.insert({ email: "s@x" }).ready()).map_ok(|_| {}),
		conn.run!(other_notes_new.insert({ acct: 1, text: "n" }).ready()).map_ok(|_| {}),
		conn.run!(items_new.insert({ acct: 1 }).ready()).map_ok(|_| {}),
	]
	joined = conn.run!(notes_of)
	clean = drift!(conn, defs)
	ours = conn.run!(accts_new.insert({ email: "s@x" }).ready())
	theirs = conn.run!(other_accts_new.insert({ email: "o@x" }).ready())
	key_of = |r| match r {
		Err(Db(e)) => Sql.unique_columns(defs, e).map_err(Str.inspect)
		Ok(_) => Err("no error")
	}
	# A drift in the second database is reported; a table of an unrelated one is not.
	_ = exec!(conn, "ALTER TABLE reify_n_second.my_notes ADD COLUMN extra INT")
	_ = exec!(conn, "CREATE DATABASE reify_n_unrelated")
	_ = exec!(conn, "CREATE TABLE reify_n_unrelated.stray (a INT)")
	drifted = drift!(conn, defs)
	# A move to the second database keeps the rows.
	_ = conn.run!(Sql.create([acct_def(moved_here)]))
	_ = conn.run!(moved_here_new.insert({ email: "m@x" }).ready())
	moved = match move_statements({}) {
		Ok(statements) => {
			var $failed = []
			for text in statements {
				match exec!(conn, text) {
					Ok(_) => {}
					Err(Db(e)) => {
						$failed = $failed.append(Str.inspect(e))
					}
				}
			}
			$failed
		}
		Err(Db(e)) => [Str.inspect(e)]
	}
	check("schemas: Sql.create with a second database", created, Ok({}))
		.concat(check("schemas: writes to both databases", written, List.repeat(Ok({}), 4)))
		.concat(check("schemas: a join in the second database", joined, Ok([{ email: "o@x", text: "n" }])))
		.concat(check("schemas: verify! is clean", clean, Ok([])))
		.concat(check("schemas: unique_columns of the session's table", key_of(ours), Ok({ table: "my_accts", columns: ["email"] })))
		# 1062 names the table but not its database (F-15n.2): of two tables
		# of one name, the session's is taken.
		.concat(check("schemas: unique_columns of the second database's table (1062 names no database)", key_of(theirs), Ok({ table: "my_accts", columns: ["email"] })))
		.concat(check("schemas: verify! reports the drift of the second database only", drifted, Ok(["the column `reify_n_second.my_notes.extra` is not in the schema"])))
		.concat(check("schemas: the move's statements", move_statements({}), Ok(["CREATE DATABASE IF NOT EXISTS `reify_n_second` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin", "RENAME TABLE `my_moved` TO `reify_n_second`.`my_moved`"])))
		.concat(check("schemas: the move runs", moved, []))
		.concat(check("schemas: the moved rows", texts!(conn, "SELECT email FROM reify_n_second.my_moved"), Ok([["m@x"]])))
}

# ------------------------------------------------------------------ decimals

Price : { id : I64, v : Sql.Numeric, w : Sql.Numeric }

prices : Sql.Table(My, Price)
prices = Sql.table("my_prices")

prices_def : Sql.Defined(My)
prices_def = prices.define().identity(|p| p.id).numeric(|p| p.v, 65, 30).numeric(|p| p.w, 30, 2).done()

num : Str -> Sql.Numeric
num = |text| Sql.Numeric.from_str(text) ?? crash "a numeric: ${text}"

above : Sql.Numeric -> Sql.Prepared(My, List({ id : I64, s : Sql.Numeric }))
above = |k| Sql.from(prices).filter(|p| p.v > k).order_by(|p| p.id, Asc).select(|p| { id: p.id, s: (p.w + k).round_to(1) - p.w }).ready()

## 35 integer digits and 30 places: the widest value of `DECIMAL(65, 30)`.
wide : Str
wide = "12345678901234567890123456789012345.123456789012345678901234567890"

decimals! : Sql.Conn(My) => List(Str)
decimals! = |conn| {
	_ = exec!(conn, "DROP TABLE IF EXISTS my_prices")
	created = conn.run!(Sql.create([prices_def]))
	written = [
		conn.run!(prices_new.insert({ v: num(wide), w: num("1.50") }).ready()).map_ok(|_| {}),
		conn.run!(prices_new.insert({ v: num("-0.000000000000000000000000000001"), w: num("-2.25") }).ready()).map_ok(|_| {}),
	]
	read = conn.run!(Sql.from(prices).order_by(|p| p.id, Asc).ready()).map_ok(|ps| ps.map(|p| (p.v.to_str(), p.w.to_str())))
	k = num("0.000000000000000000000000000001")
	in_roc = [{ id: 1, s: (num("1.50") + k).round_to(1) - num("1.50") }].map(|r| (r.id, r.s.to_str()))
	in_db = conn.run!(above(k)).map_ok(|rs| rs.map(|r| (r.id, r.s.to_str())))
	# 31 places do not fit DECIMAL(65, 30): a bind error before anything is sent, never rounded.
	too_fine = match conn.run!(above(num("0.0000000000000000000000000000001"))) {
		Err(Db(Bind({ message, .. }))) => if (message.contains("does not fit DECIMAL(65, 30)")) "bind" else message
		other => Str.inspect(other)
	}
	verified = drift!(conn, [prices_def])
	check("decimals: the table", created, Ok({}))
		.concat(check("decimals: the rows", written, List.repeat(Ok({}), 2)))
		.concat(check("decimals: DECIMAL(65, 30) and DECIMAL(30, 2) read back with their scale", read, Ok([(wide, "1.50"), ("-0.000000000000000000000000000001", "-2.25")])))
		.concat(check("decimals: a captured value in DECIMAL(65, 30), with + and round_to, equals Roc's", in_db, Ok(in_roc)))
		.concat(check("decimals: a captured value with 31 places is a bind error", too_fine, "bind"))
		.concat(check("decimals: verify! is clean", verified, Ok([])))
}

# ------------------------------------------------------------------ enums

Feeling : { id : I64, mood : SecondMy.Mood }

feelings : Sql.Table(My, Feeling)
feelings = Sql.table("my_feelings")

feelings_def : Sql.Defined(My)
feelings_def = feelings.define().identity(|f| f.id).done()

by_mood : SecondMy.Mood -> Sql.Prepared(My, List(I64))
by_mood = |m| Sql.from(feelings).filter(|f| f.mood == m).order_by(|f| f.id, Asc).select(|f| f.id).ready()

enums! : Sql.Conn(My) => List(Str)
enums! = |conn| {
	_ = exec!(conn, "DROP TABLE IF EXISTS my_feelings")
	created = conn.run!(Sql.create([feelings_def]))
	var $written = []
	for t in [Calm, Happy, Calm] {
		$written = $written.append(conn.run!(feelings_new.insert({ mood: SecondMy.Mood.from_tag(t) }).ready()).map_ok(|_| {}))
	}
	written = $written
	calm = conn.run!(by_mood(SecondMy.Mood.from_tag(Calm)))
	read = conn.run!(Sql.from(feelings).order_by(|f| f.id, Asc).ready()).map_ok(|fs| fs.map(|f| f.mood.to_str()))
	bad = seen(exec!(conn, "INSERT INTO my_feelings (mood) VALUES ('calm')"))
	column_type = texts!(conn, "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'my_feelings' AND COLUMN_NAME = 'mood'")
	verified = drift!(conn, [feelings_def])
	check("enums: the table", created, Ok({}))
		.concat(check("enums: the rows", written, List.repeat(Ok({}), 3)))
		.concat(check("enums: the column is ENUM('Calm','Happy')", column_type, Ok([["enum('Calm','Happy')"]])))
		.concat(check("enums: a captured label in a filter", calm, Ok([1, 3])))
		.concat(check("enums: the labels read back", read, Ok(["Calm", "Happy", "Calm"])))
		.concat(check("enums: a label of another case is 1265", (bad.code, bad.column), ("1265", "mood")))
		.concat(check("enums: verify! is clean", verified, Ok([])))
}

# ------------------------------------------------------------------ scripts

scripts! : Sql.Conn(My) => List(Str)
scripts! = |conn| {
	script! = |text| {
		p : Sql.Prepared(My, {})
		p = Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))
		conn.run!(p)
	}
	_ = exec!(conn, "DROP TABLE IF EXISTS my_s")
	three = script!("CREATE TABLE my_s (a INT PRIMARY KEY, b VARCHAR(10) NOT NULL); INSERT INTO my_s VALUES (1, 'a;b'); INSERT INTO my_s VALUES (2, 'c')")
	after_three = texts!(conn, "SELECT a, b FROM my_s ORDER BY a")
	failing = seen(script!("INSERT INTO my_s VALUES (3, 'x'); INSERT INTO my_s VALUES (1, 'dup'); INSERT INTO my_s VALUES (4, 'y')"))
	after_failing = texts!(conn, "SELECT a FROM my_s WHERE a > 2 ORDER BY a")
	in_tx : Try({}, [Db(Sql.Error), App(Str), TooManyRetries(Sql.Error)])
	in_tx = conn.transaction!(
		{},
		|tx| {
			p : Sql.Prepared(My, {})
			p = Sql.Unchecked.script("INSERT INTO my_s VALUES (5, 'p'); INSERT INTO my_s VALUES (6, 'q')")
			_ = tx.run!(p)?
			Err(App("undo"))
		},
	)
	after_tx = texts!(conn, "SELECT a FROM my_s WHERE a > 4 ORDER BY a")
	check("scripts: three statements, a ; in a literal", three, Ok({}))
		.concat(check("scripts: their rows", after_three, Ok([["1", "a;b"], ["2", "c"]])))
		.concat(check("scripts: a failing second statement is its error", (failing.class, failing.code), ("Unique my_s.PRIMARY", "1062")))
		.concat(check("scripts: the first statement stays, the third never ran", after_failing, Ok([["3"]])))
		.concat(check("scripts: a script in a transaction that rolls back", in_tx, Err(App("undo"))))
		.concat(check("scripts: its rows are gone", after_tx, Ok([])))
}

# ------------------------------------------------------------------ reply check

reply_check! : Sql.Conn(My) => List(Str)
reply_check! = |conn| {
	empty : Sql.Prepared(My, List({ b : I64 }))
	empty = Sql.Unchecked.query("SELECT b FROM my_s WHERE a < 0")
	check("reply check: an empty reply whose text column is read as an integer", conn.run!(empty), Err(Db(Decode({ column: "b", expected: "an integer", found: "a column of type STRING" }))))
}

other_accts_new = other_accts.without(|{ id: _, ..r }| r)

accts_new = accts.without(|{ id: _, ..r }| r)

other_notes_new = other_notes.without(|{ id: _, ..r }| r)

items_new = items.without(|{ id: _, ..r }| r)

moved_here_new = moved_here.without(|{ id: _, ..r }| r)

prices_new = prices.without(|{ id: _, ..r }| r)

feelings_new = feelings.without(|{ id: _, ..r }| r)

# ------------------------------------------------------------ Def.varchar

VarcharLabel : { id : I64, code : Str, note ?: Str }

varchar_labels : Sql.Table(My, VarcharLabel)
varchar_labels = Sql.table("varchar_labels")

varchar_labels_def : Sql.Defined(My)
varchar_labels_def = varchar_labels.define().identity(|l| l.id).varchar(|l| l.code, 12).varchar(|l| l.?note, 5).unique(|l| l.code).done()

## `Def.varchar` on the live engine: a text of the column's length is kept, one
## character more is refused, and `verify!` reads the lengths back equal to the
## definition.
varchars! : Sql.Conn(My) => List(Str)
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

GenBadge := { id : Sql.GeneratedOf(GenBadge, I32), name : Str }.{
	parser_for : _
}

GenToken := { id : Sql.Key(GenToken), n : I64, secret : Sql.Uuid }.{
	parser_for : _
}

gen_badges : Sql.Table(My, GenBadge)
gen_badges = Sql.table("gen_badges")

gen_tokens : Sql.Table(My, GenToken)
gen_tokens = Sql.table("gen_tokens")

gen_schema : List(Sql.Defined(My))
gen_schema = [
	gen_badges.define().identity(|b| b.id).done(),
	gen_tokens.define().identity_never_reused(|t| t.id).default_uuid(|t| t.secret).done(),
]

add_gen_badge : Str -> Sql.Prepared(My, Sql.GeneratedOf(GenBadge, I32))
add_gen_badge = |name| Sql.insert_new(gen_badges, { name: name }).returning_key().ready()

## An insert that leaves out the key and the secret: the database makes both.
gen_tokens_new = gen_tokens.without(|{ id: _, secret: _, ..r }| r)

add_gen_token : I64 -> Sql.Prepared(My, Sql.Written)
add_gen_token = |n| gen_tokens_new.insert({ n: n }).ready()

gen_token_rows : Sql.Prepared(My, List((I64, Sql.Uuid)))
gen_token_rows = Sql.from(gen_tokens).select(|t| { id: t.id, secret: t.secret }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id.value(), r.secret)))

## The keys and values that MySQL makes (27 R538, R539): an `I32` key (MySQL refuses a UUID key) read
## back with `returning_key`, a new UUID in a column, the key of a deleted last
## row not given again (`identity_never_reused`), and `verify!` clean on the
## tables that `Sql.create` made.
generated! : Sql.Conn(My) => List(Str)
generated! = |conn| {
	made = conn.run!(Sql.create(gen_schema)).map_ok(|_| {}).map_err(Str.inspect)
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
		.concat(check("generated: the I32 keys of two inserts", badge_keys, (Ok(1), Ok(2))))
		.concat(check("generated: the key of a deleted last row is not given again", token_ids, Ok([1, 3])))
		.concat(check("generated: two new UUIDs in a column", secrets_differ, Ok(Bool.True)))
		.concat(check("generated: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------------------ keys that change type (27 F-27.W6.8)

# A primary key, a unique key and a foreign key column go from `I64` to `I32`.
# MySQL refuses to alter a column that a key reads (error 3780, for a foreign key): the plan drops
# the keys first and makes them again after.
KeyOwner0 : { id : I64, code : I64 }

KeyOwner1 : { id : I32, code : I32 }

KeyItem0 : { id : I64, owner : I64 }

KeyItem1 : { id : I64, owner : I32 }

key_owners0 : Sql.Table(My, KeyOwner0)
key_owners0 = Sql.table("my_key_owners")

key_owners1 : Sql.Table(My, KeyOwner1)
key_owners1 = Sql.table("my_key_owners")

key_items0 : Sql.Table(My, KeyItem0)
key_items0 = Sql.table("my_key_items")

key_items1 : Sql.Table(My, KeyItem1)
key_items1 = Sql.table("my_key_items")

key_types0 : List(Sql.Defined(My))
key_types0 = [
	key_owners0.define().primary_key(|o| o.id).unique(|o| o.code).done(),
	key_items0.define().identity(|i| i.id).references(|i| i.owner, key_owners0, |o| o.id, Cascade).done(),
]

key_types1 : List(Sql.Defined(My))
key_types1 = [
	key_owners1.define().primary_key(|o| o.id).unique(|o| o.code).done(),
	key_items1.define().identity(|i| i.id).references(|i| i.owner, key_owners1, |o| o.id, Cascade).done(),
]

key_item_rows : Sql.Prepared(My, List((I64, I32)))
key_item_rows = Sql.from(key_items1).join(key_owners1, |i, o| i.owner == o.id).order_by(|(i, _)| i.id, Asc).select(|(i, o)| (i.id, o.code)).ready()

## The plan from `I64` keys to `I32` keys runs on rows, then `verify!` finds the
## `I32` schema, and the foreign key still holds.
retyped_keys! : Sql.Conn(My) => List(Str)
retyped_keys! = |conn| {
	for text in ["DROP TABLE IF EXISTS my_key_items", "DROP TABLE IF EXISTS my_key_owners"] {
		_ = exec!(conn, text)
	}
	made = conn.run!(Sql.create(key_types0)).map_ok(|_| {}).map_err(Str.inspect)
	rows = [
		exec!(conn, "INSERT INTO my_key_owners (`id`, `code`) VALUES (1, 11), (2, 22)"),
		exec!(conn, "INSERT INTO my_key_items (`owner`) VALUES (1), (2), (2)"),
	]
	statements : Try(List(Str), Str)
	statements = match Sql.plan(Sql.schema_text(key_types0), key_types1) {
		Ok(p) => Ok(p.statements(KeepData).join())
		Err(e) => Err(Str.inspect(e))
	}
	var $failed = []
	match statements {
		Ok(list) => {
			for x in list {
				match exec!(conn, x) {
					Err(e) => {
						$failed = $failed.append(Str.inspect(e))
					}
					Ok(_) => {}
				}
			}
		}
		Err(e) => {
			$failed = $failed.append(e)
		}
	}
	ran = $failed
	drift = drift!(conn, key_types1)
	read_back = conn.run!(key_item_rows).map_err(Str.inspect)
	refused = conn.run!(Sql.Unchecked.execute(Sql.Unchecked.pieces([Text("INSERT INTO my_key_items (`owner`) VALUES (3)")]))).map_ok(|_| {}).map_err(|_| Refused)
	check("retyped keys: Sql.create of the I64 keys", made, Ok({}))
		.concat(check("retyped keys: rows", rows, [Ok({}), Ok({})]))
		.concat(check("retyped keys: the plan has statements that drop and make the keys", statements.map_ok(|l| l.any(|x| x.contains("DROP CONSTRAINT") or x.contains("DROP FOREIGN KEY"))), Ok(Bool.True)))
		.concat(check("retyped keys: the plan runs on the engine", ran, []))
		.concat(check("retyped keys: verify! finds the I32 keys", drift, Ok([])))
		.concat(check("retyped keys: the rows and the foreign key are kept", read_back, Ok([(1, 11), (2, 22), (3, 22)])))
		.concat(check("retyped keys: the foreign key still refuses an owner that is not there", refused, Err(Refused)))
}

# ------------------------------------------------------------ U128 (27 R544)

Wide : SecondMy.U128Db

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
