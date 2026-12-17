## Migrations, pure (ported from roc-reify-surrealdb's `Migrate`): the
## snapshot read as tables, columns, constraints and indexes; the plan from a
## snapshot to a schema, in sections, for PostgreSQL's `ALTER TABLE` forms or
## SQLite's table rebuild; the text of a migration file and what the runner
## reads from it; what the runner does for each file, from the history; the
## runner's statements; and the drift between a schema and a live catalog
## (`verify!`). `Sql` runs it.
##
## Internal. Nothing here is reachable from a statement's `ready()`: the plan
## runs in the plan tool and in the snapshot check (an `expect`), the runner
## in `conn.migrate!`.
import Ast
import Canon
import Dialect

Migrate :: {}.{

	## What a plan does with a table or a column that the schema dropped.
	Mode : [KeepData, DropData]

	## A column of a snapshot's `CREATE TABLE` (`Ast.SnapColumn`).
	Column : Ast.SnapColumn

	## A table constraint of a snapshot (`Ast.SnapConstraint`).
	Constraint : Ast.SnapConstraint

	Table : Ast.SnapTable

	Index : Ast.SnapIndex

	## A snapshot, read: its tables and indexes in the order of the text, and
	## the plugins' setup statements of its `-- setup:` lines, in their order.
	Model : { tables : List(Migrate.Table), indexes : List(Migrate.Index), setups : List(Str) }

	## A column renamed by `Plan.renaming`, of the table `table` of `schema`.
	Rename : { schema : Str, table : Str, from : Str, to : Str }

	## A table renamed by `Plan.renaming_table`, or moved to another
	## schema.
	TableRename : { from_schema : Str, from : Str, to_schema : Str, to : Str }

	## How a dialect changes a table (`Dialect.Migrations.alter`): the
	## `ALTER TABLE` forms, SQLite's rebuild, or DuckDB's copy.
	Kind : [InPlace, Rebuild, Copy]

	## The diff from the snapshot `from` (read as `old`) to the schema `new`.
	## `replaces` names the files that a squashed file takes the place of.
	## `spell` is the dialect's renderer, which writes each statement.
	Plan : { old : Migrate.Model, new : Migrate.Model, from : Str, replaces : List(Str), renames : List(Migrate.Rename), table_renames : List(Migrate.TableRename), dialect : Str, kind : Migrate.Kind, identity : [Inline, Sequence], drop_dependents : Bool, drop_foreign_keys : Bool, alter_column : [EachChange, WholeColumn], transactional_ddl : Bool, spell : Dialect.Renderer }

	## A statement of a section (no `;`), and what a person must write in it first.
	Item : { line : Str, edit : Try(Str, [NoEdit]) }

	## A section of a file: one transaction. `rebuild` names the SQLite table
	## the section rebuilds, or is "".
	Section : { rebuild : Str, items : List(Migrate.Item) }

	## What a person reads before a migration file runs.
	Warning : [
		Dropped(Str),
		MaybeRenamed({ table : Str, from : Str, to : Str }),
		MaybeRenamedTable({ from : Str, to : Str }),
		NoDefault({ table : Str, column : Str }),
		TypeChanged({ table : Str, column : Str, from : Str, to : Str }),
		NotNullAdded({ table : Str, column : Str }),
		ConstraintAdded({ table : Str, name : Str }),
		Rebuilt(Str),
		Copied(Str),
	]

	## The error of this module; `Sql` wraps it as `Migration(..)`.
	Problem : { name : Str, problem : [Changed, OutOfOrder, Text(Str), Edit, ForeignKeyCheck(Str), Unplanned(List(Str))] }

	## A section of a file as the runner reads it: its statements, split at
	## each `;` that ends a line, and the table it rebuilds, or "".
	## `outside`: a `-- reify: no-transaction` section (PostgreSQL's `CREATE INDEX
	## CONCURRENTLY`, `VACUUM`), run with no transaction around it.
	Part : { rebuild : Str, statements : List(Str), outside : Bool }

	## A migration file as the runner reads it.
	File : { name : Str, dialect : Str, replaces : List(Str), sections : List(Migrate.Part), checksum : Str }

	## A row of the history table `_reify_sql_migration`.
	Row : { name : Str, checksum : Str, sections : U64, done : U64 }

	## What the runner does with a file: run its sections from `from`
	## (counted from 1), or record a squashed file whose replaced files the
	## database applied (`Adopt`).
	Action : [Run({ name : Str, from : U64 }), Adopt(Str)]

	# ------------------------------------------------------------ snapshots

	## The SHA-256 of a text, as hex.
	hash : Str -> Str
	hash = |text| Crypto.SHA256.hash(text.to_utf8()).to_hex()

	## A snapshot's text, read. Each statement is one line ending in `;`, as
	## `Sql.schema_text` writes it. A line `-- setup: <statement>;` is a setup
	## statement; blank lines and other `--` comments are skipped.
	## A line that is not a `CREATE TABLE` or `CREATE INDEX` of that form is
	## an error that names it.
	read : Str -> Try(Migrate.Model, Migrate.Problem)
	read = |text| {
		var $tables = []
		var $indexes = []
		var $setups = []
		for raw in text.split_on("\n") {
			line = raw.trim()
			if line.starts_with(setup_prefix) {
				$setups = $setups.append(line.drop_prefix(setup_prefix).drop_suffix(";"))
			} else if line != "" and !line.starts_with("--") {
				body = line.drop_suffix(";")
				if body.starts_with("CREATE TABLE ") {
					match table_of(body) {
						Ok(t) => {
							$tables = $tables.append(t)
						}
						Err(why) => return Err({ name: "", problem: Text("the snapshot line `${line}`: ${why}") })
					}
				} else {
					match index_of(body) {
						Ok(i) => {
							$indexes = $indexes.append(i)
						}
						Err(why) => return Err({ name: "", problem: Text("the snapshot line `${line}`: ${why}") })
					}
				}
			}
		}
		Ok({ tables: $tables, indexes: $indexes, setups: $setups })
	}

	## A model as snapshot text: each setup line, then each `CREATE TABLE`, then each `CREATE INDEX`.
	text_of : Migrate.Model -> Str
	text_of = |m| m.setups.map(|s| "${setup_prefix}${s}").concat(m.tables.map(table_text)).concat(m.indexes.map(|i| i.text)).map(|l| "${l};\n").fold("", Str.concat)

	# ------------------------------------------------------------ plans

	## The plan from the snapshot `from` to the schema whose snapshot text is
	## `to`, for a dialect.
	plan : Str, Str, Dialect.Spec -> Try(Migrate.Plan, Migrate.Problem)
	plan = |from, to, spec| {
		old = Migrate.read(from)?
		new = Migrate.read(to)?
		Ok({ old, new, from, replaces: [], renames: [], table_renames: [], dialect: spec.name, kind: spec.migrations.alter, identity: spec.migrations.identity, drop_dependents: spec.migrations.drop_dependents, drop_foreign_keys: spec.migrations.drop_dependents or (spec.migrations.?drop_linked_foreign_keys ?? Bool.False), alter_column: spec.migrations.?alter_column ?? EachChange, transactional_ddl: spec.migrations.transactional_ddl, spell: Dialect.renderer(spec, []) })
	}

	## The plan with a column renamed instead of dropped and added: `from`
	## is the column in the snapshot, `to` the column of the schema. `table`
	## is the schema's name of the table, after the table renames
	## (`app.users` for a table of the schema `app`).
	renaming : Migrate.Plan, Str, Str, Str -> Try(Migrate.Plan, Migrate.Problem)
	renaming = |p, table, from, to| {
		fail = |why| Err({ name: "", problem: Text("the rename of `${table}.${from}` to `${to}`: ${why}") })
		old_table = match tables_renamed(p).tables.find_first(|t| shown(t) == table) {
			Ok(t) => t
			Err(_) => return fail("the snapshot has no table `${table}`")
		}
		new_table = match p.new.tables.find_first(|t| shown(t) == table) {
			Ok(t) => t
			Err(_) => return fail("the schema has no table `${table}`")
		}
		if !old_table.columns.any(|c| c.name == from) {
			return fail("the snapshot's table has no column `${from}`")
		}
		if old_table.columns.any(|c| c.name == to) {
			return fail("the snapshot's table already has a column `${to}`")
		}
		if !new_table.columns.any(|c| c.name == to) {
			return fail("the schema's table has no column `${to}`")
		}
		Ok({ ..p, renames: p.renames.append({ schema: new_table.schema, table: new_table.name, from, to }) })
	}

	## The plan with the table `from` of the snapshot renamed to the table
	## `to` of the schema (`ALTER TABLE .. RENAME TO`) instead of dropped
	## and made again: the rows stay. A table of a schema is named
	## `app.users`; `app.users` to `audit.users` moves it (`SET SCHEMA`), and
	## `app.users` to `audit.log` moves and renames it.
	renaming_table : Migrate.Plan, Str, Str -> Try(Migrate.Plan, Migrate.Problem)
	renaming_table = |p, from, to| {
		fail = |why| Err({ name: "", problem: Text("the rename of the table `${from}` to `${to}`: ${why}") })
		find = |m, name| m.tables.find_first(|t| shown(t) == name)
		match (find(p.old, from), find(p.new, to)) {
			(Err(_), _) => fail("the snapshot has no table `${from}`")
			_ if find(p.new, from).is_ok() => fail("the schema still has a table `${from}`")
			(_, Err(_)) => fail("the schema has no table `${to}`")
			_ if find(p.old, to).is_ok() => fail("the snapshot already has a table `${to}`")
			_ if p.table_renames.any(|r| Migrate.shown_name(r.from_schema, r.from) == from or Migrate.shown_name(r.to_schema, r.to) == to) => fail("the plan already renames one of them")
			(Ok(o), Ok(n)) if !o.schema.is_empty() and n.schema.is_empty() => fail("a table moves only to a named schema; name the schema of `${to}` with `Sql.table_in`")
			(Ok(o), Ok(n)) => Ok({ ..p, table_renames: p.table_renames.append({ from_schema: o.schema, from: o.name, to_schema: n.schema, to: n.name }) })
		}
	}

	## The sections and warnings of a plan. Sections, each one transaction:
	## 0. the setup statements that the snapshot does not have, written as
	##    they are, and an edit for each one that the schema dropped;
	## 1. renames, dropped and changed indexes, new tables, the `ALTER TABLE`
	##    forms (constraints dropped, columns, constraints added, foreign keys
	##    last), and dropped tables when nothing is rebuilt;
	## 2. on SQLite, one section for each rebuilt table;
	## 3. dropped tables, after the rebuilds that removed references to them;
	## 4. new and changed indexes, apart from the writes they follow.
	## A plan with no statement has no section.
	diff : Migrate.Plan, Migrate.Mode -> { sections : List(Migrate.Section), warnings : List(Migrate.Warning) }
	diff = |p, mode| {
		drop = mode == DropData
		w = p.spell
		old = renamed(p)
		new = p.new
		removed_tables = old.tables.keep_if(|t| !new.tables.any(|n| same(n, t)))
		kept_tables = if (drop) [] else removed_tables
		var $warnings = removed_tables.map(|t| Dropped(shown(t)))
		# DuckDB: the tables that the plan copies (03 R132). Their renames,
		# indexes and changes are the copy's.
		copied = match p.kind {
			Copy => new.tables.keep_if(|n| needs_copy(p, old, n, drop))
			_ => []
		}
		is_copied = |schema, name| copied.any(|c| c.schema == schema and c.name == name)
		# Renames: the statements, and the warnings for drop-and-add pairs
		# that may be renames.
		renaming_items = p.table_renames.keep_if(|r| !is_copied(r.to_schema, r.to)).join_map(|r| table_rename_items(p, r)).concat(p.renames.keep_if(|r| !is_copied(r.schema, r.table)).join_map(|r| rename_items(p, r)))
		# The schemas that no table of the snapshot is in: made before
		# anything moves or is made in them; a plan never drops a schema (03 R304).
		new_schemas = new.tables.map(|t| t.schema).keep_if(|sc| !sc.is_empty() and !p.old.tables.any(|o| o.schema == sc)).fold([], |acc, sc| if (acc.contains(sc)) acc else acc.append(sc))
		schema_creates = new_schemas.map(|sc| stmt(w, CreateSchema({ name: sc })))
		# Indexes, after the renames.
		index_drops = old.indexes.keep_if(
			|i| match new.indexes.find_first(|n| same_index(n, i)) {
				Ok(n) => n.text != i.text
				Err(_) => !kept_tables.any(|k| on_table(i, k)) and !removed_tables.any(|t| on_table(i, t))
			} and !is_copied(i.schema, i.table),
		).map(|i| stmt(w, DropIndex({ schema: i.schema, name: i.name, table: i.table })))
		index_creates = new.indexes.keep_if(
			|i| match old.indexes.find_first(|o| same_index(o, i)) {
				Ok(o) => o.text != i.text
				Err(_) => Bool.True
			} and !is_copied(i.schema, i.table),
		).map(|i| stmt(w, CreateSnapIndex(i)))
		# `drop_dependents` (SQL Server): an unchanged index on a column whose
		# type changes is dropped first and made again at the end.
		dependents =
			if p.drop_dependents {
				retyped = new.tables.join_map(
					|n| match old.tables.find_first(|o| same(o, n)) {
						Ok(o) => n.columns.keep_if(|c| o.columns.any(|x| x.name == c.name and x.ty != c.ty)).map(|c| (n, quote(c.name)))
						Err(_) => []
					},
				)
				old.indexes.keep_if(|i| new.indexes.any(|n| same_index(n, i) and n.text == i.text) and retyped.any(|(t, c)| on_table(i, t) and i.text.contains(c)))
			} else {
				[]
			}
		# Unchanged indexes: a SQLite column that one of them reads cannot be dropped in place.
		staying = old.indexes.keep_if(|i| new.indexes.any(|n| same_index(n, i) and n.text == i.text))
		dependent_drops = dependents.map(|i| stmt(w, DropIndex({ schema: i.schema, name: i.name, table: i.table })))
		dependent_creates = dependents.map(|i| stmt(w, CreateSnapIndex(i)))
		# The keys that read a column whose type changes: dropped first, made
		# again after the columns (`drop_dependents`: the primary key and the
		# unique keys too; MySQL: foreign keys).
		linked =
			if p.drop_foreign_keys and p.kind == InPlace {
				linked_constraints(p.drop_dependents, old, new).drop_if(|l| is_copied(l.table.schema, l.table.name))
			} else {
				[]
			}
		linked_drop = |l| stmt(w, DropConstraint({ schema: l.table.schema, table: l.table.name, name: if (l.constraint.kind == PrimaryKey) "${l.table.name}_pkey" else l.constraint.key, kind: l.constraint.kind }))
		linked_add = |l| stmt(w, AddConstraint({ schema: l.table.schema, table: l.table.name, constraint: l.constraint }))
		linked_fks = linked.keep_if(|l| l.constraint.kind == ForeignKey)
		linked_others = linked.drop_if(|l| l.constraint.kind == ForeignKey)
		creates = new.tables.keep_if(|t| !old.tables.any(|o| same(o, t))).join_map(|t| sequences(p, t).map(|q| stmt(w, CreateSequence({ name: q }))).append(stmt(w, CreateSnapTable(t))))
		var $drop_fks = []
		var $drop_others = []
		var $columns = []
		var $add_keys = []
		var $add_fks = []
		var $rebuilds = []
		for n in new.tables {
			match old.tables.find_first(|o| same(o, n)) {
				Err(_) => {}
				Ok(o) if is_copied(n.schema, n.name) => {
					ch = copy_of(p, old, new, o, n, drop)
					$warnings = $warnings.concat(ch.warnings)
					$rebuilds = $rebuilds.concat(ch.rebuild)
				}
				Ok(o) => {
					ch = changes(w, p.kind, p.alter_column, o, n, drop, staying)
					$warnings = $warnings.concat(ch.warnings)
					$drop_fks = $drop_fks.concat(ch.drop_fks)
					$drop_others = $drop_others.concat(ch.drop_others)
					$columns = $columns.concat(ch.columns)
					$add_keys = $add_keys.concat(ch.add_keys)
					$add_fks = $add_fks.concat(ch.add_fks)
					$rebuilds = $rebuilds.concat(ch.rebuild)
				}
			}
		}
		maybe = new.tables.join_map(
			|n| match old.tables.find_first(|o| same(o, n)) {
				Ok(o) => maybe_renamed(o, n)
				Err(_) => []
			},
		)
		table_drops = if (drop) removed_tables.rev().join_map(|t| [stmt(w, DropTable({ schema: t.schema, name: t.name, if_present: Bool.False }))].concat(sequences(p, t).map(|q| stmt(w, DropSequence({ name: q }))))) else []
		alters = linked_fks.map(linked_drop).concat($drop_fks).concat(linked_others.map(linked_drop)).concat($drop_others).concat($columns).concat(linked_others.map(linked_add)).concat($add_keys).concat(linked_fks.map(linked_add)).concat($add_fks)
		main = schema_creates.concat(renaming_items).concat(index_drops).concat(dependent_drops).concat(creates).concat(alters).concat(if ($rebuilds.is_empty()) table_drops else [])
		later_drops = if ($rebuilds.is_empty()) [] else table_drops
		all_sections = [{ rebuild: "", items: setup_items(w, p.old.setups, new.setups) }, { rebuild: "", items: main }]
			.concat($rebuilds)
			.concat([{ rebuild: "", items: later_drops }, { rebuild: "", items: index_creates.concat(dependent_creates) }])
			.keep_if(|s| !s.items.is_empty())
		# MySQL: DDL is not transactional, so one statement per section (03 R117).
		sections = if (p.transactional_ddl) all_sections else all_sections.join_map(|s| s.items.map(|i| { rebuild: s.rebuild, items: [i] }))
		created = new.tables.keep_if(|t| !old.tables.any(|o| same(o, t)))
		maybe_tables = removed_tables.join_map(|o| created.keep_if(|n| same_columns(o, n)).map(|n| MaybeRenamedTable({ from: shown(o), to: shown(n) })))
		{ sections, warnings: $warnings.concat(maybe).concat(maybe_tables) }
	}

	## The snapshot after the plan: the schema's tables and indexes. With
	## `KeepData` the dropped tables, their indexes and the dropped columns
	## stay, so that a later plan (or a rebuild) keeps their data.
	snapshot : Migrate.Plan, Migrate.Mode -> Str
	snapshot = |p, mode| Migrate.text_of(model_after(p, mode))

	## The tables and the columns (`table.column`) that the schema dropped.
	dropped : Migrate.Plan -> List(Str)
	dropped = |p| {
		old = renamed(p)
		tables = old.tables.keep_if(|t| !p.new.tables.any(|n| same(n, t))).map(shown)
		columns = old.tables.join_map(
			|o| match p.new.tables.find_first(|n| same(n, o)) {
				Ok(n) => o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name)).map(|c| "${shown(o)}.${c.name}")
				Err(_) => []
			},
		)
		tables.concat(columns)
	}

	## A warning as the comment of a file.
	warning_text : Migrate.Warning -> Str
	warning_text = |w| match w {
		Dropped(name) => "`${name}` is not in the schema: DropData removes it and its data; KeepData keeps both, and makes a kept NOT NULL column with no default nullable, so that inserts without it work"
		MaybeRenamed(r) => "`${r.table}.${r.from}` is dropped and `${r.table}.${r.to}` is new, with the same type: for a rename, plan again with the rename (`Plan.renaming`), which keeps the values"
		MaybeRenamedTable(r) => "the table `${r.from}` is dropped and the table `${r.to}` is new, with the same columns: for a rename, plan again with the rename (`Plan.renaming_table`), which keeps the rows"
		NoDefault(n) => "`${n.table}.${n.column}` is NOT NULL with no default: write the value for the rows that are there"
		TypeChanged(t) => "the type of `${t.table}.${t.column}` changes from ${t.from} to ${t.to}: the old values are converted"
		NotNullAdded(n) => "`${n.table}.${n.column}` becomes NOT NULL: the migration fails when a row there has no value"
		ConstraintAdded(c) => "the constraint `${c.name}` on `${c.table}` is new or changed: the migration fails when a row there breaks it"
		Copied(t) => "DuckDB cannot change `${t}` in place: the plan copies it in one transaction (a new table, the rows copied, the old table dropped, the new one renamed, its indexes made again)"
		Rebuilt(t) => "SQLite cannot change `${t}` in place: the runner rebuilds it (a new table, the rows copied, the old table dropped) with foreign keys off, and checks them before COMMIT"
	}

	## The text of a migration file: the header, the warnings as comments,
	## then the sections, split by `-- reify: commit`. A statement that needs
	## a value has a `-- reify: edit` line before it; a rebuild section starts
	## with `-- reify: sqlite-rebuild "<table>"`.
	file : Str, Migrate.Plan, Migrate.Mode -> Str
	file = |name, p, mode| {
		d = Migrate.diff(p, mode)
		replaces = if (p.replaces.is_empty()) "" else " replaces ${Str.join_with(p.replaces, " ")}"
		header = "-- reify-sql migration ${name} dialect ${p.dialect} from ${Migrate.hash(p.from)}${replaces}"
		warns = d.warnings.map(|w| "-- warning: ${Migrate.warning_text(w)}")
		body = d.sections.map(
			|s| {
				marker = if (s.rebuild == "") [] else ["-- reify: sqlite-rebuild ${quote(s.rebuild)}"]
				marker.concat(
					s.items.join_map(
						|i| match i.edit {
							Ok(e) => ["-- reify: edit ${e}; then remove this line", "${i.line};"]
							Err(_) => ["${i.line};"]
						},
					),
				)
			},
		)
		Str.join_with([header].concat(warns).concat(body.intersperse(["-- reify: commit"]).join()), "\n").concat("\n")
	}

	## The statements of each section, for the snapshot check.
	statements : Migrate.Plan, Migrate.Mode -> List(List(Str))
	statements = |p, mode| Migrate.diff(p, mode).sections.map(|s| s.items.map(|i| i.line))

	# ------------------------------------------------------------ files

	## A migration file, read: the header, the sections, the checksum. A
	## `-- reify: edit` line, and a `BEGIN`, `COMMIT`, `ROLLBACK`, `SAVEPOINT`
	## or `RELEASE`, are refused: the runner makes each section one
	## transaction, except a section with a `-- reify: no-transaction` line,
	## whose statements run one by one with no transaction. A
	## statement ends at a `;` that ends a line.
	parse : Str, Str -> Try(Migrate.File, Migrate.Problem)
	parse = |name, text| {
		fail = |problem| Err({ name, problem })
		checksum = Migrate.hash(text)
		all = text.split_on("\n")
		words = (all.first() ?? "").trim().split_on(" ").keep_if(|w| w != "")
		if !Migrate.is_name(name) {
			return fail(Text("a name has only letters, digits, `_`, `-` and `.`"))
		}
		rest = match words {
			["--", "reify-sql", "migration", named, .. as others] if named == name => others
			["--", "reify-sql", "migration", named, ..] => return fail(Text("the header names `${named}`"))
			_ => return fail(Text("the first line is not `-- reify-sql migration ${name} dialect <dialect> from <hash>`"))
		}
		after = |key| match rest.find_first_index(|w| w == key) {
			Ok(at) => rest.drop_first(at + 1)
			Err(_) => []
		}
		dialect = match after("dialect").first() {
			Ok(d) => d
			Err(_) => return fail(Text("the header has no `dialect`"))
		}
		replaces = after("replaces")
		if !replaces.all(Migrate.is_name) {
			return fail(Text("a name after `replaces` is not a name"))
		}
		body = all.drop_first(1)
		if body.any(|l| l.trim().starts_with("-- reify: edit")) {
			return fail(Edit)
		}
		groups = body.fold(
			[[]],
			|acc, l| if (l.trim() == "-- reify: commit") acc.append([]) else acc.drop_last(1).append((acc.last() ?? []).append(l)),
		)
		var $parts = []
		for (group, k) in groups.map_with_index(|g, k| (g, k)) {
			markers = group.keep_if(|l| l.trim().starts_with("-- reify: sqlite-rebuild "))
			rebuild = match markers {
				[] => ""
				[m] =>
					match ident_list(m.trim().drop_prefix("-- reify: sqlite-rebuild ")) {
						Ok([t]) => t
						_ => return fail(Text("section ${(k + 1).to_str()}: `-- reify: sqlite-rebuild` names one quoted table"))
					}
				_ => return fail(Text("section ${(k + 1).to_str()} rebuilds more than one table"))
			}
			outside = group.any(|l| l.trim() == "-- reify: no-transaction")
			if outside and rebuild != "" {
				return fail(Text("section ${(k + 1).to_str()} is a rebuild and `-- reify: no-transaction`: a rebuild needs its transaction"))
			}
			stmts = split_statements(group)
			first_word = |s| (s.trim().with_ascii_uppercased().split_on(" ").first() ?? "").split_on("\n").first() ?? ""
			match stmts.find_first(|s| ["BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "RELEASE", "END"].contains(first_word(s))) {
				Ok(s) => return fail(Text("section ${(k + 1).to_str()} has `${first_word(s)}`: a file has no transaction statements, the runner makes each section one transaction"))
				Err(_) => {}
			}
			if !stmts.is_empty() or rebuild != "" {
				$parts = $parts.append({ rebuild, statements: stmts, outside })
			}
		}
		Ok({ name, dialect, replaces, sections: $parts, checksum })
	}

	## Letters, digits, `_`, `-` and `.`.
	is_name : Str -> Bool
	is_name = |name| !name.is_empty() and name.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '-' or b == '.')

	# ------------------------------------------------------------ runner

	## What the runner does, from the history: each file that is not applied
	## runs, a partly applied one goes on from its next section, and a
	## squashed file whose replaced files the database applied is recorded
	## only. `ahead` names the history rows that no file of the list has or
	## replaces: a newer app applied them. A file of another dialect, a
	## changed checksum, and a file before an applied one are errors.
	decide : List(Migrate.Row), List(Migrate.File), Str, Bool -> Try({ actions : List(Migrate.Action), ahead : List(Str) }, Migrate.Problem)
	decide = |rows, files, dialect, rebuilds| {
		fail = |name, problem| Err({ name, problem })
		names = files.map(|f| f.name)
		match names.find_first(|n| names.keep_if(|m| m == n).len() > 1) {
			Ok(n) => return fail(n, Text("two files of the list have this name"))
			Err(_) => {}
		}
		for f in files {
			if f.dialect != dialect {
				return fail(f.name, Text("the file is for ${f.dialect}, and the connection is ${dialect}"))
			}
			if !rebuilds and f.sections.any(|s| s.rebuild != "") {
				return fail(f.name, Text("the file has a `-- reify: sqlite-rebuild` section, which ${dialect} does not run"))
			}
		}
		known = names.concat(files.join_map(|f| f.replaces))
		ahead = rows.keep_if(|h| !known.contains(h.name)).map(|h| h.name)
		row = |n| rows.find_first(|h| h.name == n)
		applied = rows.map(|h| h.name)
		complete = rows.keep_if(|h| h.done >= h.sections).map(|h| h.name)
		var $actions = []
		for (f, at) in files.map_with_index(|f, at| (f, at)) {
			match row(f.name) {
				Ok(h) => {
					if h.checksum != f.checksum {
						return fail(f.name, Changed)
					}
					if h.done < h.sections {
						$actions = $actions.append(Run({ name: f.name, from: h.done + 1 }))
					}
				}
				Err(_) =>
					if f.replaces.any(|r| applied.contains(r)) {
						if !f.replaces.all(|r| complete.contains(r)) {
							return fail(f.name, Text("the database applied only a part of the files that this file replaces"))
						}
						$actions = $actions.append(Adopt(f.name))
					} else if f.sections.is_empty() {
						# Nothing to run and no history row to write: never out of order.
						{}
					} else {
						later = files.drop_first(at + 1).any(|g| applied.contains(g.name) or g.replaces.any(|r| applied.contains(r)))
						if later {
							return fail(f.name, OutOfOrder)
						}
						$actions = $actions.append(Run({ name: f.name, from: 1 }))
					}
			}
		}
		Ok({ actions: $actions, ahead })
	}

	## The history table. `IF NOT EXISTS`, so it costs nothing after the first run.
	bootstrap : Str
	bootstrap = "CREATE TABLE IF NOT EXISTS \"_reify_sql_migration\" (\"name\" TEXT PRIMARY KEY, \"checksum\" TEXT NOT NULL, \"sections\" INTEGER NOT NULL, \"done\" INTEGER NOT NULL, \"kind\" TEXT NOT NULL, \"applied_at\" TEXT)"

	## The history, as a request.
	history : Dialect.Request
	history = Migrate.history_in(quote)

	## As `history`, with names quoted by `q` (the dialect's `quote_ident`).
	history_in : (Str -> Str) -> Dialect.Request
	history_in = |q| rows_request("SELECT ${q("name")}, ${q("checksum")}, ${q("sections")}, ${q("done")} FROM ${q("_reify_sql_migration")}", ["name", "checksum", "sections", "done"])

	## The history rows of a reply.
	history_of : List(Dialect.Row) -> Try(List(Migrate.Row), Migrate.Problem)
	history_of = |rows| rows.map_try(
		|r| match (text_cell(r, "name"), text_cell(r, "checksum"), int_cell(r, "sections"), int_cell(r, "done")) {
			(Ok(name), Ok(checksum), Ok(sections), Ok(done)) => Ok({ name, checksum, sections, done })
			_ => Err({ name: "", problem: Text("a row of _reify_sql_migration is not (name, checksum, sections, done)") })
		},
	)

	## How far the history row of a file is, as a request.
	done_request : Str -> Dialect.Request
	done_request = |name| Migrate.done_request_in(quote, name)

	done_request_in : (Str -> Str), Str -> Dialect.Request
	done_request_in = |q, name| rows_request("SELECT ${q("done")} FROM ${q("_reify_sql_migration")} WHERE ${q("name")} = ${literal(name)}", ["done"])

	## The `done` of the reply of `done_request`, or `Err(None)` with no row.
	done_of : List(Dialect.Row) -> Try(U64, [None])
	done_of = |rows| match rows.first() {
		Ok(r) => int_cell(r, "done").map_err(|_| None)
		Err(_) => Err(None)
	}

	## The history statement of section `k` (from 1) of a file, given how far
	## the history row is (`Err(None)`: no row): `Skip` when another runner
	## did this section; section 1 inserts the row, a later one moves it.
	mark : Migrate.File, U64, Try(U64, [None]) -> [Skip, Write(Str), Fail(Str)]
	mark = |f, k, done| Migrate.mark_in(quote, f, k, done)

	mark_in : (Str -> Str), Migrate.File, U64, Try(U64, [None]) -> [Skip, Write(Str), Fail(Str)]
	mark_in = |q, f, k, done| {
		count = f.sections.len()
		applied = if (k == count) "CURRENT_TIMESTAMP" else "NULL"
		match done {
			Ok(d) if d >= k => Skip
			Ok(d) if d + 1 == k => Write("UPDATE ${q("_reify_sql_migration")} SET ${q("done")} = ${k.to_str()}, ${q("applied_at")} = ${applied} WHERE ${q("name")} = ${literal(f.name)}")
			Ok(d) => Fail("the history row of ${f.name} is at section ${d.to_str()}, and section ${k.to_str()} is next")
			Err(_) if k == 1 => Write("INSERT INTO ${q("_reify_sql_migration")} (${history_columns(q)}) VALUES (${literal(f.name)}, ${literal(f.checksum)}, ${count.to_str()}, 1, 'run', ${applied})")
			Err(_) => Fail("the history has no row of ${f.name}, and section ${k.to_str()} is next")
		}
	}

	## The history row of a squashed file whose replaced files the database applied.
	adopt : Migrate.File -> Str
	adopt = |f| Migrate.adopt_in(quote, f)

	adopt_in : (Str -> Str), Migrate.File -> Str
	adopt_in = |q, f| {
		count = f.sections.len().to_str()
		"INSERT INTO ${q("_reify_sql_migration")} (${history_columns(q)}) VALUES (${literal(f.name)}, ${literal(f.checksum)}, ${count}, ${count}, 'squash', CURRENT_TIMESTAMP)"
	}

	## The `CREATE INDEX` and `CREATE TRIGGER` texts of a table, which a
	## rebuild saves and makes again.
	saved_request : Str -> Dialect.Request
	saved_request = |table| rows_request("SELECT \"sql\" FROM sqlite_schema WHERE \"tbl_name\" = ${literal(table)} AND \"type\" IN ('index', 'trigger') AND \"sql\" IS NOT NULL ORDER BY \"type\", \"name\"", ["sql"])

	## The texts of the reply of `saved_request`.
	saved_of : List(Dialect.Row) -> List(Str)
	saved_of = |rows| rows.keep_oks(|r| text_cell(r, "sql"))

	## The statements after a rebuild section's own: the old table dropped
	## and the new one renamed in its place.
	swap : Str -> List(Str)
	swap = |table| ["DROP TABLE ${quote(table)}", "ALTER TABLE ${quote(Migrate.new_name(table))} RENAME TO ${quote(table)}"]

	## The name of a rebuild's new table.
	new_name : Str -> Str
	new_name = |table| "${table}_reify_new"

	## `PRAGMA foreign_key_check`, as a request; any row is a broken key.
	fk_check : Dialect.Request
	fk_check = rows_request("PRAGMA foreign_key_check", ["table", "rowid", "parent", "fkid"])

	## The tables of the reply of `fk_check`.
	fk_tables : List(Dialect.Row) -> List(Str)
	fk_tables = |rows| rows.keep_oks(|r| text_cell(r, "table"))

	## Whether foreign keys are on, as a request (`PRAGMA foreign_keys`).
	fk_state : Dialect.Request
	fk_state = rows_request("PRAGMA foreign_keys", ["foreign_keys"])

	## Whether the reply of `fk_state` says that foreign keys are on.
	fk_on : List(Dialect.Row) -> Bool
	fk_on = |rows| rows.any(|r| bool_cell(r, "foreign_keys"))

	## A table's name as warnings, drift and the renames write it: `app.users`
	## for a table of the schema `app`, `users` for one with no schema.
	shown_name : Str, Str -> Str
	shown_name = |schema, name| if (schema.is_empty()) name else "${schema}.${name}"

	# ------------------------------------------------------------ drift

	## A difference between a schema and the live database (`conn.verify!`).
	Drift : [
		MissingTable(Str),
		ExtraTable(Str),
		MissingColumn({ table : Str, column : Str }),
		ExtraColumn({ table : Str, column : Str }),
		Column({ table : Str, column : Str, expected : Str, found : Str }),
		Keys({ table : Str, missing : List(Str), extra : List(Str) }),
		MissingIndex({ table : Str, name : Str }),
		ExtraIndex({ table : Str, name : Str }),
		Strict({ table : Str, expected : Bool }),
		DefaultChanged({ table : Str, column : Str, expected : Str, found : Str }),
		CheckChanged({ table : Str, name : Str, expected : Str, found : Str }),
		CheckMissing({ table : Str, name : Str, check : Str }),
		ExtraCheck({ table : Str, name : Str, check : Str, columns : List(Str) }),
		NotCompared({ table : Str, what : Str, text : Str }),
	]

	## The differences between the schema (its snapshot text, read) and the
	## replies of the dialect's catalog requests (`Dialect.Catalog`), or why
	## the catalog reader could not read them. Defaults and checks are
	## compared in a canonical form (`Canon`): a text that
	## the reader cannot read is `NotCompared`, not drift. The history table
	## is not reported.
	drift : Migrate.Model, Dialect.Catalog, List(Dialect.Reply) -> Try(List(Migrate.Drift), Str)
	drift = |expected, catalog, replies| {
		all = catalog.read(replies)?
		# Only the session's schema and the schemas the definitions name are
		# compared: another schema's tables are not drift (03 R304).
		named = expected.tables.map(|t| t.schema)
		found = all.keep_if(|f| f.current or named.contains(f.schema))
		# A table of no schema is the session's (`current_schema()`).
		matches = |t, f| f.name == t.name and (if (t.schema.is_empty()) f.current else f.schema == t.schema)
		home = all.find_first(|f| f.current).map_ok(|f| f.schema) ?? ""
		missing = expected.tables.keep_if(|t| !found.any(|f| matches(t, f))).map(|t| MissingTable(shown(t)))
		extra = found.keep_if(|f| !(f.current and f.name == "_reify_sql_migration") and !expected.tables.any(|t| matches(t, f))).map(|f| ExtraTable(if (f.current) f.name else Migrate.shown_name(f.schema, f.name)))
		per_table = expected.tables.join_map(
			|t| match found.find_first(|f| matches(t, f)) {
				Ok(f) => table_drift(catalog, home, t, f, expected.indexes.keep_if(|i| on_table(i, t)).map(|i| i.name))
				Err(_) => []
			},
		)
		Ok(missing.concat(extra).concat(per_table))
	}

	## A drift as one line of text.
	drift_text : Migrate.Drift -> Str
	drift_text = |d| match d {
		MissingTable(t) => "the table `${t}` is missing"
		ExtraTable(t) => "the table `${t}` is not in the schema"
		MissingColumn(c) => "the column `${c.table}.${c.column}` is missing"
		ExtraColumn(c) => "the column `${c.table}.${c.column}` is not in the schema"
		Column(c) => "the column `${c.table}.${c.column}` is ${c.found}, and the schema says ${c.expected}"
		Keys(k) => "the keys of `${k.table}`: missing ${Str.join_with(k.missing, "; ")}; not in the schema ${Str.join_with(k.extra, "; ")}"
		MissingIndex(i) => "the index `${i.name}` on `${i.table}` is missing"
		ExtraIndex(i) => "the index `${i.name}` on `${i.table}` is not in the schema"
		Strict(s) => "the table `${s.table}` is ${if (s.expected) "not STRICT" else "STRICT"}"
		DefaultChanged(c) => "the default of `${c.table}.${c.column}` is ${default_shown(c.found)}, and the schema says ${default_shown(c.expected)}"
		CheckChanged(k) => "the check `${k.name}` on `${k.table}` is `${k.found}`, and the schema says `${k.expected}`"
		CheckMissing(k) => "the check `${k.name}` on `${k.table}` is missing: `${k.check}`"
		ExtraCheck(k) => "the check ${if (k.name == "") "" else "`${k.name}` "}on `${k.table}` is not in the schema: `${k.check}`"
		NotCompared(n) => "${n.what} on `${n.table}` is not compared: verify! cannot read `${n.text}`"
	}
}

