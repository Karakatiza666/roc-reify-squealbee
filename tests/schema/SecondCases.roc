import sql.Sql
import sql.Mssql
import sql.Duckdb
import sql.Mysql
import sql.Postgres
import sql.Sqlite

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
	cases = SecondCases.sqlite.concat(SecondCases.duckdb).concat(SecondCases.mysql).concat(SecondCases.mssql).concat(varchar_cases)

	sqlite : List(SecondCases.Case)
	sqlite = []

	## DuckDB (package M): tables of two schemas, `DECIMAL(30, 2)`, a native
	## enum's label (03 R402, R406, R416).
	duckdb : List(SecondCases.Case)
	duckdb = duck_cases

	## MySQL (03 R402 to R417): `DECIMAL(65, 30)` and `DECIMAL(30, 2)` round
	## trip, and a value of too many integer digits is refused; two
	## databases (`Sql.table_in`), made by `Sql.create`, written and joined;
	## an inline `ENUM` column, and a label it does not have. The second
	## database is dropped at the start of its case (the server is shared).
	mysql : List(SecondCases.Case)
	mysql = [
		{ name: "mysql_decimal_round_trip", target: "mysql", setup: my_create([my_prices_def]), steps: ["INSERT INTO `my_prices` (`v`, `w`) VALUES (12345678901234567890123456789012345.123456789012345678901234567890, 1.50), (-0.000000000000000000000000000001, -2.25)", "SELECT `v`, `w` FROM `my_prices` ORDER BY `id`"], refused: "", want: ["{\"v\":\"12345678901234567890123456789012345.123456789012345678901234567890\",\"w\":\"1.50\"}", "{\"v\":\"-0.000000000000000000000000000001\",\"w\":\"-2.25\"}"] },
		{ name: "mysql_decimal_too_many_digits", target: "mysql", setup: my_create([my_prices_def]), steps: ["INSERT INTO `my_prices` (`v`, `w`) VALUES (123456789012345678901234567890123456, 0)"], refused: "range", want: [] },
		{ name: "mysql_two_databases", target: "mysql", setup: ["DROP DATABASE IF EXISTS `reify_sch_second`"].concat(my_create(my_two_defs)), steps: ["INSERT INTO `reify_sch_second`.`my_accts` (`email`) VALUES ('o@x')", "INSERT INTO `my_items` (`acct`) VALUES (1)", "SELECT `a`.`email` AS `email`, `i`.`id` AS `item` FROM `my_items` AS `i` JOIN `reify_sch_second`.`my_accts` AS `a` ON `a`.`id` = `i`.`acct`"], refused: "", want: ["{\"email\":\"o@x\",\"item\":1}"] },
		{ name: "mysql_two_databases_fk", target: "mysql", setup: ["DROP DATABASE IF EXISTS `reify_sch_second`"].concat(my_create(my_two_defs)), steps: ["INSERT INTO `my_items` (`acct`) VALUES (9)"], refused: "fk", want: [] },
		{ name: "mysql_enum", target: "mysql", setup: my_create_moods([my_feelings_def]), steps: ["INSERT INTO `my_feelings` (`mood`) VALUES ('Calm'), ('Happy')", "SELECT `mood` FROM `my_feelings` WHERE `mood` = 'Calm'"], refused: "", want: ["{\"mood\":\"Calm\"}"] },
		{ name: "mysql_enum_bad_label", target: "mysql", setup: my_create_moods([my_feelings_def]), steps: ["INSERT INTO `my_feelings` (`mood`) VALUES ('calm')"], refused: "type", want: [] },
	]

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

# ------------------------------------------------------------------ MySQL

My : Mysql.Db({})

## The statements of `Sql.create`, or the reason as the one line.
my_create : List(Sql.Defined(My)) -> List(Str)
my_create = |defs| match Sql.create(defs).to_sql() {
	Ok(steps) => steps.map(|x| x.sql)
	Err(Db(e)) => ["ERROR ${Str.inspect(e)}"]
}

