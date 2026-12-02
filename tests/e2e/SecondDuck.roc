import sql.Sql
import sql.Duckdb

## The DuckDB checks of tests/e2e/dialects.roc (`dialects duck`, through
## tests/relay_duckdb.py --lib), run after the common checks on the same
## connection. Each check that fails gives one line: what it checked, and
## what it got. Its own module, so that the package of each engine edits
## only its own file (03 R423).
SecondDuck :: [].{

	## What `Sql.Unchecked.script` does through the relay, which the common
	## check of a script expects: `Runs` when the relay's connection has
	## `script(text)` (the script's rows are then there), `RelayRefuses`
	## while it has none (the answer `relay-script`).
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = RelayRefuses

	## The failures of the engine's own checks (none yet).
	checks! : Sql.Conn(Duckdb.Db({})) => List(Str)
	checks! = |_conn| []
}
