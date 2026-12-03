## The differential cases of the dialects pass of Phase 15, one list per
## engine, so that the package of each engine adds its cases to its own
## lists (03 R423). `rules` are hand-built cases (`Case.T`: set `on` to the
## engine's target; `error` for a refusal), `translated` are cases the
## translator builds from lambdas (`Case.Tr`: renders of that target only).
## tests/differential/main.roc prints them after the others, so a list that
## stays empty leaves tests/expected/differential.jsonl as it was.
import sql.Sql
import sql.Mysql
import sql.Duckdb
import sql.Ast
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

	## `Sql.Numeric` on DuckDB (03 R406 to R408): the arithmetic of a lambda
	## on `DECIMAL(p, s)` columns, compared as exact text (the fixture
	## `numeric_duckdb`), and comparisons with a captured value, which is
	## `DECIMAL(38, 18)` (03 R407).
	duckdb_translated : List(Case.Tr)
	duckdb_translated = [
		dnum("duckdb_numeric_read", q_read({}), dk_rows.map(|r| out(r, |x| x.a))),
		dnum("duckdb_numeric_plus", q_plus({}), dk_rows.map(|r| out(r, |x| x.a + x.b))),
		dnum("duckdb_numeric_minus", q_minus({}), dk_rows.map(|r| out(r, |x| x.a - x.b))),
		dnum("duckdb_numeric_times", q_times({}), dk_rows.map(|r| out(r, |x| x.a * x.b))),
		dnum("duckdb_numeric_negate", q_negate({}), dk_rows.map(|r| out(r, |x| -x.a))),
		dnum("duckdb_numeric_round_2", q_round_2({}), dk_rows.map(|r| out(r, |x| x.a.round_to(2)))),
		dnum("duckdb_numeric_round_0", q_round_0({}), dk_rows.map(|r| out(r, |x| x.a.round_to(0)))),
		dnum("duckdb_numeric_mixed", q_mixed({}), dk_rows.map(|r| out(r, mixed))),
		dnum("duckdb_numeric_eq_captured", q_eq(dn("1.5")), dk_rows.keep_if(|r| r.a == dn("1.5")).map(|r| { id: r.id })),
		dnum("duckdb_numeric_lt_captured", q_lt(dn("-0.004")), dk_rows.keep_if(|r| r.a < dn("-0.004")).map(|r| { id: r.id })),
		dnum("duckdb_numeric_gte_captured", q_gte(dn("2.50")), dk_rows.keep_if(|r| r.a >= dn("2.50")).map(|r| { id: r.id })),
		dnum("duckdb_numeric_nullable_eq", q_c(dn("1.5")), dk_rows.keep_if(|r| r.c == Ok(dn("1.5"))).map(|r| { id: r.id })),
	]

	## MySQL (`mysql`). `round_to` with places that are not a literal (03
	## R460): MySQL keeps the input's scale (`ROUND(2.25, ?)` with 1 is
	## `2.30`), so the renderer refuses it.
	mysql : List(Case.T)
	mysql = [
		{
			name: "numeric_mysql_round_captured_refused",
			rule: "numeric",
			fixture: "numeric_mysql",
			on: ["mysql"],
			stmts: [Select({ ..Ast.select, outputs: [{ alias: "v", value: Call({ name: "round", args: [Column({ source: "t1", name: "b" }), Cast({ value: Slot({ at: 0, ty: BigInt }), to: Integer })], distinct: Bool.False }) }], source: Ok(Table({ schema: "", name: "amounts", alias: "t1" })) })],
			inputs: [I(1)],
			extras: [],
			check: "",
			want: [],
			ordered: Bool.False,
			error: "`Sql.Numeric.round_to` with places that are not a literal",
			plain: Bool.False,
		},
	]

	## `Sql.Numeric` on MySQL (03 R406 to R408): the arithmetic that MySQL
	## computes as Roc does, on `DECIMAL(30, 3)` and `DECIMAL(30, 2)` columns
	## (fixture `numeric_mysql`), compared as exact text. A captured value is
	## `CAST(? AS DECIMAL(65, 30))`. `*` does not compile on MySQL
	## (tests/must-not-compile/numeric_times_mysql.roc).
	mysql_translated : List(Case.Tr)
	mysql_translated = [
		my_num("numeric_mysql_read", my(my_read({})), my_rows.map(|r| my_out(r, |x| x.a))),
		my_num("numeric_mysql_plus", my(my_plus({})), my_rows.map(|r| my_out(r, my_sum))),
		my_num("numeric_mysql_minus", my(my_minus({})), my_rows.map(|r| my_out(r, my_diff))),
		my_num("numeric_mysql_negate", my(my_negate({})), my_rows.map(|r| my_out(r, my_neg))),
		my_num("numeric_mysql_round_2", my(my_round_2({})), my_rows.map(|r| my_out(r, my_r2))),
		my_num("numeric_mysql_round_0", my(my_round_0({})), my_rows.map(|r| my_out(r, my_r0))),
		# The captured value is a DECIMAL(65, 30): the sum has 30 places (03 R407).
		my_num("numeric_mysql_plus_captured", my(my_plus_k(mn("0.0005"))), my_rows.map(|r| my_out(r, |x| x.a + mn("0.000500000000000000000000000000")))),
		my_num("numeric_mysql_eq_captured", my(my_eq(mn("1.5"))), my_rows.keep_if(|r| r.a == mn("1.5")).map(|r| { id: r.id })),
		my_num("numeric_mysql_lt_captured", my(my_lt(mn("-0.004"))), my_rows.keep_if(|r| r.a < mn("-0.004")).map(|r| { id: r.id })),
		my_num("numeric_mysql_gte_captured", my(my_gte(mn("2.50"))), my_rows.keep_if(|r| r.a >= mn("2.50")).map(|r| { id: r.id })),
		my_num("numeric_mysql_nullable_eq", my(my_c(mn("1.5"))), my_rows.keep_if(|r| r.c == Ok(mn("1.5"))).map(|r| { id: r.id })),
	]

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

