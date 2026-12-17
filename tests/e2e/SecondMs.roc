import sql.Sql
import sql.Mssql

## The SQL Server checks of tests/e2e/dialects_ms.roc (`dialects_ms ms`, through
## tests/relay_mssql.py), run after the common checks on the same
## connection. Each check that fails gives one line: what it checked, and
## what it got. Its own module, so that the package of each engine edits
## only its own file (03 R423).
##
## | Part | What it checks |
## | --- | --- |
## | server errors (03 R397 to R400) | a unique key, a foreign key (insert and delete), a check and a not-null column fill the server error's `info`: schema, table, column, constraint, the duplicate value in `detail`, the relay's `context` |
## | schemas (03 R402, R405) | `Sql.table_in` tables of two schemas and of `dbo`, a join, each write, `verify!` clean, a drift in the other schema reported, an unrelated schema not, `unique_columns` tells two tables of one name apart, a plan moves a table to a new schema |
## | exact decimals (03 R406 to R409) | `Def.numeric(c, 30, 2)` round trips with its scale, a captured value in a comparison, unary minus, a captured value that does not fit `DECIMAL(38, 18)` is a bind error, `verify!` clean |
## | scripts (03 R419) | a failing statement without and with `SET XACT_ABORT ON`, a script inside `transaction!` |
## | the reply check (03 R421) | an empty reply whose integer field is a text column is a `Decode` error |
SecondMs :: [].{

	## What `Sql.Unchecked.script` does through the relay, which the common
	## check of a script expects: the relay runs it as one batch (03 R419).
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = Runs

	## What `ping!`'s fallback, `SELECT 1`, gives through the relay: the relay
	## reads a column with no name through a temporary table (F-15l2.1).
	select_one : [Answers, Fails(Str)]
	select_one = Answers

	## The failures of the engine's own checks.
	checks! : Sql.Conn(Mssql.Db({})) => List(Str)
	checks! = |conn| errors!(conn).concat(schemas!(conn)).concat(decimals!(conn)).concat(varchars!(conn)).concat(scripts!(conn)).concat(reply_check!(conn)).concat(generated!(conn)).concat(retyped_keys!(conn))

	## The database type of the `U128` checks (`SecondMs.u128!`): the same engine
	## with the plugin `Mssql.u128`.
	U128App :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Mssql.config([Mssql.u128])
	}

	U128Db : Sql.Db(SecondMs.U128App, Mssql.Caps({ u128 : {} }))

	## The failures of the `U128` checks, on a connection of the same engine
	## with the plugin (tests/e2e/dialects_*.roc connect with it).
	u128! : Sql.Conn(SecondMs.U128Db) => List(Str)
	u128! = |conn| u128_cases!(conn)
}

Ms : Mssql.Db({})

## One check: no failure, or one line.
equal : Str, a, a -> List(Str) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| if (got == want) [] else ["${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}"]

## `f!` of each item, in order.
each! : List(Str), (Str => a) => List(a)
each! = |xs, f!| {
	var $out = []
	for x in xs {
		$out = $out.append(f!(x))
	}
	$out
}

## What `verify!` reports about the definitions, without the tables of the
## session's schema that they do not define (the common checks' and the
## other parts' tables share the database).
drifts! : Sql.Conn(Ms), List(Sql.Defined(Ms)) => Try(List(Str), Str)
drifts! = |conn, defs| conn.verify!(defs).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !(d.starts_with("the table ") and d.ends_with("is not in the schema")))).map_err(Str.inspect)

## Runs a statement of the test's own SQL.
exec! : Sql.Conn(Ms), Str => Try({}, Str)
exec! = |conn, text| {
	p : Sql.Prepared(Ms, Sql.Written)
	p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|_| {}).map_err(Str.inspect)
}

## The rows of a read of the test's own SQL, as text.
texts! : Sql.Conn(Ms), Str => Try(List(List(Str)), Str)
texts! = |conn, text| {
	p : Sql.Prepared(Ms, Sql.Unchecked.Rows)
	p = Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))
	conn.run!(p).map_ok(|r| r.rows.map(|row| row.map(|x| Sql.Unchecked.cell_text(x.cell)))).map_err(Str.inspect)
}