my_prices : Sql.Table(My, { id : I64, v : Sql.Numeric, w : Sql.Numeric })
my_prices = Sql.table("my_prices")

my_prices_def : Sql.Defined(My)
my_prices_def = my_prices.define().identity(|p| p.id).numeric(|p| p.v, 65, 30).numeric(|p| p.w, 30, 2).done()

my_accts : Sql.Table(My, { id : I64, email : Str })
my_accts = Sql.table_in("reify_sch_second", "my_accts")

my_items : Sql.Table(My, { id : I64, acct : I64 })
my_items = Sql.table("my_items")

## A table of a second database, and one of the session's that references it.
my_two_defs : List(Sql.Defined(My))
my_two_defs = [
	my_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
	my_items.define().identity(|i| i.id).references(|i| i.acct, my_accts, |a| a.id, Cascade).done(),
]

## The labels of an inline enum column.
SchemaMood :: [Calm, Happy].{
	to_str : SchemaMood -> Str
	to_str = |SchemaMood.(t)| match t {
		Calm => "Calm"
		Happy => "Happy"
	}

	is_eq : SchemaMood, SchemaMood -> Bool
	is_eq = |SchemaMood.(a), SchemaMood.(b)| a == b

	encoder_for : Sql.BindFormat -> (SchemaMood, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

	parser_for : _
}

schema_mood : Code.Proxy(SchemaMood)
schema_mood = Code.proxy()

my_moods_config : Sql.Config
my_moods_config = Mysql.config([Postgres.native_types([Mysql.enum_type(schema_mood, ["Calm", "Happy"], Code.prim(SchemaMood.is_eq))], [])])

MyMoods :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| my_moods_config
}

MyEnum : Sql.Db(MyMoods, Mysql.Caps({ native_types : {} }))

my_feelings : Sql.Table(MyEnum, { id : I64, mood : SchemaMood })
my_feelings = Sql.table("my_feelings")

my_feelings_def : Sql.Defined(MyEnum)
my_feelings_def = my_feelings.define().identity(|f| f.id).done()

my_create_moods : List(Sql.Defined(MyEnum)) -> List(Str)
my_create_moods = |defs| match Sql.create(defs).to_sql() {
	Ok(steps) => steps.map(|x| x.sql)
	Err(Db(e)) => ["ERROR ${Str.inspect(e)}"]
}

# ---------------------------------------------------------------------------
# DuckDB (package M).

Duck : Duckdb.Db({})

## Statements of a prepared DDL, as `setup` lines.
texts : Sql.Prepared(Sql.Db(d, c), {}) -> List(Str) where [d.Sql.Dialect]
texts = |p| (p.to_sql() ?? []).map(|s| s.sql)

Acct : { id : I64, email : Str }

Entry : { id : I64, code : Str, acct : I64 }

## Tables of two schemas (03 R402): `CREATE SCHEMA IF NOT EXISTS`, and the
## sequence of each identity in its table's schema.
duck_accts : Sql.Table(Duck, Acct)
duck_accts = Sql.table_in("app", "accts")

duck_entries : Sql.Table(Duck, Entry)
duck_entries = Sql.table_in("audit", "entries")

duck_schemas : List(Sql.Defined(Duck))
duck_schemas = [
	duck_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
	duck_entries.define().identity(|e| e.id).done(),
]

duck_schemas_create : Sql.Prepared(Duck, {})
duck_schemas_create = Sql.create(duck_schemas)

DuckPrice : { id : I64, p : Sql.Numeric }

## `Def.numeric(c, 30, 2)` (03 R406).
duck_price_table : Sql.Table(Duck, DuckPrice)
duck_price_table = Sql.table("prices")

duck_prices : List(Sql.Defined(Duck))
duck_prices = [duck_price_table.define().primary_key(|x| x.id).numeric(|x| x.p, 30, 2).done()]

duck_prices_create : Sql.Prepared(Duck, {})
duck_prices_create = Sql.create(duck_prices)