# ---------------------------------------------------------------------------
# Reading the snapshot's own DDL text. The renderer writes it, so the forms are
# few: quoted identifiers ("" inside), strings ('' inside), parentheses.

dq : U8
dq = 34

sq : U8
sq = 39

## For each byte, whether it is outside quotes and parentheses (an opening
## parenthesis at depth 0 counts as outside).
top_flags : List(U8) -> List(Bool)
top_flags = |bytes| {
	var $flags = []
	var $depth = 0
	var $in_dq = Bool.False
	var $in_sq = Bool.False
	for b in bytes {
		top = !$in_dq and !$in_sq and $depth == 0
		$flags = $flags.append(top)
		if $in_dq {
			if b == dq {
				$in_dq = Bool.False
			}
		} else if $in_sq {
			if b == sq {
				$in_sq = Bool.False
			}
		} else if b == dq {
			$in_dq = Bool.True
		} else if b == sq {
			$in_sq = Bool.True
		} else if b == '(' {
			$depth = $depth + 1
		} else if b == ')' and $depth > 0 {
			$depth = $depth - 1
		}
	}
	$flags
}

## The first place at or after `from` where `pat` starts at the top level.
find_top : List(U8), List(Bool), Str, U64 -> Try(U64, [NotFound])
find_top = |bytes, flags, pat, from| {
	p = pat.to_utf8()
	n = bytes.len()
	var $i = from
	while $i + p.len() <= n {
		if (flags.get($i) ?? Bool.False) and bytes.sublist({ start: $i, len: p.len() }) == p {
			return Ok($i)
		}
		$i = $i + 1
	}
	Err(NotFound)
}

