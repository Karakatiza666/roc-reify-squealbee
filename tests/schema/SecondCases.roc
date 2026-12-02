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
import sql.Duckdb

SecondCases :: [].{

	## One case on one target (`sqlite`, `duckdb`, `mysql`, `mssql`).
	Case : { name : Str, target : Str, setup : List(Str), steps : List(Str), refused : Str, want : List(Str) }

	## Every case of the four lists.
	cases : List(SecondCases.Case)
	cases = SecondCases.sqlite.concat(SecondCases.duckdb).concat(SecondCases.mysql).concat(SecondCases.mssql)

	sqlite : List(SecondCases.Case)
	sqlite = []

	## DuckDB (package M): tables of two schemas, `DECIMAL(30, 2)`, a native
	## enum's label (03 R402, R406, R416).
	duckdb : List(SecondCases.Case)
	duckdb = duck_cases

	mysql : List(SecondCases.Case)
	mysql = []

	mssql : List(SecondCases.Case)
	mssql = []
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
duck_accts : Sql.Table(Duck, Acct, { email : Str })
duck_accts = Sql.table_in("app", "accts")

duck_entries : Sql.Table(Duck, Entry, { code : Str, acct : I64 })
duck_entries = Sql.table_in("audit", "entries")

duck_schemas : List(Sql.Defined(Duck))
duck_schemas = [
	duck_accts.define().identity(|a| a.id).unique(|a| a.email).done(),
	duck_entries.define().identity(|e| e.id).done(),
]

duck_schemas_create : Sql.Prepared(Duck, {})
duck_schemas_create = Sql.create(duck_schemas)

Price : { id : I64, p : Sql.Numeric }

## `Def.numeric(c, 30, 2)` (03 R406).
duck_price_table : Sql.Table(Duck, Price, Price)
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
