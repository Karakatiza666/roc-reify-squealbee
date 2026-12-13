# The migration tool of the shop app (PostgreSQL; the tool runs on basic-cli,
# the app on basic-webserver): MigrateCli of the basic-cli adapters with the
# app's schema, its files and its connection. The Roc schema is the source of
# truth: db/schema.sql is the snapshot (the DDL text of the schema that the
# files make), db/migrations/ holds the files that `plan` writes, which you
# review and commit, and the tool writes Migrations.roc, which lists them for
# the server too.
#
#   roc examples/shop/migrate.roc -- plan add_notes                 the next file, 0003_add_notes (KeepData)
#   roc examples/shop/migrate.roc -- plan add_notes --drop          the same, and drop removed data
#   roc examples/shop/migrate.roc -- plan add_notes --rename products.name=title
#   roc examples/shop/migrate.roc -- plan add_notes --rename-table order_lines=items
#   roc examples/shop/migrate.roc -- check                          exit 1 when the schema has changes that no file has
#   roc examples/shop/migrate.roc -- up                             apply the files the database does not have, then
#                                                                   compare the database with the schema (`verify!`)
#   roc examples/shop/migrate.roc -- verify                         only compare
#   roc examples/shop/migrate.roc -- files                          write Migrations.roc again from db/migrations/
#   roc examples/shop/migrate.roc -- squash 0003_all                one file in the place of all of them
#   roc test examples/shop/migrate.roc                              the snapshot check that CI runs
#
# `up` and `verify` log in with PGHOST (default 127.0.0.1), PGPORT (5432),
# PGUSER (postgres), PGPASSWORD (empty) and PGDATABASE (shop). The server
# applies the same files at start; a deploy can run `up` first, so that a
# failed file stops the deploy before the server starts.
#
# After `plan`, read the warnings, and write each value that a `-- reify:
# edit` line asks for and remove the line. Run each `roc` from the
# repository root.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.OsStr
import sql.Sql
import cli_sql.MigrateCli
import cli_sql.PgCli
import Shop
import Migrations

# The snapshot check: CI fails when the schema has a change that no file has.
expect Sql.check(Migrations.snapshot, Shop.schema).is_ok()
expect Migrations.all.is_ok()

main! = |args| MigrateCli.main!(
	args,
	{
		folder: "examples/shop/db",
		module_file: "examples/shop/Migrations.roc",
		schema: Shop.schema,
		snapshot: Migrations.snapshot,
		files: Migrations.files,
		connect!: |rest| {
			if !rest.is_empty() {
				return Err("`up` and `verify` take no argument: they log in with PGHOST, PGPORT, PGUSER, PGPASSWORD and PGDATABASE")
			}
			env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
			config : PgCli.Config
			config = {
				host: env!("PGHOST", "127.0.0.1"),
				port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
				user: env!("PGUSER", "postgres"),
				database: env!("PGDATABASE", "shop"),
				password: env!("PGPASSWORD", ""),
			}
			Sql.connect!(PgCli.driver(config)).map_err(|Db(e)| Sql.error_text(e))
		},
	},
)
