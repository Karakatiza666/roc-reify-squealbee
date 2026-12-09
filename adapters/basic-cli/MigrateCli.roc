import pf.OsStr
import pf.Path
import pf.Stdout
import sql.Sql
import sql.Dialect
import Import
import PgImport
import SqliteImport
import DuckImport
import MyImport
import MsImport

## The migration tool of an app (05 §9, 03 R275): the commands that plan,
## check and apply the migration files, for an app's `migrate.roc` on
## basic-cli. The app gives its schema, its files and how to connect:
##
## ```roc
## main! = |args| MigrateCli.main!(args, {
## 	folder: "db",
## 	module_file: "Migrations.roc",
## 	schema: AppDb.schema,
## 	snapshot: Migrations.snapshot,
## 	files: Migrations.files,
## 	connect!: |rest| ...,
## })
## ```
##
## | Command | What it does |
## | --- | --- |
## | `plan NAME` (`--drop`, `--rename t.from=to`, `--rename-table old=new`; a table of a schema is `schema.t`) | Writes the next file `<folder>/migrations/NAME.sql` and the new snapshot `<folder>/schema.sql`, then writes the module again with the file in it. A NAME that does not start with a digit gets the next number: `plan add_tags` writes `0003_add_tags` |
## | `check` | Exits 1 when the schema has a change that no file has, or when the module does not list the folder's files |
## | `files` | Writes the module again from the folder's files (after a file is removed or renamed by hand) |
## | `squash NAME` | One file in the place of all of them, planned from an empty database, whose header names the files it replaces; removes those files and writes the module again |
## | `up ARGS..` | Connects with `connect!(ARGS)`, applies the files the database does not have, then compares the database with the schema (`verify!`) |
## | `verify ARGS..` | Connects and compares, and applies nothing |
## | `import NAME ARGS..` (`--schema S`, repeatable; not on SQLite; `--plain-keys`) | Reads the catalog of the session's schema and of each `S` (every dialect, 03 R412), and writes the Roc module `NAME` (a path such as `Schema.roc`, which must not exist): per table a row type, an insert type and a `define()` chain; per enum and domain a type and `Postgres.native_types` (MySQL: `Mysql.enum_type`). A table with a one-column primary key has a nominal row whose key names it (`Sql.Key(Schema.People)`), and its foreign keys that type (26 R526); `--plain-keys` writes alias rows and plain key columns. What it cannot write is listed at the top of the module and printed |
## | `adopt NAME ARGS..` (`--accept-drift`) | Records the file `<folder>/migrations/NAME.sql` in the history without running it (`conn.adopt!`), after `verify!` finds the database equal to the schema; with drift it prints it and refuses, unless `--accept-drift` |
##
## The module (`module_file`, such as `Migrations.roc`) is written by the tool:
## it imports the snapshot and each file (Roc reads no folder at build time,
## so the list is code), and gives `snapshot`, `files` and `all`, which the
## app applies at start. It imports the package as `sql`. Paths are from
## where `roc` runs; `folder` is inside the module's folder.
MigrateCli :: [].{

	## What the tool of an app needs: the folder of the snapshot and the
	## files, the module that lists them, the schema, the module's snapshot
	## and files, and a connection from the arguments after `up` or `verify`.
	Tool(db) : {
		folder : Str,
		module_file : Str,
		schema : List(Sql.Defined(db)),
		snapshot : Str,
		files : List((Str, Str)),
		connect! : List(Str) => Try(Sql.Conn(db), Str),
	}

	## Runs the command in `args` (`roc migrate.roc -- up ..` passes `--`
	## first, a built binary does not). A failure prints `error: ..` and exits 1.
	main! : List(OsStr), MigrateCli.Tool(Sql.Db(d, c)) => Try({}, [Exit(I32)]) where [d.Sql.Dialect]
	main! = |args, tool| {
		done = match arguments(args) {
			["plan", name, .. as rest] =>
				match options_of(rest) {
					Ok(options) => plan!(tool, name, options)
					Err(e) => Err(e)
				}
			["check"] => check!(tool)
			["files"] => files!(tool)
			["squash", name] => squash!(tool, name)
			["up", .. as rest] => up!(tool, rest, Apply)
			["verify", .. as rest] => up!(tool, rest, Compare)
			["import", path, .. as rest] => import!(tool, path, rest)
			["adopt", name, .. as rest] => adopt!(tool, name, rest)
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

	## The module's text for the files `names` (in order): what `plan`,
	## `files` and `squash` write. `rel` is the folder from the module's folder.
	module_text : Str, Str, List(Str) -> Try(Str, Str)
	module_text = |module_name, rel, names| {
		aliases = names.map_try(alias_of)?
		import_lines = names.map_with_index(|n, i| "import \"${rel}/migrations/${n}.sql\" as ${aliases.get(i) ?? ""} : Str\n")
		entries = names.map_with_index(|n, i| "\t\t(\"${n}\", ${aliases.get(i) ?? ""}),\n")
		list = if (names.is_empty()) "\tfiles = []\n" else "\tfiles = [\n${Str.join_with(entries, "")}\t]\n"
		lines = [
			"# Written by the migration tool (MigrateCli: `plan`, `files`, `squash`);\n",
			"# do not edit. The snapshot and the migration files of ${rel}/, for the tool\n",
			"# and for the app, which applies them at start.\n",
			"import sql.Sql\n",
			"import \"${rel}/schema.sql\" as snapshot_text : Str\n",
			Str.join_with(import_lines, ""),
			"\n",
			"${module_name} :: [].{\n",
			"\n",
			"\t## The snapshot: the DDL text of the schema that the files make.\n",
			"\tsnapshot : Str\n",
			"\tsnapshot = snapshot_text\n",
			"\n",
			"\t## The files, in order.\n",
			"\tfiles : List((Str, Str))\n",
			list,
			"\n",
			"\t## The files, parsed. An error names a file that is not a migration.\n",
			"\tall : Try(List(Sql.Migration), [Db(Sql.Error)])\n",
			"\tall = ${module_name}.files.map_try(|(name, text)| Sql.migration(name, text))\n",
			"}\n",
		]
		Ok(Str.join_with(lines, ""))
	}

	## The module name of a path that `import` writes: `db/Schema.roc` is
	## `Schema`, a capital and then letters and digits.
	module_name_of : Str -> Try(Str, Str)
	module_name_of = |path| {
		base = match path.split_last("/") {
			Ok(x) => x.after
			Err(_) => path
		}
		name = base.drop_suffix(".roc")
		ok = match name.to_utf8() {
			[first, ..] if first >= 'A' and first <= 'Z' => name.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9'))
			_ => Bool.False
		}
		if (ok and base.ends_with(".roc")) Ok(name) else Err("`${path}`: the module is a `.roc` file whose name is a capital and then letters and digits, such as Schema.roc")
	}

	## The catalog requests of `import` (03 R412) on the dialect `dialect`
	## (its spec's name: `postgres`, `sqlite`, `duckdb`, `mysql`, `mssql`),
	## for the session's schema and the schemas `schemas` (`--schema`; none
	## on SQLite). Each is a text that the app's driver runs as raw rows
	## (`Sql.Unchecked.rows`); `import_module` reads their rows.
	import_requests : Str, List(Str) -> Try(List(Str), Str)
	import_requests = |dialect, schemas| match dialect {
		"postgres" => PgImport.requests(schemas)
		"sqlite" => SqliteImport.requests(schemas)
		"duckdb" => DuckImport.requests(schemas)
		"mysql" => MyImport.requests(schemas)
		"mssql" => MsImport.requests(schemas)
		_ => Err("`import` has no catalog reader for the dialect ${dialect}")
	}

	## The module `module_name` that `import` writes, from the rows of the
	## replies to `import_requests(dialect, schemas)`, in order: its text,
	## what it could not write (also listed at its top), and how many
	## tables, enums and domains it read.
	import_module : Str, Str, List(Str), List(List(Dialect.Row)) -> Try({ text : Str, unwritten : List(Str), tables : U64, enums : U64, domains : U64 }, Str)
	import_module = |dialect, module_name, schemas, replies| MigrateCli.import_module_with(dialect, module_name, schemas, replies, { typed_keys: Bool.True })

	## As `import_module`; `typed_keys` false is `--plain-keys` (26 R526).
	import_module_with : Str, Str, List(Str), List(List(Dialect.Row)), { typed_keys : Bool } -> Try({ text : Str, unwritten : List(Str), tables : U64, enums : U64, domains : U64 }, Str)
	import_module_with = |dialect, module_name, schemas, replies, opts| {
		(profile, catalog) = match dialect {
			"postgres" => (PgImport.profile, PgImport.read(replies))
			"sqlite" => (SqliteImport.profile, SqliteImport.read(schemas, replies)?)
			"duckdb" => (DuckImport.profile, DuckImport.read(schemas, replies)?)
			"mysql" => (MyImport.profile, MyImport.read(schemas, replies)?)
			"mssql" => (MsImport.profile, MsImport.read(schemas, replies)?)
			_ => return Err("`import` has no catalog reader for the dialect ${dialect}")
		}
		out = Import.module_text_with(profile, module_name, schemas, catalog, opts)
		Ok({ text: out.text, unwritten: out.unwritten, tables: catalog.tables.len(), enums: catalog.enums.len(), domains: catalog.domains.len() })
	}

	## The name of the next file: `name` when it starts with a digit, else
	## the next number of `names` (four digits), `_`, and `name`.
	next_name : List(Str), Str -> Str
	next_name = |names, name| {
		if leading_digits(name) != "" {
			name
		} else {
			last = names.map(|n| U64.from_str(leading_digits(n)) ?? 0).fold(0, |a, b| if (b > a) b else a)
			"${padded(last + 1)}_${name}"
		}
	}
}

## The options of `plan`.
Options : { mode : [KeepData, DropData], renames : List((Str, Str, Str)), tables : List((Str, Str)) }

usage : Str
usage = "usage: plan NAME [--drop] [--rename table.from=to].. [--rename-table old=new].. | check | files | squash NAME | up [ARGS].. | verify [ARGS].. | import MODULE.roc [--schema S].. [--plain-keys] [ARGS].. | adopt NAME [--accept-drift] [ARGS].."

## Writes the next file, the new snapshot and the module.
plan! : MigrateCli.Tool(Sql.Db(d, c)), Str, Options => Try({}, Str) where [d.Sql.Dialect]
plan! = |tool, given, options| {
	mode = options.mode
	p = renamed(Sql.plan(tool.snapshot, tool.schema), options)?
	if p.is_empty(mode) {
		return say!("The snapshot is the schema: no file to write.")
	}
	on_disk = listed!(tool)?
	name = MigrateCli.next_name(on_disk, given)
	file = "${tool.folder}/migrations/${name}.sql"
	if Path.unix(file).exists!().map_err(Str.inspect)? {
		return Err("${file} exists")
	}
	match on_disk.last() {
		Ok(last) if !before(last, name) => return Err("`${name}` sorts before `${last}`: the runner applies the files in the order of their names")
		_ => {}
	}
	_ = MigrateCli.module_text("M", ".", [name])?
	write!(file, p.to_file(name, mode))?
	write!("${tool.folder}/schema.sql", p.snapshot(mode))?
	for w in p.warnings(mode) {
		say!("warning: ${Sql.warning_text(w)}")?
	}
	write_module!(tool, on_disk.append(name))?
	say!("Wrote ${file}, ${tool.folder}/schema.sql and ${tool.module_file}. Review the file: write each value that a `-- reify: edit` line asks for, and remove the line.")
}

## The plan with the table renames, then the column renames.
renamed : Try(Sql.Plan, [Db(Sql.Error)]), Options -> Try(Sql.Plan, Str)
renamed = |planned, options| {
	p = planned.map_err(db_text)?
	tabled = options.tables.fold_try(p, |acc, (from, to)| acc.renaming_table(from, to)).map_err(db_text)?
	options.renames.fold_try(tabled, |acc, (table, from, to)| acc.renaming(table, from, to)).map_err(db_text)
}

## The text of a database error (`Sql.error_text`, 03 R496).
db_text : [Db(Sql.Error)] -> Str
db_text = |Db(e)| Sql.error_text(e)

## Whether the snapshot is the schema, and the module lists the folder's files.
check! : MigrateCli.Tool(Sql.Db(d, c)) => Try({}, Str) where [d.Sql.Dialect]
check! = |tool| {
	text = checked(Sql.check(tool.snapshot, tool.schema))?
	on_disk = listed!(tool)?
	in_module = tool.files.map(|(n, _)| n)
	if on_disk != in_module {
		return Err("${tool.module_file} lists ${names_text(in_module)}, the folder has ${names_text(on_disk)}; run `files`")
	}
	say!(text)
}

checked : Try({ pending_drops : List(Str) }, [Db(Sql.Error)]) -> Try(Str, Str)
checked = |result| match result {
	Ok(agreed) if agreed.pending_drops.is_empty() => Ok("ok: the snapshot is the schema")
	Ok(agreed) => Ok("ok: the snapshot is the schema; kept and not in the schema: ${Str.join_with(agreed.pending_drops, ", ")}")
	Err(Db(Migration({ problem: Unplanned(statements), .. }))) => Err("the schema has changes that no file has; run `plan`:\n${Str.join_with(statements, "\n")}")
	Err(Db(e)) => Err(Sql.error_text(e))
}

## Writes the module again from the folder's files.
files! : MigrateCli.Tool(Sql.Db(d, c)) => Try({}, Str) where [d.Sql.Dialect]
files! = |tool| {
	on_disk = listed!(tool)?
	write_module!(tool, on_disk)?
	say!("Wrote ${tool.module_file}: ${names_text(on_disk)}")
}

## One file in the place of all: planned from an empty database to the
## schema, with the names it replaces. Only when the snapshot is the schema
## and no `KeepData` file kept a table or a column (a database that applied
## the files has it; one that runs the squashed file would not).
squash! : MigrateCli.Tool(Sql.Db(d, c)), Str => Try({}, Str) where [d.Sql.Dialect]
squash! = |tool, given| {
	agreed = match Sql.check(tool.snapshot, tool.schema) {
		Ok(a) => a
		Err(e) => return checked(Err(e)).map_ok(|_| {})
	}
	if !agreed.pending_drops.is_empty() {
		return Err("a KeepData file kept ${Str.join_with(agreed.pending_drops, ", ")}: plan a file with --drop first, so that the squashed file makes the same database")
	}
	on_disk = listed!(tool)?
	if on_disk.is_empty() {
		return Err("no file to squash")
	}
	name = MigrateCli.next_name(on_disk, given)
	if on_disk.contains(name) {
		return Err("`${name}` is one of the files it replaces")
	}
	p = Sql.plan("", tool.schema).map_err(db_text)?.replacing(on_disk)
	_ = MigrateCli.module_text("M", ".", [name])?
	write!("${tool.folder}/migrations/${name}.sql", p.to_file(name, KeepData))?
	write!("${tool.folder}/schema.sql", p.snapshot(KeepData))?
	for old in on_disk {
		Path.unix("${tool.folder}/migrations/${old}.sql").delete!().map_err(Str.inspect)?
	}
	write_module!(tool, [name])?
	say!("Wrote ${tool.folder}/migrations/${name}.sql in the place of ${names_text(on_disk)}, and ${tool.module_file}. A statement written by hand in those files (a plugin's setup, an edit) is not in it: copy it over before you commit.")
}

## Apply (`up`) or only compare (`verify`), then print what `verify!` found:
## what a `KeepData` file kept and what it could not compare, and fail on
## other drift.
up! : MigrateCli.Tool(Sql.Db(d, c)), List(Str), [Apply, Compare] => Try({}, Str) where [d.Sql.Dialect]
up! = |tool, rest, what| {
	list = tool.files.map_try(|(name, text)| Sql.migration(name, text)).map_err(db_text)?
	connect! = tool.connect!
	conn = connect!(rest)?
	match what {
		Apply => {
			done = conn.migrate!(list).map_err(db_text)?
			say!("ran ${Str.inspect(done.ran)}, recorded ${Str.inspect(done.adopted)}, newer ${Str.inspect(done.ahead)}")?
		}
		Compare => {}
	}
	drift = conn.verify!(tool.schema).map_err(db_text)?
	agreed = Sql.check(tool.snapshot, tool.schema).map_err(db_text)?
	conn.close!()
	split = Sql.kept_drift(drift, agreed.pending_drops)
	for d in split.kept {
		say!("kept (KeepData): ${Sql.drift_text(d)}")?
	}
	for d in split.not_compared {
		say!(Sql.drift_text(d))?
	}
	if split.other.is_empty() {
		say!("the database is the schema")
	} else {
		Err("the database differs from the schema:\n${Str.join_with(split.other.map(Sql.drift_text), "\n")}")
	}
}

## Reads the catalog of the database and writes the module `path` (03
## R306, R412); prints what it could not write.
import! : MigrateCli.Tool(Sql.Db(d, c)), Str, List(Str) => Try({}, Str) where [d.Sql.Dialect]
import! = |tool, path, rest| {
	D : d
	dialect = D.sql_config({}).spec().name
	module_name = MigrateCli.module_name_of(path)?
	plain = rest.contains("--plain-keys")
	(schemas, args) = schema_options(rest.drop_if(|a| a == "--plain-keys"))?
	requests = MigrateCli.import_requests(dialect, schemas)?
	if Path.unix(path).exists!().map_err(Str.inspect)? {
		return Err("${path} exists: `import` writes a new module; remove it or name another")
	}
	connect! = tool.connect!
	conn = connect!(args)?
	var $replies = []
	for text in requests {
		got = conn.run!(raw_rows(text))
		match got {
			Ok(r) => {
				$replies = $replies.append(r.rows)
			}
			Err(Db(e)) => {
				conn.close!()
				return Err("the catalog: ${Sql.error_text(e)}")
			}
		}
	}
	conn.close!()
	out = MigrateCli.import_module_with(dialect, module_name, schemas, $replies, { typed_keys: !plain })?
	write!(path, out.text)?
	for n in out.unwritten {
		say!("not written: ${n}")?
	}
	say!("Wrote ${path}: ${out.tables.to_str()} tables, ${out.enums.to_str()} enums, ${out.domains.to_str()} domains; ${out.unwritten.len().to_str()} items not written (listed at its top). Next: `plan NAME`, then `adopt NAME`.")
}

## An unchecked statement of the importer's text, whose rows are read as they come.
raw_rows : Str -> Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows) where [d.Sql.Dialect]
raw_rows = |text| Sql.Unchecked.rows(Sql.Unchecked.pieces([Text(text)]))

## The `--schema S` options, and the other arguments (for `connect!`).
schema_options : List(Str) -> Try((List(Str), List(Str)), Str)
schema_options = |rest| {
	var $schemas = []
	var $args = []
	var $next = Arg
	for a in rest {
		match $next {
			Schema => {
				$schemas = $schemas.append(a)
				$next = Arg
			}
			Arg =>
				if a == "--schema" {
					$next = Schema
				} else {
					$args = $args.append(a)
				}
		}
	}
	match $next {
		Arg => Ok(($schemas, $args))
		Schema => Err("a schema name is missing after `--schema`")
	}
}

## Records the file `NAME` without running it, after `verify!` (03 R306).
adopt! : MigrateCli.Tool(Sql.Db(d, c)), Str, List(Str) => Try({}, Str) where [d.Sql.Dialect]
adopt! = |tool, name, rest| {
	accept = rest.contains("--accept-drift")
	args = rest.keep_if(|a| a != "--accept-drift")
	file = "${tool.folder}/migrations/${name}.sql"
	text = Path.unix(file).read_utf8!().map_err(|e| "cannot read ${file}: ${Str.inspect(e)}")?
	migration = Sql.migration(name, text).map_err(db_text)?
	connect! = tool.connect!
	conn = connect!(args)?
	drift = match conn.verify!(tool.schema) {
		Ok(d) => d
		Err(Db(e)) => {
			conn.close!()
			return Err(Sql.error_text(e))
		}
	}
	split = Sql.kept_drift(drift, [])
	for d in split.not_compared {
		say!(Sql.drift_text(d))?
	}
	for d in split.other {
		say!("drift: ${Sql.drift_text(d)}")?
	}
	if !split.other.is_empty() and !accept {
		conn.close!()
		return Err("the database differs from the schema (above): make them equal, or record the file anyway with --accept-drift")
	}
	adopted = conn.adopt!(migration)
	conn.close!()
	_ = adopted.map_err(db_text)?
	say!("Recorded ${name} in the history of the database; none of its statements ran.")
}

## The names of the `.sql` files in the folder's `migrations/`, in order.
listed! : MigrateCli.Tool(db) => Try(List(Str), Str)
listed! = |tool| {
	dir = "${tool.folder}/migrations"
	if !(Path.unix(dir).exists!().map_err(Str.inspect)?) {
		Path.unix(dir).create_all!().map_err(|e| "cannot make ${dir}: ${Str.inspect(e)}")?
	}
	paths = Path.unix(dir).list!().map_err(|e| "cannot list ${dir}: ${Str.inspect(e)}")?
	names = paths.keep_oks(
		|p| match p.filename().map_ok(|f| f.display().split_last(".sql")) {
			Ok(Ok(x)) if x.after == "" and x.before != "" => Ok(x.before)
			_ => Err(NotSql)
		},
	)
	Ok(sorted_names(names))
}

## Writes the module for the files `names`.
write_module! : MigrateCli.Tool(db), List(Str) => Try({}, Str)
write_module! = |tool, names| {
	base = match tool.module_file.split_last("/") {
		Ok(x) => x.after
		Err(_) => tool.module_file
	}
	module_name = base.drop_suffix(".roc")
	rel = relative(tool.module_file, tool.folder)?
	write!(tool.module_file, MigrateCli.module_text(module_name, rel, names)?)
}

## The folder from the module's folder: `examples/tasks/db` from
## `examples/tasks/Migrations.roc` is `db`.
relative : Str, Str -> Try(Str, Str)
relative = |module_path, folder| match module_path.split_last("/") {
	Ok(x) if folder.starts_with("${x.before}/") => Ok(folder.drop_prefix("${x.before}/"))
	Ok(x) => Err("the folder ${folder} is not inside ${x.before}/, the folder of the module ${module_path}")
	Err(_) => Ok(folder)
}

write! : Str, Str => Try({}, Str)
write! = |path, text| Path.unix(path).write_bytes!(text.to_utf8()).map_err(Str.inspect)

say! : Str => Try({}, Str)
say! = |line| Stdout.line!(line).map_err(Str.inspect)

names_text : List(Str) -> Str
names_text = |names| if (names.is_empty()) "no file" else Str.join_with(names, ", ")

## The import name of a file: `m_` and the name, with `-` and `.` as `_`.
alias_of : Str -> Try(Str, Str)
alias_of = |name| {
	ok = name.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '-' or b == '.')
	if ok and !name.is_empty() {
		Ok("m_${name.replace_each("-", "_").replace_each(".", "_").with_ascii_lowercased()}")
	} else {
		Err("a file's name has only letters, digits, `_`, `-` and `.`: `${name}`")
	}
}

