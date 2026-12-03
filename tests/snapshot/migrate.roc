# Migrations for an app on basic-cli (05 §3.12, §9; 03 U5, Q4, Q8): copy this
# file, set `folder`, and put your schema in Blog.roc's place. The Roc schema
# is the source of truth. Each dialect has its own folder, db/postgres/ and
# db/sqlite/, with its snapshot (`schema.sql`, the text of the schema that its
# migrations make) and its migration files, which you review and commit.
#
#   roc tests/snapshot/migrate.roc -- plan 0002_name                    one file per dialect (KeepData)
#   roc tests/snapshot/migrate.roc -- plan 0002_name --drop             the same, and drop removed data
#   roc tests/snapshot/migrate.roc -- plan 0002_name --rename posts.title=headline
#   roc tests/snapshot/migrate.roc -- plan 0002_name --rename-table posts=articles
#   roc tests/snapshot/migrate.roc -- check                             exit 1 when the schema has changes that no file has
#   roc tests/snapshot/migrate.roc -- up app.sqlite                     apply the SQLite files (what an app does at start), then
#                                                                 `verify!`: what KeepData kept is printed as kept, other drift exits 1 (03 R76)
#   roc test tests/snapshot/migrate.roc                                 the snapshot check: CI runs it (scripts/snapshot_check.sh)
#
# After `plan`, read the warnings, write each value that a `-- reify: edit`
# line asks for and remove the line, then add the `import` lines that `plan`
# prints and the files to `pg_files` and `lite_files`. Run each `roc` from the
# repository root. An app applies the PostgreSQL files the same way, with
# `conn.migrate!(pg_migrations?)` on a connection of the PostgreSQL driver
# (adapters/basic-cli/PgCli.roc).
#
# A `--rename` names the table by its new name, after the `--rename-table`s.
#
# An app on basic-webserver with SQLite: run `up` with this tool (basic-cli,
# one connection) before the server starts, for example as a deploy step:
#
#   roc tests/snapshot/migrate.roc -- up app.sqlite && ./server
#
# Do not call `conn.migrate!` in the server's `init!`: its pool sets
# `PRAGMA foreign_keys = ON` on every connection, so the runner refuses each
# file that rebuilds a table (03 R50). The server may call `conn.verify!` at
# start, which only reads.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Path
import pf.Sqlite
import pf.Stdout
import pf.OsStr
import sql.Sql
import cli_sql.SqliteCli
import Blog
import "db/postgres/schema.sql" as pg_snapshot : Str
import "db/sqlite/schema.sql" as lite_snapshot : Str
import "db/postgres/migrations/0001_init.sql" as pg_0001_init : Str
import "db/sqlite/migrations/0001_init.sql" as lite_0001_init : Str

# ------------------------------------------------------------- the files

## The folder of the snapshots and the files, from where `roc` runs.
folder : Str
folder = "tests/snapshot/db"

## The files of each dialect, in order. Add each new one here and as an `import`.
pg_files : List((Str, Str))
pg_files = [("0001_init", pg_0001_init)]

lite_files : List((Str, Str))
lite_files = [("0001_init", lite_0001_init)]

pg_migrations : Try(List(Sql.Migration), [Db(Sql.Error)])
pg_migrations = pg_files.map_try(|(name, text)| Sql.migration(name, text))

lite_migrations : Try(List(Sql.Migration), [Db(Sql.Error)])
lite_migrations = lite_files.map_try(|(name, text)| Sql.migration(name, text))

# The snapshot check (03 Q4): CI fails when the schema has a change that no
# file has. One check per dialect (03 Q8).
expect Sql.check(pg_snapshot, Blog.pg_schema).is_ok()
expect Sql.check(lite_snapshot, Blog.lite_schema).is_ok()
expect pg_migrations.is_ok()
expect lite_migrations.is_ok()

# ------------------------------------------------------------- dev

## The options of `plan`.
Options : { mode : [KeepData, DropData], renames : List((Str, Str, Str)), tables : List((Str, Str)) }

