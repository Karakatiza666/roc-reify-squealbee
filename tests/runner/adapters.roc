# The optional `Adapter` and `Spec` fields of Phase 12.1 (03 R110, R111,
# R119, R121, R134) against a scripted driver, on test dialects that are
# SQLite with one field changed: `savepoints` (`SaveTransaction`,
# `NoSavepoints`), `error_aborts`, a `begin` that refuses a read-only
# transaction, `returning_in_order: false` and `positional_placeholders`.
# PostgreSQL and SQLite set none of them, so tests/expected/runner.txt does
# not change; this transcript is tests/expected/runner_adapters.txt.
# Run: roc tests/runner/adapters.roc
app [] { sql: "../../src/internal.roc" }

import sql.Ast
import sql.Dialect
import sql.Duckdb
import sql.Sql
import sql.Sqlite

# ---------------------------------------------------------------------------
# The test dialects: SQLite's spec with one adapter field set.

adapter : { savepoints : [Standard, SaveTransaction, NoSavepoints], error_aborts : Bool, returning_in_order : Bool, read_only : Bool } -> Dialect.Adapter
adapter = |x| {
	begin_atomic: "BEGIN IMMEDIATE",
	begin: |m| if (m.read_only and !x.read_only) Err("a read-only transaction has no form on this dialect") else Ok(Sqlite.begin(m)),
	list_param: JsonArray,
	default_in_values: Bool.False,
	max_params: 32766,
	savepoints: x.savepoints,
	returning_in_order: x.returning_in_order,
	error_aborts: x.error_aborts,
}

plain_adapter : { savepoints : [Standard, SaveTransaction, NoSavepoints], error_aborts : Bool, returning_in_order : Bool, read_only : Bool }
plain_adapter = { savepoints: Standard, error_aborts: Bool.False, returning_in_order: Bool.True, read_only: Bool.True }

spec_with : Dialect.Adapter -> Dialect.Spec
spec_with = |a| { ..Sqlite.spec, adapter: a }

SaveTx :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config(spec_with(adapter({ ..plain_adapter, savepoints: SaveTransaction })), [])
}

NoSp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config(spec_with(adapter({ ..plain_adapter, savepoints: NoSavepoints })), [])
}

Aborts :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config(spec_with(adapter({ ..plain_adapter, error_aborts: Bool.True })), [])
}

NoReadOnly :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config(spec_with(adapter({ ..plain_adapter, read_only: Bool.False })), [])
}

Unordered :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config(spec_with(adapter({ ..plain_adapter, returning_in_order: Bool.False })), [])
}

Positional :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config({ ..Sqlite.spec, placeholder: |_| "?", positional_placeholders: Bool.True }, [])
}

SaveTxDb : Sql.Db(SaveTx, Sqlite.Caps({}))

NoSpDb : Sql.Db(NoSp, Sqlite.Caps({}))

AbortsDb : Sql.Db(Aborts, Sqlite.Caps({}))

NoReadOnlyDb : Sql.Db(NoReadOnly, Sqlite.Caps({}))

UnorderedDb : Sql.Db(Unordered, Sqlite.Caps({}))

PositionalDb : Sql.Db(Positional, Sqlite.Caps({}))

## DuckDB's spec with `numeric_any` (03 R407): a captured `Sql.Numeric` is
## written `DECIMAL(38, 18)`; a value that does not fit is a `Bind` error.
Exact :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config({ ..Duckdb.spec, numeric_any: { precision: 38, scale: 18 } }, [])
}

ExactDb : Sql.Db(Exact, Duckdb.Caps({}))

## `DELETE FROM "people" WHERE "id" = <id>`.
delete : I64 -> Ast.Stmt
delete = |id| Delete({ ctes: [], schema: "", table: "people", alias: "t1", using: Err(None), filter: Ok(Compare({ op: Eq, left: Column({ source: "t1", name: "id" }), right: Literal(Int(id.to_i128())) })), returning: [] })

save_delete : I64 -> Sql.Prepared(SaveTxDb, Sql.Written)
save_delete = |id| Sql.from_ast(delete(id), Sql.read_written)

aborts_delete : I64 -> Sql.Prepared(AbortsDb, Sql.Written)
aborts_delete = |id| Sql.from_ast(delete(id), Sql.read_written)