## The text of bytes `start` to `end` (not included).
sub : List(U8), U64, U64 -> Str
sub = |bytes, start, end| Str.from_utf8(bytes.sublist({ start, len: end - start })) ?? ""

## The parts of a text between top-level `", "`.
split_top : Str -> List(Str)
split_top = |text| {
	bytes = text.to_utf8()
	flags = top_flags(bytes)
	var $parts = []
	var $start = 0
	var $at = 0
	var $going = Bool.True
	while $going {
		match find_top(bytes, flags, ", ", $at) {
			Ok(i) => {
				$parts = $parts.append(sub(bytes, $start, i))
				$start = i + 2
				$at = i + 2
			}
			Err(_) => {
				$going = Bool.False
			}
		}
	}
	$parts.append(sub(bytes, $start, bytes.len()))
}

## The index of the `)` that closes the `(` at `open`.
close_of : List(U8), U64 -> Try(U64, [NotFound])
close_of = |bytes, open| {
	var $depth = 0
	var $in_dq = Bool.False
	var $in_sq = Bool.False
	var $i = open
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if $in_dq {
			if b == dq {
				$in_dq = Bool.False
			}
		} else if $in_sq {
			if b == sq {
				$in_sq = Bool.False
			}
		} else if b == dq {
			$in_dq = Bool.True
		} else if b == sq {
			$in_sq = Bool.True
		} else if b == '(' {
			$depth = $depth + 1
		} else if b == ')' {
			$depth = $depth - 1
			if $depth == 0 {
				return Ok($i)
			}
		}
		$i = $i + 1
	}
	Err(NotFound)
}

## The quoted identifier that starts at `at`, and the index after it.
ident_at : List(U8), U64 -> Try({ name : Str, end : U64 }, [NotIdent])
ident_at = |bytes, at| {
	if bytes.get(at) != Ok(dq) {
		return Err(NotIdent)
	}
	var $out = []
	var $i = at + 1
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b == dq {
			if bytes.get($i + 1) == Ok(dq) {
				$out = $out.append(dq)
				$i = $i + 2
			} else {
				return Ok({ name: Str.from_utf8($out) ?? "", end: $i + 1 })
			}
		} else {
			$out = $out.append(b)
			$i = $i + 1
		}
	}
	Err(NotIdent)
}

## The identifiers of `"a", "b"`, or of `("a", "b")`.
ident_list : Str -> Try(List(Str), [NotIdent])
ident_list = |text| {
	inner = if (text.starts_with("(")) text.drop_prefix("(").drop_suffix(")") else text
	split_top(inner).map_try(
		|part| {
			bytes = part.trim().to_utf8()
			i = ident_at(bytes, 0)?
			if (i.end == bytes.len()) Ok(i.name) else Err(NotIdent)
		},
	)
}

