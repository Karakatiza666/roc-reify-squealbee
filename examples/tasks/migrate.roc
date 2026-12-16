# The migration tool of the tasks app (SQLite, basic-cli): MigrateCli of the
# basic-cli adapters with the app's schema, its files and its connection. The
# Roc schema is the source of truth: db/schema.sql is the snapshot (the DDL
# text of the schema that the files make), db/migrations/ holds the files
# that `plan` writes, which you review and commit, and the tool writes
# Migrations.roc, which lists them for the app too.
#
#   roc examples/tasks/migrate.roc -- plan add_notes                the next file, 0003_add_notes (KeepData)
#   roc examples/tasks/migrate.roc -- plan add_notes --drop         the same, and drop removed data
#   roc examples/tasks/migrate.roc -- plan add_notes --rename tasks.title=summary
#   roc examples/tasks/migrate.roc -- plan add_notes --rename-table tags=labels
#   roc examples/tasks/migrate.roc -- check                         exit 1 when the schema has changes that no file has
#   roc examples/tasks/migrate.roc -- up tasks.sqlite               apply the files the database does not have, then
#                                                                   compare the database with the schema (`verify!`)
#   roc examples/tasks/migrate.roc -- verify tasks.sqlite           only compare
#   roc examples/tasks/migrate.roc -- files                         write Migrations.roc again from db/migrations/
#   roc examples/tasks/migrate.roc -- squash 0003_all               one file in the place of all of them
#   roc test examples/tasks/migrate.roc                             the snapshot check that CI runs
#
# After `plan`, read the warnings, and write each value that a `-- reify:
# edit` line asks for and remove the line. Run each `roc` from the
# repository root.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import pf.Path
import pf.Sqlite
import sql.Sql
import cli_sql.MigrateCli
import cli_sql.SqliteCli
import Tasks
import Migrations

# snippet: tool
# The snapshot check: CI fails when the schema has a change that no file has.
expect Sql.check(Migrations.snapshot, Tasks.schema).is_ok()
expect Migrations.all.is_ok()

main! = |args| MigrateCli.main!(
	args,
	{
		folder: "examples/tasks/db",
		module_file: "examples/tasks/Migrations.roc",
		schema: Tasks.schema,
		snapshot: Migrations.snapshot,
		files: Migrations.files,
		connect!: |rest| match rest {
			[path] => {
				db = Sqlite.open!(Path.unix(path), {}).map_err(Str.inspect)?
				Sql.connect!(SqliteCli.driver(db)).map_err(|Db(e)| Sql.error_text(e))
			}
			_ => Err("`up` and `verify` take the database file: up tasks.sqlite")
		},
	},
)
# snippet end: tool