## Writes the next file of each dialect and its new snapshot.
plan! : Str, Options => Try({}, Str)
plan! = |name, options| {
	mode = options.mode
	pg = renamed(Sql.plan(pg_snapshot, Blog.pg_schema), options)?
	lite = renamed(Sql.plan(lite_snapshot, Blog.lite_schema), options)?
	if pg.is_empty(mode) and lite.is_empty(mode) {
		return say!("The snapshots are the schema: no file to write.")
	}
	write_dialect!("postgres", name, pg.to_file(name, mode), pg.snapshot(mode), pg.warnings(mode))?
	write_dialect!("sqlite", name, lite.to_file(name, mode), lite.snapshot(mode), lite.warnings(mode))?
	say!("Review both files, then add:")?
	say!("    import \"db/postgres/migrations/${name}.sql\" as pg_${name} : Str")?
	say!("    import \"db/sqlite/migrations/${name}.sql\" as lite_${name} : Str")?
	say!("and (\"${name}\", pg_${name}) to `pg_files`, (\"${name}\", lite_${name}) to `lite_files`.")
}

## The plan with the table renames, then the column renames.
renamed : Try(Sql.Plan, [Db(Sql.Error)]), Options -> Try(Sql.Plan, Str)
renamed = |planned, options| {
	p = planned.map_err(db_text)?
	tabled = options.tables.fold_try(p, |acc, (from, to)| acc.renaming_table(from, to)).map_err(db_text)?
	options.renames.fold_try(tabled, |acc, (table, from, to)| acc.renaming(table, from, to)).map_err(db_text)
}

## A database error as text, without its tag.
db_text : [Db(Sql.Error)] -> Str
db_text = |Db(e)| Str.inspect(e)

write_dialect! : Str, Str, Str, Str, List(Sql.Warning) => Try({}, Str)
write_dialect! = |dialect, name, text, snapshot, warnings| {
	file = "${folder}/${dialect}/migrations/${name}.sql"
	if Path.unix(file).exists!().map_err(Str.inspect)? {
		return Err("${file} exists")
	}
	Path.unix(file).write_bytes!(text.to_utf8()).map_err(Str.inspect)?
	Path.unix("${folder}/${dialect}/schema.sql").write_bytes!(snapshot.to_utf8()).map_err(Str.inspect)?
	for w in warnings {
		say!("${dialect}: warning: ${Sql.warning_text(w)}")?
	}
	say!("Wrote ${file} and ${folder}/${dialect}/schema.sql.")
}

## Whether each snapshot is the schema.
check! : {} => Try({}, Str)
check! = |{}| {
	say!("postgres: ${checked(Sql.check(pg_snapshot, Blog.pg_schema))?}")?
	say!("sqlite: ${checked(Sql.check(lite_snapshot, Blog.lite_schema))?}")
}

checked : Try({ pending_drops : List(Str) }, [Db(Sql.Error)]) -> Try(Str, Str)
checked = |result| match result {
	Ok(agreed) if agreed.pending_drops.is_empty() => Ok("ok: the snapshot is the schema")
	Ok(agreed) => Ok("ok: the snapshot is the schema; kept and not in the schema: ${Str.join_with(agreed.pending_drops, ", ")}")
	Err(Db(Migration({ problem: Unplanned(statements), .. }))) => Err("the schema has changes that no file has; run `plan`:\n${Str.join_with(statements, "\n")}")
	Err(Db(e)) => Err(Str.inspect(e))
}

# ------------------------------------------------------------- deploy

## What an app does at start: apply the files that the database does not
## have, then compare the live schema with the Roc schema.
up! : Str => Try({}, Str)
up! = |path| {
	files = lite_migrations.map_err(Str.inspect)?
	db = Sqlite.open!(Path.unix(path), {}).map_err(Str.inspect)?
	conn : Sql.Conn(Blog.Lite)
	conn = Sql.connect!(SqliteCli.driver(db)).map_err(Str.inspect)?
	done = conn.migrate!(files).map_err(Str.inspect)?
	say!("ran ${Str.inspect(done.ran)}, recorded ${Str.inspect(done.adopted)}, newer ${Str.inspect(done.ahead)}")?
	drift = conn.verify!(Blog.lite_schema).map_err(Str.inspect)?
	agreed = Sql.check(lite_snapshot, Blog.lite_schema).map_err(Str.inspect)?
	lines = deployed(Sql.kept_drift(drift, agreed.pending_drops))?
	for line in lines {
		say!(line)?
	}
	Ok({})
}

