## The write cases of the dialects pass of Phase 15, one list per engine, so
## that the package of each engine adds its cases to its own list (03 R423).
## A case here is one line of tests/writes.py as it is, for one target: the
## statements that make its tables (`setup`) and its seed rows (`seed`), its
## writes with the values `run!` binds, the rows the last write returns
## (`returning`, `Err(None)` for none; `ordered` when their order is the
## input order), the read of the table afterwards (`check`) and its rows as
## JSON objects (`want`); `fails` when the last write must fail and keep
## nothing. tests/writes/main.roc prints them after the others, so a list
## that stays empty leaves tests/expected/writes.jsonl as it was.
import sql.Dialect
import sql.Sql
import sql.Duckdb
import sql.Mssql

SecondCases :: [].{

	## One statement for one target: `{ steps: p.to_sql(), params: p.params() }`.
	R : { steps : Try(List(Sql.Step), [Db(Sql.Error)]), params : Try(List(List(Dialect.Param)), [Db(Sql.Error)]) }

	## One case on one target (`sqlite`, `duckdb`, `mysql`, `mssql`).
	Case : {
		name : Str,
		shape : Str,
		target : Str,
		setup : List(Str),
		seed : List(Str),
		writes : List(SecondCases.R),
		returning : Try(List(Str), [None]),
		ordered : Bool,
		check : SecondCases.R,
		want : List(Str),
		fails : Bool,
	}

	## Every case of the four lists.
	cases : List(SecondCases.Case)
	cases = SecondCases.sqlite.concat(SecondCases.duckdb).concat(SecondCases.mysql).concat(SecondCases.mssql)

	sqlite : List(SecondCases.Case)
	sqlite = []

	## List columns on DuckDB (03 R420): `T[]`, written from captured lists
	## (an insert and an update), each slot cast from JSON; read back as the
	## driver's JSON array text.
	duckdb : List(SecondCases.Case)
	duckdb = [
		list_case("duckdb_list_insert", [duck(q_lists(list_rows))], list_rows.map(list_json)),
		list_case("duckdb_list_update", [duck(q_lists(list_rows)), duck(q_list_patch(2, ["new", "a\"b, c", "x\ny"], Ok([7])))], list_rows.map(|r| if (r.id == 2) { ..r, ss: ["new", "a\"b, c", "x\ny"], maybe: Ok([7]) } else r).map(list_json)),
	]

	mysql : List(SecondCases.Case)
	mysql = []

	## SQL Server: the writes of the builder on a table of `Sql.table_in`
	## (`[ms_w].[items]`, 03 R402): an update, a delete and an insert with
	## `returning` (`OUTPUT INSERTED..`).
	mssql : List(SecondCases.Case)
	mssql = [
		{
			name: "schema_writes_mssql",
			shape: "table_in",
			target: "mssql",
			setup: ms_create_steps,
			seed: ["INSERT INTO [ms_w].[items] ([id], [name]) VALUES (1, N'a'), (2, N'b')"],
			writes: [ms_r(ms_rename(1, "c")), ms_r(ms_drop(2)), ms_r(ms_add({ id: 3, name: "d" }))],
			returning: Ok(["{\"id\":3,\"name\":\"d\"}"]),
			ordered: Bool.False,
			check: ms_r(ms_all),
			want: ["{\"id\":1,\"name\":\"c\"}", "{\"id\":3,\"name\":\"d\"}"],
			fails: Bool.False,
		},
	]
}

# ---------------------------------------------------------------------------
# DuckDB (package M).

Duck : Duckdb.Db({})

## A row of list columns (03 R420): integers, texts with `,`, `"` and a
## newline, booleans, floats, dates, and a nullable list.
Lists : { id : I64, ns : List(I64), ss : List(Str), bs : List(Bool), fs : List(F64), ds : List(Sql.Date), maybe : Try(List(I64), [Null]) }

lists : {} -> Sql.Table(Duck, Lists, Lists)
lists = |{}| Sql.table("lists")

list_schema : List(Sql.Defined(Duck))
list_schema = [lists({}).define().primary_key(|l| l.id).done()]

list_create : Sql.Prepared(Duck, {})
list_create = Sql.create(list_schema)

day : Str -> Sql.Date
day = |text| Sql.Date.from_str(text) ?? crash "a date"

list_rows : List(Lists)
list_rows = [
	{ id: 1, ns: [1, -2, 9007199254740993], ss: ["a", "c,d", "e\"f", "é", "[x]"], bs: [Bool.True, Bool.False], fs: [1.5, -2.25], ds: [day("2024-02-29"), day("1969-12-31")], maybe: Ok([3]) },
	{ id: 2, ns: [], ss: [""], bs: [], fs: [0.5], ds: [], maybe: Err(Null) },
]

q_lists : List(Lists) -> Sql.Prepared(Duck, Sql.Written)
q_lists = |rows| Sql.insert_many(lists({}), rows).ready()

q_list_patch : I64, List(Str), Try(List(I64), [Null]) -> Sql.Prepared(Duck, Sql.Written)
q_list_patch = |id, ss, maybe| Sql.update(lists({}), |l| l.id == id, |l| { ..l, ss, maybe }).ready()

q_list_check : {} -> Sql.Prepared(Duck, List(Lists))
q_list_check = |{}| Sql.from(lists({})).select(|l| l).ready()

duck : Sql.Prepared(Duck, out) -> SecondCases.R
duck = |p| { steps: p.to_sql(), params: p.params() }

## A row as the check reads it: each list column the JSON text of its
## array, as the driver gives it (03 R300), compared as JSON.
list_json : Lists -> Str
list_json = |r| {
	text = |v| Encoding.Json.to_str_try(v) ?? "ENCODE-ERROR"
	maybe = match r.maybe {
		Ok(ns) => text(text(ns))
		Err(Null) => "null"
	}
	"{\"bs\":${text(text(r.bs))},\"ds\":${text(text(r.ds.map(|d| d.to_str())))},\"fs\":${text(text(r.fs))},\"id\":${r.id.to_str()},\"maybe\":${maybe},\"ns\":${text(text(r.ns))},\"ss\":${text(text(r.ss))}}"
}

list_case : Str, List(SecondCases.R), List(Str) -> SecondCases.Case
list_case = |name, writes, want| {
	name,
	shape: "lists",
	target: "duckdb",
	setup: (list_create.to_sql() ?? []).map(|s| s.sql),
	seed: [],
	writes,
	returning: Err(None),
	ordered: Bool.False,
	check: duck(q_list_check({})),
	want,
	fails: Bool.False,
}

# ------------------------------------------------------------ SQL Server

Ms : Mssql.Db({})

MsItem : { id : I64, name : Str }

ms_items : Sql.Table(Ms, MsItem, MsItem)
ms_items = Sql.table_in("ms_w", "items")

ms_items_def : Sql.Defined(Ms)
ms_items_def = ms_items.define().primary_key(|i| i.id).done()

ms_create_steps : List(Str)
ms_create_steps = (Sql.create([ms_items_def]).to_sql() ?? []).map(|x| x.sql)

ms_r : Sql.Prepared(Ms, out) -> SecondCases.R
ms_r = |p| { steps: p.to_sql(), params: p.params() }

ms_rename = |id, name| Sql.update(ms_items, |i| i.id == id, |i| { ..i, name }).ready()

ms_drop = |id| Sql.delete(ms_items, |i| i.id == id).ready()

ms_add = |row| Sql.insert(ms_items, row).returning(|i| { id: i.id, name: i.name }).ready()

ms_all : Sql.Prepared(Ms, List(MsItem))
ms_all = Sql.from(ms_items).ready()