## A server error as one line: its class and payload, then the `info`
## fields the classifier and the relay fill.
error_line : Try({}, Str), Try(a, [Db(Sql.Error)]) -> Str
error_line = |_, result| match result {
	Ok(_) => "no error"
	Err(Db(Server(e))) => {
		(class, i) = match e {
			Unique({ constraint, info, .. }) => ("Unique ${constraint}", info)
			ForeignKey({ constraint, info, .. }) => ("ForeignKey ${constraint}", info)
			Check({ constraint, info, .. }) => ("Check ${constraint}", info)
			NotNull({ column, info, .. }) => ("NotNull ${column}", info)
			Deadlock({ info, .. }) | Serialization({ info, .. }) | Busy({ info, .. }) | BusySnapshot({ info, .. }) | LockNotAvailable({ info, .. }) => ("Other", info)
			Other(info) => ("Other", info)
		}
		"${class} | ${i.schema}.${i.table} | ${i.column} | ${i.constraint} | ${i.detail} | ${i.context}"
	}
	Err(Db(other)) => Str.inspect(other)
}

# ------------------------------------------------------------ server errors

errors! : Sql.Conn(Ms) => List(Str)
errors! = |conn| {
	made = [
		"CREATE TABLE ms_a (id BIGINT NOT NULL CONSTRAINT ms_a_pkey PRIMARY KEY, email NVARCHAR(50) NULL CONSTRAINT ms_a_email_key UNIQUE, age INT NULL CONSTRAINT ms_a_age_check CHECK (age > 0), n NVARCHAR(10) NOT NULL)",
		"CREATE TABLE ms_b (id BIGINT NOT NULL CONSTRAINT ms_b_pkey PRIMARY KEY, a_id BIGINT NULL CONSTRAINT ms_b_a_fkey REFERENCES ms_a (id))",
		"INSERT INTO ms_a (id, email, age, n) VALUES (1, N'x@y', 30, N'n')",
		"INSERT INTO ms_b (id, a_id) VALUES (1, 1)",
	]
		|> each!(|x| exec!(conn, x))
	fail! = |text| {
		p : Sql.Prepared(Ms, Sql.Written)
		p = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))
		error_line(Ok({}), conn.run!(p))
	}
	equal("errors: the tables", made, List.repeat(Ok({}), 4))
		.concat(equal("errors: a unique key (2627)", fail!("INSERT INTO ms_a (id, email, n) VALUES (2, N'x@y', N'n')"), "Unique ms_a_email_key | dbo.ms_a |  | ms_a_email_key | The duplicate key value is (x@y). | line 1"))
		.concat(equal("errors: a foreign key of an insert names the referenced table (547)", fail!("INSERT INTO ms_b (id, a_id) VALUES (2, 9)"), "ForeignKey ms_b_a_fkey | dbo.ms_a | id | ms_b_a_fkey |  | line 1"))
		.concat(equal("errors: a foreign key of a delete names the referencing table (547)", fail!("DELETE FROM ms_a WHERE id = 1"), "ForeignKey ms_b_a_fkey | dbo.ms_b | a_id | ms_b_a_fkey |  | line 1"))
		.concat(equal("errors: a check (547)", fail!("INSERT INTO ms_a (id, age, n) VALUES (3, -1, N'n')"), "Check ms_a_age_check | dbo.ms_a | age | ms_a_age_check |  | line 1"))
		.concat(equal("errors: a not-null column (515)", fail!("INSERT INTO ms_a (id, n) VALUES (4, NULL)"), "NotNull n | dbo.ms_a | n |  |  | line 1"))
}

# ------------------------------------------------------------ schemas

Item : { id : I64, name : Str }

## `ms_app.items` and `items` (of `dbo`): two tables of one name.
app_items : Sql.Table(Ms, Item)
app_items = Sql.table_in("ms_app", "items")

app_items_def : Sql.Defined(Ms)
app_items_def = app_items.define().primary_key(|i| i.id).unique(|i| i.name).done()

items : Sql.Table(Ms, Item)
items = Sql.table("items")

items_def : Sql.Defined(Ms)
items_def = items.define().identity(|i| i.id).unique(|i| i.name).done()

Order : { id : I64, item : I64, count : I64 }

## A table of `dbo` whose foreign key names a table of `ms_app`.
orders : Sql.Table(Ms, Order)
orders = Sql.table("orders")