## The digits at the start of a name.
leading_digits : Str -> Str
leading_digits = |name| {
	var $n = 0
	for b in name.to_utf8() {
		if b < '0' or b > '9' {
			break
		}
		$n = $n + 1
	}
	Str.from_utf8(name.to_utf8().take_first($n)) ?? ""
}

## A number in four digits at least.
padded : U64 -> Str
padded = |n| {
	digits = n.to_str()
	width = digits.count_utf8_bytes()
	if (width >= 4) digits else "0".repeat(4 - width).concat(digits)
}

## The names in byte order, stable: an insertion sort written as loops, since a
## `List.sort_with` brings the builtin sort into the tool (08 §7 item 5).
sorted_names : List(Str) -> List(Str)
sorted_names = |names| {
	var $out = []
	for name in names {
		var $next = []
		var $placed = Bool.False
		for x in $out {
			if !$placed and before(name, x) {
				$next = $next.append(name)
				$placed = Bool.True
			}
			$next = $next.append(x)
		}
		if !$placed {
			$next = $next.append(name)
		}
		$out = $next
	}
	$out
}

## Byte order: the order of the runner.
order : Str, Str -> [Before, Same, After]
order = |a, b| if (a == b) Same else if (before(a, b)) Before else After

before : Str, Str -> Bool
before = |a, b| {
	x = a.to_utf8()
	y = b.to_utf8()
	var $i = 0
	while $i < x.len() and $i < y.len() {
		p = x.get($i) ?? 0
		q = y.get($i) ?? 0
		if p != q {
			return p < q
		}
		$i = $i + 1
	}
	x.len() < y.len()
}