## An identifier, quoted.
quote : Str -> Str
quote = |name| "\"${name.replace_each("\"", "\"\"")}\""

## A table's name in DDL text: `"app"."users"`, or `"users"` with no schema.
qualified_text : Str, Str -> Str
qualified_text = |schema, name| if (schema.is_empty()) quote(name) else "${quote(schema)}.${quote(name)}"

## The quoted table name at `at`, with its schema when one is there (`"s"."n"`).
qualified_at : List(U8), U64 -> Try({ schema : Str, name : Str, end : U64 }, [NotIdent])
qualified_at = |bytes, at| {
	first = ident_at(bytes, at)?
	if bytes.get(first.end) == Ok('.') {
		second = ident_at(bytes, first.end + 1)?
		Ok({ schema: first.name, name: second.name, end: second.end })
	} else {
		Ok({ schema: "", name: first.name, end: first.end })
	}
}

## Whether two tables of a model are one: the same schema and name.
same : Migrate.Table, Migrate.Table -> Bool
same = |a, b| a.schema == b.schema and a.name == b.name

## Whether two indexes are one: index names are one namespace per schema.
same_index : Migrate.Index, Migrate.Index -> Bool
same_index = |a, b| a.schema == b.schema and a.name == b.name

## Whether the index `i` is on the table `t`.
on_table : Migrate.Index, Migrate.Table -> Bool
on_table = |i, t| i.schema == t.schema and i.table == t.name

## A table's name as warnings and drift write it (`Migrate.shown_name`).
shown : Migrate.Table -> Str
shown = |t| Migrate.shown_name(t.schema, t.name)

history_columns : (Str -> Str) -> Str
history_columns = |q| Str.join_with(["name", "checksum", "sections", "done", "kind", "applied_at"].map(q), ", ")

## A string literal.
literal : Str -> Str
literal = |s| "'${s.replace_each("'", "''")}'"

## A `CREATE TABLE "t" (..)[ STRICT]` line, read.
table_of : Str -> Try(Migrate.Table, Str)
table_of = |line| {
	bytes = line.to_utf8()
	start = "CREATE TABLE ".count_utf8_bytes()
	head = qualified_at(bytes, start) ? |_| "no quoted table name"
	if bytes.get(head.end) != Ok(' ') or bytes.get(head.end + 1) != Ok('(') {
		return Err("no `(` after the table name")
	}
	close = close_of(bytes, head.end + 1) ? |_| "no `)` closes the columns"
	tail = sub(bytes, close + 1, bytes.len())
	strict = match tail {
		"" => Bool.False
		" STRICT" => Bool.True
		_ => return Err("`${tail}` after the columns")
	}
	var $columns = []
	var $constraints = []
	for part in split_top(sub(bytes, head.end + 2, close)) {
		if part.starts_with("\"") {
			$columns = $columns.append(column_of(part)?)
		} else {
			$constraints = $constraints.append(constraint_of(part)?)
		}
	}
	Ok({ schema: head.schema, name: head.name, columns: $columns, constraints: $constraints, strict })
}

## A column definition, read.
column_of : Str -> Try(Migrate.Column, Str)
column_of = |text| {
	bytes = text.to_utf8()
	head = ident_at(bytes, 0) ? |_| "a column with no quoted name"
	flags = top_flags(bytes)
	at = |pat| find_top(bytes, flags, pat, head.end)
	# A named constraint (`SMALLINT CONSTRAINT "t_c_check" CHECK (..)` of MySQL and
	# SQL Server) ends the type too (F-15j2.1).
	ends = [" GENERATED ", " NOT NULL", " CONSTRAINT ", " DEFAULT (", " CHECK ("].keep_oks(at)
	ty_end = ends.fold(bytes.len(), |m, i| if (i < m) i else m)
	ty = sub(bytes, head.end + 1, ty_end)
	default = match at(" DEFAULT (") {
		Ok(i) =>
			match close_of(bytes, i + " DEFAULT ".count_utf8_bytes()) {
				Ok(c) => sub(bytes, i + 1, c + 1)
				Err(_) => return Err("the DEFAULT of `${head.name}` has no `)`")
			}
		Err(_) => ""
	}
	checks = match at(" CHECK (") {
		Ok(i) => sub(bytes, i + 1, bytes.len())
		Err(_) => ""
	}
	identity = at(" GENERATED BY DEFAULT AS IDENTITY").is_ok() or ty == "INTEGER PRIMARY KEY" or ty == "INTEGER PRIMARY KEY AUTOINCREMENT"
	Ok({ name: head.name, text, ty, not_null: at(" NOT NULL").is_ok(), default, checks, identity })
}

## A table constraint, read.
constraint_of : Str -> Try(Migrate.Constraint, Str)
constraint_of = |text| {
	plain_key = { key: "", kind: Check, text, columns: [], ref_schema: "", ref_table: "", ref_columns: [], refs: "", on_delete: "", on_update: "", deferrable: "" }
	if text.starts_with("PRIMARY KEY (") {
		cols = ident_list(text.drop_prefix("PRIMARY KEY ")) ? |_| "a PRIMARY KEY with no column list"
		return Ok({ ..plain_key, key: "PRIMARY KEY", kind: PrimaryKey, columns: cols })
	}
	bytes = text.to_utf8()
	head = ident_at(bytes, "CONSTRAINT ".count_utf8_bytes()) ? |_| "`${text}` is not a column or a constraint"
	rest = sub(bytes, head.end + 1, bytes.len())
	named = { ..plain_key, key: head.name }
	if rest.starts_with("UNIQUE (") {
		cols = ident_list(rest.drop_prefix("UNIQUE ")) ? |_| "the UNIQUE `${head.name}` has no column list"
		Ok({ ..named, kind: Unique, columns: cols })
	} else if rest.starts_with("CHECK (") {
		Ok(named)
	} else if rest.starts_with("FOREIGN KEY (") {
		r = rest.to_utf8()
		open = "FOREIGN KEY ".count_utf8_bytes()
		close = close_of(r, open) ? |_| "the foreign key `${head.name}` has no `)`"
		cols = ident_list(sub(r, open, close + 1)) ? |_| "the foreign key `${head.name}` has no column list"
		tail = sub(r, close + 1, r.len())
		if !tail.starts_with(" REFERENCES ") {
			return Err("the foreign key `${head.name}` has no REFERENCES")
		}
		a = tail.to_utf8()
		target = qualified_at(a, " REFERENCES ".count_utf8_bytes()) ? |_| "the foreign key `${head.name}` references no quoted table"
		ref_close = close_of(a, target.end + 1) ? |_| "the foreign key `${head.name}` has no referenced columns"
		ref_cols = ident_list(sub(a, target.end + 1, ref_close + 1)) ? |_| "the foreign key `${head.name}` has no referenced columns"
		fk = fk_options(sub(a, ref_close + 1, a.len()))
		Ok({ ..named, kind: ForeignKey, columns: cols, ref_schema: target.schema, ref_table: target.name, ref_columns: ref_cols, refs: sub(a, 1, ref_close + 1), on_delete: fk.on_delete, on_update: fk.on_update, deferrable: fk.deferrable })
	} else {
		Err("`${text}` is not a column or a constraint")
	}
}

## The text of a foreign key after its referenced columns, read:
## ` ON DELETE <action> ON UPDATE <action>`, then ` DEFERRABLE` or
## ` DEFERRABLE INITIALLY DEFERRED` when the key is deferrable. A text
## without `ON UPDATE` updates with `NO ACTION`.
fk_options : Str -> { on_delete : Str, on_update : Str, deferrable : Str }
fk_options = |text| {
	deferrable =
		if text.ends_with(" DEFERRABLE INITIALLY DEFERRED") {
			"DEFERRABLE INITIALLY DEFERRED"
		} else if text.ends_with(" DEFERRABLE") {
			"DEFERRABLE"
		} else {
			""
		}
	actions = if (deferrable.is_empty()) text else text.drop_suffix(" ${deferrable}")
	match actions.drop_prefix(" ON DELETE ").split_first(" ON UPDATE ") {
		Ok(parts) => { on_delete: parts.before, on_update: parts.after, deferrable }
		Err(_) => { on_delete: actions.drop_prefix(" ON DELETE "), on_update: "NO ACTION", deferrable }
	}
}

## A `CREATE [UNIQUE ]INDEX "n" ON "t" (..)` line, read.
index_of : Str -> Try(Migrate.Index, Str)
index_of = |line| {
	start =
		if line.starts_with("CREATE INDEX ") {
			"CREATE INDEX ".count_utf8_bytes()
		} else if line.starts_with("CREATE UNIQUE INDEX ") {
			"CREATE UNIQUE INDEX ".count_utf8_bytes()
		} else {
			return Err("not a CREATE TABLE or CREATE INDEX")
		}
	bytes = line.to_utf8()
	name = ident_at(bytes, start) ? |_| "an index with no quoted name"
	on = " ON ".count_utf8_bytes()
	if sub(bytes, name.end, name.end + on) != " ON " {
		return Err("an index with no ON")
	}
	table = qualified_at(bytes, name.end + on) ? |_| "an index on no quoted table"
	Ok({ schema: table.schema, name: name.name, table: table.name, text: line })
}

## A table as its `CREATE TABLE` line.
table_text : Migrate.Table -> Str
table_text = |t| {
	parts = t.columns.map(|c| c.text).concat(t.constraints.map(|k| k.text))
	"CREATE TABLE ${qualified_text(t.schema, t.name)} (${Str.join_with(parts, ", ")})${if (t.strict) " STRICT" else ""}"
}

# ---------------------------------------------------------------------------
# The diff.

## The start of a snapshot's setup line.
setup_prefix : Str
setup_prefix = "-- setup: "

## The setup statements of the schema that the snapshot lacks, in the
## schema's order (each is safe to run twice, so a snapshot without setup
## lines gets all of them again), then a comment with an edit for each
## statement that the schema no longer has: its object may still be in use.
setup_items : Dialect.Renderer, List(Str), List(Str) -> List(Migrate.Item)
setup_items = |w, old, new| {
	added = new.keep_if(|s| !old.contains(s)).map(|s| stmt(w, Setup({ text: s })))
	dropped = old.keep_if(|s| !new.contains(s)).map(|s| { line: "-- the setup statement `${s}` is no longer in the schema", edit: Ok("drop its object by hand when nothing uses it") })
	added.concat(dropped)
}

plain : Str -> Migrate.Item
plain = |line| { line, edit: Err(NoEdit) }

## A statement of the plan, spelled by the dialect's compiler. A
## node with no form on the dialect is a statement that a person writes.
stmt : Dialect.Renderer, Ast.Ddl -> Migrate.Item
stmt = |r, d| match r.ddl(d) {
	Ok(pieces) => plain(Dialect.Pieces.finish(pieces, |_| "").sql)
	Err(e) => { line: "-- ${e.message()}", edit: Ok("write this statement for ${r.dialect()} by hand") }
}

## As `stmt`, with what a person must write in it first.
edited : Dialect.Renderer, Ast.Ddl, Str -> Migrate.Item
edited = |r, d, why| {
	item = stmt(r, d)
	match item.edit {
		Ok(_) => item
		Err(_) => { ..item, edit: Ok(why) }
	}
}

## The snapshot's model after the table renames, then the column renames.
renamed : Migrate.Plan -> Migrate.Model
renamed = |p| p.renames.fold(tables_renamed(p), rename_one)

## The snapshot's model after the table renames.
tables_renamed : Migrate.Plan -> Migrate.Model
tables_renamed = |p| p.table_renames.fold(p.old, |m, r| rename_table_one(p.kind, p.new, m, r))

## A name `<from>_x` as `<to>_x` when `names` has that, else the name.
moved : Str, Str, List(Str), Str -> Str
moved = |from, to, names, name| {
	prefix = "${from}_"
	if name.starts_with(prefix) {
		candidate = "${to}_${name.drop_prefix(prefix)}"
		if (names.contains(candidate)) candidate else name
	} else {
		name
	}
}

## The model after a table rename: the table's name; the foreign keys of
## every table that reference it, as both engines do; the names of its
## constraints that start with `<from>_` (when the schema has the same name
## with `<to>_`); and its indexes. PostgreSQL renames such an index, SQLite
## cannot, so there it keeps its name, and the plan drops and makes it again.
rename_table_one : Migrate.Kind, Migrate.Model, Migrate.Model, Migrate.TableRename -> Migrate.Model
rename_table_one = |kind, new, m, r| {
	from_text = qualified_text(r.from_schema, r.from)
	to_text = qualified_text(r.to_schema, r.to)
	keys = new.tables.find_first(|t| t.schema == r.to_schema and t.name == r.to).map_ok(|t| t.constraints.map(|k| k.key)) ?? []
	index_names = new.indexes.keep_if(|i| i.schema == r.to_schema and i.table == r.to).map(|i| i.name)
	ref_moved = |k|
		if k.ref_schema == r.from_schema and k.ref_table == r.from {
			refs = k.refs.replace_first("REFERENCES ${from_text} ", "REFERENCES ${to_text} ")
			{ ..k, text: k.text.replace_each(k.refs, refs), refs, ref_schema: r.to_schema, ref_table: r.to }
		} else {
			k
		}
	key_moved = |k| {
		key = if (k.key == "PRIMARY KEY") k.key else moved(r.from, r.to, keys, k.key)
		if key == k.key {
			k
		} else {
			{ ..k, key, text: "CONSTRAINT ${quote(key)}${k.text.drop_prefix("CONSTRAINT ${quote(k.key)}")}" }
		}
	}
	tables = m.tables.map(
		|t|
			if t.schema == r.from_schema and t.name == r.from {
				{ ..t, schema: r.to_schema, name: r.to, constraints: t.constraints.map(|k| ref_moved(key_moved(k))) }
			} else {
				{ ..t, constraints: t.constraints.map(ref_moved) }
			},
	)
	indexes = m.indexes.map(
		|i|
			if i.schema == r.from_schema and i.table == r.from {
				name = match kind {
					InPlace | Copy => moved(r.from, r.to, index_names, i.name)
					Rebuild => i.name
				}
				{ schema: r.to_schema, name, table: r.to, text: i.text.replace_first("${quote(i.name)} ON ${from_text}", "${quote(name)} ON ${to_text}") }
			} else {
				i
			},
	)
	{ ..m, tables, indexes }
}

