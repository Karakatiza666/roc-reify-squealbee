## The differential cases of the dialects pass of Phase 15, one list per
## engine, so that the package of each engine adds its cases to its own
## lists (03 R423). `rules` are hand-built cases (`Case.T`: set `on` to the
## engine's target; `error` for a refusal), `translated` are cases the
## translator builds from lambdas (`Case.Tr`: renders of that target only).
## tests/differential/main.roc prints them after the others, so a list that
## stays empty leaves tests/expected/differential.jsonl as it was.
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

	## SQL Server (`mssql`).
	mssql : List(Case.T)
	mssql = []

	mssql_translated : List(Case.Tr)
	mssql_translated = []
}
