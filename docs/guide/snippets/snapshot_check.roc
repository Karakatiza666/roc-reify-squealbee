# The snapshot check of CI, and the start of the app. CI runs:
#   roc test docs/guide/snippets/snapshot_check.roc
app [] {
	ext: "../../../external/src/main.roc",
	sql: "../../../src/main.roc",
}

import sql.Sql
import AppDb

# snippet: files
import "db/postgres/schema.sql" as snapshot : Str
import "db/postgres/migrations/0001_init.sql" as m_0001_init : Str

migrations : Try(List(Sql.Migration), Sql.Error)
migrations = [("0001_init", m_0001_init)].map_try(|(name, text)| Sql.migration(name, text))
# snippet end: files

# snippet: ci
## CI: the snapshot is the schema, so every schema change has a file.
## `pending_drops` lists what a `KeepData` file kept (in the database, no
## longer in the schema): the check accepts it.
expect Sql.check(snapshot, AppDb.schema).is_ok()
expect migrations.is_ok()
# snippet end: ci

# snippet: start
## At start: apply the files the database does not have, then compare the
## database with the schema. Kept drift is printed; other drift stops the app.
start! : Sql.Conn(AppDb.Pg), (Str => {}) => Try({}, [Db(Sql.Error), Drift(List(Sql.Drift))])
start! = |conn, log!| {
	list = migrations.map_err(|e| Db(e))?
	_ = conn.migrate!(list).map_err(|e| Db(e))?
	agreed = Sql.check(snapshot, AppDb.schema).map_err(|e| Db(e))?
	drift = conn.verify!(AppDb.schema).map_err(|e| Db(e))?
	split = Sql.kept_drift(drift, agreed.pending_drops)
	if !split.kept.is_empty() {
		log!("kept, not in the schema: ${Str.inspect(split.kept)}")
	}
	if !split.not_compared.is_empty() {
		log!("not compared: ${Str.inspect(split.not_compared)}")
	}
	if (split.other.is_empty()) Ok({}) else Err(Drift(split.other))
}

# snippet end: start

main! = |_args| {
	_ = start!
	echo!(Str.inspect(Sql.check(snapshot, AppDb.schema)))
	Ok({})
}
