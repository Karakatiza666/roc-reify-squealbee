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

	mssql : List(SecondCases.Case)
	mssql = []
}
