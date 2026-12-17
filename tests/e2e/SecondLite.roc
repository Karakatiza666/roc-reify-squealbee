import sql.Sql
import sql.Sqlite

## The SQLite checks of tests/e2e/dialects_lite.roc (`dialects_lite lite FILE`,
## basic-cli's SQLite through `SqliteCli`, or `dialects_lite pipe` through
## tests/e2e.py on another SQLite), run after the common checks on
## the same connection. Each check that fails gives one line: what it
## checked, and what it got. Its own module, so that the package of each
## engine edits only its own file (03 R423).
SecondLite :: [].{

	## What `Sql.Unchecked.script` does through `SqliteCli`, which the common
	## check of a script expects: `Runs` when the driver has `script!` (the
	## script's rows are then there), `Unsupported` while it has none.
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = Runs

	## The failures of the engine's own checks: the fields that
	## `Dialect.sqlite_classify` fills from SQLite's messages (03 R397), and
	## what stays of a script that fails or runs in a transaction (03 R418).
	checks! : Sql.Conn(Sqlite.Db({})) => List(Str)
	checks! = |conn| {
		var $out = []
		made = run!(conn, "CREATE TABLE ea (id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, age INTEGER CONSTRAINT ea_age_check CHECK (age > 0), n TEXT NOT NULL, p INTEGER, q INTEGER, UNIQUE (p, q)) STRICT")
		$out = $out.concat(same("the error table", made, Ok({})))
		kids = run!(conn, "CREATE TABLE eb (id INTEGER PRIMARY KEY, a_id INTEGER NOT NULL REFERENCES ea (id)) STRICT")
		$out = $out.concat(same("the referencing table", kids, Ok({})))
		$out = $out.concat(same("a first row", run!(conn, "INSERT INTO ea (id, email, age, n, p, q) VALUES (1, 'x@y', 5, 'a', 1, 1)"), Ok({})))

		# Each failure: its class, and the `info` fields (table, column, constraint).
		$out = $out.concat(failed!(conn, "a repeated primary key", "INSERT INTO ea (id, email, age, n) VALUES (1, 'z@y', 5, 'a')", ("Unique", "ea.id", "1555", "ea", "id", "")))
		$out = $out.concat(failed!(conn, "a repeated unique column", "INSERT INTO ea (id, email, age, n) VALUES (2, 'x@y', 5, 'a')", ("Unique", "ea.email", "2067", "ea", "email", "")))
		$out = $out.concat(failed!(conn, "a repeated key of two columns", "INSERT INTO ea (id, email, age, n, p, q) VALUES (2, 'w@y', 5, 'a', 1, 1)", ("Unique", "ea.p, ea.q", "2067", "ea", "p, q", "")))
		$out = $out.concat(failed!(conn, "a failed check", "INSERT INTO ea (id, email, age, n) VALUES (2, 'w@y', 0, 'a')", ("Check", "ea_age_check", "275", "", "", "ea_age_check")))
		$out = $out.concat(failed!(conn, "a NULL in a NOT NULL column", "INSERT INTO ea (id, email, age, n) VALUES (2, 'w@y', 5, NULL)", ("NotNull", "n", "1299", "ea", "n", "")))
		$out = $out.concat(failed!(conn, "a foreign key", "INSERT INTO eb (id, a_id) VALUES (1, 9)", ("ForeignKey", "", "787", "", "", "")))

		# A script stops at the statement that fails; the ones before it stay.
		broken = run_script!(conn, "INSERT INTO ea (id, email, age, n) VALUES (20, 's1', 5, 'a'); INSERT INTO ea (id, email, age, n) VALUES (21, 's2', 0, 'a'); INSERT INTO ea (id, email, age, n) VALUES (22, 's3', 5, 'a')")
		$out = $out.concat(
			same(
				"a script whose second statement fails: the check's error",
				broken.map_err(
					|Db(e)| match e {
						Server(s) => (s.info().code, s.info().constraint)
						_ => ("", "")
					},
				),
				Err(("275", "ea_age_check")),
			),
		)
		$out = $out.concat(same("a script that fails: the statement before it stays", ids!(conn, 20), Ok(["20"])))

		# A script in a transaction: kept with the commit, gone with a rollback.
		kept : Try({}, [Db(Sql.Error), App(Str), TooManyRetries(Sql.Error)])
		kept = conn.transaction!({}, |tx| tx.run!(Sql.Unchecked.script("INSERT INTO ea (id, email, age, n) VALUES (30, 't1', 5, 'a'); INSERT INTO ea (id, email, age, n) VALUES (31, 't2', 5, 'a')")))
		$out = $out.concat(same("a script in a transaction", kept, Ok({})))
		$out = $out.concat(same("a script in a transaction: both rows after the commit", ids!(conn, 30), Ok(["30", "31"])))
		undone : Try({}, [Db(Sql.Error), App(Str), TooManyRetries(Sql.Error)])
		undone = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(Sql.Unchecked.script("INSERT INTO ea (id, email, age, n) VALUES (40, 'u1', 5, 'a'); INSERT INTO ea (id, email, age, n) VALUES (41, 'u2', 5, 'a')"))?
				Err(App("undo"))
			},
		)
		$out = $out.concat(same("a script in a transaction that is rolled back", undone, Err(App("undo"))))
		$out = $out.concat(same("a script in a rolled back transaction: no row stays", ids!(conn, 40), Ok([])))
		$out = $out.concat(varchars!(conn))
		$out
	}

	## The database type of the `U128` checks (`SecondLite.u128!`): the same engine
	## with the plugin `Sqlite.u128`.
	U128App :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Sqlite.config([Sqlite.u128])
	}

	U128Db : Sql.Db(SecondLite.U128App, Sqlite.Caps({ u128 : {} }))

	## The failures of the `U128` checks, on a connection of the same engine
	## with the plugin (tests/e2e/dialects_*.roc connect with it).
	u128! : Sql.Conn(SecondLite.U128Db) => List(Str)
	u128! = |conn| u128_cases!(conn)
}