## `table.from=to`, as a rename. A table of a schema is `schema.table`: the
## column is after the last `.` before the `=` (03 R304).
rename_of : Str -> Try((Str, Str, Str), Str)
rename_of = |text| match text.split_first("=") {
	Ok(c) =>
		match c.before.split_last(".") {
			Ok(t) if t.before != "" and t.after != "" => Ok((t.before, t.after, c.after))
			_ => Err("a rename is table.from=to: ${text}")
		}
	Err(_) => Err("a rename is table.from=to: ${text}")
}

## `old=new`, as a table rename.
table_rename_of : Str -> Try((Str, Str), Str)
table_rename_of = |text| match text.split_first("=") {
	Ok(t) if t.before != "" and t.after != "" => Ok((t.before, t.after))
	_ => Err("a table rename is old=new: ${text}")
}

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

expect options_of([]) == Ok({ mode: KeepData, renames: [], tables: [] })
expect options_of(["--drop", "--rename", "tasks.title=summary", "--rename-table", "a=b"]) == Ok({ mode: DropData, renames: [("tasks", "title", "summary")], tables: [("a", "b")] })
expect options_of(["--rename", "app.tasks.title=summary", "--rename-table", "app.a=audit.a"]) == Ok({ mode: KeepData, renames: [("app.tasks", "title", "summary")], tables: [("app.a", "audit.a")] })
expect options_of(["--rename-table"]).is_err()
expect options_of(["--fast"]).is_err()
expect MigrateCli.next_name(["0001_init", "0002_tags"], "add_notes") == "0003_add_notes"
expect MigrateCli.next_name([], "init") == "0001_init"
expect MigrateCli.next_name(["0009_x"], "0010_y") == "0010_y"
expect MigrateCli.next_name(["0001_init", "20240101_big"], "next") == "20240102_next"
expect relative("examples/tasks/Migrations.roc", "examples/tasks/db") == Ok("db")
expect relative("Migrations.roc", "db") == Ok("db")
expect relative("app/Migrations.roc", "db").is_err()
expect alias_of("0002_tags-and.refs") == Ok("m_0002_tags_and_refs")
expect alias_of("a b").is_err()
expect ["0010_b", "0002_a", "0002"].sort_with(order) == ["0002", "0002_a", "0010_b"]
expect sorted_names(["0010_b", "0002_a", "0002"]) == ["0002", "0002_a", "0010_b"]
expect sorted_names([]) == []
expect sorted_names(["b", "a", "B", "", "ab", "a"]) == ["", "B", "a", "a", "ab", "b"]
# The order of `List.sort_with(order)`, ties included.
expect {
	names = ["0003", "0001_x", "0002", "0001", "0003", "0010", "0002_b", "0002_a"]
	sorted_names(names) == names.sort_with(order)
}
expect
	MigrateCli.module_text("Migrations", "db", ["0001_init", "0002_x"])
		== Ok(
			\\# Written by the migration tool (MigrateCli: `plan`, `files`, `squash`);
			\\# do not edit. The snapshot and the migration files of db/, for the tool
			\\# and for the app, which applies them at start.
			\\import sql.Sql
			\\import "db/schema.sql" as snapshot_text : Str
			\\import "db/migrations/0001_init.sql" as m_0001_init : Str
			\\import "db/migrations/0002_x.sql" as m_0002_x : Str
			\\
			\\Migrations :: [].{
			\\
			\\	## The snapshot: the DDL text of the schema that the files make.
			\\	snapshot : Str
			\\	snapshot = snapshot_text
			\\
			\\	## The files, in order.
			\\	files : List((Str, Str))
			\\	files = [
			\\		("0001_init", m_0001_init),
			\\		("0002_x", m_0002_x),
			\\	]
			\\
			\\	## The files, parsed. An error names a file that is not a migration.
			\\	all : Try(List(Sql.Migration), [Db(Sql.Error)])
			\\	all = Migrations.files.map_try(|(name, text)| Sql.migration(name, text))
			\\}
			\\
		)
expect MigrateCli.module_name_of("db/Schema.roc") == Ok("Schema")
expect MigrateCli.module_name_of("schema.roc").is_err()
expect MigrateCli.module_name_of("Schema").is_err()
expect schema_options(["--schema", "app", "host", "--schema", "audit"]) == Ok((["app", "audit"], ["host"]))
expect schema_options(["--schema"]).is_err()
expect MigrateCli.import_requests("postgres", ["app"]).map_ok(|r| r.len()) == Ok(6)
expect MigrateCli.import_requests("sqlite", ["app"]).is_err() and MigrateCli.import_requests("oracle", []).is_err()
