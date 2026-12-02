## The differential cases of the dialects pass of Phase 15, one list per
## engine, so that the package of each engine adds its cases to its own
## lists (03 R423). `rules` are hand-built cases (`Case.T`: set `on` to the
## engine's target; `error` for a refusal), `translated` are cases the
## translator builds from lambdas (`Case.Tr`: renders of that target only).
## tests/differential/main.roc prints them after the others, so a list that
## stays empty leaves tests/expected/differential.jsonl as it was.
import sql.Ast
import sql.Sql
import sql.Mssql
import Case

SecondCases :: [].{

	## Every hand-built case of the four lists.
	rules : List(Case.T)
	rules = SecondCases.sqlite.concat(SecondCases.duckdb).concat(SecondCases.mysql).concat(SecondCases.mssql)

	## Every translated case of the four lists.
	translated : List(Case.Tr)
	translated = SecondCases.sqlite_translated.concat(SecondCases.duckdb_translated).concat(SecondCases.mysql_translated).concat(SecondCases.mssql_translated)

	## SQLite (`sqlite`, `sqlite+json1`).
	sqlite : List(Case.T)
	sqlite = []

	sqlite_translated : List(Case.Tr)
	sqlite_translated = []

	## DuckDB (`duckdb`).
	duckdb : List(Case.T)
	duckdb = []

	duckdb_translated : List(Case.Tr)
	duckdb_translated = []

	## MySQL (`mysql`).
	mysql : List(Case.T)
	mysql = []

	mysql_translated : List(Case.Tr)
	mysql_translated = []

	## SQL Server (`mssql`): a `DECIMAL` above precision 38 is refused at
	## render (03 R406).
	mssql : List(Case.T)
	mssql = [
		{ ..Case.base, name: "numeric_precision_mssql", rule: "mssql_numeric_ddl", on: ["mssql"], stmts: [ms_decimal_table(40, 2)], error: "SQL Server's most precision is 38" },
		{ ..Case.base, name: "numeric_dec_form_mssql", rule: "mssql_numeric_ddl", on: ["mssql"], stmts: [ms_decimal_table(39, 18), Ddl(DropTable({ schema: "", name: "dn", if_present: Bool.False }))], want: [] },
	]

	## `Sql.Numeric` on SQL Server (03 R407, R408), on the fixture
	## `numeric_mssql` (`DECIMAL` columns of three scales): the read, unary
	## minus, and comparisons with a captured value (a `DECIMAL(38, 18)`),
	## compared as exact text.
	mssql_translated : List(Case.Tr)
	mssql_translated = [
		ms_num_case("numeric_read_mssql", ms(q_ms_read({})), ms_amount_rows.map(|r| { id: r.id, v: r.a.to_str() })),
		ms_num_case("numeric_negate_mssql", ms(q_ms_negate({})), ms_amount_rows.map(|r| { id: r.id, v: (-r.a).to_str() })),
		ms_num_case("numeric_eq_captured_mssql", ms(q_ms_eq(ms_dn("1.5"))), ms_amount_rows.keep_if(|r| r.a == ms_dn("1.5")).map(|r| { id: r.id })),
		ms_num_case("numeric_lt_captured_mssql", ms(q_ms_lt(ms_dn("-0.004"))), ms_amount_rows.keep_if(|r| r.a < ms_dn("-0.004")).map(|r| { id: r.id })),
		ms_num_case("numeric_gte_captured_mssql", ms(q_ms_gte(ms_dn("2.50"))), ms_amount_rows.keep_if(|r| r.a >= ms_dn("2.50")).map(|r| { id: r.id })),
		ms_num_case("numeric_column_compare_mssql", ms(q_ms_cols({})), ms_amount_rows.keep_if(|r| r.a > r.b).map(|r| { id: r.id })),
		ms_num_case("numeric_nullable_eq_mssql", ms(q_ms_c(ms_dn("1.5"))), ms_amount_rows.keep_if(|r| r.c == Ok(ms_dn("1.5"))).map(|r| { id: r.id })),
		ms_num_case("numeric_big_captured_mssql", ms(q_ms_gte(ms_dn("12345678901234567.8"))), ms_amount_rows.keep_if(|r| r.a >= ms_dn("12345678901234567.8")).map(|r| { id: r.id })),
	]
}