read_only_delete : I64 -> Sql.Prepared(NoReadOnlyDb, Sql.Written)
read_only_delete = |id| Sql.from_ast(delete(id), Sql.read_written)

## Rows that leave out different fields: two statements on SQLite, all or
## nothing (a savepoint inside a transaction, where the dialect has one).
Note : { id : I64, text : Str, tag ?: Str }

NewNote : { text : Str, tag ?: Str }

notes : Sql.Table(NoSpDb, Note)
notes = Sql.table("notes")

note_new = notes.without(|{ id: _, ..r }| r)

two_shapes : List(NewNote) -> Sql.Prepared(NoSpDb, List({ id : I64 }))
two_shapes = |ns| note_new.insert_many(ns).returning(|n| { id: n.id }).ready()

## Three rows of one shape, with `RETURNING`.
three_rows : Sql.Prepared(UnorderedDb, List({ id : I64 }))
three_rows = Sql.from_ast(Insert({ ctes: [], schema: "", table: "people", alias: "t1", columns: ["id"], rows: Values([[Value(Literal(Int(1)))], [Value(Literal(Int(2)))], [Value(Literal(Int(3)))]]), conflict: Err(None), returning: [{ alias: "id", value: Column({ source: "t1", name: "id" }) }] }), Sql.read_rows)

## Captured rows (`Batch`, 03 R145, built in 12.2b by R150): with `RETURNING`,
## one row per step; without, one statement.
Person : { id : I64 }

people : Sql.Table(UnorderedDb, Person)
people = Sql.table("people")

captured_returning : List(Person) -> Sql.Prepared(UnorderedDb, List({ id : I64 }))
captured_returning = |ps| Sql.insert_many(people, ps).returning(|p| { id: p.id }).ready()

captured_plain : List(Person) -> Sql.Prepared(UnorderedDb, Sql.Written)
captured_plain = |ps| Sql.insert_many(people, ps).ready()

## One input read twice: `"a" = <slot 0> OR "b" = <slot 0>`.
twice : Sql.Prepared(PositionalDb, List({ id : I64 }))
twice = Sql.from_ast(
	Select({
		ctes: [],
		distinct: All,
		outputs: [{ alias: "id", value: Column({ source: "t1", name: "id" }) }],
		source: Ok(Table({ schema: "", name: "people", alias: "t1" })),
		filter: Ok(Or([Compare({ op: Eq, left: Column({ source: "t1", name: "a" }), right: Slot({ at: 0, ty: BigInt }) }), Compare({ op: Eq, left: Column({ source: "t1", name: "b" }), right: Slot({ at: 0, ty: BigInt }) })])),
		group_by: [],
		having: Err(None),
		windows: [],
		order_by: [],
		limit: Err(None),
		offset: Err(None),
		locks: [],
	}),
	Sql.read_rows,
)

## A captured `Sql.Numeric` in a filter, and captured rows that hold one.
Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(ExactDb, Order)
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(ExactDb, List(I64))
above = |least| Sql.from(orders).filter(|o| o.total > least).select(|o| o.id).ready()

add_orders : List(Order) -> Sql.Prepared(ExactDb, Sql.Written)
add_orders = |os| Sql.insert_many(orders, os).ready()

# ---------------------------------------------------------------------------
# The scripted driver: it prints each request and answers it from the script.

Script : Str -> Try(Dialect.Reply, Dialect.DriverError)

ok_reply : Dialect.Reply
ok_reply = { rows: [], affected: 1, tag: "" }

## The DELETE of id 2 breaks a foreign key; the others succeed.
fk_on_two : Script
fk_on_two = |sql| if (sql.ends_with("= 2)")) Err(Server({ code: "787", message: "FOREIGN KEY constraint failed" })) else Ok(ok_reply)

## As `fk_on_two`, and the engine says that the transaction was aborted: any
## later statement fails (DuckDB, 20 F-12.0.13).
aborted : Script
aborted = |sql| if (sql.starts_with("SELECT 1")) Err(Server({ code: "TransactionContext Error", message: "Current transaction is aborted (please ROLLBACK)" })) else fk_on_two(sql)

