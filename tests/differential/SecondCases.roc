## The differential cases of the dialects pass of Phase 15, one list per
## engine, so that the package of each engine adds its cases to its own
## lists (03 R423). `rules` are hand-built cases (`Case.T`: set `on` to the
## engine's target; `error` for a refusal), `translated` are cases the
## translator builds from lambdas (`Case.Tr`: renders of that target only).
## tests/differential/main.roc prints them after the others, so a list that
## stays empty leaves tests/expected/differential.jsonl as it was.
import sql.Sql
import sql.Duckdb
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

	## MySQL (`mysql`).
	mysql : List(Case.T)
	mysql = []

	mysql_translated : List(Case.Tr)
	mysql_translated = []

	## SQL Server (`mssql`).
	mssql : List(Case.T)
	mssql = []

	mssql_translated : List(Case.Tr)
	mssql_translated = []
}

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
	renders: [{ target: "duckdb", steps: p.to_sql(), inputs: p.inputs(), params: p.params() ?? [] }],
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
