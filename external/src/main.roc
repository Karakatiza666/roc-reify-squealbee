# Plugins and a dialect written outside the package, against its public API
# only (05 §15 Phase 9): pgvector, SQLite FTS5, soft delete, tenancy,
# camelCase columns, a helper for transforms, and a toy dialect. The package
# is imported by path, as a separate repository would import it by URL.
package
	[
		CamelCase,
		Fts5,
		Pgvector,
		Pushdown,
		SoftDelete,
		Tenancy,
		Toy,
	]
	{
		sql: "../../src/main.roc",
	}
