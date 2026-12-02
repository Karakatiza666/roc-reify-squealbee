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
import sql.Sql
import sql.Mysql
import sql.Postgres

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

	mssql : List(SecondCases.Case)
	mssql = []
}

# ------------------------------------------------------------------ MySQL

My : Mysql.Db({})

## The statements of `Sql.create`, or the reason as the one line.
my_create : List(Sql.Defined(My)) -> List(Str)
my_create = |defs| match Sql.create(defs).to_sql() {
	Ok(steps) => steps.map(|x| x.sql)
	Err(e) => ["ERROR ${Str.inspect(e)}"]
}

my_prices : Sql.Table(My, { id : I64, v : Sql.Numeric, w : Sql.Numeric }, { v : Sql.Numeric, w : Sql.Numeric })
my_prices = Sql.table("my_prices")

my_prices_def : Sql.Defined(My)
my_prices_def = my_prices.define().identity(|p| p.id).numeric(|p| p.v, 65, 30).numeric(|p| p.w, 30, 2).done()

my_accts : Sql.Table(My, { id : I64, email : Str }, { email : Str })
my_accts = Sql.table_in("reify_sch_second", "my_accts")

my_items : Sql.Table(My, { id : I64, acct : I64 }, { acct : I64 })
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

my_feelings : Sql.Table(MyEnum, { id : I64, mood : SchemaMood }, { mood : SchemaMood })
my_feelings = Sql.table("my_feelings")

my_feelings_def : Sql.Defined(MyEnum)
my_feelings_def = my_feelings.define().identity(|f| f.id).done()

my_create_moods : List(Sql.Defined(MyEnum)) -> List(Str)
my_create_moods = |defs| match Sql.create(defs).to_sql() {
	Ok(steps) => steps.map(|x| x.sql)
	Err(e) => ["ERROR ${Str.inspect(e)}"]
}
