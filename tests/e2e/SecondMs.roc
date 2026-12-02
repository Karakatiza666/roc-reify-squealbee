import sql.Sql
import sql.Mssql

## The SQL Server checks of tests/e2e/dialects.roc (`dialects ms`, through
## tests/relay_mssql.py), run after the common checks on the same
## connection. Each check that fails gives one line: what it checked, and
## what it got. Its own module, so that the package of each engine edits
## only its own file (03 R423).
SecondMs :: [].{

	## What `Sql.Unchecked.script` does through the relay, which the common
	## check of a script expects: `Runs` when the relay's connection has
	## `script(text)` (the script's rows are then there), `RelayRefuses`
	## while it has none (the answer `relay-script`).
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = RelayRefuses

	## What `ping!`'s fallback, `SELECT 1`, gives through the relay, which
	## the common checks of `ping!` expect. The relay reads rows through
	## `FOR JSON PATH`, which refuses a column with no name (error 13605),
	## so it is `Fails("13605")` until the relay reads such a column; then
	## `Answers`. A driver of SQL Server's own protocol reads it.
	select_one : [Answers, Fails(Str)]
	select_one = Fails("13605")

	## The failures of the engine's own checks (none yet).
	checks! : Sql.Conn(Mssql.Db({})) => List(Str)
	checks! = |_conn| []
}