## Runs one statement with no result.
run! : Sql.Conn(Sqlite.Db({})), Str => Try({}, [Db(Sql.Error)])
run! = |conn, text| {
	p : Sql.Prepared(Sqlite.Db({}), Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {})
}

## Runs a script.
run_script! : Sql.Conn(Sqlite.Db({})), Str => Try({}, [Db(Sql.Error)])
run_script! = |conn, text| {
	p : Sql.Prepared(Sqlite.Db({}), {})
	p = Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))
	conn.run!(p)
}

## The ids of `ea` from `first` to `first + 9`, as text.
ids! : Sql.Conn(Sqlite.Db({})), I64 => Try(List(Str), [Db(Sql.Error)])
ids! = |conn, first| {
	p : Sql.Prepared(Sqlite.Db({}), Sql.Unchecked.Rows)
	p = Sql.Unchecked.rows(Sql.Unchecked.pieces([Text("SELECT id FROM ea WHERE id >= ${first.to_str()} AND id < ${(first + 10).to_str()} ORDER BY id")]))
	conn.run!(p).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell)).first() ?? ""))
}

## A statement that must fail with a server error: its class, the class's
## name field, and `info`'s code, table, column and constraint.
failed! : Sql.Conn(Sqlite.Db({})), Str, Str, (Str, Str, Str, Str, Str, Str) => List(Str)
failed! = |conn, name, text, want| {
	got = match run!(conn, text) {
		Ok(_) => Err("the statement ran")
		Err(Db(e)) =>
			match e {
				Server(s) => {
					i = s.info()
					(class, named) = class_of(e)
					Ok((class, named, i.code, i.table, i.column, i.constraint))
				}
				_ => Err("not a server error: ${Str.inspect(e)}")
			}
	}
	same(name, got, Ok(want))
}