# ------------------------------------------------------------------ MySQL

My : Mysql.Db({})

my : Sql.Prepared(My, out) -> List(Case.R)
my = |p| [{ target: "mysql", steps: p.to_sql().map_err(|Db(e)| e), inputs: p.inputs(), params: p.params() ?? [] }]

## The fixture `numeric_mysql` (tests/differential.py): `a` and `c` are
## `DECIMAL(30, 3)`, `b` is `DECIMAL(30, 2)`; each value has its column's scale.
MyAmount : { id : I64, a : Sql.Numeric, b : Sql.Numeric, c : Try(Sql.Numeric, [Null]) }

my_amounts : {} -> Sql.Table(My, MyAmount, MyAmount)
my_amounts = |{}| Sql.table("amounts")

mn : Str -> Sql.Numeric
mn = |text| Sql.Numeric.from_str(text) ?? crash "a numeric"

my_rows : List(MyAmount)
my_rows = [
	{ id: 1, a: mn("1.500"), b: mn("2.25"), c: Ok(mn("1.500")) },
	{ id: 2, a: mn("-0.005"), b: mn("3.00"), c: Err(Null) },
	{ id: 3, a: mn("123456789012345678901234567.891"), b: mn("0.01"), c: Ok(mn("-7.000")) },
	{ id: 4, a: mn("0.000"), b: mn("0.00"), c: Ok(mn("0.000")) },
	{ id: 5, a: mn("2.500"), b: mn("-2.50"), c: Err(Null) },
	{ id: 6, a: mn("-1.005"), b: mn("1.01"), c: Ok(mn("-1.005")) },
	{ id: 7, a: mn("999999999999999999999999999.999"), b: mn("-0.15"), c: Ok(mn("1.500")) },
]

my_num : Str, List(Case.R), List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
my_num = |name, renders, rows| { name, rule: "numeric", fixture: "numeric_mysql", renders, want: rows.map(|r| Encoding.Json.to_str_try(r) ?? "\"ENCODE-ERROR\""), ordered: Bool.False, all_steps: Bool.False }

my_out : MyAmount, (MyAmount -> Sql.Numeric) -> { id : I64, v : Str }
my_out = |r, f| { id: r.id, v: f(r).to_str() }

my_sum = |r| r.a + r.b

my_diff = |r| r.a - r.b

my_neg = |r| -r.a

my_r2 = |r| r.a.round_to(2)

my_r0 = |r| r.a.round_to(0)

my_read = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: r.a }).ready()

my_plus = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: my_sum(r) }).ready()

my_minus = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: my_diff(r) }).ready()

my_negate = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: my_neg(r) }).ready()

my_round_2 = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: my_r2(r) }).ready()

my_round_0 = |{}| Sql.from(my_amounts({})).select(|r| { id: r.id, v: my_r0(r) }).ready()

my_plus_k = |k| Sql.from(my_amounts({})).select(|r| { id: r.id, v: r.a + k }).ready()

my_eq = |k| Sql.from(my_amounts({})).filter(|r| r.a == k).select(|r| { id: r.id }).ready()