orders_def : Sql.Defined(Ms)
orders_def = orders.define().identity(|o| o.id).references(|o| o.item, app_items, |i| i.id, NoAction).done()

Moved : { id : I64, note : Str }

## The table a plan moves from `ms_app` to the new schema `ms_aud` (`renaming_table`).
moved_from : Sql.Table(Ms, Moved)
moved_from = Sql.table_in("ms_app", "mv")

moved_from_def : Sql.Defined(Ms)
moved_from_def = moved_from.define().primary_key(|m| m.id).done()

moved_to : Sql.Table(Ms, Moved)
moved_to = Sql.table_in("ms_aud", "mv")

moved_to_def : Sql.Defined(Ms)
moved_to_def = moved_to.define().primary_key(|m| m.id).done()

schema : List(Sql.Defined(Ms))
schema = [app_items_def, items_def, orders_def, moved_from_def]

joined : Sql.Prepared(Ms, List({ name : Str, count : I64 }))
joined = Sql.from(orders).join(app_items, |o, i| o.item == i.id).select(|(o, i)| { name: i.name, count: o.count }).order_by(|r| r.name, Asc).ready()

schemas! : Sql.Conn(Ms) => List(Str)
schemas! = |conn| {
	made = conn.run!(Sql.create(schema)).map_err(Str.inspect)
	written = [
		conn.run!(Sql.insert(app_items, { id: 1, name: "pen" }).ready()),
		conn.run!(Sql.insert(app_items, { id: 2, name: "ink" }).ready()),
		conn.run!(items_new.insert({ name: "pen" }).ready()),
		conn.run!(orders_new.insert({ item: 2, count: 5 }).ready()),
		conn.run!(orders_new.insert({ item: 1, count: 3 }).ready()),
		conn.run!(Sql.update(app_items, |i| i.id == 2, |i| { ..i, name: "ink2" }).ready()),
		conn.run!(Sql.insert(app_items, { id: 3, name: "cap" }).ready()),
		conn.run!(Sql.delete(app_items, |i| i.id == 3).ready()),
	]
		.map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	app_rows = conn.run!(Sql.from(app_items).order_by(|i| i.id, Asc).ready()).map_err(Str.inspect)
	dbo_rows = conn.run!(Sql.from(items).order_by(|i| i.id, Asc).ready()).map_err(Str.inspect)
	clean = drifts!(conn, schema)
	# Two tables of one name: the error's schema tells them apart (03 R311).
	keyed = |result| match result {
		Err(Db(e)) => Sql.unique_columns(schema, e)
		Ok(_) => Err(NotUnique)
	}
	in_app = keyed(conn.run!(Sql.insert(app_items, { id: 9, name: "pen" }).ready()))
	in_dbo = keyed(conn.run!(items_new.insert({ name: "pen" }).ready()))
	# A table of an unrelated schema is not reported; a drift in `ms_app` is.
	other = [
		exec!(conn, "IF SCHEMA_ID(N'ms_other') IS NULL EXEC(N'CREATE SCHEMA [ms_other]')"),
		exec!(conn, "CREATE TABLE [ms_other].[z] ([a] INT NULL)"),
	]
	unrelated = conn.verify!(schema).map_ok(|ds| ds.map(Sql.drift_text)).map_err(Str.inspect)
	drifted = exec!(conn, "ALTER TABLE [ms_app].[items] ADD [extra] INT NULL")
	drift = drifts!(conn, schema)
	undone = exec!(conn, "ALTER TABLE [ms_app].[items] DROP COLUMN [extra]")
	# A plan that moves `ms_app.mv` to the new schema `ms_aud`: `CREATE
	# SCHEMA` through `EXEC`, then `ALTER SCHEMA .. TRANSFER`; the row stays.
	kept = exec!(conn, "INSERT INTO [ms_app].[mv] ([id], [note]) VALUES (1, N'kept')")
	moved_schema = [app_items_def, items_def, orders_def, moved_to_def]
	move_plan = match Sql.plan(Sql.schema_text(schema), moved_schema) {
		Ok(p) => p.renaming_table("ms_app.mv", "ms_aud.mv")
		Err(e) => Err(e)
	}
	move_statements = move_plan.map_ok(|p| p.statements(KeepData).join()).map_err(Str.inspect)
	moved = match move_statements {
		Ok(list) => each!(list, |x| exec!(conn, x)).keep_if(|r| r.is_err())
		Err(e) => [Err(e)]
	}
	after_move = drifts!(conn, moved_schema)
	moved_rows = conn.run!(Sql.from(moved_to).ready()).map_err(Str.inspect)
	equal("schemas: Sql.create of two schemas", made, Ok({}))
		.concat(equal("schemas: the writes", written, List.repeat(Ok({}), 8)))
		.concat(equal("schemas: the rows of ms_app.items", app_rows, Ok([{ id: 1, name: "pen" }, { id: 2, name: "ink2" }])))
		.concat(equal("schemas: the rows of dbo items", dbo_rows, Ok([{ id: 1, name: "pen" }])))
		.concat(equal("schemas: a join across two schemas", conn.run!(joined).map_err(Str.inspect), Ok([{ name: "ink2", count: 5 }, { name: "pen", count: 3 }])))
		.concat(equal("schemas: verify! is clean", clean, Ok([])))
		.concat(equal("schemas: unique_columns of ms_app.items", in_app, Ok({ table: "ms_app.items", columns: ["name"] })))
		.concat(equal("schemas: unique_columns of dbo items", in_dbo, Ok({ table: "items", columns: ["name"] })))
		.concat(equal("schemas: a table of another schema", other, [Ok({}), Ok({})]))
		# The session's schema holds the tables of the other checks: those are reported, `ms_other.z` is not.
		.concat(equal("schemas: verify! reports the session's other tables, not a schema the definitions do not name", unrelated.map_ok(|ds| (ds.any(|d| d.contains("`ms_a`")), ds.any(|d| d.contains("ms_other")))), Ok((Bool.True, Bool.False))))
		.concat(equal("schemas: a column added by hand", drifted, Ok({})))
		.concat(equal("schemas: verify! reports the drift in ms_app", drift.map_ok(|ds| (ds.len(), ds.any(|d| d.contains("ms_app.items") and d.contains("extra")))), Ok((1, Bool.True))))
		.concat(equal("schemas: the column dropped again", undone, Ok({})))
		.concat(equal("schemas: a row of ms_app.mv", kept, Ok({})))
		.concat(equal("schemas: the move's statements", move_statements.map_ok(|l| l.keep_if(|x| x.contains("CREATE SCHEMA") or x.contains("TRANSFER"))), Ok(["IF SCHEMA_ID(N'ms_aud') IS NULL EXEC(N'CREATE SCHEMA [ms_aud]')", "ALTER SCHEMA [ms_aud] TRANSFER [ms_app].[mv]"])))
		.concat(equal("schemas: the move runs", moved, []))
		.concat(equal("schemas: verify! after the move", after_move, Ok([])))
		.concat(equal("schemas: the moved table keeps its row", moved_rows, Ok([{ id: 1, note: "kept" }])))
}

