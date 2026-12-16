# An app with plugins: the queries, the plugins' setup statements, and a check
# of the config from a test. Run: roc test guide/snippets/plugins.roc
app [] {
	ext: "../../external/src/main.roc",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres
import ext.Pgvector
import ext.SoftDelete
import AppDb

# snippet: queries
## Soft delete adds `"deleted_at" IS NULL` to the read of `users`.
names : {} -> Sql.Prepared(AppDb.Pg, List(Str))
names = |{}| Sql.from(AppDb.users).select(|u| u.name).ready()

# snippet end: queries

# snippet: setup
## `CREATE EXTENSION IF NOT EXISTS vector`: a constant, so it renders while
## the compiler runs. The snapshot and the migration plan do not have it.
setup : Sql.Prepared(AppDb.Pg, {})
setup = Sql.setup({})
# snippet end: setup

# snippet: check
## The same checks as `define()`, from a test: no problem for this config.
expect Sql.config_problems(AppDb.config, "users", ["pgvector", "soft_delete"]) == []

## A capability with no plugin in the config is a problem (a "capability lie").
expect Sql.config_problems(AppDb.config, "users", ["tenancy"]) != []

## The plugins can be used together: no conflict.
expect Sql.conflicts(Postgres.spec, [Pgvector.plugin, SoftDelete.plugin("deleted_at")]) == []
# snippet end: check

main! = |_args| {
	echo!(Str.inspect(names({}).to_sql()))
	echo!(Str.inspect(setup.to_sql()))
	Ok({})
}