## The statements of a table rename: `RENAME TO`, and on PostgreSQL the
## names that follow the table's: its primary key `<t>_pkey`, its column
## checks `<t>_<c>_check`, and the constraints and indexes that
## `rename_table_one` moves. A table moved to another schema is `SET SCHEMA`
## first (its indexes move with it), then `RENAME TO` in its new schema.
table_rename_items : Migrate.Plan, Migrate.TableRename -> List(Migrate.Item)
table_rename_items = |p, r| {
	moves = if (r.from_schema == r.to_schema) [] else [stmt(p.spell, SetSchema({ schema: r.from_schema, table: r.from, to: r.to_schema }))]
	base = moves.concat(if (r.from == r.to) [] else [stmt(p.spell, RenameTable({ schema: r.to_schema, from: r.from, to: r.to }))])
	match p.kind {
		Rebuild | Copy => base
		InPlace => {
			before = p.table_renames.take_first(p.table_renames.find_first_index(|x| x == r) ?? 0).fold(p.old, |m, x| rename_table_one(p.kind, p.new, m, x))
			after = rename_table_one(p.kind, p.new, before, r)
			old_table = before.tables.find_first(|x| x.schema == r.from_schema and x.name == r.from) ?? { schema: r.from_schema, name: r.from, columns: [], constraints: [], strict: Bool.False }
			new_table = after.tables.find_first(|x| x.schema == r.to_schema and x.name == r.to) ?? old_table
			rename_constraint = |a, b| stmt(p.spell, RenameConstraint({ schema: r.to_schema, table: r.to, from: a, to: b }))
			pkey = if (r.from != r.to and old_table.constraints.any(|k| k.key == "PRIMARY KEY")) [rename_constraint("${r.from}_pkey", "${r.to}_pkey")] else []
			checks = old_table.columns.keep_if(|c| c.checks != "" and r.from != r.to).map(|c| rename_constraint(check_name(r.from, c.name), check_name(r.to, c.name)))
			named = old_table.constraints.map2(new_table.constraints, |a, b| (a.key, b.key)).keep_if(|(a, b)| a != b).map(|(a, b)| rename_constraint(a, b))
			olds = before.indexes.keep_if(|i| i.schema == r.from_schema and i.table == r.from)
			news = after.indexes.keep_if(|i| i.schema == r.to_schema and i.table == r.to)
			indexes = olds.map2(news, |a, b| (a.name, b.name)).keep_if(|(a, b)| a != b).map(|(a, b)| stmt(p.spell, RenameIndex({ schema: r.to_schema, table: r.to, from: a, to: b })))
			base.concat(pkey).concat(checks).concat(named).concat(indexes)
		}
	}
}

## Whether two tables have the same columns, by name and type.
same_columns : Migrate.Table, Migrate.Table -> Bool
same_columns = |a, b| a.columns.map(|c| "${c.name} ${c.ty}") == b.columns.map(|c| "${c.name} ${c.ty}")

rename_one : Migrate.Model, Migrate.Rename -> Migrate.Model
rename_one = |m, r| {
	from = quote(r.from)
	to = quote(r.to)
	swap_name = |n| if (n == r.from) r.to else n
	ours = |sc, name| sc == r.schema and name == r.table
	tables = m.tables.map(
		|t|
			if ours(t.schema, t.name) {
				columns = t.columns.map(
					|c| {
						text = c.text.replace_each(from, to)
						{ ..c, name: swap_name(c.name), text, checks: c.checks.replace_each(from, to) }
					},
				)
				constraints = t.constraints.map(|k| { ..k, text: k.text.replace_each(from, to), columns: k.columns.map(swap_name), ref_columns: if (ours(k.ref_schema, k.ref_table)) k.ref_columns.map(swap_name) else k.ref_columns })
				{ ..t, columns, constraints }
			} else {
				constraints = t.constraints.map(
					|k|
						if ours(k.ref_schema, k.ref_table) and k.ref_columns.contains(r.from) {
							refs = k.refs.replace_each(from, to)
							{ ..k, text: k.text.replace_each(k.refs, refs), refs, ref_columns: k.ref_columns.map(swap_name) }
						} else {
							k
						},
				)
				{ ..t, constraints }
			},
	)
	indexes = m.indexes.map(|i| if (ours(i.schema, i.table)) { ..i, text: i.text.replace_each(from, to) } else i)
	{ ..m, tables, indexes }
}

## The statements of a rename: `RENAME COLUMN`, and on PostgreSQL the
## column's CHECK constraint renamed after it, so that its name stays the
## one PostgreSQL gives (`<table>_<column>_check`).
rename_items : Migrate.Plan, Migrate.Rename -> List(Migrate.Item)
rename_items = |p, r| {
	base = [stmt(p.spell, RenameColumn({ schema: r.schema, table: r.table, from: r.from, to: r.to }))]
	has_checks = tables_renamed(p).tables.find_first(|x| x.schema == r.schema and x.name == r.table).map_ok(|x| x.columns.any(|c| c.name == r.from and c.checks != "")) ?? Bool.False
	match p.kind {
		InPlace if has_checks => base.append(stmt(p.spell, RenameConstraint({ schema: r.schema, table: r.table, from: check_name(r.table, r.from), to: check_name(r.table, r.to) })))
		_ => base
	}
}

## The name PostgreSQL gives a column's CHECK.
check_name : Str, Str -> Str
check_name = |table, column| "${table}_${column}_check"

## Dropped columns and added columns of one table with the same type.
maybe_renamed : Migrate.Table, Migrate.Table -> List(Migrate.Warning)
maybe_renamed = |o, n| {
	gone = o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name))
	added = n.columns.keep_if(|c| !o.columns.any(|x| x.name == c.name))
	gone.join_map(|g| added.keep_if(|a| a.ty == g.ty).map(|a| MaybeRenamed({ table: shown(n), from: g.name, to: a.name })))
}

## Whether a type change keeps every value without a cast that can lose one.
widens : Str, Str -> Bool
widens = |from_text, to_text| {
	# MySQL writes `INT`, `FLOAT` and `DOUBLE`.
	same_type = |ty| match ty {
		"INT" => "INTEGER"
		"FLOAT" => "REAL"
		"DOUBLE" => "DOUBLE PRECISION"
		other => other
	}
	from = same_type(from_text)
	to = same_type(to_text)
	ints = ["SMALLINT", "INTEGER", "BIGINT"]
	match (ints.find_first_index(|x| x == from), ints.find_first_index(|x| x == to)) {
		(Ok(a), Ok(b)) => a < b
		(Ok(_), Err(_)) => to.starts_with("NUMERIC(")
		_ => (from == "REAL" and to == "DOUBLE PRECISION") or (from == "INTEGER" and to == "REAL") or widens_text(from_text, to_text)
	}
}

## Whether a text column's new type holds every value of the old one
## (`Def.varchar`): a longer `VARCHAR(n)`, or no length at all. The types are
## as a snapshot writes them, with a MySQL or SQL Server collation after them.
widens_text : Str, Str -> Bool
widens_text = |from_text, to_text| {
	bare = |ty| ty.split_first(" COLLATE ").map_ok(|parts| parts.before) ?? ty
	length = |ty| match ty.split_first("VARCHAR(") {
		Ok(parts) => U64.from_str(parts.after.drop_suffix(")")).map_err(|_| NoLength)
		Err(_) => Err(NoLength)
	}
	old_type = bare(from_text)
	new_type = bare(to_text)
	unbounded = ["TEXT", "LONGTEXT", "NVARCHAR(MAX)"]
	match (length(old_type), length(new_type)) {
		(Ok(a), Ok(b)) => a <= b and old_type.starts_with("N") == new_type.starts_with("N")
		(Ok(_), Err(_)) => unbounded.contains(new_type)
		_ => Bool.False
	}
}

## The changes of one table that both the snapshot and the schema have.
Changes : {
	warnings : List(Migrate.Warning),
	drop_fks : List(Migrate.Item),
	drop_others : List(Migrate.Item),
	columns : List(Migrate.Item),
	add_keys : List(Migrate.Item),
	add_fks : List(Migrate.Item),
	rebuild : List(Migrate.Section),
}

changes : Dialect.Renderer, Migrate.Kind, [EachChange, WholeColumn], Migrate.Table, Migrate.Table, Bool, List(Migrate.Index) -> Changes
changes = |r, kind, per, o, n, drop, staying| match kind {
	InPlace | Copy => in_place(r, per, o, n, drop)
	Rebuild => rebuilt(r, o, n, drop, staying)
}

## PostgreSQL: the `ALTER TABLE` forms. With `WholeColumn` (MySQL)
## the changes of one column are one `AlterColumn` with `Whole(changes)`.
in_place : Dialect.Renderer, [EachChange, WholeColumn], Migrate.Table, Migrate.Table, Bool -> Changes
in_place = |r, per, o, n, drop| {
	t = n.name
	sc = n.schema
	tn = shown(n)
	whole = per == WholeColumn
	one = |from, to, change| AlterColumn({ schema: sc, table: t, from, to, change: if (whole) Whole([change]) else widen(change) })
	alter = |from, to, change| stmt(r, one(from, to, change))
	var $warnings = []
	var $columns = []
	# Columns the schema dropped.
	for c in o.columns {
		if !n.columns.any(|x| x.name == c.name) {
			$warnings = $warnings.append(Dropped("${tn}.${c.name}"))
			if drop {
				$columns = $columns.append(stmt(r, DropColumn({ schema: sc, table: t, column: c.name })))
			} else if loose(c) {
				$columns = $columns.append(alter(c, loosened(c), DropNotNull))
			}
		}
	}
	for c in n.columns {
		match o.columns.find_first(|x| x.name == c.name) {
			Err(_) =>
				if c.not_null and c.default == "" and !c.identity {
					$warnings = $warnings.append(NoDefault({ table: tn, column: c.name }))
					filled = { ..c, text: with_default(c.text), default: "DEFAULT (NULL)" }
					$columns = $columns
						.append(edited(r, AddSnapColumn({ schema: sc, table: t, column: filled }), "write the value that the rows of `${tn}` get for `${c.name}`, in place of NULL in DEFAULT (NULL)"))
						.append(alter(filled, c, DropDefault))
				} else {
					$columns = $columns.append(stmt(r, AddSnapColumn({ schema: sc, table: t, column: c })))
				}
			Ok(x) if x.text == c.text => {}
			Ok(x) => {
				checks_changed = x.checks != c.checks
				default_changed = x.default != c.default
				if checks_changed and x.checks != "" {
					$columns = $columns.append(stmt(r, DropConstraint({ schema: sc, table: t, name: check_name(n.name, c.name), kind: Check })))
				}
				var $cs = []
				if default_changed and x.default != "" {
					$cs = $cs.append(DropDefault)
				}
				if x.identity and !c.identity {
					$cs = $cs.append(DropIdentity)
				}
				if x.ty != c.ty {
					$warnings = $warnings.append(TypeChanged({ table: tn, column: c.name, from: x.ty, to: c.ty }))
					$cs = $cs.append(Type({ convert: !widens(x.ty, c.ty) }))
				}
				if default_changed and c.default != "" {
					$cs = $cs.append(SetDefault)
				}
				if x.not_null and !c.not_null {
					$cs = $cs.append(DropNotNull)
				}
				if !x.not_null and c.not_null {
					$warnings = $warnings.append(NotNullAdded({ table: tn, column: c.name }))
					$cs = $cs.append(SetNotNull)
				}
				if !x.identity and c.identity {
					$cs = $cs.append(AddIdentity)
				}
				converts = $cs.any(
					|k| match k {
						Type(ty) => ty.convert
						_ => Bool.False
					},
				)
				$columns =
					if whole {
						if $cs.is_empty() {
							$columns
						} else if converts {
							$columns.append(edited(r, AlterColumn({ schema: sc, table: t, from: x, to: c, change: Whole($cs) }), "check that every value of `${tn}.${c.name}` converts from ${x.ty} to ${c.ty}"))
						} else {
							$columns.append(stmt(r, AlterColumn({ schema: sc, table: t, from: x, to: c, change: Whole($cs) })))
						}
					} else {
						$columns.concat(
							$cs.map(
								|k| match k {
									Type(ty) if ty.convert => edited(r, AlterColumn({ schema: sc, table: t, from: x, to: c, change: Type({ convert: Bool.True }) }), "check that every value of `${tn}.${c.name}` converts from ${x.ty} to ${c.ty}, or write the conversion after USING")
									_ => alter(x, c, k)
								},
							),
						)
					}
				if checks_changed and c.checks != "" {
					name = check_name(n.name, c.name)
					$warnings = $warnings.append(ConstraintAdded({ table: tn, name }))
					$columns = $columns.append(stmt(r, AddConstraint({ schema: sc, table: t, constraint: { key: name, kind: Check, text: "CONSTRAINT ${quote(name)} ${c.checks}", columns: [c.name], ref_schema: "", ref_table: "", ref_columns: [], refs: "", on_delete: "", on_update: "", deferrable: "" } })))
				}
			}
		}
	}
	# Table constraints, by name. The primary key is `<table>_pkey`. A
	# foreign key that only changed its name is renamed where the dialect
	# renames a constraint, and dropped and added elsewhere.
	changed_keys = o.constraints.keep_if(|k| !n.constraints.any(|x| x.key == k.key and x.text == k.text))
	new_keys = n.constraints.keep_if(|k| !o.constraints.any(|x| x.key == k.key and x.text == k.text))
	renames = fk_renames(r, sc, t, o, changed_keys, new_keys)
	gone = changed_keys.drop_if(|k| renames.any(|(from, _)| from.key == k.key))
	added = new_keys.drop_if(|k| renames.any(|(_, to)| to.key == k.key))
	fk_rename_items = renames.map(|(from, to)| stmt(r, RenameConstraint({ schema: sc, table: t, from: from.key, to: to.key })))
	drop_of = |k| match k.kind {
		PrimaryKey => stmt(r, DropConstraint({ schema: sc, table: t, name: "${n.name}_pkey", kind: PrimaryKey }))
		_ => stmt(r, DropConstraint({ schema: sc, table: t, name: k.key, kind: k.kind }))
	}
	is_fk = |k| match k.kind {
		ForeignKey => Bool.True
		_ => Bool.False
	}
	added_warnings = added.map(|k| ConstraintAdded({ table: tn, name: if (k.key == "PRIMARY KEY") "${n.name}_pkey" else k.key }))
	{
		warnings: $warnings.concat(added_warnings),
		drop_fks: fk_rename_items.concat(gone.keep_if(is_fk).map(drop_of)),
		drop_others: gone.drop_if(is_fk).map(drop_of),
		columns: $columns,
		add_keys: added.drop_if(is_fk).map(|k| stmt(r, AddConstraint({ schema: sc, table: t, constraint: k }))),
		add_fks: added.keep_if(is_fk).map(|k| stmt(r, AddConstraint({ schema: sc, table: t, constraint: k }))),
		rebuild: [],
	}
}