# ------------------------------------------------------------ exact decimals

Entry : { id : I64, amount : Sql.Numeric }

entries : Sql.Table(Ms, Entry)
entries = Sql.table("ms_entries")

entries_def : Sql.Defined(Ms)
entries_def = entries.define().identity(|e| e.id).numeric(|e| e.amount, 30, 2).done()

num : Str -> Sql.Numeric
num = |text| Sql.Numeric.from_str(text) ?? crash "a numeric: ${text}"

at_least : Sql.Numeric -> Sql.Prepared(Ms, List(I64))
at_least = |k| Sql.from(entries).filter(|e| e.amount >= k).order_by(|e| e.id, Asc).select(|e| e.id).ready()

negated : Sql.Prepared(Ms, List({ id : I64, v : Sql.Numeric }))
negated = Sql.from(entries).order_by(|e| e.id, Asc).select(|e| { id: e.id, v: -e.amount }).ready()

decimals! : Sql.Conn(Ms) => List(Str)
decimals! = |conn| {
	made = conn.run!(Sql.create([entries_def])).map_err(Str.inspect)
	written = each!(["12.34", "-0.50", "1", "99999999999999999999.99"], |x| conn.run!(entries_new.insert({ amount: num(x) }).ready()).map_ok(|_| {}).map_err(Str.inspect))
	read = conn.run!(Sql.from(entries).order_by(|e| e.id, Asc).ready()).map_ok(|es| es.map(|e| e.amount.to_str())).map_err(Str.inspect)
	minus = conn.run!(negated).map_ok(|es| es.map(|e| e.v.to_str())).map_err(Str.inspect)
	in_roc = read.map_ok(|xs| xs.map(|x| num(x).negate().to_str()))
	# 19 places do not fit `DECIMAL(38, 18)`: a bind error, never rounded (03 R407).
	too_fine = match conn.run!(at_least(num("0.0000000000000000001"))) {
		Err(Db(Bind({ message, .. }))) => if (message.contains("DECIMAL(38, 18)")) "bind" else message
		other => Str.inspect(other)
	}
	equal("decimals: Sql.create with DECIMAL(30, 2)", made, Ok({}))
		.concat(equal("decimals: the rows", written, List.repeat(Ok({}), 4)))
		.concat(equal("decimals: each amount reads back with the column's scale", read, Ok(["12.34", "-0.50", "1.00", "99999999999999999999.99"])))
		.concat(equal("decimals: a captured value in a comparison", conn.run!(at_least(num("1.000"))).map_err(Str.inspect), Ok([1, 3, 4])))
		.concat(equal("decimals: unary minus in the database equals Roc's", minus, in_roc))
		.concat(equal("decimals: a captured value of 19 places is a bind error", too_fine, "bind"))
		.concat(equal("decimals: verify! is clean", drifts!(conn, [entries_def]), Ok([])))
}