duck_cases : List(SecondCases.Case)
duck_cases = [
	{
		name: "duckdb_schemas_join",
		target: "duckdb",
		setup: texts(duck_schemas_create),
		steps: [
			"INSERT INTO \"app\".\"accts\" (\"email\") VALUES ('ann@x'), ('bob@x')",
			"INSERT INTO \"audit\".\"entries\" (\"code\", \"acct\") VALUES ('c1', 2)",
			"SELECT e.\"code\" AS code, a.\"email\" AS email, a.\"id\" AS id FROM \"app\".\"accts\" AS a JOIN \"audit\".\"entries\" AS e ON e.\"acct\" = a.\"id\"",
		],
		refused: "",
		want: ["{\"code\":\"c1\",\"email\":\"bob@x\",\"id\":2}"],
	},
	{
		name: "duckdb_schemas_unique",
		target: "duckdb",
		setup: texts(duck_schemas_create),
		steps: ["INSERT INTO \"app\".\"accts\" (\"email\") VALUES ('ann@x')", "INSERT INTO \"app\".\"accts\" (\"email\") VALUES ('ann@x')"],
		refused: "unique",
		want: [],
	},
	{
		name: "duckdb_decimal_30_2",
		target: "duckdb",
		setup: texts(duck_prices_create),
		steps: ["INSERT INTO \"prices\" VALUES (1, '1234567890123456789012345678.91')", "SELECT CAST(\"p\" AS VARCHAR) AS p FROM \"prices\""],
		refused: "",
		want: ["{\"p\":\"1234567890123456789012345678.91\"}"],
	},
	{
		name: "duckdb_decimal_30_2_range",
		target: "duckdb",
		setup: texts(duck_prices_create),
		steps: ["INSERT INTO \"prices\" VALUES (1, CAST('12345678901234567890123456789.1' AS DECIMAL(31, 1)))"],
		refused: "range",
		want: [],
	},
	{
		name: "duckdb_enum_label",
		target: "duckdb",
		setup: ["CREATE TYPE mood AS ENUM ('Calm', 'Happy')", "CREATE TABLE feelings (id BIGINT PRIMARY KEY, mood mood NOT NULL)"],
		steps: ["INSERT INTO feelings VALUES (1, 'Sad')"],
		refused: "type",
		want: [],
	},
]

# ------------------------------------------------------------ SQL Server

Ms : Mssql.Db({})

## The SQL of the steps of a statement, or the render error as a step that
## the runner reports.
ms_steps : Try(List(Sql.Step), [Db(Sql.Error)]) -> List(Str)
ms_steps = |steps| match steps {
	Ok(list) => list.map(|x| x.sql)
	Err(Db(e)) => ["RENDER ERROR ${Str.inspect(e)}"]
}

Item : { id : I64, name : Str }

ms_app_items : Sql.Table(Ms, Item)
ms_app_items = Sql.table_in("ms_app", "items")

ms_app_items_def : Sql.Defined(Ms)
ms_app_items_def = ms_app_items.define().primary_key(|i| i.id).unique(|i| i.name).done()

Tag : { id : I64, label : Str }

ms_tags : Sql.Table(Ms, Tag)
ms_tags = Sql.table_in("ms_lab", "tags")

ms_tags_def : Sql.Defined(Ms)
ms_tags_def = ms_tags.define().primary_key(|t| t.id).done()

Order : { id : I64, item : I64, tag : I64, count : I64 }

ms_orders : Sql.Table(Ms, Order)
ms_orders = Sql.table("orders")

ms_orders_def : Sql.Defined(Ms)
ms_orders_def = ms_orders.define().identity(|o| o.id).references(|o| o.item, ms_app_items, |i| i.id, NoAction).references(|o| o.tag, ms_tags, |t| t.id, NoAction).done()

ms_schema : List(Sql.Defined(Ms))
ms_schema = [ms_app_items_def, ms_tags_def, ms_orders_def]