## The constraints that stay as they are but read a column whose type
## changes: a foreign key on the column or on the column it references, and
## with `with_keys` the primary key and the unique keys on the column.
linked_constraints : Bool, Migrate.Model, Migrate.Model -> List({ table : Migrate.Table, constraint : Migrate.Constraint })
linked_constraints = |with_keys, old, new| {
	retyped = new.tables.join_map(
		|n| match old.tables.find_first(|o| same(o, n)) {
			Ok(o) => n.columns.keep_if(|c| o.columns.any(|x| x.name == c.name and x.ty != c.ty)).map(|c| { table: n, column: c.name })
			Err(_) => []
		},
	)
	new.tables.join_map(
		|n| match old.tables.find_first(|o| same(o, n)) {
			Err(_) => []
			Ok(o) =>
				n.constraints
					.keep_if(|k| o.constraints.any(|x| x.key == k.key and x.text == k.text))
					.keep_if(
						|k| {
							own = retyped.any(|r| same(r.table, n) and k.columns.contains(r.column))
							theirs = retyped.any(|r| r.table.schema == k.ref_schema and r.table.name == k.ref_table and k.ref_columns.contains(r.column))
							match k.kind {
								ForeignKey => own or theirs
								PrimaryKey | Unique => with_keys and own
								Check => Bool.False
							}
						},
					)
					.map(|k| { table: n, constraint: k })
		},
	)
}

## The foreign keys of a table that only changed their names, as pairs of
## the old key (of `changed`) and the new one (of `added`), when the
## dialect renames a constraint (`RenameConstraint` has a form) and the
## old table has no constraint with the new name.
fk_renames : Dialect.Renderer, Str, Str, Migrate.Table, List(Migrate.Constraint), List(Migrate.Constraint) -> List((Migrate.Constraint, Migrate.Constraint))
fk_renames = |r, schema, table, o, changed, added| {
	renamed_text = |k, name| "CONSTRAINT ${quote(name)}${k.text.drop_prefix("CONSTRAINT ${quote(k.key)}")}"
	changed.keep_if(|k| k.kind == ForeignKey).keep_oks(
		|k| match added.find_first(|x| x.kind == ForeignKey and x.key != k.key and x.text == renamed_text(k, x.key) and !o.constraints.any(|c| c.key == x.key)) {
			Ok(x) =>
				match r.ddl(RenameConstraint({ schema, table, from: k.key, to: x.key })) {
					Ok(_) => Ok((k, x))
					Err(_) => Err(NoRename)
				}
			Err(_) => Err(NoRename)
		},
	)
}

## A change of one column as a `ColumnChange`.
widen : Ast.OneChange -> Ast.ColumnChange
widen = |k| match k {
	DropDefault => DropDefault
	SetDefault => SetDefault
	DropIdentity => DropIdentity
	AddIdentity => AddIdentity
	Type(ty) => Type(ty)
	DropNotNull => DropNotNull
	SetNotNull => SetNotNull
}

## The sequences of a table's identity columns, on a dialect that writes
## identity as a sequence.
sequences : Migrate.Plan, Migrate.Table -> List(Str)
sequences = |p, t| match p.identity {
	Sequence => t.columns.keep_if(|c| c.identity).map(|c| Dialect.sequence_of(p.spell.spec, t.schema, t.name, c.name))
	Inline => []
}

## Whether DuckDB must copy a table (12.2): on a
## table with an explicit index, or one that another table's foreign key
## references, every `ALTER` fails but `SET`/`DROP DEFAULT` and `ADD COLUMN`
## of a nullable column; constraints cannot be added or dropped; a key,
## foreign key or CHECK column keeps its type; identity is a sequence default;
## a new NOT NULL column with a clock default fails on a keyed table. `old`
## is the snapshot after the renames. A copy of a referenced table is
## refused by `copy_of`.
needs_copy : Migrate.Plan, Migrate.Model, Migrate.Table, Bool -> Bool
needs_copy = |p, old, n, drop| match old.tables.find_first(|o| same(o, n)) {
	Err(_) => Bool.False
	Ok(o) => {
		gone = o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name))
		added = n.columns.keep_if(|c| !o.columns.any(|x| x.name == c.name))
		pairs = n.columns.keep_oks(|c| o.columns.find_first(|x| x.name == c.name and x.text != c.text).map_ok(|x| (x, c)))
		in_key = |name| o.constraints.any(
			|k| match k.kind {
				Check => Bool.False
				_ => k.columns.contains(name)
			},
		)
		constraints_changed = o.constraints.len() != n.constraints.len() or !n.constraints.all(|k| o.constraints.any(|x| x.key == k.key and x.text == k.text))
		checks_changed = pairs.any(|(x, c)| x.checks != c.checks)
		identity_changed = pairs.any(|(x, c)| x.identity != c.identity) or added.any(|c| c.identity)
		# DuckDB cannot change the type of a column that a CHECK reads.
		in_check = |x| x.checks != "" or o.constraints.any(|k| k.kind == Check and k.text.contains("\"${x.name}\""))
		key_type = pairs.any(|(x, c)| x.ty != c.ty and (in_key(c.name) or in_check(x)))
		gone_key = drop and gone.any(|c| in_key(c.name))
		not_default = pairs.any(|(x, c)| x.ty != c.ty or x.not_null != c.not_null)
		touched = not_default or added.any(|c| c.not_null) or (drop and !gone.is_empty()) or (!drop and gone.any(loose))
		was_renamed = p.renames.any(|r| r.schema == n.schema and r.table == n.name) or p.table_renames.any(|r| r.to_schema == n.schema and r.to == n.name)
		blocked = old.indexes.any(|i| on_table(i, n)) or !referencing(old, n).is_empty()
		# DuckDB 2.0.1 fills a new NOT NULL column with a clock default as an
		# update, then fails on the table's key: "Cannot create index with
		# outstanding updates".
		clock_added = added.any(|c| c.not_null and !constant_default(c.default))
		constraints_changed or checks_changed or identity_changed or key_type or gone_key or clock_added or (blocked and (touched or was_renamed))
	}
}

## The other tables whose foreign keys reference a table.
referencing : Migrate.Model, Migrate.Table -> List(Str)
referencing = |m, n| m.tables.keep_if(|t| !same(t, n) and t.constraints.any(|k| k.ref_schema == n.schema and k.ref_table == n.name)).map(shown)

## The copy of a table on DuckDB: one ordinary section with the new
## table, the rows copied, the old table dropped, the new one renamed, and
## the model's indexes. A table that another table's foreign key references
## cannot be dropped, so that section asks a person to write it.
copy_of : Migrate.Plan, Migrate.Model, Migrate.Model, Migrate.Table, Migrate.Table, Bool -> Changes
copy_of = |p, old, new, o, n, drop| {
	r = p.spell
	gone_columns = o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name))
	target = if (drop) n else { ..n, columns: n.columns.concat(gone_columns.map(loosened)) }
	source = p.table_renames.find_first(|x| x.to_schema == n.schema and x.to == n.name).map_ok(|x| x.from) ?? n.name
	source_column = |name| p.renames.find_first(|x| x.schema == n.schema and x.table == n.name and x.to == name).map_ok(|x| x.from) ?? name
	rows = copy_rows(o, n, target, source_column)
	refs = referencing(old, n).concat(referencing(new, n))
	blocked = |item| match refs.fold([], |acc, x| if (acc.contains(x)) acc else acc.append(x)) {
		[] => item
		names => { ..item, edit: Ok("the tables ${Str.join_with(names.map(quote), ", ")} reference ${quote(n.name)} with a foreign key, and DuckDB cannot drop a referenced table, so it cannot copy it: write this section by hand") }
	}
	# A renamed table's identity gets a sequence of the new name, which starts at 1.
	new_sequences = sequences(p, n).keep_if(|q| !sequences(p, { ..o, name: source }).contains(q) or source != n.name).map(
		|q| if (source == n.name) stmt(r, CreateSequence({ name: q })) else edited(r, CreateSequence({ name: q }), "the copied rows keep their ids: write START WITH <the largest id + 1> after the name"),
	)
	temp = Migrate.new_name(n.name)
	create = blocked(stmt(r, CreateSnapTable({ ..target, name: temp })))
	insert = { line: "INSERT INTO ${qualified_text(n.schema, temp)} (${Str.join_with(rows.names, ", ")}) SELECT ${Str.join_with(rows.values, ", ")} FROM ${qualified_text(n.schema, source)}", edit: if (rows.edits.is_empty()) Err(NoEdit) else Ok(Str.join_with(rows.edits, "; ")) }
	indexes = new.indexes.keep_if(|i| on_table(i, n)).map(|i| stmt(r, CreateSnapIndex(i)))
	items = new_sequences.concat([create, insert, stmt(r, DropTable({ schema: n.schema, name: source, if_present: Bool.False })), stmt(r, RenameTable({ schema: n.schema, from: temp, to: n.name }))]).concat(indexes)
	added = n.constraints.keep_if(|k| !o.constraints.any(|x| x.key == k.key and x.text == k.text))
	warnings = gone_columns.map(|c| Dropped("${shown(n)}.${c.name}")).concat(rows.warnings).append(Copied(shown(n))).concat(added.map(|k| ConstraintAdded({ table: shown(n), name: k.key })))
	{ warnings, drop_fks: [], drop_others: [], columns: [], add_keys: [], add_fks: [], rebuild: [{ rebuild: "", items }] }
}

## The SQL type of SQLite's identity column (`INTEGER PRIMARY KEY`, with or
## without `AUTOINCREMENT`) without its key: `INTEGER`. Any other type as it is.
identity_bare : Str -> Str
identity_bare = |ty| ty.drop_suffix(" AUTOINCREMENT").drop_suffix(" PRIMARY KEY")

## The column names and values of a copy or a rebuild's `INSERT .. SELECT`:
## a changed type is a `CAST`, a new NOT NULL column with no default a `NULL`
## that a person replaces. `source_column` names a column in the old table.
copy_rows : Migrate.Table, Migrate.Table, Migrate.Table, (Str -> Str) -> { names : List(Str), values : List(Str), edits : List(Str), warnings : List(Migrate.Warning) }
copy_rows = |o, n, target, source_column| {
	var $warnings = []
	var $names = []
	var $values = []
	var $edits = []
	for c in target.columns {
		match o.columns.find_first(|x| x.name == c.name) {
			Ok(x) => {
				$names = $names.append(quote(c.name))
				from = quote(source_column(c.name))
				ty = identity_bare(c.ty)
				if identity_bare(x.ty) != ty {
					$warnings = $warnings.append(TypeChanged({ table: shown(n), column: c.name, from: x.ty, to: c.ty }))
					$values = $values.append("CAST(${from} AS ${ty})")
					if !widens(identity_bare(x.ty), ty) {
						$edits = $edits.append("check that every value of `${n.name}.${c.name}` converts from ${x.ty} to ${c.ty}, or write the conversion in place of CAST(..)")
					}
				} else {
					$values = $values.append(from)
				}
				if !x.not_null and c.not_null and !c.identity {
					$warnings = $warnings.append(NotNullAdded({ table: shown(n), column: c.name }))
				}
			}
			Err(_) =>
				if c.not_null and c.default == "" and !c.identity {
					$warnings = $warnings.append(NoDefault({ table: shown(n), column: c.name }))
					$names = $names.append(quote(c.name))
					$values = $values.append("NULL")
					$edits = $edits.append("write the value that the rows of `${n.name}` get for `${c.name}`, in place of the NULL for it")
				} else {
					{}
				}
		}
	}
	{ names: $names, values: $values, edits: $edits, warnings: $warnings }
}

## A column that `KeepData` keeps and the app no longer writes: with NOT
## NULL and no default, every insert fails, so the plan makes it nullable.
## An identity column has its own default.
loose : Migrate.Column -> Bool
loose = |c| c.not_null and c.default == "" and !c.identity

## A kept column as the snapshot records it: nullable when it is `loose`.
loosened : Migrate.Column -> Migrate.Column
loosened = |c| if (loose(c)) { ..c, text: c.text.replace_first(" NOT NULL", ""), not_null: Bool.False } else c

## A NOT NULL column's text with `DEFAULT (NULL)` after `NOT NULL`, for the
## person to fill.
with_default : Str -> Str
with_default = |text| match text.split_first(" NOT NULL") {
	Ok(parts) => "${parts.before} NOT NULL DEFAULT (NULL)${parts.after}"
	Err(_) => "${text} DEFAULT (NULL)"
}

## Whether a column's `DEFAULT (..)` text (or no default) is a constant: a
## literal text, number, blob, `NULL`, `TRUE` or `FALSE`, as `Def.default`
## writes them. A function call, such as the clock of `Def.default_now`, is not.
constant_default : Str -> Bool
constant_default = |text| {
	inner = text.drop_prefix("DEFAULT (").drop_suffix(")")
	if text == "" {
		Bool.True
	} else {
		match inner.to_utf8() {
			['\'', ..] | ['X', '\'', ..] | ['-', ..] => Bool.True
			[b, ..] if b >= '0' and b <= '9' => Bool.True
			_ => inner == "NULL" or inner == "TRUE" or inner == "FALSE"
		}
	}
}