my_lt = |k| Sql.from(my_amounts({})).filter(|r| r.a < k).select(|r| { id: r.id }).ready()

my_gte = |k| Sql.from(my_amounts({})).filter(|r| r.a >= k).select(|r| { id: r.id }).ready()

my_c = |k| Sql.from(my_amounts({})).filter(|r| r.c == Ok(k)).select(|r| { id: r.id }).ready()

# ---------------------------------------------------------------------------
# DuckDB (package M).

Duck : Duckdb.Db({})

## The fixture table `amounts` of `numeric_duckdb` (tests/differential.py):
## `a DECIMAL(20, 3)`, `b DECIMAL(20, 2)`, `c DECIMAL(10, 3)` (nullable), so
## each value has its column's scale.
DkAmount : { id : I64, a : Sql.Numeric, b : Sql.Numeric, c : Try(Sql.Numeric, [Null]) }

dk_amounts : {} -> Sql.Table(Duck, DkAmount, DkAmount)
dk_amounts = |{}| Sql.table("amounts")

dn : Str -> Sql.Numeric
dn = |text| Sql.Numeric.from_str(text) ?? crash "a numeric"

dk_rows : List(DkAmount)
dk_rows = [
	{ id: 1, a: dn("1.500"), b: dn("2.25"), c: Ok(dn("1.500")) },
	{ id: 2, a: dn("-0.005"), b: dn("3.00"), c: Err(Null) },
	{ id: 3, a: dn("12345678901234567.890"), b: dn("0.01"), c: Ok(dn("-7.000")) },
	{ id: 4, a: dn("0.000"), b: dn("0.00"), c: Ok(dn("0.000")) },
	{ id: 5, a: dn("2.500"), b: dn("-2.50"), c: Err(Null) },
	{ id: 6, a: dn("-1.005"), b: dn("1.01"), c: Ok(dn("-1.005")) },
	{ id: 7, a: dn("99999999999999999.999"), b: dn("-0.15"), c: Ok(dn("1.500")) },
]

## A case on the fixture `numeric_duckdb`, rule `numeric` (exact text).
dnum : Str, Sql.Prepared(Duck, out), List(a) -> Case.Tr where [a.Encoding.Json.Encodable(err)]
dnum = |name, p, rows| {
	name,
	rule: "numeric",
	fixture: "numeric_duckdb",
	renders: [{ target: "duckdb", steps: p.to_sql().map_err(|Db(e)| e), inputs: p.inputs(), params: p.params() ?? [] }],
	want: rows.map(|r| Encoding.Json.to_str_try(r) ?? "\"ENCODE-ERROR\""),
	ordered: Bool.False,
	all_steps: Bool.False,
}

out : DkAmount, (DkAmount -> Sql.Numeric) -> { id : I64, v : Str }
out = |r, f| { id: r.id, v: f(r).to_str() }

mixed = |r| (r.a * r.b).round_to(3) - -r.b

q_read = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a }).ready()

q_plus = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a + r.b }).ready()

q_minus = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a - r.b }).ready()

q_times = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a * r.b }).ready()

q_negate = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: -r.a }).ready()

q_round_2 = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a.round_to(2) }).ready()

q_round_0 = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: r.a.round_to(0) }).ready()

q_mixed = |{}| Sql.from(dk_amounts({})).select(|r| { id: r.id, v: mixed(r) }).ready()

q_eq = |k| Sql.from(dk_amounts({})).filter(|r| r.a == k).select(|r| { id: r.id }).ready()

q_lt = |k| Sql.from(dk_amounts({})).filter(|r| r.a < k).select(|r| { id: r.id }).ready()

q_gte = |k| Sql.from(dk_amounts({})).filter(|r| r.a >= k).select(|r| { id: r.id }).ready()

q_c = |k| Sql.from(dk_amounts({})).filter(|r| r.c == Ok(k)).select(|r| { id: r.id }).ready()

# ------------------------------------------------------------ SQL Server

Ms : Mssql.Db({})

## A table with one `DECIMAL(p, s)` column, as a hand-built statement.
ms_decimal_table : U16, U16 -> Ast.Stmt
ms_decimal_table = |p, sc| Ddl(CreateTable({ schema: "", name: "dn", if_absent: Bool.False, columns: [{ name: "v", ty: Numeric({ precision: p, scale: sc }), nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] }))

ms : Sql.Prepared(Ms, out) -> Case.R
ms = |p| { target: "mssql", steps: p.to_sql().map_err(|Db(e)| e), inputs: p.inputs(), params: p.params() ?? [] }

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