# ------------------------------------------------------------ SQL Server

Ms : Mssql.Db({})

## A table with one `DECIMAL(p, s)` column, as a hand-built statement.
ms_decimal_table : U16, U16 -> Ast.Stmt
ms_decimal_table = |p, sc| Ddl(CreateTable({ schema: "", name: "dn", if_absent: Bool.False, columns: [{ name: "v", ty: Numeric({ precision: p, scale: sc }), nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] }))

ms : Sql.Prepared(Ms, out) -> Case.R
ms = |p| { target: "mssql", steps: p.to_sql(), inputs: p.inputs(), params: p.params() ?? [] }

## The rows of the fixture `numeric_mssql` (tests/differential.py): `a`
## `DECIMAL(20, 3)`, `b` `DECIMAL(10, 2)`, `c` `DECIMAL(10, 3)` or NULL, each
## with its column's scale, as SQL Server gives them back.
MsAmount : { id : I64, a : Sql.Numeric, b : Sql.Numeric, c : Try(Sql.Numeric, [Null]) }

ms_amounts : {} -> Sql.Table(Ms, MsAmount, MsAmount)
ms_amounts = |{}| Sql.table("amounts")

ms_dn : Str -> Sql.Numeric
ms_dn = |text| Sql.Numeric.from_str(text) ?? crash "a numeric"

ms_amount_rows : List(MsAmount)
ms_amount_rows = [
	{ id: 1, a: ms_dn("1.500"), b: ms_dn("2.25"), c: Ok(ms_dn("1.500")) },
	{ id: 2, a: ms_dn("-0.005"), b: ms_dn("3.00"), c: Err(Null) },
	{ id: 3, a: ms_dn("12345678901234567.890"), b: ms_dn("0.01"), c: Ok(ms_dn("-7.000")) },
	{ id: 4, a: ms_dn("2.500"), b: ms_dn("-2.50"), c: Err(Null) },
	{ id: 5, a: ms_dn("-1.005"), b: ms_dn("1.01"), c: Ok(ms_dn("-1.005")) },
	{ id: 6, a: ms_dn("99999999999999999.999"), b: ms_dn("-0.15"), c: Ok(ms_dn("1.500")) },
]

json : a -> Str where [a.Encoding.Json.Encodable(err)]
json = |v| Encoding.Json.to_str_try(v) ?? "\"ENCODE-ERROR\""

ms_num_case : Str, Case.R, List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
ms_num_case = |name, render, rows| { name, rule: "numeric", fixture: "numeric_mssql", renders: [render], want: rows.map(json), ordered: Bool.False, all_steps: Bool.False }

q_ms_read = |{}| Sql.from(ms_amounts({})).select(|r| { id: r.id, v: r.a }).ready()

q_ms_negate = |{}| Sql.from(ms_amounts({})).select(|r| { id: r.id, v: -r.a }).ready()

q_ms_eq = |k| Sql.from(ms_amounts({})).filter(|r| r.a == k).select(|r| { id: r.id }).ready()

q_ms_lt = |k| Sql.from(ms_amounts({})).filter(|r| r.a < k).select(|r| { id: r.id }).ready()

q_ms_gte = |k| Sql.from(ms_amounts({})).filter(|r| r.a >= k).select(|r| { id: r.id }).ready()

q_ms_cols = |{}| Sql.from(ms_amounts({})).filter(|r| r.a > r.b).select(|r| { id: r.id }).ready()

q_ms_c = |k| Sql.from(ms_amounts({})).filter(|r| r.c == Ok(k)).select(|r| { id: r.id }).ready()