## SQLite: `ADD COLUMN`, `DROP COLUMN` where SQLite allows them, else the
## rebuild.
rebuilt : Dialect.Renderer, Migrate.Table, Migrate.Table, Bool, List(Migrate.Index) -> Changes
rebuilt = |r, o, n, drop, staying| {
	t = quote(n.name)
	gone_columns = o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name))
	added_columns = n.columns.keep_if(|c| !o.columns.any(|x| x.name == c.name))
	changed = n.columns.keep_if(|c| o.columns.any(|x| x.name == c.name and x.text != c.text))
	constraints_changed = o.constraints.len() != n.constraints.len() or !n.constraints.all(|k| o.constraints.any(|x| x.key == k.key and x.text == k.text))
	used = |c| {
		q = quote(c.name)
		c.identity or o.constraints.any(|k| k.text.contains(q)) or staying.any(|i| on_table(i, o) and i.text.contains(q))
	}
	# SQLite's `ADD COLUMN` takes a constant default only: a clock default
	# (`Def.default_now`) is a rebuild.
	addable = |c| !c.identity and (!c.not_null or c.default != "") and constant_default(c.default)
	needs = !changed.is_empty() or constraints_changed or o.strict != n.strict or added_columns.any(|c| !addable(c)) or (drop and gone_columns.any(used)) or (!drop and gone_columns.any(loose))
	dropped_warnings = gone_columns.map(|c| Dropped("${n.name}.${c.name}"))
	if !needs {
		adds = added_columns.map(|c| stmt(r, AddSnapColumn({ schema: n.schema, table: n.name, column: c })))
		drops = if (drop) gone_columns.map(|c| stmt(r, DropColumn({ schema: n.schema, table: n.name, column: c.name }))) else []
		{ warnings: dropped_warnings, drop_fks: [], drop_others: [], columns: drops.concat(adds), add_keys: [], add_fks: [], rebuild: [] }
	} else {
		# The table as it will be: the schema's, with the kept columns.
		target = if (drop) n else { ..n, columns: n.columns.concat(gone_columns.map(loosened)) }
		rows = copy_rows(o, n, target, |name| name)
		added = n.constraints.keep_if(|k| !o.constraints.any(|x| x.key == k.key and x.text == k.text))
		warnings = dropped_warnings.append(Rebuilt(n.name)).concat(rows.warnings).concat(added.map(|k| ConstraintAdded({ table: n.name, name: k.key })))
		create = stmt(r, CreateSnapTable({ ..target, name: Migrate.new_name(n.name) }))
		insert = "INSERT INTO ${quote(Migrate.new_name(n.name))} (${Str.join_with(rows.names, ", ")}) SELECT ${Str.join_with(rows.values, ", ")} FROM ${t}"
		edit = if (rows.edits.is_empty()) Err(NoEdit) else Ok(Str.join_with(rows.edits, "; "))
		{ warnings, drop_fks: [], drop_others: [], columns: [], add_keys: [], add_fks: [], rebuild: [{ rebuild: n.name, items: [create, { line: insert, edit }] }] }
	}
}

## The model after a plan: the schema's, with what `KeepData` keeps.
model_after : Migrate.Plan, Migrate.Mode -> Migrate.Model
model_after = |p, mode| match mode {
	DropData => p.new
	KeepData => {
		old = renamed(p)
		tables = p.new.tables.map(
			|n| match old.tables.find_first(|o| same(o, n)) {
				Ok(o) => { ..n, columns: n.columns.concat(o.columns.keep_if(|c| !n.columns.any(|x| x.name == c.name)).map(loosened)) }
				Err(_) => n
			},
		)
		kept = old.tables.keep_if(|o| !p.new.tables.any(|n| same(n, o)))
		kept_indexes = old.indexes.keep_if(|i| kept.any(|k| on_table(i, k)) and !p.new.indexes.any(|n| same_index(n, i)))
		{ tables: tables.concat(kept), indexes: p.new.indexes.concat(kept_indexes), setups: p.new.setups }
	}
}

## A section's statements: each ends at a `;` that ends a line, outside
## quotes. Comment lines are left out; a last statement with no `;` counts.
split_statements : List(Str) -> List(Str)
split_statements = |lines| {
	var $out = []
	var $current = []
	var $in_dq = Bool.False
	var $in_sq = Bool.False
	for raw in lines {
		line = raw.trim_end()
		if !(line.trim().starts_with("--") and $current.is_empty()) and line.trim() != "" {
			for b in line.to_utf8() {
				if $in_dq {
					if b == dq {
						$in_dq = Bool.False
					}
				} else if $in_sq {
					if b == sq {
						$in_sq = Bool.False
					}
				} else if b == dq {
					$in_dq = Bool.True
				} else if b == sq {
					$in_sq = Bool.True
				}
			}
			if line.ends_with(";") and !$in_dq and !$in_sq {
				$out = $out.append(Str.join_with($current.append(line.drop_suffix(";")), "\n").trim())
				$current = []
			} else {
				$current = $current.append(line)
			}
		}
	}
	rest = Str.join_with($current, "\n").trim()
	if (rest == "") $out else $out.append(rest)
}

# ---------------------------------------------------------------------------
# Requests and cells.

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |sql, columns| { sql, params: [], columns, returns_rows: Bool.True }

cell_of : Dialect.Row, Str -> Try(Dialect.Cell, [Missing])
cell_of = |row, name| row.find_first(|c| c.name == name).map_ok(|c| c.cell).map_err(|_| Missing)

text_cell : Dialect.Row, Str -> Try(Str, [Missing, NotText])
text_cell = |row, name| match cell_of(row, name)? {
	Text(s) => Ok(s)
	Typed(t) => Ok(t.text)
	_ => Err(NotText)
}

int_cell : Dialect.Row, Str -> Try(U64, [Missing, NotInt])
int_cell = |row, name| match cell_of(row, name)? {
	Int(n) => n.to_u64_try().map_err(|_| NotInt)
	Text(s) => U64.from_str(s).map_err(|_| NotInt)
	_ => Err(NotInt)
}

bool_cell : Dialect.Row, Str -> Bool
bool_cell = |row, name| match cell_of(row, name) {
	Ok(Bool(b)) => b
	Ok(Int(n)) => n != 0
	Ok(Text(s)) => s == "t" or s == "true" or s == "1"
	_ => Bool.False
}

# ---------------------------------------------------------------------------
# The live catalog against the schema. The dialect's `Catalog` reads it.

## A key as text, the same for both sides of the comparison.
key_text : Str, List(Str) -> Str
key_text = |kind, cols| "${kind} (${Str.join_with(cols, ", ")})"

## A foreign key as text, the same for both sides of the comparison: its
## name and its deferral only where the catalog reports them.
fk_text : Dialect.Reports, Str, { name : Str, columns : List(Str), ref_schema : Str, ref_table : Str, ref_columns : List(Str), on_delete : Str, on_update : Str, deferrable : Str } -> Str
fk_text = |reports, home, k| {
	named = if (reports.?fk_names ?? Bool.False) "CONSTRAINT ${k.name} " else ""
	deferral = if ((reports.?fk_deferral ?? Bool.False) and !k.deferrable.is_empty()) " ${k.deferrable}" else ""
	"${named}FOREIGN KEY (${Str.join_with(k.columns, ", ")}) REFERENCES ${ref_shown(home, k.ref_schema, k.ref_table)} (${Str.join_with(k.ref_columns, ", ")}) ON DELETE ${k.on_delete} ON UPDATE ${k.on_update}${deferral}"
}

## A referenced table as both sides write it: its schema left out when it is
## `home`, the session's schema.
ref_shown : Str, Str, Str -> Str
ref_shown = |home, schema, name| Migrate.shown_name(if (schema == home) "" else schema, name)

live_key_text : Dialect.Reports, Str, Dialect.LiveKey -> Str
live_key_text = |reports, home, k| match k.kind {
	PrimaryKey => key_text("PRIMARY KEY", k.columns)
	Unique => key_text("UNIQUE", k.columns)
	ForeignKey => fk_text(reports, home, { name: k.name, columns: k.columns, ref_schema: k.ref_schema, ref_table: k.ref_table, ref_columns: k.ref_columns, on_delete: k.on_delete, on_update: k.on_update, deferrable: k.deferrable })
}

table_drift : Dialect.Catalog, Str, Migrate.Table, Dialect.LiveTable, List(Str) -> List(Migrate.Drift)
table_drift = |catalog, home, t0, live, index_names| {
	# Drift names the table as warnings do (`app.users`).
	t = { ..t0, name: shown(t0) }
	reports = catalog.reports()
	describe = |ty, not_null, identity| "${ty}${if (not_null) " NOT NULL" else ""}${if (identity) " IDENTITY" else ""}"
	expected_columns = t.columns.map(
		|c| {
			# SQLite's identity: `INTEGER`, or `INTEGER AUTOINCREMENT` as its catalog reads it.
			ty = c.ty.drop_suffix(" PRIMARY KEY").replace_each(" PRIMARY KEY AUTOINCREMENT", " AUTOINCREMENT")
			{ name: c.name, text: describe(catalog.column_type(ty), c.not_null, reports.identity and c.identity) }
		},
	)
	missing = expected_columns.keep_if(|c| !live.columns.any(|l| l.name == c.name)).map(|c| MissingColumn({ table: t.name, column: c.name }))
	extra = live.columns.keep_if(|l| !expected_columns.any(|c| c.name == l.name)).map(|l| ExtraColumn({ table: t.name, column: l.name }))
	differ = expected_columns.keep_oks(
		|c| match live.columns.find_first(|l| l.name == c.name) {
			Ok(l) => {
				found = describe(l.ty, l.not_null, reports.identity and l.identity)
				if (found == c.text) Err(Same) else Ok(Column({ table: t.name, column: c.name, expected: c.text, found }))
			}
			Err(_) => Err(Same)
		},
	)
	pk_identity = t.columns.keep_if(|c| c.identity and c.ty.starts_with("INTEGER PRIMARY KEY")).map(|c| key_text("PRIMARY KEY", [c.name]))
	expected_keys = pk_identity.concat(
		t.constraints.keep_oks(
			|k| match k.kind {
				PrimaryKey => Ok(key_text("PRIMARY KEY", k.columns))
				Unique => Ok(key_text("UNIQUE", k.columns))
				ForeignKey => Ok(fk_text(reports, home, { name: k.key, columns: k.columns, ref_schema: k.ref_schema, ref_table: k.ref_table, ref_columns: k.ref_columns, on_delete: k.on_delete, on_update: k.on_update, deferrable: k.deferrable }))
				Check => Err(NotAKey)
			},
		),
	)
	live_keys = live.keys.map(|k| live_key_text(reports, home, k))
	keys_missing = expected_keys.keep_if(|k| !live_keys.contains(k))
	keys_extra = live_keys.keep_if(|k| !expected_keys.contains(k))
	keys = if (keys_missing.is_empty() and keys_extra.is_empty()) [] else [Keys({ table: t.name, missing: keys_missing, extra: keys_extra })]
	index_missing = index_names.keep_if(|i| !live.indexes.contains(i)).map(|i| MissingIndex({ table: t.name, name: i }))
	index_extra = live.indexes.keep_if(|i| !index_names.contains(i)).map(|i| ExtraIndex({ table: t.name, name: i }))
	strict = if (reports.strict and live.strict != t.strict) [Strict({ table: t.name, expected: t.strict })] else []
	missing.concat(extra).concat(differ).concat(keys).concat(index_missing).concat(index_extra).concat(strict).concat(default_drift(t, live)).concat(check_drift(t0.name, t, live))
}

default_shown : Str -> Str
default_shown = |text| if (text == "") "no default" else "`${text}`"

## A default or check text in its canonical form; "" for no default and for
## `NULL`.
canonical : Str -> Try(Str, [Unread])
canonical = |text|
	if text == "" {
		Ok("")
	} else if is_clock(text) {
		Ok("<clock>")
	} else if Dialect.is_new_uuid(text) {
		Ok("<new uuid>")
	} else {
		Canon.of(text).map_ok(|c| if (c == "null") "" else c)
	}

## Whether a default text is the database clock of `Def.default_now`, as a
## snapshot writes it or as the engine's catalog gives it back: case, spaces,
## outer parentheses and `::text` casts aside.
is_clock : Str -> Bool
is_clock = |text| {
	squashed = Str.from_utf8(text.to_utf8().keep_if(|b| b != ' ').map(|b| if (b >= 'A' and b <= 'Z') b + 32 else b)) ?? ""
	bare = unwrapped(squashed.replace_each("::text", ""))
	clock_forms.contains(bare)
}

## Each dialect's clock, squashed as `is_clock` squashes it.
clock_forms : List(Str)
clock_forms = [
	"current_timestampattimezone'utc'",
	"timezone('utc',current_timestamp)",
	"strftime('%y-%m-%dt%h:%m:%f000z','now')",
	"cast(now()attimezone'utc'astimestamp)",
	"cast(timezone('utc',now())astimestamp)",
	"utc_timestamp(6)",
	"sysutcdatetime()",
]

## The text without the parentheses that enclose all of it.
unwrapped : Str -> Str
unwrapped = |text| {
	bytes = text.to_utf8()
	if bytes.first() == Ok('(') and bytes.last() == Ok(')') and encloses(bytes) {
		unwrapped(Str.from_utf8(bytes.drop_first(1).drop_last(1)) ?? text)
	} else {
		text
	}
}

## Whether the first `(` of the text closes at its last byte.
encloses : List(U8) -> Bool
encloses = |bytes| {
	var $depth = 0
	var $i = 0
	n = bytes.len()
	for b in bytes {
		if b == '(' {
			$depth = $depth + 1
		} else if b == ')' {
			$depth = $depth - 1
			if $depth == 0 and $i < n - 1 {
				return Bool.False
			}
		}
		$i = $i + 1
	}
	Bool.True
}

## The defaults of the schema's columns against the live ones. An
## identity column is left out: its default, where the catalog shows one, is
## the identity's sequence.
default_drift : Migrate.Table, Dialect.LiveTable -> List(Migrate.Drift)
default_drift = |t, live|
	t.columns.keep_if(|c| !c.identity).keep_oks(
		|c| {
			l = live.columns.find_first(|x| x.name == c.name)?
			want = c.default.drop_prefix("DEFAULT (").drop_suffix(")")
			match (canonical(want), canonical(l.default)) {
				(Ok(a), Ok(b)) if a == b => Err(NotFound)
				(Ok(_), Ok(_)) => Ok(DefaultChanged({ table: t.name, column: c.name, expected: want, found: l.default }))
				_ if want == l.default => Err(NotFound)
				(Err(_), _) => Ok(NotCompared({ table: t.name, what: "the default of `${c.name}`", text: want }))
				_ => Ok(NotCompared({ table: t.name, what: "the default of `${c.name}`", text: l.default }))
			}
		},
	)

