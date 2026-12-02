import sql.Sql
import sql.Mssql

## The DDL cases of the dialects pass of Phase 15, one list per engine, so
## that the package of each engine adds its cases to its own list (03 R423).
## A case here is one line of tests/schema.py as it is, for one target: the
## statements that make its tables (`setup`, for example the lines of
## `Sql.schema_text` or the statements of `Sql.create`), the statements it
## runs (`steps`, each one statement's text), and either the rows of the last
## one as JSON objects (`want`, with `refused` "") or the reason the engine
## must refuse the last one (`refused`: `not_null`, `unique`, `fk`, `check`,
## `range`, `type`, `json`, `long`). tests/schema/main.roc prints them after
## the others, so a list that stays empty leaves tests/expected/schema.jsonl
## as it was.
SecondCases :: [].{

	## One case on one target (`sqlite`, `duckdb`, `mysql`, `mssql`).
	Case : { name : Str, target : Str, setup : List(Str), steps : List(Str), refused : Str, want : List(Str) }

	## Every case of the four lists.
	cases : List(SecondCases.Case)
	cases = SecondCases.sqlite.concat(SecondCases.duckdb).concat(SecondCases.mysql).concat(SecondCases.mssql)

	sqlite : List(SecondCases.Case)
	sqlite = []

	duckdb : List(SecondCases.Case)
	duckdb = []

	mysql : List(SecondCases.Case)
	mysql = []

	## SQL Server: tables of two schemas and of `dbo` (`Sql.create`, then a
	## plan from nothing: `CREATE SCHEMA` through `EXEC`), each write, a join
	## across the schemas (03 R402, R405); `DECIMAL(30, 2)` and `Dec`'s
	## `DECIMAL(38, 18)` round trip, and a value too large for
	## `DECIMAL(30, 2)` is refused (03 R406).
	mssql : List(SecondCases.Case)
	mssql = [
		{ name: "schemas_create_mssql", target: "mssql", setup: ms_steps(Sql.create(ms_schema).to_sql()), steps: ms_writes.concat(ms_steps(ms_joined.to_sql())), refused: "", want: ms_joined_rows },
		{ name: "schemas_plan_mssql", target: "mssql", setup: ms_planned, steps: ms_writes.concat(ms_steps(ms_joined.to_sql())), refused: "", want: ms_joined_rows },
		{ name: "schemas_fk_other_schema_mssql", target: "mssql", setup: ms_steps(Sql.create(ms_schema).to_sql()), steps: ["INSERT INTO [ms_lab].[tags] ([id], [label]) VALUES (7, N'red')", "INSERT INTO [orders] ([item], [tag], [count]) VALUES (9, 7, 1)"], refused: "fk", want: [] },
		{ name: "decimal_round_trip_mssql", target: "mssql", setup: ms_steps(Sql.create([ms_prices_def]).to_sql()), steps: ["INSERT INTO [prices] ([amount], [rate]) VALUES (12.345, 1.5), (-0.5, 123456789012345678.123456789012345678)", "SELECT N'x' + CAST([amount] AS NVARCHAR(50)) AS [amount], [id], N'x' + CAST([rate] AS NVARCHAR(50)) AS [rate] FROM [prices]"], refused: "", want: ["{\"amount\":\"x12.35\",\"id\":1,\"rate\":\"x1.500000000000000000\"}", "{\"amount\":\"x-0.50\",\"id\":2,\"rate\":\"x123456789012345678.123456789012345678\"}"] },
		{ name: "decimal_too_large_mssql", target: "mssql", setup: ms_steps(Sql.create([ms_prices_def]).to_sql()), steps: ["INSERT INTO [prices] ([amount], [rate]) VALUES (12345678901234567890123456789.00, 0)"], refused: "range", want: [] },
	]
}

# ------------------------------------------------------------ SQL Server

Ms : Mssql.Db({})

## The SQL of the steps of a statement, or the render error as a step that
## the runner reports.
ms_steps : Try(List(Sql.Step), Sql.Error) -> List(Str)
ms_steps = |steps| match steps {
	Ok(list) => list.map(|x| x.sql)
	Err(e) => ["RENDER ERROR ${Str.inspect(e)}"]
}

Item : { id : I64, name : Str }

ms_app_items : Sql.Table(Ms, Item, Item)
ms_app_items = Sql.table_in("ms_app", "items")

ms_app_items_def : Sql.Defined(Ms)
ms_app_items_def = ms_app_items.define().primary_key(|i| i.id).unique(|i| i.name).done()

Tag : { id : I64, label : Str }

ms_tags : Sql.Table(Ms, Tag, Tag)
ms_tags = Sql.table_in("ms_lab", "tags")

ms_tags_def : Sql.Defined(Ms)
ms_tags_def = ms_tags.define().primary_key(|t| t.id).done()

Order : { id : I64, item : I64, tag : I64, count : I64 }

ms_orders : Sql.Table(Ms, Order, { item : I64, tag : I64, count : I64 })
ms_orders = Sql.table("orders")

ms_orders_def : Sql.Defined(Ms)
ms_orders_def = ms_orders.define().identity(|o| o.id).references(|o| o.item, ms_app_items, |i| i.id, NoAction).references(|o| o.tag, ms_tags, |t| t.id, NoAction).done()

ms_schema : List(Sql.Defined(Ms))
ms_schema = [ms_app_items_def, ms_tags_def, ms_orders_def]

## The plan from an empty database: `CREATE SCHEMA` of each schema first.
ms_planned : List(Str)
ms_planned = match Sql.plan("", ms_schema) {
	Ok(p) => p.statements(KeepData).join()
	Err(e) => ["RENDER ERROR ${Str.inspect(e)}"]
}

## An insert, an update and a delete in each schema.
ms_writes : List(Str)
ms_writes = [
	"INSERT INTO [ms_app].[items] ([id], [name]) VALUES (1, N'pen'), (2, N'ink'), (3, N'cap')",
	"INSERT INTO [ms_lab].[tags] ([id], [label]) VALUES (7, N'red'), (8, N'old')",
	"UPDATE [ms_app].[items] SET [name] = N'ink2' WHERE [id] = 2",
	"DELETE FROM [ms_app].[items] WHERE [id] = 3",
	"UPDATE [ms_lab].[tags] SET [label] = N'blue' WHERE [id] = 7",
	"DELETE FROM [ms_lab].[tags] WHERE [id] = 8",
	"INSERT INTO [orders] ([item], [tag], [count]) VALUES (1, 7, 3), (2, 7, 5)",
]

ms_joined : Sql.Prepared(Ms, List({ name : Str, label : Str, count : I64 }))
ms_joined = Sql.from(ms_orders).join(ms_app_items, |o, i| o.item == i.id).join(ms_tags, |(o, _), t| o.tag == t.id).select(|((o, i), t)| { name: i.name, label: t.label, count: o.count }).ready()

ms_joined_rows : List(Str)
ms_joined_rows = ["{\"count\":3,\"label\":\"blue\",\"name\":\"pen\"}", "{\"count\":5,\"label\":\"blue\",\"name\":\"ink2\"}"]

Price : { id : I64, amount : Sql.Numeric, rate : Dec }

ms_prices : Sql.Table(Ms, Price, { amount : Sql.Numeric, rate : Dec })
ms_prices = Sql.table("prices")

ms_prices_def : Sql.Defined(Ms)
ms_prices_def = ms_prices.define().identity(|p| p.id).numeric(|p| p.amount, 30, 2).done()
