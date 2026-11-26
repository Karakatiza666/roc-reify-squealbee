# The example schema's snapshots (05 §3.1, §9.1): the DDL text of each
# dialect, committed in its own folder (03 Q8): tests/snapshot/db/postgres/schema.sql
# and tests/snapshot/db/sqlite/schema.sql. The schema is tests/snapshot/Blog.roc; the
# migration files and the snapshot check (`Sql.check`) are in
# tests/snapshot/migrate.roc, the tool that writes them.
# Run: roc tests/snapshot/schema.roc   (prints both snapshots)
app [] { sql: "../../src/main.roc" }

import sql.Sql
import Blog

main! = |_args| {
	echo!("-- db/postgres/schema.sql\n${Sql.schema_text(Blog.pg_schema)}")
	echo!("-- db/sqlite/schema.sql\n${Sql.schema_text(Blog.lite_schema)}")
	Ok({})
}

# The check is plain Roc too.
expect !Blog.named({ name: "" }) and Blog.named({ name: "ann" })