## A check of either side: its name, its text and its canonical form.
Side : { name : Str, text : Str, canon : Try(Str, [Unread]) }

## The checks of the schema against the live ones, by their
## canonical form, not by name: DuckDB and SQL Server give a check names of
## their own, and a renamed table keeps the old names. A check of one side
## that the reader cannot read is `NotCompared`, and so is a check of the
## other side that would be missing or extra only because of it.
check_drift : Str, Migrate.Table, Dialect.LiveTable -> List(Migrate.Drift)
check_drift = |bare, t, live| {
	side = |name, text| { name, text, canon: canonical(text) }
	column_checks = t.columns.join_map(|c| Canon.check_texts(c.checks).map(|x| side("${bare}_${c.name}_check", x)))
	table_checks = t.constraints.keep_if(|k| k.kind == Check).join_map(|k| Canon.check_texts(k.text).map(|x| side(k.key, x)))
	want = column_checks.concat(table_checks)
	var $found = live.checks.map(|k| side(k.name, k.text))
	var $left = []
	for w in want {
		alike = |f| f.text == w.text or (f.canon.is_ok() and f.canon == w.canon)
		match $found.find_first_index(alike) {
			Ok(i) => {
				$found = $found.drop_at(i)
			}
			Err(_) => {
				$left = $left.append(w)
			}
		}
	}
	found_unread = $found.any(|f| f.canon.is_err())
	want_unread = $left.any(|w| w.canon.is_err())
	unread = |x| NotCompared({ table: t.name, what: if (x.name == "") "a check" else "the check `${x.name}`", text: x.text })
	var $out = []
	var $extra = $found
	for w in $left {
		pair = $extra.find_first_index(|f| f.name == w.name and f.name != "" and f.canon.is_ok() and w.canon.is_ok())
		match pair {
			Ok(i) => {
				f = $extra.get(i) ?? w
				$out = $out.append(CheckChanged({ table: t.name, name: w.name, expected: w.text, found: f.text }))
				$extra = $extra.drop_at(i)
			}
			Err(_) =>
				if w.canon.is_err() or found_unread {
					$out = $out.append(unread(w))
				} else {
					$out = $out.append(CheckMissing({ table: t.name, name: w.name, check: w.text }))
				}
		}
	}
	for f in $extra {
		if f.canon.is_err() or want_unread {
			$out = $out.append(unread(f))
		} else {
			$out = $out.append(ExtraCheck({ table: t.name, name: f.name, check: f.text, columns: Canon.columns(f.text) }))
		}
	}
	$out
}

# ---------------------------------------------------------------------------
# Defaults and checks against a live table (03 R220 to R222), with the texts
# PostgreSQL's catalog gives.

expr_snapshot : Str
expr_snapshot = "CREATE TABLE \"t\" (\"id\" BIGINT NOT NULL, \"n\" BIGINT NOT NULL DEFAULT (0), \"r\" TEXT NOT NULL DEFAULT ('a') CHECK (\"r\" IN ('a', 'b')), CONSTRAINT \"t_n_small\" CHECK ((\"n\" <= 10)), CONSTRAINT \"t_r_named\" CHECK ((NOT (\"r\" = ''))));\n"

## `verify!`'s drift of `expr_snapshot` against a live `t` with these
## defaults of `n` and `r` and these checks.
expr_drift : Str, Str, List(Dialect.LiveCheck) -> List(Migrate.Drift)
expr_drift = |n_default, r_default, checks| drift_of(expr_snapshot, n_default, r_default, checks)

drift_of : Str, Str, Str, List(Dialect.LiveCheck) -> List(Migrate.Drift)
drift_of = |snapshot, n_default, r_default, checks| {
	live = {
		schema: "",
		current: Bool.True,
		name: "t",
		strict: Bool.False,
		columns: [
			{ name: "id", ty: "BIGINT", not_null: Bool.True, identity: Bool.False, default: "" },
			{ name: "n", ty: "BIGINT", not_null: Bool.True, identity: Bool.False, default: n_default },
			{ name: "r", ty: "TEXT", not_null: Bool.True, identity: Bool.False, default: r_default },
		],
		keys: [],
		indexes: [],
		checks,
	}
	catalog = Dialect.Catalog.from({ requests: [], read: |_| Ok([live]), column_type: |ty| ty, reports: { identity: Bool.False, strict: Bool.False } })
	match Migrate.read(snapshot) {
		Ok(model) => Migrate.drift(model, catalog, []) ?? []
		Err(_) => [MissingTable("the snapshot does not read")]
	}
}

pg_checks : List(Dialect.LiveCheck)
pg_checks = [
	{ name: "t_n_small", text: "(n <= 10)" },
	{ name: "t_r_check", text: "(r = ANY (ARRAY['a'::text, 'b'::text]))" },
	{ name: "t_r_named", text: "(NOT (r = ''::text))" },
]

# A named column CHECK ends the type, with or without NOT NULL before it
# (F-15j2.1): MySQL and SQL Server name their column checks.
expect {
	types = ["\"a\" SMALLINT CONSTRAINT \"t_a_check\" CHECK (\"a\" BETWEEN 0 AND 255)", "\"a\" SMALLINT NOT NULL CONSTRAINT \"t_a_check\" CHECK (\"a\" BETWEEN 0 AND 255)", "\"a\" INT CONSTRAINT \"t_a_default\" DEFAULT (1)"].map(|c| column_of(c).map_ok(|x| x.ty) ?? "")
	types == ["SMALLINT", "SMALLINT", "INT"]
}

# The same defaults and checks, as the catalog writes them: no drift.
expect expr_drift("0", "'a'::text", pg_checks) == []

# A changed default, a changed check, a dropped check.
expect
	expr_drift("5", "'a'::text", [{ name: "t_n_small", text: "(n <= 20)" }, { name: "t_r_check", text: "(r = ANY (ARRAY['a'::text, 'b'::text]))" }])
		== [
			DefaultChanged({ table: "t", column: "n", expected: "0", found: "5" }),
			CheckChanged({ table: "t", name: "t_n_small", expected: "(\"n\" <= 10)", found: "(n <= 20)" }),
			CheckMissing({ table: "t", name: "t_r_named", check: "(NOT (\"r\" = ''))" }),
		]

# A default dropped, and an extra check, with the columns it reads.
expect
	expr_drift("", "'a'::text", pg_checks.append({ name: "t_n_even", text: "((n % 2) = 0)" }))
		== [
			DefaultChanged({ table: "t", column: "n", expected: "0", found: "" }),
			ExtraCheck({ table: "t", name: "t_n_even", check: "((n % 2) = 0)", columns: ["n"] }),
		]

# A text the reader cannot read is not compared, and so is the check it may
# stand for: no CheckMissing, no ExtraCheck.
expect
	expr_drift("0", "'a'::text", [{ name: "t_n_small", text: "(n <= 10)" }, { name: "t_r_check", text: "(r = ANY (ARRAY['a'::text, 'b'::text]))" }, { name: "t_r_other", text: "(r ~~ 'x%'::text)" }])
		== [
			NotCompared({ table: "t", what: "the check `t_r_named`", text: "(NOT (\"r\" = ''))" }),
			NotCompared({ table: "t", what: "the check `t_r_other`", text: "(r ~~ 'x%'::text)" }),
		]
expect expr_drift("some_function(1)", "'a'::text", pg_checks) == [NotCompared({ table: "t", what: "the default of `n`", text: "some_function(1)" })]

# SQLite adds a column with a constant default in place, and rebuilds the
# table for a clock default, which `ADD COLUMN` refuses ("Cannot add a column
# with non-constant default").
expect constant_default("") and constant_default("DEFAULT ('a''b')") and constant_default("DEFAULT (-1.5)") and constant_default("DEFAULT (0)") and constant_default("DEFAULT (X'00')") and constant_default("DEFAULT (NULL)")
expect !constant_default("DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z', 'now'))") and !constant_default("DEFAULT ((CURRENT_TIMESTAMP AT TIME ZONE 'UTC'))")

# The clock of `Def.default_now` (G4) is one default in a snapshot and in each
# engine's catalog, so `verify!` reports no drift for it.
expect is_clock("(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')") and is_clock("timezone('UTC'::text, CURRENT_TIMESTAMP)")
expect is_clock("strftime('%Y-%m-%dT%H:%M:%f000Z', 'now')") and is_clock("utc_timestamp(6)") and is_clock("UTC_TIMESTAMP(6)") and is_clock("(sysutcdatetime())") and is_clock("SYSUTCDATETIME()")
expect is_clock("CAST(now() AT TIME ZONE 'UTC' AS TIMESTAMP)") and !is_clock("0") and !is_clock("'now'") and !is_clock("(1) + (2)")
# The new UUID of `Def.default_uuid` as each dialect writes it and as each catalog gives it back.
expect canonical("gen_random_uuid()") == Ok("<new uuid>") and canonical("uuid()") == Ok("<new uuid>") and canonical("(UUID())") == Ok("<new uuid>")
expect canonical("(LOWER(CONVERT(CHAR(36), NEWID())))") == Ok("<new uuid>") and canonical("(lower(CONVERT([char](36),newid())))") == Ok("<new uuid>")
expect canonical("(lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6))))") == Ok("<new uuid>")
expect canonical("lower(hex(randomblob(16)))") != Ok("<new uuid>")
expect identity_bare("INTEGER PRIMARY KEY AUTOINCREMENT") == "INTEGER" and identity_bare("INTEGER PRIMARY KEY") == "INTEGER" and identity_bare("BIGINT") == "BIGINT"
expect canonical("(sysutcdatetime())") == canonical("SYSUTCDATETIME()") and canonical("timezone('UTC'::text, CURRENT_TIMESTAMP)") == canonical("(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')")

# A foreign key's options in a snapshot (27 K6): the actions, then the deferral.
expect fk_options(" ON DELETE CASCADE ON UPDATE SET NULL DEFERRABLE INITIALLY DEFERRED") == { on_delete: "CASCADE", on_update: "SET NULL", deferrable: "DEFERRABLE INITIALLY DEFERRED" }
expect fk_options(" ON DELETE NO ACTION ON UPDATE RESTRICT DEFERRABLE") == { on_delete: "NO ACTION", on_update: "RESTRICT", deferrable: "DEFERRABLE" }
expect fk_options(" ON DELETE SET DEFAULT ON UPDATE CASCADE") == { on_delete: "SET DEFAULT", on_update: "CASCADE", deferrable: "" }
expect fk_options(" ON DELETE RESTRICT") == { on_delete: "RESTRICT", on_update: "NO ACTION", deferrable: "" }

fk_snapshot : Str
fk_snapshot = "CREATE TABLE \"p\" (\"id\" BIGINT NOT NULL, PRIMARY KEY (\"id\"));\nCREATE TABLE \"c\" (\"p\" BIGINT NOT NULL, CONSTRAINT \"c_link\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\") ON DELETE CASCADE ON UPDATE SET NULL DEFERRABLE INITIALLY DEFERRED);\n"

## `verify!`'s keys drift of a snapshot (`fk_snapshot`) against a live `c`
## whose foreign key is `live`, on a catalog that reports `reports`.
fk_drift_of : Str, Dialect.Reports, Dialect.LiveKey -> List(Migrate.Drift)
fk_drift_of = |snapshot, reports, live| {
	table = |name, keys| { schema: "", current: Bool.True, name, strict: Bool.False, columns: [{ name: if (name == "p") "id" else "p", ty: "BIGINT", not_null: Bool.True, identity: Bool.False, default: "" }], keys, indexes: [], checks: [] }
	tables = [table("p", [Dialect.plain_key(PrimaryKey, ["id"])]), table("c", [live])]
	catalog = Dialect.Catalog.from({ requests: [], read: |_| Ok(tables), column_type: |ty| ty, reports })
	match Migrate.read(snapshot) {
		Ok(model) =>
			(Migrate.drift(model, catalog, []) ?? []).keep_if(
				|d| match d {
					Keys(_) => Bool.True
					_ => Bool.False
				},
			)
		Err(_) => [MissingTable("the snapshot does not read")]
	}
}

fk_live : Dialect.LiveKey
fk_live = { ..Dialect.plain_key(ForeignKey, ["p"]), ref_table: "p", ref_columns: ["id"], on_delete: "CASCADE", on_update: "SET NULL", deferrable: "DEFERRABLE INITIALLY DEFERRED", name: "c_link" }

# The same key: no drift, whatever the catalog reports.
expect fk_drift_of(fk_snapshot, { identity: Bool.False, strict: Bool.False, fk_names: Bool.True, fk_deferral: Bool.True }, fk_live) == []
expect fk_drift_of(fk_snapshot, { identity: Bool.False, strict: Bool.False }, { ..fk_live, deferrable: "", name: "" }) == []

# A changed update action is drift on every catalog; a changed name and
# deferral only on a catalog that reports them.
expect
	fk_drift_of(fk_snapshot, { identity: Bool.False, strict: Bool.False }, { ..fk_live, on_update: "NO ACTION" })
		== [Keys({ table: "c", missing: ["FOREIGN KEY (p) REFERENCES p (id) ON DELETE CASCADE ON UPDATE SET NULL"], extra: ["FOREIGN KEY (p) REFERENCES p (id) ON DELETE CASCADE ON UPDATE NO ACTION"] })]
expect
	fk_drift_of(fk_snapshot, { identity: Bool.False, strict: Bool.False, fk_names: Bool.True, fk_deferral: Bool.True }, { ..fk_live, deferrable: "DEFERRABLE", name: "c_p_fkey" })
		== [Keys({ table: "c", missing: ["CONSTRAINT c_link FOREIGN KEY (p) REFERENCES p (id) ON DELETE CASCADE ON UPDATE SET NULL DEFERRABLE INITIALLY DEFERRED"], extra: ["CONSTRAINT c_p_fkey FOREIGN KEY (p) REFERENCES p (id) ON DELETE CASCADE ON UPDATE SET NULL DEFERRABLE"] })]
expect fk_drift_of(fk_snapshot, { identity: Bool.False, strict: Bool.False }, { ..fk_live, deferrable: "DEFERRABLE", name: "c_p_fkey" }) == []
