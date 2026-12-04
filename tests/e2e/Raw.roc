import sql.Sql

## `Sql.Unchecked` (05 §2.2, §3.13) on a real engine, for every dialect: the
## same SQL text, with its values bound as the dialect's placeholders. Run on
## each engine by the cli apps (tests/e2e/cli_lite.roc, cli_pg.roc,
## cli_duck.roc, cli_my.roc, cli_ms.roc).
##
## Checks: DDL with no rows (`execute`); an insert whose values hold a quote
## and a `NULL`, and its count; typed rows (`query`), with a nullable column;
## an update and a read inside `transaction!` (`Tx`), and one that the body
## undoes; a column that does not fit its field, and a missing column, each a
## `Decode` error that names the column; the table dropped.
Raw :: [].{

	Outcome : { name : Str, problem : Try({}, Str) }

	Person : { id : I64, name : Str, note : Try(Str, [Null]) }

	## Runs every check on `conn` and reports each one with `report!`. The
	## result is the number of checks that failed.
	run_all! : Sql.Conn(Sql.Db(d, c)), (Raw.Outcome => {}) => Try(U64, [Db(Sql.Error)]) where [d.Sql.Dialect]
	run_all! = |conn, report!| {
		dropped : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		dropped = Sql.Unchecked.execute("DROP TABLE IF EXISTS raw_people")
		_ = conn.run!(dropped)?
		var $out = []

		made : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		made = Sql.Unchecked.execute("CREATE TABLE raw_people (id INTEGER PRIMARY KEY, name VARCHAR(50) NOT NULL, age INTEGER NOT NULL, note VARCHAR(50))")
		$out = $out.append(equal("unchecked: CREATE TABLE", conn.run!(made).map_ok(|_| {}), Ok({})))

		name = "O'Brien"
		added : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		added = Sql.Unchecked.execute("INSERT INTO raw_people (id, name, age, note) VALUES (${Int(1)}, ${Text(name)}, ${Int(40)}, ${Null}), (${Int(2)}, ${Text("Ann")}, ${Int(17)}, ${Text("young")})")
		$out = $out.append(equal("unchecked: INSERT, affected", conn.run!(added), Ok({ affected: 2 })))

		adults : Sql.Prepared(Sql.Db(d, c), List(Raw.Person))
		adults = Sql.Unchecked.query("SELECT id, name, note FROM raw_people WHERE age >= ${Int(18)} ORDER BY id")
		$out = $out.append(equal("unchecked: typed rows", conn.run!(adults), Ok([{ id: 1, name: "O'Brien", note: Err(Null) }])))

		# In a transaction: the update and the read run on the transaction's
		# connection, and the read sees the update.
		older = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(birthday(2))?
				tx.run!(ages({}))
			},
		)
		$out = $out.append(equal("unchecked: in a transaction", older.map_err(Str.inspect), Ok([{ id: 1, age: 40 }, { id: 2, age: 18 }])))

		# A body that fails after an unchecked update: the update is undone.
		undone = conn.transaction!(
			{},
			|tx| {
				_ = tx.run!(birthday(1))?
				Err(App("stop"))
			},
		)
		$out = $out.append(equal("unchecked: rolled back with the transaction", (undone.map_err(Str.inspect), conn.run!(ages({}))), (Err("App(\"stop\")"), Ok([{ id: 1, age: 40 }, { id: 2, age: 18 }]))))

		# A text column read into an integer field.
		misfit : Sql.Prepared(Sql.Db(d, c), List({ id : I64 }))
		misfit = Sql.Unchecked.query("SELECT name AS id FROM raw_people WHERE id = ${Int(1)}")
		$out = $out.append(decode_error("unchecked: a column that does not fit is Decode", conn.run!(misfit), "id"))

		# A field with no column in the reply.
		missing : Sql.Prepared(Sql.Db(d, c), List({ id : I64, age : I64 }))
		missing = Sql.Unchecked.query("SELECT id FROM raw_people WHERE id = ${Int(1)}")
		# A driver that gives the reply's columns (PostgreSQL) refuses it before
		# any row is read (03 R302); the others when the row is read.
		got_missing = conn.run!(missing)
		$out = $out.append(
			if got_missing == Err(Db(Decode({ column: "age", expected: "a column", found: "no column of that name" }))) {
				{ name: "unchecked: a missing column is Decode (the reply check)", problem: Ok({}) }
			} else {
				equal("unchecked: a missing column is Decode", got_missing, Err(Db(Decode({ column: "age", expected: "a value", found: "NULL or no column" }))))
			},
		)

		gone : Sql.Prepared(Sql.Db(d, c), Sql.Written)
		gone = Sql.Unchecked.execute("DROP TABLE raw_people")
		$out = $out.append(equal("unchecked: DROP TABLE", conn.run!(gone).map_ok(|_| {}), Ok({})))

		for o in $out {
			report!(o)
		}
		Ok($out.keep_if(|o| o.problem.is_err()).len())
	}
}

birthday : I64 -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
birthday = |id| Sql.Unchecked.execute("UPDATE raw_people SET age = age + ${Int(1)} WHERE id = ${Int(id)}")

ages : {} -> Sql.Prepared(Sql.Db(d, c), List({ id : I64, age : I64 })) where [d.Sql.Dialect]
ages = |{}| Sql.Unchecked.query("SELECT id, age FROM raw_people ORDER BY id")

equal : Str, a, a -> Raw.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

## A `Decode` error that names `column`. The rest of its text (what was
## found) differs by engine, so it is printed for the log.
decode_error : Str, Try(a, [Db(Sql.Error)]), Str -> Raw.Outcome
decode_error = |name, got, column| match got {
	Err(Db(Decode(d))) if d.column == column => { name: "${name} (${d.expected}, found ${d.found})", problem: Ok({}) }
	other => { name, problem: Err("got ${Str.inspect(other.map_ok(|_| {}))}, want a Decode error for `${column}`") }
}
