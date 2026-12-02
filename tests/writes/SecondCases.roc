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
import sql.Mssql

SecondCases :: [].{

	## One statement for one target: `{ steps: p.to_sql(), params: p.params() }`.
	R : { steps : Try(List(Sql.Step), Sql.Error), params : Try(List(List(Dialect.Param)), Sql.Error) }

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

	duckdb : List(SecondCases.Case)
	duckdb = []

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