# ------------------------------------------------------------ Def.varchar

VarcharLabel : { id : I64, code : Str, note ?: Str }

varchar_labels : Sql.Table(Ms, VarcharLabel)
varchar_labels = Sql.table("varchar_labels")

varchar_labels_def : Sql.Defined(Ms)
varchar_labels_def = varchar_labels.define().identity(|l| l.id).varchar(|l| l.code, 12).varchar(|l| l.?note, 5).unique(|l| l.code).done()

## `Def.varchar` on the live engine: a text of the column's length is kept, one
## character more is refused, and `verify!` reads the lengths back equal to the
## definition.
varchars! : Sql.Conn(Ms) => List(Str)
varchars! = |conn| {
	made = conn.run!(Sql.create([varchar_labels_def])).map_ok(|_| {}).map_err(Str.inspect)
	fits = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES (N'abcdefghijkl', N'abcde')").map_err(Str.inspect)
	too_long = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES (N'abcdefghijklm', NULL)")
	too_long_note = exec!(conn, "INSERT INTO varchar_labels (code, note) VALUES (N'a', N'abcdef')")
	drift = conn.verify!([varchar_labels_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	equal("varchar: Sql.create", made, Ok({}))
		.concat(equal("varchar: a text of the length is kept", fits, Ok({})))
		.concat(equal("varchar: a code one character too long is refused", too_long.is_err(), Bool.True))
		.concat(equal("varchar: a note one character too long is refused", too_long_note.is_err(), Bool.True))
		.concat(equal("varchar: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------------------ scripts

## The keys of `ms_s`, in order.
keys! : Sql.Conn(Ms) => Try(List(List(Str)), Str)
keys! = |conn| texts!(conn, "SELECT k FROM ms_s ORDER BY k")

scripts! : Sql.Conn(Ms) => List(Str)
scripts! = |conn| {
	made = exec!(conn, "CREATE TABLE ms_s (k INT NOT NULL CONSTRAINT ms_s_pkey PRIMARY KEY)")
	# Without XACT_ABORT a failed statement ends only itself: the statements
	# before and after it stay, and the script's answer is the error.
	loose : Sql.Prepared(Ms, {})
	loose = Sql.Unchecked.script("INSERT INTO ms_s (k) VALUES (1); INSERT INTO ms_s (k) VALUES (1); INSERT INTO ms_s (k) VALUES (2)")
	loose_ran = error_line(Ok({}), conn.run!(loose))
	loose_rows = keys!(conn)
	# With `SET XACT_ABORT ON` first, the batch stops at the first error.
	strict : Sql.Prepared(Ms, {})
	strict = Sql.Unchecked.script("SET XACT_ABORT ON; INSERT INTO ms_s (k) VALUES (3); INSERT INTO ms_s (k) VALUES (3); INSERT INTO ms_s (k) VALUES (4)")
	strict_ran = error_line(Ok({}), conn.run!(strict))
	strict_rows = keys!(conn)
	# Inside a transaction, XACT_ABORT rolls the whole transaction back.
	in_tx : Sql.Prepared(Ms, {})
	in_tx = Sql.Unchecked.script("SET XACT_ABORT ON; INSERT INTO ms_s (k) VALUES (5); INSERT INTO ms_s (k) VALUES (5)")
	tx_ran = conn.transaction!({}, |tx| tx.run!(in_tx))
	tx_rows = keys!(conn)
	# A script that runs inside a transaction commits with it.
	good : Sql.Prepared(Ms, {})
	good = Sql.Unchecked.script("INSERT INTO ms_s (k) VALUES (6); INSERT INTO ms_s (k) VALUES (7)")
	good_ran = conn.transaction!({}, |tx| tx.run!(good)).map_err(Str.inspect)
	good_rows = keys!(conn)
	equal("scripts: the table", made, Ok({}))
		.concat(equal("scripts: a failed statement without XACT_ABORT is the answer", loose_ran, "Unique ms_s_pkey | dbo.ms_s |  | ms_s_pkey | The duplicate key value is (1). | line 1"))
		.concat(equal("scripts: without XACT_ABORT the statements around it stay", loose_rows, Ok([["1"], ["2"]])))
		.concat(equal("scripts: with XACT_ABORT the answer is the error", strict_ran.starts_with("Unique ms_s_pkey"), Bool.True))
		.concat(equal("scripts: with XACT_ABORT the batch stops at the error", strict_rows, Ok([["1"], ["2"], ["3"]])))
		.concat(equal("scripts: with XACT_ABORT in transaction! the transaction fails", tx_ran.is_err(), Bool.True))
		.concat(equal("scripts: with XACT_ABORT in transaction! nothing stays", tx_rows, Ok([["1"], ["2"], ["3"]])))
		.concat(equal("scripts: a script inside transaction! commits", good_ran, Ok({})))
		.concat(equal("scripts: its rows are there", good_rows, Ok([["1"], ["2"], ["3"], ["6"], ["7"]])))
}

# ------------------------------------------------------------ the reply check

reply_check! : Sql.Conn(Ms) => List(Str)
reply_check! = |conn| {
	# `dl` of the common checks: `a` BIGINT, `b` NVARCHAR(20). The relay gives
	# the reply's columns (sys.dm_exec_describe_first_result_set), so an empty
	# reply is checked too.
	empty : Sql.Prepared(Ms, List({ b : I64 }))
	empty = Sql.Unchecked.query("SELECT b FROM dl WHERE a < 0")
	got = match conn.run!(empty) {
		Err(Db(Decode({ column, found, .. }))) => "${column}: ${found}"
		other => Str.inspect(other)
	}
	equal("reply check: an empty reply whose integer field is a text column", got, "b: a column of type nvarchar(20)")
}

items_new = items.without(|{ id: _, ..r }| r)

orders_new = orders.without(|{ id: _, ..r }| r)

entries_new = entries.without(|{ id: _, ..r }| r)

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

gen_devices : Sql.Table(Ms, GenDevice)
gen_devices = Sql.table("gen_devices")

gen_badges : Sql.Table(Ms, GenBadge)
gen_badges = Sql.table("gen_badges")

gen_tokens : Sql.Table(Ms, GenToken)
gen_tokens = Sql.table("gen_tokens")

gen_schema : List(Sql.Defined(Ms))
gen_schema = [
	gen_devices.define().identity(|d| d.id).done(),
	gen_badges.define().identity(|b| b.id).done(),
	gen_tokens.define().identity_never_reused(|t| t.id).default_uuid(|t| t.secret).done(),
]

add_gen_device : Str -> Sql.Prepared(Ms, Sql.GeneratedOf(GenDevice, Sql.Uuid))
add_gen_device = |l| Sql.insert_new(gen_devices, { label: l }).returning_key().ready()

gen_device_keys : Sql.Prepared(Ms, List(Sql.GeneratedOf(GenDevice, Sql.Uuid)))
gen_device_keys = Sql.from(gen_devices).select(|d| { id: d.id, label: d.label }).order_by(|r| r.label, Asc).ready().map(|rows| rows.map(|r| r.id))

add_gen_badge : Str -> Sql.Prepared(Ms, Sql.GeneratedOf(GenBadge, I32))
add_gen_badge = |name| Sql.insert_new(gen_badges, { name: name }).returning_key().ready()

## An insert that leaves out the key and the secret: the database makes both.
gen_tokens_new = gen_tokens.without(|{ id: _, secret: _, ..r }| r)

add_gen_token : I64 -> Sql.Prepared(Ms, Sql.Written)
add_gen_token = |n| gen_tokens_new.insert({ n: n }).ready()

gen_token_rows : Sql.Prepared(Ms, List((I64, Sql.Uuid)))
gen_token_rows = Sql.from(gen_tokens).select(|t| { id: t.id, secret: t.secret }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id.value(), r.secret)))

## The keys and values that SQL Server makes (27 R538, R539): a UUID key and an `I32` key read
## back with `returning_key`, a new UUID in a column, the key of a deleted last
## row not given again (`identity_never_reused`), and `verify!` clean on the
## tables that `Sql.create` made.
generated! : Sql.Conn(Ms) => List(Str)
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
	equal("generated: Sql.create", made, Ok({}))
		.concat(equal("generated: returning_key gives the UUID keys of the rows", returned, stored))
		.concat(equal("generated: the I32 keys of two inserts", badge_keys, (Ok(1), Ok(2))))
		.concat(equal("generated: the key of a deleted last row is not given again", token_ids, Ok([1, 3])))
		.concat(equal("generated: two new UUIDs in a column", secrets_differ, Ok(Bool.True)))
		.concat(equal("generated: verify! is clean", drift, Ok([])))
}

# ------------------------------------------------------------ keys that change type (27 F-27.W6.8)

# A primary key, a unique key and a foreign key column go from `I64` to `I32`.
# SQL Server refuses to alter a column that a key reads (error 5074): the plan drops
# the keys first and makes them again after.
KeyOwner0 : { id : I64, code : I64 }

KeyOwner1 : { id : I32, code : I32 }

KeyItem0 : { id : I64, owner : I64 }

KeyItem1 : { id : I64, owner : I32 }

key_owners0 : Sql.Table(Ms, KeyOwner0)
key_owners0 = Sql.table("ms_key_owners")

key_owners1 : Sql.Table(Ms, KeyOwner1)
key_owners1 = Sql.table("ms_key_owners")

key_items0 : Sql.Table(Ms, KeyItem0)
key_items0 = Sql.table("ms_key_items")

key_items1 : Sql.Table(Ms, KeyItem1)
key_items1 = Sql.table("ms_key_items")

key_types0 : List(Sql.Defined(Ms))
key_types0 = [
	key_owners0.define().primary_key(|o| o.id).unique(|o| o.code).done(),
	key_items0.define().identity(|i| i.id).references(|i| i.owner, key_owners0, |o| o.id, Cascade).done(),
]

key_types1 : List(Sql.Defined(Ms))
key_types1 = [
	key_owners1.define().primary_key(|o| o.id).unique(|o| o.code).done(),
	key_items1.define().identity(|i| i.id).references(|i| i.owner, key_owners1, |o| o.id, Cascade).done(),
]

key_item_rows : Sql.Prepared(Ms, List((I64, I32)))
key_item_rows = Sql.from(key_items1).join(key_owners1, |i, o| i.owner == o.id).order_by(|(i, _)| i.id, Asc).select(|(i, o)| (i.id, o.code)).ready()

## The plan from `I64` keys to `I32` keys runs on rows, then `verify!` finds the
## `I32` schema, and the foreign key still holds.
retyped_keys! : Sql.Conn(Ms) => List(Str)
retyped_keys! = |conn| {
	for text in ["DROP TABLE IF EXISTS ms_key_items", "DROP TABLE IF EXISTS ms_key_owners"] {
		_ = exec!(conn, text)
	}
	made = conn.run!(Sql.create(key_types0)).map_ok(|_| {}).map_err(Str.inspect)
	rows = [
		exec!(conn, "INSERT INTO ms_key_owners (id, code) VALUES (1, 11), (2, 22)"),
		exec!(conn, "INSERT INTO ms_key_items (owner) VALUES (1), (2), (2)"),
	]
	statements : Try(List(Str), Str)
	statements = match Sql.plan(Sql.schema_text(key_types0), key_types1) {
		Ok(p) => Ok(p.statements(KeepData).join())
		Err(e) => Err(Str.inspect(e))
	}
	ran = match statements {
		Ok(list) => each!(list, |x| exec!(conn, x)).keep_if(|r| r.is_err())
		Err(e) => [Err(e)]
	}
	drift = drifts!(conn, key_types1)
	read_back = conn.run!(key_item_rows).map_err(Str.inspect)
	refused = conn.run!(Sql.Unchecked.execute(Sql.Unchecked.pieces([Text("INSERT INTO ms_key_items (owner) VALUES (3)")]))).map_ok(|_| {}).map_err(|_| Refused)
	equal("retyped keys: Sql.create of the I64 keys", made, Ok({}))
		.concat(equal("retyped keys: rows", rows, [Ok({}), Ok({})]))
		.concat(equal("retyped keys: the plan has statements that drop and make the keys", statements.map_ok(|l| l.any(|x| x.contains("DROP CONSTRAINT") or x.contains("DROP FOREIGN KEY"))), Ok(Bool.True)))
		.concat(equal("retyped keys: the plan runs on the engine", ran, []))
		.concat(equal("retyped keys: verify! finds the I32 keys", drift, Ok([])))
		.concat(equal("retyped keys: the rows and the foreign key are kept", read_back, Ok([(1, 11), (2, 22), (3, 22)])))
		.concat(equal("retyped keys: the foreign key still refuses an owner that is not there", refused, Err(Refused)))
}

# ------------------------------------------------------------ U128 (27 R544)

Wide : SecondMs.U128Db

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

u128_spares : Sql.Prepared(Wide, List(Try(U128, [Null])))
u128_spares = Sql.from(u128_coins).order_by(|c| c.id, Asc).select(|c| c.spare).ready()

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
	# A NULL in the nullable `spare`: the relay types the NULL parameter from the column
	# (`sp_describe_undeclared_parameters`), as an NVARCHAR(1) is refused by a BINARY column (257).
	made = conn.run!(Sql.create([u128_coins_def])).map_ok(|_| {}).map_err(Str.inspect)
	wrote = [
		conn.run!(u128_add(340282366920938463463374607431768211455, Ok(9))),
		conn.run!(u128_add(0, Ok(9))),
		conn.run!(u128_add(18446744073709551616, Ok(5))),
		conn.run!(u128_add(1, Err(Null))),
	]
		.map(|w| w.map_ok(|_| {}).map_err(Str.inspect))
	drift = conn.verify!([u128_coins_def]).map_ok(|ds| ds.map(Sql.drift_text).keep_if(|d| !d.ends_with("is not in the schema"))).map_err(Str.inspect)
	equal("u128: Sql.create", made, Ok({}))
		.concat(equal("u128: four rows written", wrote, List.repeat(Ok({}), 4)))
		.concat(equal("u128: 0, 1, 2^64 and 2^128 - 1 read back in numeric order", conn.run!(u128_amounts).map_err(Str.inspect), Ok([0, 1, 18446744073709551616, 340282366920938463463374607431768211455])))
		.concat(equal("u128: >= a captured 2^64", conn.run!(u128_at_least(18446744073709551616)).map_err(Str.inspect), Ok([3, 1])))
		.concat(equal("u128: <= a captured 1", conn.run!(u128_at_most(1)).map_err(Str.inspect), Ok([2, 4])))
		.concat(equal("u128: < a captured 2^128 - 1", conn.run!(u128_below(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([2, 4, 3])))
		.concat(equal("u128: == a captured 2^128 - 1", conn.run!(u128_exactly(340282366920938463463374607431768211455)).map_err(Str.inspect), Ok([1])))
		.concat(equal("u128: > a number in the lambda", conn.run!(u128_over_one).map_err(Str.inspect), Ok([3, 1])))
		.concat(equal("u128: a nullable column compared with a captured value", conn.run!(u128_with_spare(5)).map_err(Str.inspect), Ok([3])))
		.concat(equal("u128: a NULL in the nullable column is written and read back", conn.run!(u128_spares).map_err(Str.inspect), Ok([Ok(9), Ok(9), Ok(5), Err(Null)])))
		.concat(equal("u128: verify! is clean", drift, Ok([])))
}
