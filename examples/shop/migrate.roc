# The migration tool of the shop app (PostgreSQL; the tool runs on basic-cli,
# the app on basic-webserver). Copy it into your app with its db/ folder and
# Migrations.roc, set `folder`, and import your schema module in the place of
# Shop.roc. The Roc schema is the source of truth: db/schema.sql is
# the snapshot (the DDL text of the schema that the files make), and
# db/migrations/ holds the files that `plan` writes, which you review and
# commit.
#
#   roc examples/shop/migrate.roc -- plan 0003_name              the next file (KeepData)
#   roc examples/shop/migrate.roc -- plan 0003_name --drop       the same, and drop removed data
#   roc examples/shop/migrate.roc -- plan 0003_name --rename products.name=title
#   roc examples/shop/migrate.roc -- plan 0003_name --rename-table order_lines=items
#   roc examples/shop/migrate.roc -- check                       exit 1 when the schema has changes that no file has
#   roc examples/shop/migrate.roc -- up                          apply the files the database does not have, then
#                                                                compare the database with the schema (`verify!`)
#   roc test examples/shop/migrate.roc                           the snapshot check that CI runs
#
# `up` logs in with PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER
# (postgres), PGPASSWORD (empty) and PGDATABASE (shop). The server applies the
# same files at start; a deploy can run `up` first, so that a failed file
# stops the deploy before the server starts.
#
# After `plan`, read the warnings, write each value that a `-- reify: edit`
# line asks for and remove the line, then add the `import` line that `plan`
# prints and the file to `files` in Migrations.roc, which the app imports too.
# Run each `roc` from the repository root.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Env
import pf.Path
import pf.Stdout
import pf.OsStr
import sql.Sql
import cli_sql.PgCli
import Shop
import Migrations

# ------------------------------------------------------------- the files

## The folder of the snapshot and the files, from where `roc` runs.
folder : Str
folder = "examples/shop/db"

## The snapshot and the files are in Migrations.roc, which the app imports too.
snapshot : Str
snapshot = Migrations.snapshot

# The snapshot check: CI fails when the schema has a change that no file has.
expect Sql.check(snapshot, Shop.schema).is_ok()
expect Migrations.all.is_ok()

# ------------------------------------------------------------- dev

## The options of `plan`.
Options : { mode : [KeepData, DropData], renames : List((Str, Str, Str)), tables : List((Str, Str)) }

## Writes the next file and the new snapshot.
plan! : Str, Options => Try({}, Str)
plan! = |name, options| {
	mode = options.mode
	p = renamed(Sql.plan(snapshot, Shop.schema), options)?
	if p.is_empty(mode) {
		return say!("The snapshot is the schema: no file to write.")
	}
	file = "${folder}/migrations/${name}.sql"
	if Path.unix(file).exists!().map_err(Str.inspect)? {
		return Err("${file} exists")
	}
	Path.unix(file).write_bytes!(p.to_file(name, mode).to_utf8()).map_err(Str.inspect)?
	Path.unix("${folder}/schema.sql").write_bytes!(p.snapshot(mode).to_utf8()).map_err(Str.inspect)?
	for w in p.warnings(mode) {
		say!("warning: ${Sql.warning_text(w)}")?
	}
	say!("Wrote ${file} and ${folder}/schema.sql. Review the file, then add to Migrations.roc:")?
	say!("    import \"db/migrations/${name}.sql\" as m_${name} : Str")?
	say!("and (\"${name}\", m_${name}) to `files`.")
}

## The plan with the table renames, then the column renames.
renamed : Try(Sql.Plan, Sql.Error), Options -> Try(Sql.Plan, Str)
renamed = |planned, options| {
	p = planned.map_err(Str.inspect)?
	tabled = options.tables.fold_try(p, |acc, (from, to)| acc.renaming_table(from, to)).map_err(Str.inspect)?
	options.renames.fold_try(tabled, |acc, (table, from, to)| acc.renaming(table, from, to)).map_err(Str.inspect)
}

## Whether the snapshot is the schema.
check! : {} => Try({}, Str)
check! = |{}| say!(checked(Sql.check(snapshot, Shop.schema))?)

checked : Try({ pending_drops : List(Str) }, Sql.Error) -> Try(Str, Str)
checked = |result| match result {
	Ok(agreed) if agreed.pending_drops.is_empty() => Ok("ok: the snapshot is the schema")
	Ok(agreed) => Ok("ok: the snapshot is the schema; kept and not in the schema: ${Str.join_with(agreed.pending_drops, ", ")}")
	Err(Migration({ problem: Unplanned(statements), .. })) => Err("the schema has changes that no file has; run `plan`:\n${Str.join_with(statements, "\n")}")
	Err(e) => Err(Str.inspect(e))
}

# ------------------------------------------------------------- deploy

## Apply the files that the database does not have, then compare the
## database with the Roc schema. The app does the same at start.
up! : {} => Try({}, Str)
up! = |{}| {
	list = Migrations.all.map_err(Str.inspect)?
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	config : PgCli.Config
	config = {
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database: env!("PGDATABASE", "shop"),
		password: env!("PGPASSWORD", ""),
	}
	conn : Sql.Conn(Shop.Pg)
	conn = Sql.connect!(PgCli.driver(config)).map_err(Str.inspect)?
	done = conn.migrate!(list).map_err(Str.inspect)?
	say!("ran ${Str.inspect(done.ran)}, recorded ${Str.inspect(done.adopted)}, newer ${Str.inspect(done.ahead)}")?
	drift = conn.verify!(Shop.schema).map_err(Str.inspect)?
	agreed = Sql.check(snapshot, Shop.schema).map_err(Str.inspect)?
	split = Sql.kept_drift(drift, agreed.pending_drops)
	for d in split.kept {
		say!("kept (KeepData): ${Sql.drift_text(d)}")?
	}
	for d in split.not_compared {
		say!(Sql.drift_text(d))?
	}
	conn.close!()
	if split.other.is_empty() {
		say!("the database is the schema")
	} else {
		Err("the database differs from the schema:\n${Str.join_with(split.other.map(Sql.drift_text), "\n")}")
	}
}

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
usage = "usage: plan NAME [--drop] [--rename table.from=to].. [--rename-table old=new].. | check | up"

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

## The arguments: `roc migrate.roc -- up ..` passes `--` first, a built
## binary does not.
arguments : List(OsStr) -> List(Str)
arguments = |args| match args.map(|a| a.to_str_try() ?? "") {
	["--", .. as rest] => rest
	texts => texts
}

main! = |args| {
	done = match arguments(args) {
		["plan", name, .. as rest] =>
			match options_of(rest) {
				Ok(options) => plan!(name, options)
				Err(e) => Err(e)
			}
		["check"] => check!({})
		["up"] => up!({})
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

expect options_of([]) == Ok({ mode: KeepData, renames: [], tables: [] })
expect options_of(["--drop", "--rename", "products.name=title"]) == Ok({ mode: DropData, renames: [("products", "name", "title")], tables: [] })
expect options_of(["--rename-table"]).is_err()