## The plan from an empty database: `CREATE SCHEMA` of each schema first.
ms_planned : List(Str)
ms_planned = match Sql.plan("", ms_schema) {
	Ok(p) => p.statements(KeepData).join()
	Err(Db(e)) => ["RENDER ERROR ${Str.inspect(e)}"]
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

ms_prices : Sql.Table(Ms, Price)
ms_prices = Sql.table("prices")

ms_prices_def : Sql.Defined(Ms)
ms_prices_def = ms_prices.define().identity(|p| p.id).numeric(|p| p.amount, 30, 2).done()

# ------------------------------------------------------------ Def.varchar

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Label : { id : I64, code : Str, note ?: Str }

labels : {} -> Sql.Table(db, Label)
labels = |{}| Sql.table("labels")

## `code` holds 12 characters and is a key, `note` 5 and may be absent.
labels_def = |{}| labels({}).define().identity(|l| l.id).varchar(|l| l.code, 12).varchar(|l| l.?note, 5).unique(|l| l.code).done()

pg_labels : List(Sql.Defined(Pg))
pg_labels = [labels_def({})]

lite_labels : List(Sql.Defined(Lite))
lite_labels = [labels_def({})]

duck_labels : List(Sql.Defined(Duck))
duck_labels = [labels_def({})]

my_labels : List(Sql.Defined(My))
my_labels = [labels_def({})]

ms_labels : List(Sql.Defined(Ms))
ms_labels = [labels_def({})]

lines_of : Str -> List(Str)
lines_of = |text| text.split_on("\n").keep_if(|l| !l.is_empty())

varchar_setup : Str -> List(Str)
varchar_setup = |target| match target {
	"postgres" => lines_of(Sql.schema_text(pg_labels))
	"sqlite" => lines_of(Sql.schema_text(lite_labels))
	"duckdb" => texts(Sql.create(duck_labels))
	"mysql" => my_create(my_labels)
	_ => ms_steps(Sql.create(ms_labels).to_sql())
}

quoted : Str, Str -> Str
quoted = |target, name| match target {
	"mysql" => "`${name}`"
	"mssql" => "[${name}]"
	_ => "\"${name}\""
}

## A text literal; SQL Server needs the `N` prefix for characters beyond its code page.
text_lit : Str, Str -> Str
text_lit = |target, text| if (target == "mssql") "N'${text}'" else "'${text}'"

## An insert into `labels` of this code and note (`Null` for an absent note).
label_insert : Str, Str, [Null, Note(Str)] -> Str
label_insert = |target, code, note| {
	note_sql = match note {
		Null => "NULL"
		Note(n) => text_lit(target, n)
	}
	"INSERT INTO ${quoted(target, "labels")} (${quoted(target, "code")}, ${quoted(target, "note")}) VALUES (${text_lit(target, code)}, ${note_sql})"
}

label_read : Str -> Str
label_read = |target| "SELECT ${quoted(target, "code")}, ${quoted(target, "note")} FROM ${quoted(target, "labels")}"

varchar_targets : List(Str)
varchar_targets = ["postgres", "sqlite", "duckdb", "mysql", "mssql"]

## A text of exactly the column's length is kept (characters, not bytes: twelve
## accented letters are 24 bytes), one character more is refused (the engine's
## own error on PostgreSQL, MySQL and SQL Server; the length `CHECK` on SQLite
## and DuckDB).
varchar_cases : List(SecondCases.Case)
varchar_cases = varchar_targets.join_map(
	|target| [
		{ name: "varchar_fits", target, setup: varchar_setup(target), steps: [label_insert(target, "abcdefghijkl", Note("abcde")), label_read(target)], refused: "", want: ["{\"code\":\"abcdefghijkl\",\"note\":\"abcde\"}"] },
		{ name: "varchar_counts_characters", target, setup: varchar_setup(target), steps: [label_insert(target, "éééééééééééé", Null), label_read(target)], refused: "", want: ["{\"code\":\"éééééééééééé\",\"note\":null}"] },
		{ name: "varchar_code_too_long", target, setup: varchar_setup(target), steps: [label_insert(target, "abcdefghijklm", Null)], refused: "long", want: [] },
		{ name: "varchar_note_too_long", target, setup: varchar_setup(target), steps: [label_insert(target, "a", Note("abcdef"))], refused: "long", want: [] },
	],
)
