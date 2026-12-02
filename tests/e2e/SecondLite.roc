import sql.Sql
import sql.Sqlite

## The SQLite checks of tests/e2e/dialects.roc (`dialects lite FILE`,
## basic-cli's SQLite through `SqliteCli`), run after the common checks on
## the same connection. Each check that fails gives one line: what it
## checked, and what it got. Its own module, so that the package of each
## engine edits only its own file (03 R423).
SecondLite :: [].{

	## What `Sql.Unchecked.script` does through `SqliteCli`, which the common
	## check of a script expects: `Runs` when the driver has `script!` (the
	## script's rows are then there), `Unsupported` while it has none.
	scripts : [Runs, Unsupported, RelayRefuses]
	scripts = Unsupported

	## The failures of the engine's own checks (none yet).
	checks! : Sql.Conn(Sqlite.Db({})) => List(Str)
	checks! = |_conn| []
}
