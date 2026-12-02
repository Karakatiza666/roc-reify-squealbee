## The differential cases of the dialects pass of Phase 15, one list per
## engine, so that the package of each engine adds its cases to its own
## lists (03 R423). `rules` are hand-built cases (`Case.T`: set `on` to the
## engine's target; `error` for a refusal), `translated` are cases the
## translator builds from lambdas (`Case.Tr`: renders of that target only).
## tests/differential/main.roc prints them after the others, so a list that
## stays empty leaves tests/expected/differential.jsonl as it was.
import sql.Ast
import sql.Sql
import sql.Mysql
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

	## SQL Server (`mssql`).
	mssql : List(Case.T)
	mssql = []

	mssql_translated : List(Case.Tr)
	mssql_translated = []
}

# ------------------------------------------------------------------ MySQL

My : Mysql.Db({})

my : Sql.Prepared(My, out) -> List(Case.R)
my = |p| [{ target: "mysql", steps: p.to_sql(), inputs: p.inputs(), params: p.params() ?? [] }]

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