## The probe meets a lost connection: the state of the transaction is not known.
lost : Script
lost = |sql| if (sql.starts_with("SELECT 1")) Err(Connection("the connection was closed")) else fk_on_two(sql)

scripted : Script -> Dialect.Driver
scripted = |answer| {
	run! = |req| {
		echo!("  > ${req.sql}\n")
		answer(req.sql)
	}
	connection : Dialect.Connection
	connection = {
		execute!: run!,
		begin!: |text| {
			echo!("  > ${text}\n")
			Ok({ execute!: run! })
		},
		release!: |{}| echo!("  > (release)\n"),
	}
	{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
}

check! : Str, Bool, Str => Bool
check! = |name, ok, got| {
	if ok {
		echo!("ok    ${name}\n")
	} else {
		echo!("FAIL  ${name}: ${got}\n")
	}
	ok
}

main! = |_args| {
	var $all = Bool.True

	echo!("# SaveTransaction: SAVE TRANSACTION, no release; an error rolls back to it\n")
	st : Sql.Conn(SaveTxDb)
	st = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	t1 = st.transaction!(
		{},
		|tx| {
			kept = tx.savepoint!(|s| s.run!(save_delete(1)))
			undone = tx.savepoint!(|s| s.run!(save_delete(2)))
			Ok((kept.map_ok(|x| x.affected), undone.is_err()))
		},
	)
	$all = check!("SaveTransaction", t1 == Ok((Ok(1), Bool.True)), Str.inspect(t1)) and $all

	echo!("# NoSavepoints: a split write inside a transaction runs inline, with no savepoint\n")
	ns : Sql.Conn(NoSpDb)
	ns = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	t2 = ns.transaction!({}, |tx| tx.run!(two_shapes([{ text: "g" }, { text: "h", tag: "q" }])).map_ok(|rows| rows.len()))
	$all = check!("NoSavepoints", t2 == Ok(0), Str.inspect(t2)) and $all

	echo!("# error_aborts: the body goes on after a failed statement; the engine aborted the transaction, so ROLLBACK and RolledBack\n")
	ab : Sql.Conn(AbortsDb)
	ab = Sql.connect!(scripted(aborted)) ? |_| Exit(2)
	t3 = ab.transaction!(
		{},
		|tx| {
			_ = tx.run!(aborts_delete(2))
			tx.run!(aborts_delete(3))
		},
	)
	$all = check!("error_aborts, aborted", t3 == Err(Db(RolledBack)), Str.inspect(t3)) and $all

	echo!("# error_aborts: a transaction with no error commits\n")
	ab2 : Sql.Conn(AbortsDb)
	ab2 = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	t4 = ab2.transaction!({}, |tx| tx.run!(aborts_delete(3)).map_ok(|x| x.affected))
	$all = check!("error_aborts, alive", t4 == Ok(1), Str.inspect(t4)) and $all

	echo!("# error_aborts: the probe fails with no Server error: ROLLBACK and that error, never COMMIT (03 R142)\n")
	ab3 : Sql.Conn(AbortsDb)
	ab3 = Sql.connect!(scripted(lost)) ? |_| Exit(2)
	t6 = ab3.transaction!({}, |tx| tx.run!(aborts_delete(3)).map_ok(|x| x.affected))
	$all = check!("error_aborts, probe lost", t6 == Err(Db(Connection("the connection was closed"))), Str.inspect(t6)) and $all

	echo!("# begin refuses a read-only transaction: Unsupported, and no BEGIN is sent\n")
	ro : Sql.Conn(NoReadOnlyDb)
	ro = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	t5 = ro.transaction!({ read_only: Bool.True }, |tx| tx.run!(read_only_delete(3)).map_ok(|x| x.affected))
	$all = check!("begin refuses", t5 == Err(Db(Unsupported("a read-only transaction has no form on this dialect"))), Str.inspect(t5)) and $all

	echo!("# returning_in_order: false: a multi-row insert with RETURNING is one row per step\n")
	steps = three_rows.to_sql().map_ok(|xs| xs.map(|x| x.sql))
	$all = check!("one row per step", steps == Ok(["INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (1) RETURNING \"id\" AS \"id\"", "INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (2) RETURNING \"id\" AS \"id\"", "INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (3) RETURNING \"id\" AS \"id\""]), Str.inspect(steps)) and $all

	echo!("# returning_in_order: false: captured rows with RETURNING are one row per step (03 R145)\n")
	batch = captured_returning([{ id: 1 }, { id: 2 }, { id: 3 }]).to_sql().map_ok(|xs| xs.map(|x| x.sql))
	$all = check!("captured, one row per step", batch == Ok(["INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (?1) RETURNING \"id\" AS \"id\"", "INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (?1) RETURNING \"id\" AS \"id\"", "INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (?1) RETURNING \"id\" AS \"id\""]), Str.inspect(batch)) and $all
	plain = captured_plain([{ id: 1 }, { id: 2 }, { id: 3 }]).to_sql().map_ok(|xs| xs.map(|x| x.sql))
	$all = check!("captured, no RETURNING, one statement", plain == Ok(["INSERT INTO \"people\" AS \"t1\" (\"id\") VALUES (?1), (?2), (?3)"]), Str.inspect(plain)) and $all
	echo!("# returning_in_order: false: the transaction of the captured rows\n")
	ur : Sql.Conn(UnorderedDb)
	ur = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	t7 = ur.run!(captured_returning([{ id: 1 }, { id: 2 }]))
	$all = check!("captured, one transaction", t7.is_ok(), Str.inspect(t7)) and $all

	echo!("# positional_placeholders: an input read twice is two placeholders and two plan entries\n")
	plan = twice.to_sql().map_ok(|xs| xs.map(|x| (x.sql, x.plan.len())))
	$all = check!("positional", plan == Ok([("SELECT \"t1\".\"id\" AS \"id\" FROM \"people\" AS \"t1\" WHERE ((\"t1\".\"a\" = ?) OR (\"t1\".\"b\" = ?))", 2)]), Str.inspect(plan)) and $all

	echo!("# numeric_any: a captured Sql.Numeric is DECIMAL(38, 18) in the text and in the slot plan; a value that does not fit is a Bind error, and nothing is sent (03 R407)\n")
	num = |text| Sql.Numeric.from_str(text) ?? Sql.Numeric.from_i64(0)
	form = above(num("1.5")).to_sql().map_ok(|xs| xs.map(|x| (x.sql, x.plan.map(|e| e.ty))))
	$all = check!("numeric_any, form", form == Ok([("SELECT \"t1\".\"id\" AS \"value\" FROM \"orders\" AS \"t1\" WHERE ($1::DECIMAL(38, 18) < \"t1\".\"total\")", [Numeric({ precision: 38, scale: 18 })])]), Str.inspect(form)) and $all
	fits = above(num("-12345678901234567890.500000000000000000")).params()
	$all = check!("numeric_any, fits", fits == Ok([[Text("-12345678901234567890.500000000000000000")]]), Str.inspect(fits)) and $all
	places = above(num("1.0000000000000000001")).params()
	$all = check!("numeric_any, too many places", places == Err(Db(Bind({ slot: 0, message: "the value 1.0000000000000000001 does not fit DECIMAL(38, 18), the form of a captured Sql.Numeric on this dialect; it is not rounded" }))), Str.inspect(places)) and $all
	digits = above(num("123456789012345678901")).params().is_err()
	$all = check!("numeric_any, too many integer digits", digits, Str.inspect(digits)) and $all
	rows = add_orders([{ id: 1, total: num("2.5") }, { id: 2, total: num("0.0000000000000000001") }])
	row_plan = rows.to_sql().map_ok(|xs| xs.map(|x| x.plan.map(|e| e.ty)))
	$all = check!("numeric_any, captured rows", row_plan == Ok([[BigInt, Numeric({ precision: 38, scale: 18 }), BigInt, Numeric({ precision: 38, scale: 18 })]]) and rows.params().is_err(), Str.inspect((row_plan, rows.params()))) and $all
	ex : Sql.Conn(ExactDb)
	ex = Sql.connect!(scripted(fk_on_two)) ? |_| Exit(2)
	sent = ex.run!(above(num("1.0000000000000000001")))
	$all = check!("numeric_any, nothing sent", sent.is_err(), Str.inspect(sent)) and $all

	if $all {
		echo!("all adapter cases passed\n")
		Ok({})
	} else {
		Err(Exit(1))
	}
}