## The class of a server error and the name its payload carries.
class_of : Sql.Error -> (Str, Str)
class_of = |e| match e {
	Server(Unique({ constraint, .. })) => ("Unique", constraint)
	Server(ForeignKey({ constraint, .. })) => ("ForeignKey", constraint)
	Server(Check({ constraint, .. })) => ("Check", constraint)
	Server(NotNull({ column, .. })) => ("NotNull", column)
	_ => ("Other", "")
}

## Empty when `got` is `want`, else one line.
same : Str, a, a -> List(Str) where [a.is_eq : a, a -> Bool]
same = |name, got, want| if (got == want) [] else ["${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}"]

# ------------------------------------------------------------ Def.varchar

VarcharLabel : { id : I64, code : Str, note ?: Str }

varchar_labels : Sql.Table(Sqlite.Db({}), VarcharLabel)
varchar_labels = Sql.table("varchar_labels")

varchar_labels_def : Sql.Defined(Sqlite.Db({}))
varchar_labels_def = varchar_labels.define().identity(|l| l.id).varchar(|l| l.code, 12).varchar(|l| l.?note, 5).unique(|l| l.code).done()

## `Def.varchar` on the live engine: a text of the column's length is kept, one
## character more is refused, and `verify!` reads the lengths back equal to the
## definition.
varchars! : Sql.Conn(Sqlite.Db({})) => List(Str)
varchars! = |conn| {
	made = conn.run!(Sql.create([varchar_labels_def])).map_ok(|_| {}).map_err(Str.inspect)
	fits = run!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('abcdefghijkl', 'abcde')").map_err(Str.inspect)
	too_long = run!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('abcdefghijklm', NULL)")
	too_long_note = run!(conn, "INSERT INTO varchar_labels (code, note) VALUES ('a', 'abcdef')")
	drift = conn.verify!([varchar_labels_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	same("varchar: Sql.create", made, Ok({}))
		.concat(same("varchar: a text of the length is kept", fits, Ok({})))
		.concat(same("varchar: a code one character too long is refused", too_long.is_err(), Bool.True))
		.concat(same("varchar: a note one character too long is refused", too_long_note.is_err(), Bool.True))
		.concat(same("varchar: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------------------ U128 (27 R544)

Wide : SecondLite.U128Db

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
	refused0 = raw!(conn, "INSERT INTO u128_coins (amount) VALUES (X'00')")
	drift = conn.verify!([u128_coins_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	same("u128: Sql.create", made, Ok({}))
		.concat(same("u128: four rows written", wrote, List.repeat(Ok({}), 4)))
		.concat(same("u128: 0, 1, 2^64 and 2^128 - 1 read back in numeric order", conn.run!(u128_amounts).map_err(Str.inspect), Ok([0, 1, 18446744073709551616, 340282366920938463463374607431768211455])))
		.concat(same("u128: >= a captured 2^64", conn.run!(u128_at_least(18446744073709551616)).map_err(Str.inspect), Ok([3, 1])))
		.concat(same("u128: <= a captured 1", conn.run!(u128_at_most(1)).map_err(Str.inspect), Ok([2, 4])))
		.concat(same("u128: < a captured 2^128 - 1", conn.run!(u128_below(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([2, 4, 3])))
		.concat(same("u128: == a captured 2^128 - 1", conn.run!(u128_exactly(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([1])))
		.concat(same("u128: > a number in the lambda", conn.run!(u128_over_one).map_err(Str.inspect), Ok([3, 1])))
		.concat(same("u128: a nullable column compared with a captured value", conn.run!(u128_with_spare(5)).map_err(Str.inspect), Ok([3])))
		.concat(same("u128: the column refuses a value that is not 16 bytes", refused0.is_err(), Bool.True))
		.concat(same("u128: verify! is clean", drift, Ok([])))
}