## What `up` says after `verify!` (03 R76): what `KeepData` kept is printed and
## passes, and so is a default or check that `verify!` cannot read (03 R222);
## any other drift fails.
deployed : { kept : List(Sql.Drift), not_compared : List(Sql.Drift), other : List(Sql.Drift) } -> Try(List(Str), Str)
deployed = |split| {
	kept = split.kept.map(|d| "kept (KeepData): ${Sql.drift_text(d)}").concat(split.not_compared.map(Sql.drift_text))
	if !split.other.is_empty() {
		Err(Str.join_with(kept.append("the database differs from the schema:").concat(split.other.map(Sql.drift_text)), "\n"))
	} else {
		Ok(kept.append("the database is the schema"))
	}
}

expect deployed(Sql.kept_drift([], [])) == Ok(["the database is the schema"])
expect deployed(Sql.kept_drift([ExtraColumn({ table: "posts", column: "title" }), ExtraTable("old")], ["posts.title", "old"])).map_ok(|ls| ls.len()) == Ok(3)
expect deployed(Sql.kept_drift([ExtraColumn({ table: "posts", column: "title" })], [])).is_err()
expect deployed(Sql.kept_drift([MissingTable("tags"), ExtraTable("old")], ["old"])).is_err()
expect deployed(Sql.kept_drift([NotCompared({ table: "posts", what: "the default of `title`", text: "x ~~ y" })], [])).map_ok(|ls| ls.len()) == Ok(2)
expect deployed(Sql.kept_drift([ExtraCheck({ table: "posts", name: "posts_title_check", check: "length(title) > 0", columns: ["title"] })], ["posts.title"])).is_ok()
expect deployed(Sql.kept_drift([DefaultChanged({ table: "posts", column: "score", expected: "0", found: "1" })], ["posts.title"])).is_err()

say! : Str => Try({}, Str)
say! = |line| Stdout.line!(line).map_err(Str.inspect)

## `table.from=to`, as a rename.
rename_of : Str -> Try((Str, Str, Str), Str)
rename_of = |text| match text.split_first(".") {
	Ok(t) =>
		match t.after.split_first("=") {
			Ok(c) => Ok((t.before, c.before, c.after))
			Err(_) => Err("a rename is table.from=to: ${text}")
		}
	Err(_) => Err("a rename is table.from=to: ${text}")
}

## `old=new`, as a table rename.
table_rename_of : Str -> Try((Str, Str), Str)
table_rename_of = |text| match text.split_first("=") {
	Ok(t) if t.before != "" and t.after != "" => Ok((t.before, t.after))
	_ => Err("a table rename is old=new: ${text}")
}

usage : Str
usage = "usage: plan NAME [--drop] [--rename table.from=to].. [--rename-table old=new].. | check | up FILE.sqlite"

## The options after `plan NAME`.
options_of : List(Str) -> Try(Options, Str)
options_of = |rest| {
	var $options = { mode: KeepData, renames: [], tables: [] }
	var $next = Flag
	for a in rest {
		match $next {
			Column => {
				$options = { ..$options, renames: $options.renames.append(rename_of(a)?) }
				$next = Flag
			}
			Table => {
				$options = { ..$options, tables: $options.tables.append(table_rename_of(a)?) }
				$next = Flag
			}
			Flag =>
				match a {
					"--drop" => {
						$options = { ..$options, mode: DropData }
					}
					"--rename" => {
						$next = Column
					}
					"--rename-table" => {
						$next = Table
					}
					_ => return Err("`${a}`: ${usage}")
				}
		}
	}
	match $next {
		Flag => Ok($options)
		_ => Err("a value is missing after the last option: ${usage}")
	}
}

main! = |args| {
	texts = args.drop_first(1).map(|a| a.to_str_try() ?? "")
	done = match texts {
		["plan", name, .. as rest] =>
			match options_of(rest) {
				Ok(options) => plan!(name, options)
				Err(e) => Err(e)
			}
		["check"] => check!({})
		["up", path] => up!(path)
		_ => Err(usage)
	}
	match done {
		Ok({}) => Ok({})
		Err(problem) => {
			_ = Stdout.line!("error: ${problem}")
			Err(Exit(1))
		}
	}
}

# The options of `plan`.
expect options_of([]) == Ok({ mode: KeepData, renames: [], tables: [] })
expect options_of(["--drop", "--rename-table", "posts=articles", "--rename", "articles.title=headline"]) == Ok({ mode: DropData, renames: [("articles", "title", "headline")], tables: [("posts", "articles")] })
expect options_of(["--rename-table"]).is_err()
expect options_of(["--rename-table", "posts"]).is_err()
expect options_of(["posts.title=headline"]).is_err()
