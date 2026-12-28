import sql.Dialect

## The writer of `MigrateCli import`: the catalog of any
## dialect (tables, columns, keys, indexes, enums, domains), and the Roc
## module written from it through a dialect's `Profile`. Each dialect's
## reader (PgImport, SqliteImport, DuckImport, MyImport, MsImport) gives
## its catalog requests, reads their rows into an `Import.Catalog`, and
## gives its profile. Pure, so its expects run without a database.
##
## The module has, per table, a row type and a `define()` chain, and for a
## table with a column that the database fills other than an identity `id`
## an insert type and its target. With typed keys (the default), a table whose primary key is one column of an
## integer, text or UUID type has a nominal row whose key names it
## (`Sql.Key(Schema.People)` for a `BIGINT` identity, which the database
## generates, `Sql.KeyOf(Schema.People, Str)` for a key the app gives), and
## each foreign key column has the type of
## the column it references; per enum a tag union (labels that are tag names) or an opaque
## `Str`; per domain over a type of the package a wrapper type; and the
## `Postgres.native_types` plugin with the types (its statements safe to run
## twice); a column of a bounded text is `varchar`, and a column of a type that
## a `u128` plugin makes is a `U128`, with the plugin in the config. What it
## cannot write is in `unwritten`, one line per item.
Import :: [].{

	## A column: `ty` is the catalog's type text; `kind` is `b` for a type of
	## the engine, `e` for an enum and `d` for a domain (PostgreSQL's
	## `typtype`, of the element type for an array), and `base` the type's
	## name as an `Enum`'s or a `Domain`'s `shown` writes it. `never_reused`:
	## the identity never gives a value twice (SQLite's `AUTOINCREMENT`).
	Column : { name : Str, ty : Str, kind : Str, base : Str, not_null : Bool, identity : Bool, never_reused : Bool, default : Str }

	## A constraint: `kind` is `p`, `u`, `f` or `c`, and `name` is "" when the
	## catalog has no name. `on_delete` and `on_update` are PostgreSQL's
	## action codes (`a` no action, `r`, `c`, `n`, `d`). `deferrable` is a
	## foreign key's `DEFERRABLE`, `DEFERRABLE INITIALLY DEFERRED` or "".
	## `text` is the constraint's text (`CHECK (..)` for a check).
	Key : { name : Str, kind : Str, columns : List(Str), ref_schema : Str, ref_table : Str, ref_columns : List(Str), on_delete : Str, on_update : Str, deferrable : Str, text : Str }

	## An index that no key makes: `plain` when its keys are columns in
	## the default order, with no `WHERE` and nothing else.
	Index : { name : Str, unique : Bool, plain : Bool, columns : List(Str), text : Str }

	## A table; `notes` are what its reader found that the module cannot say
	## (SQLite: a table that is not `STRICT`).
	Table : { schema : Str, name : Str, current : Bool, columns : List(Import.Column), keys : List(Import.Key), indexes : List(Import.Index), notes : List(Str) }

	Enum : { schema : Str, name : Str, current : Bool, shown : Str, labels : List(Str) }

	Domain : { schema : Str, name : Str, current : Bool, shown : Str, base : Str, base_kind : Str, not_null : Bool, default : Str, checks : List({ name : Str, text : Str }) }

	Catalog : { tables : List(Import.Table), enums : List(Import.Enum), domains : List(Import.Domain) }

	## A mapped column type: the Roc type, the `numeric` arguments ("" for
	## none), the length of a `varchar` ("" for none), and why it differs from
	## the database's column ("" when it does not).
	Mapped : { roc : Str, numeric : Str, varchar : Str, note : Str }

	## What the writer needs of a dialect:
	## - `title`: the engine's name in the module's header;
	## - `dialect_module`: the package module of the dialect (`Postgres`, `Sqlite`, ..);
	## - `schemas`: whether the dialect has schemas (`Sql.table_in`);
	## - `scalar`: the Roc type of a catalog type text;
	## - `natives`: how an enum is written: `Created` (`Postgres.native_type`
	##   and its `CREATE TYPE` statement), `Inline` (`Mysql.enum_type`);
	## - `native_kinds`: what the native types are, for a comment;
	## - `rename_key`, `rename_index`: how a key and an index are renamed, for
	##   the notes (" (ALTER INDEX .. RENAME TO)"), or "";
	## - `package_checks`: an integer column with the check that the package
	##   writes for a narrower Roc type (`<t>_<c>_check`: `IN (0, 1)` for a
	##   `Bool`, the range of an `I8`, `U8`, `U16`, `U32`) is written with that
	##   type, and the check is not listed;
	## - `one_integer`: every integer column has one type (SQLite's
	##   `INTEGER`), so the check alone says the Roc type (`I16`, `I32` too);
	## - `u128_plugin`: the plugin that a `U128` column needs, from the
	##   column's type text (`Postgres.u128`, `Postgres.uint128`, `Mysql.u128`, ..);
	## - `rerun`: how a statement that makes a type is safe to run twice:
	##   `DoBlock` (a `DO` block that ignores `duplicate_object`) or
	##   `IfNotExists` (`CREATE TYPE IF NOT EXISTS`).
	Profile : {
		title : Str,
		dialect_module : Str,
		schemas : Bool,
		scalar : Str -> Import.Mapped,
		natives : [Created, Inline],
		native_kinds : Str,
		rename_key : Str,
		rename_index : Str,
		package_checks : Bool,
		one_integer : Bool,
		u128_plugin : Str -> Str,
		rerun : [DoBlock, IfNotExists],
	}

	## The keys and checks of a table of `verify!`'s catalog as the writer's
	## keys, each key's name the catalog's (a foreign key's), else from
	## `name_of` ("" when the catalog has none).
	live_keys : Dialect.LiveTable, (Dialect.LiveKey -> Str) -> List(Import.Key)
	live_keys = |t, name_of| {
		keys = t.keys.map(
			|k| {
				kind = match k.kind {
					PrimaryKey => "p"
					Unique => "u"
					ForeignKey => "f"
				}
				name = if (k.name.is_empty()) name_of(k) else k.name
				{ name, kind, columns: k.columns, ref_schema: k.ref_schema, ref_table: k.ref_table, ref_columns: k.ref_columns, on_delete: Import.action_code(k.on_delete), on_update: Import.action_code(k.on_update), deferrable: k.deferrable, text: "" }
			},
		)
		checks = t.checks.map(|c| { name: c.name, kind: "c", columns: [], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: if (c.text.starts_with("(") and enclosed(c.text)) "CHECK ${c.text}" else "CHECK (${c.text})" })
		keys.concat(checks)
	}

	## The indexes of the table `schema`.`table` from rows of one key column
	## each, in order: `schema`, `table`, `name`, `unique`, `plain` (the
	## column is a column, in the default order), `column`, `part` (the key
	## as SQL, for the notes), and `text` (the index's statement, or "").
	indexes_of : List(Dialect.Row), Str, Str -> List(Import.Index)
	indexes_of = |rows, schema, table| {
		text = Dialect.cell_text
		mine = rows.keep_if(|r| text(r, "table") == table and text(r, "schema") == schema)
		names = mine.fold([], |acc, r| if (acc.contains(text(r, "name"))) acc else acc.append(text(r, "name")))
		names.map(
			|n| {
				parts = mine.keep_if(|r| text(r, "name") == n)
				first = parts.first() ?? []
				unique = Dialect.cell_bool(first, "unique")
				given = text(first, "text")
				shown = if (given != "") given else "${if (unique) "UNIQUE " else ""}INDEX ${n} (${Str.join_with(parts.map(|r| text(r, "part")), ", ")})"
				{ name: n, unique, plain: parts.all(|r| Dialect.cell_bool(r, "plain") and text(r, "column") != ""), columns: parts.map(|r| text(r, "column")), text: shown }
			},
		)
	}

	## The length `n` of a type written `<word>(n)` for one of `words` (case
	## ignored), or "" when `ty` is another type (`varchar(max)` too).
	length_of : Str, List(Str) -> Str
	length_of = |ty, words| {
		lower = ty.with_ascii_lowercased()
		inner = lower.drop_prefix(words.find_first(|w| lower.starts_with("${w}(")) ?? "?").drop_prefix("(").drop_suffix(")")
		is_length = words.any(|w| lower.starts_with("${w}(")) and lower.ends_with(")") and inner != "" and inner.to_utf8().all(|b| b >= '0' and b <= '9')
		if (is_length) inner else ""
	}

	## Each `--schema` name: lowercase letters, digits and `_`, starting with
	## a letter.
	schemas_ok : List(Str) -> Try({}, Str)
	schemas_ok = |extra| {
		for s in extra {
			if !name_ok(s) {
				return Err("`--schema ${s}`: a schema name here is lowercase letters, digits and `_`, starting with a letter")
			}
		}
		Ok({})
	}

	## A catalog's default in the form the writer reads (PostgreSQL's): the
	## outer parentheses, a `COLLATE` after a string, SQL Server's `N` before
	## one and DuckDB's `CAST('..' AS T)` taken off; `TRUE` as `true`.
	literal : Str -> Str
	literal = |text| {
		var $t = text.trim()
		var $steps = 0
		while $steps < 8 {
			if $t.starts_with("(") and $t.ends_with(")") and enclosed($t) {
				$t = $t.drop_prefix("(").drop_suffix(")").trim()
			} else {
				match without_collate($t) {
					Ok(shorter) => {
						$t = shorter
					}
					Err(_) => break
				}
			}
			$steps = $steps + 1
		}
		if $t.starts_with("N'") {
			$t = $t.drop_prefix("N")
		}
		# MySQL writes `DEFAULT (-1)` as `-(1)`, SQL Server as `((-1))`.
		if $t.starts_with("-(") and $t.ends_with(")") and $t.drop_prefix("-(").drop_suffix(")").to_utf8().all(|b| b >= '0' and b <= '9') {
			$t = "-${$t.drop_prefix("-(").drop_suffix(")")}"
		}
		if $t.starts_with("CAST('") and $t.ends_with(")") {
			match $t.drop_prefix("CAST(").split_last("' AS ") {
				Ok(x) if !x.after.contains("'") => {
					$t = "${x.before}'"
				}
				_ => {}
			}
		}
		match $t {
			"TRUE" => "true"
			"FALSE" => "false"
			other => other
		}
	}

	## PostgreSQL's code of a foreign key's action in SQL words (`NO ACTION`,
	## `CASCADE`, `SET_NULL`, ..): `a`, `r`, `c`, `n`, `d`.
	action_code : Str -> Str
	action_code = |words| match words.with_ascii_uppercased().replace_each("_", " ") {
		"RESTRICT" => "r"
		"CASCADE" => "c"
		"SET NULL" => "n"
		"SET DEFAULT" => "d"
		_ => "a"
	}

	## The labels of a SQL list of quoted texts, such as `'a','it''s'`
	## (MySQL's `enum(..)` without its parentheses), quotes undoubled.
	labels_of : Str -> List(Str)
	labels_of = |text| {
		var $out = []
		var $cur = []
		var $inside = Bool.False
		var $i = 0
		bytes = text.to_utf8()
		while $i < bytes.len() {
			b = bytes.get($i) ?? 0
			if $inside {
				if b == '\'' and bytes.get($i + 1) == Ok('\'') {
					$cur = $cur.append(b)
					$i = $i + 1
				} else if b == '\'' {
					$out = $out.append(Str.from_utf8($cur) ?? "")
					$cur = []
					$inside = Bool.False
				} else {
					$cur = $cur.append(b)
				}
			} else if b == '\'' {
				$inside = Bool.True
			}
			$i = $i + 1
		}
		$out
	}

	## Whether a name is a Roc field name as it is (lowercase ASCII letters,
	## digits and `_`, starting with a letter, not a keyword).
	is_ident : Str -> Bool
	is_ident = |s| ident_ok(s)

	## The Roc module `module_name` for the catalog (read from the schemas
	## `schemas`) of the dialect of `profile`, and what it could not write,
	## with typed keys.
	module_text : Import.Profile, Str, List(Str), Import.Catalog -> { text : Str, unwritten : List(Str) }
	module_text = |profile, module_name, schemas, cat| Import.module_text_with(profile, module_name, schemas, cat, { typed_keys: Bool.True })

	## As `module_text`; with `typed_keys` false, every row is an alias and
	## every key column has its plain type (`--plain-keys`, 0.0.4's output).
	module_text_with : Import.Profile, Str, List(Str), Import.Catalog, { typed_keys : Bool } -> { text : Str, unwritten : List(Str) }
	module_text_with = |profile, module_name, schemas, cat, opts| {
		scalar = profile.scalar
		u128_plugin = profile.u128_plugin
		var $notes = []
		var $types = []
		var $codecs = []
		var $natives = []
		var $setup = []
		var $plugins = []
		var $made_schemas = []

		# Enums and domains: their Roc types first, so columns can name them.
		for e in cat.enums {
			tname = type_name(e.schema, e.name, e.current)
			if !name_ok(e.name) or !name_ok(e.schema) {
				$notes = $notes.append("the enum ${e.shown}: its name is not lowercase letters, digits and `_`; its columns are written `Str`")
			} else {
				if !e.current and !$made_schemas.contains(e.schema) {
					$setup = $setup.append("CREATE SCHEMA IF NOT EXISTS \"${e.schema}\"")
					$made_schemas = $made_schemas.append(e.schema)
				}
				match profile.natives {
					Created => {
						$setup = $setup.append(rerunnable(profile.rerun, "CREATE TYPE ${e.shown} AS ENUM (${Str.join_with(e.labels.map(|l| "'${l.replace_each("'", "''")}'"), ", ")})"))
					}
					Inline => {}
				}
				$natives = $natives.append({ roc: tname, sql: e.shown, labels: e.labels })
				tags = !e.labels.is_empty() and e.labels.all(tag_ok)
				$types = $types.append({ sql: e.shown, roc: "${module_name}.${tname}", tags })
				$codecs = $codecs.append(if (tags) tag_enum_text(e, tname, "${module_name}.${tname}") else str_enum_text(e, tname, "${module_name}.${tname}"))
			}
		}
		for d in cat.domains {
			tname = type_name(d.schema, d.name, d.current)
			base = scalar(d.base)
			if is_u128_domain(d) {
				# The domain of `Postgres.u128`: the type is `U128`, and the config has the plugin.
				$types = $types.append({ sql: d.shown, roc: "U128", tags: Bool.False })
			} else if !name_ok(d.name) or !name_ok(d.schema) {
				$notes = $notes.append("the domain ${d.shown}: its name is not lowercase letters, digits and `_`; its columns are written `Str`")
			} else if d.base_kind != "b" or base.note != "" or d.base.ends_with("[]") or !domain_base_ok(base.roc) {
				$notes = $notes.append("the domain ${d.shown} over ${d.base}: no Roc type of the package holds it; its columns are written `Str`")
			} else {
				if !d.current and !$made_schemas.contains(d.schema) {
					$setup = $setup.append("CREATE SCHEMA IF NOT EXISTS \"${d.schema}\"")
					$made_schemas = $made_schemas.append(d.schema)
				}
				default = if (d.default == "") "" else " DEFAULT ${d.default}"
				not_null = if (d.not_null) " NOT NULL" else ""
				checks = d.checks.map(|c| " CONSTRAINT \"${c.name.replace_each("\"", "\"\"")}\" ${c.text}")
				$setup = $setup.append(rerunnable(DoBlock, "CREATE DOMAIN ${d.shown} AS ${d.base}${default}${not_null}${Str.join_with(checks, "")}"))
				$natives = $natives.append({ roc: tname, sql: d.shown, labels: [] })
				$types = $types.append({ sql: d.shown, roc: "${module_name}.${tname}", tags: Bool.False })
				$codecs = $codecs.append(domain_text(d, tname, "${module_name}.${tname}", base.roc))
			}
		}

		# Tables.
		taken = $natives.map(|n| n.roc).concat([module_name, "${module_name}Dialect", "Db"])
		var $written = []
		for t in cat.tables {
			value = table_value(t)
			bad = t.columns.keep_if(|c| !ident_ok(c.name)).map(|c| c.name)
			if !ident_ok(table_value(t)) or !name_ok(t.name) or !name_ok(t.schema) {
				$notes = $notes.append("the table ${shown_table(t)}: its name is not lowercase letters, digits and `_`; not written")
			} else if !bad.is_empty() {
				$notes = $notes.append("the table ${shown_table(t)}: the columns ${Str.join_with(bad, ", ")} are not Roc field names (lowercase letters, digits and `_`, not a keyword); not written")
			} else {
				row0 = camel(value)
				row = if (taken.contains(row0)) "${row0}Row" else row0
				$written = $written.append({ table: t, value, row })
			}
		}

		# Typed keys (26 R526): the one-column primary key of each table, of a
		# type a key may have, is a key of its row, unless it is also a
		# one-column foreign key (it then has the type of the key it
		# references); then each foreign key column takes the type of the
		# column it references, to a fixed point (a chain of keys).
		written = $written
		var $keyed = []
		if opts.typed_keys {
			for w in written {
				t = w.table
				match t.keys.find_first(|k| k.kind == "p") {
					Ok(k) =>
						match k.columns {
							[one] =>
								match t.columns.find_first(|c| c.name == one) {
									Ok(c) => {
										base = column_of(profile, $types, t, c).0.roc
										also_foreign = t.keys.any(|f| f.kind == "f" and f.columns == [one])
										if c.kind == "b" and key_storage.contains(base) and !also_foreign {
											row_ref = "${module_name}.${w.row}"
											# An identity, and a UUID key whose default is a new UUID, are keys
											# that the database generates. The app gives any other key (27 R535, R539).
											roc = match generated_by(profile, c, base) {
												Engine if base == "I64" => "Sql.Key(${row_ref})"
												Engine | Default => "Sql.GeneratedOf(${row_ref}, ${base})"
												NotGenerated => "Sql.KeyOf(${row_ref}, ${base})"
											}
											$keyed = $keyed.append({ schema: t.schema, table: t.name, column: one, roc, base, own: Bool.True })
										}
									}
									Err(_) => {}
								}
							_ => {}
						}
					Err(_) => {}
				}
			}
			var $round = 0
			var $grew = Bool.True
			while $grew and $round <= written.len() {
				$grew = Bool.False
				for w in written {
					t = w.table
					for k in t.keys {
						if k.kind == "f" and k.columns.len() == k.ref_columns.len() {
							for (i, col) in k.columns.map_with_index(|c, i| (i, c)) {
								ref_col = k.ref_columns.get(i) ?? ""
								mine = $keyed.any(|x| x.schema == t.schema and x.table == t.name and x.column == col)
								base = match t.columns.find_first(|c| c.name == col) {
									Ok(c) => column_of(profile, $types, t, c).0.roc
									Err(_) => ""
								}
								match $keyed.find_first(|x| x.schema == k.ref_schema and x.table == k.ref_table and x.column == ref_col) {
									Ok(x) if !mine and x.base == base => {
										$keyed = $keyed.append({ schema: t.schema, table: t.name, column: col, roc: x.roc, base, own: Bool.False })
										$grew = Bool.True
									}
									_ => {}
								}
							}
						}
					}
				}
				$round = $round + 1
			}
		}
		keyed = $keyed
		var $blocks = []
		var $rows = []
		var $defs = []
		for w in written {
			t = w.table
			name = shown_table(t)
			var $row_fields = []
			var $new_fields = []
			var $made = Bool.False
			var $chain = []
			var $roc_of = []
			var $used_checks = []
			for n in t.notes {
				$notes = $notes.append("${name}: ${n}")
			}
			pk = t.keys.find_first(|k| k.kind == "p")
			# A one-column primary key that the database makes is written
			# `identity`. A UUID key is one only as a `Sql.GeneratedOf` (typed keys).
			pk_columns = pk.map_ok(|k| k.columns) ?? []
			identity_pk = match pk_columns {
				[one] =>
					match t.columns.find_first(|c| c.name == one and c.kind == "b" and !c.ty.ends_with("[]")) {
						Ok(c) => {
							base = column_of(profile, $types, t, c).0
							typed = typed_column(keyed, t, c, base)
							match generated_by(profile, c, base.roc) {
								Engine => Bool.True
								Default => typed.roc.starts_with("Sql.GeneratedOf(")
								NotGenerated => Bool.False
							}
						}
						Err(_) => Bool.False
					}
				_ => Bool.False
			}
			never_reused = identity_pk and t.columns.any(|c| pk_columns == [c.name] and c.never_reused)
			for c in t.columns {
				(m0, consumed) = column_of(profile, $types, t, c)
				m = typed_column(keyed, t, c, m0)
				is_key = m.roc != m0.roc
				generated_key = identity_pk and pk_columns == [c.name]
				# A new UUID as the default of a column other than the generated key.
				new_uuid = !generated_key and m0.roc == "Sql.Uuid" and Dialect.is_new_uuid(c.default)
				if consumed != "" {
					$used_checks = $used_checks.append(consumed)
				}
				if m0.roc == "U128" and !$plugins.contains(u128_plugin(c.ty)) {
					$plugins = $plugins.append(u128_plugin(c.ty))
				}
				if m.note != "" {
					$notes = $notes.append("${name}.${c.name}: ${m.note}")
				}
				$roc_of = $roc_of.append((c.name, m.roc))
				row_ty = if (c.not_null) m.roc else "Try(${m.roc}, [Null])"
				$row_fields = $row_fields.append("${c.name} : ${row_ty}")
				if m.numeric != "" {
					$chain = $chain.append(".numeric(|r| r.${c.name}, ${m.numeric})")
				}
				if m.varchar != "" {
					$chain = $chain.append(".varchar(|r| r.${c.name}, ${m.varchar})")
				}
				default =
					if c.default == "" or generated_key or new_uuid {
						Err(None)
					} else {
						match default_code(c.default, m0.roc, $types) {
							Ok(code0) => {
								code = if (is_key) "Sql.KeyOf.of(${code0})" else code0
								Ok(if (c.not_null) code else "Ok(${code})")
							}
							Err(_) => {
								$notes = $notes.append("${name}.${c.name}: the default ${c.default} is not a literal; not written")
								Err(None)
							}
						}
					}
				match default {
					Ok(code) => {
						$chain = $chain.append(".default(|r| r.${c.name}, ${code})")
						$made = Bool.True
					}
					Err(_) => {}
				}
				if new_uuid {
					$chain = $chain.append(".default_uuid(|r| r.${c.name})")
					$made = Bool.True
				}
				if c.identity and !generated_key {
					$notes = $notes.append("${name}.${c.name}: an identity column that is not an integer primary key alone (`I64`, `I32`, `I16`); written as a column the insert gives")
				}
				if generated_key {
					if c.name != "id" {
						$made = Bool.True
					}
				} else if !c.not_null or default != Err(None) or new_uuid {
					$new_fields = $new_fields.append("${c.name} ?: ${m.roc}")
				} else {
					$new_fields = $new_fields.append("${c.name} : ${m.roc}")
				}
			}
			roc_of = $roc_of
			keys = |cols| match cols {
				[one] => "|r| r.${one}"
				_ => "|r| (${Str.join_with(cols.map(|c| "r.${c}"), ", ")})"
			}
			match pk {
				Ok(k) =>
					if never_reused {
						$chain = [".identity_never_reused(${keys(k.columns)})"].concat($chain)
					} else if identity_pk {
						$chain = [".identity(${keys(k.columns)})"].concat($chain)
					} else {
						$chain = [".primary_key(${keys(k.columns)})"].concat($chain)
					}
				Err(_) => {}
			}
			for k in t.keys {
				match k.kind {
					"u" => {
						$chain = $chain.append(".unique(${keys(k.columns)})")
						package_name = "${t.name}_${Str.join_with(k.columns, "_")}_unique"
						if k.name != package_name and k.name != "" {
							$notes = $notes.append("${name}: the unique key ${k.name} is written `unique`, which the package names ${package_name}; rename it${profile.rename_key} before a plan changes it")
						}
					}
					"f" => {
						target = written.find_first(|x| x.table.schema == k.ref_schema and x.table.name == k.ref_table)
						types_of = |pairs, cols| cols.map(|c| pairs.find_first(|(n, _)| n == c).map_ok(|(_, ty)| ty) ?? "")
						action = action_of(k.on_delete)
						fk = key_shown("the foreign key", k)
						ref_shown = if (k.ref_schema == "") k.ref_table else "${k.ref_schema}.${k.ref_table}"
						match target {
							Err(_) => {
								$notes = $notes.append("${name}: ${fk} references ${ref_shown}, a table not written; not written")
							}
							Ok(x) => {
								types = $types
								theirs = x.table.columns.map(|c| (c.name, typed_column(keyed, x.table, c, column_of(profile, types, x.table, c).0).roc))
								if types_of(roc_of, k.columns) != types_of(theirs, k.ref_columns) {
									$notes = $notes.append("${name}: ${fk}: its columns and the referenced columns have different Roc types; not written")
								} else {
									package_name = "${t.name}_${Str.join_with(k.columns, "_")}_fkey"
									options = fk_options(k, package_name)
									if options.is_empty() {
										$chain = $chain.append(".references(${keys(k.columns)}, ${x.value}, ${keys(k.ref_columns)}, ${action})")
									} else {
										$chain = $chain.append(".references_with(${keys(k.columns)}, ${x.value}, ${keys(k.ref_columns)}, { on_delete: ${action}${options} })")
									}
									if k.name != package_name and k.name != "" and !portable_name(k.name) {
										$notes = $notes.append("${name}: ${fk} has a name that is not 1 to 63 letters, digits and `_`, which the package names ${package_name}; rename it before a plan changes it")
									}
								}
							}
						}
					}
					"c" => {
						if !$used_checks.contains(k.name) {
							$notes = $notes.append("${name}: ${key_shown("the check", k)} is not written: ${k.text}")
						}
					}
					_ => {}
				}
			}
			for i in t.indexes {
				if i.plain and !i.columns.is_empty() {
					kind = if (i.unique) "unique_index" else "index"
					suffix = if (i.unique) "unique" else "index"
					$chain = $chain.append(".${kind}(${keys(i.columns)})")
					package_name = "${t.name}_${Str.join_with(i.columns, "_")}_${suffix}"
					if i.name != package_name {
						$notes = $notes.append("${name}: the index ${i.name} is written `${kind}`, which the package names ${package_name}; rename it${profile.rename_index}, or `verify!` reports both")
					}
				} else {
					$notes = $notes.append("${name}: the index ${i.name} is not written: ${i.text}")
				}
			}
			handle = if (t.current) "Sql.table(\"${t.name}\")" else "Sql.table_in(\"${t.schema}\", \"${t.name}\")"
			table_block = "\t${w.value} : Sql.Table(${module_name}.Db, ${module_name}.${w.row})\n\t${w.value} = ${handle}\n"
			own_key = keyed.any(|x| x.own and x.schema == t.schema and x.table == t.name)
			row_block =
				if own_key {
					"\t## A row of ${name}.\n\t${w.row} := { ${Str.join_with($row_fields, ", ")} }.{\n\t\tparser_for : _\n\t}\n"
				} else {
					"\t## A row of ${name}.\n\t${w.row} : { ${Str.join_with($row_fields, ", ")} }\n"
				}
			if $made {
				# An insert type and its target: the columns that the database
				# fills may be left out (25 §4.4, 03 R509).
				target = "${w.value}_new"
				$blocks = $blocks.append("${table_block}\n\t## Inserts into ${name} that leave out the columns the database fills.\n\t${target} : Sql.Into(${module_name}.Db, ${module_name}.${w.row}, ${module_name}.New${w.row})\n\t${target} = ${w.value}.into()\n")
				$rows = $rows.append("${row_block}\n\t## An insert into ${name}.\n\tNew${w.row} : { ${Str.join_with($new_fields, ", ")} }\n")
				$defs = $defs.append("\t\t${w.value}.define()${Str.join_with($chain, "")}.insert_type(${target}).done(),\n")
			} else {
				$blocks = $blocks.append(table_block)
				$rows = $rows.append(row_block)
				$defs = $defs.append("\t\t${w.value}.define()${Str.join_with($chain, "")}.done(),\n")
			}
		}

		notes = $notes
		natives = $natives
		header =
			if profile.schemas {
				[
					"# Written by `MigrateCli import` from the ${profile.title} catalog (schemas: the\n",
					"# session's${Str.join_with(schemas.map(|x| ", ${x}"), "")}). It is your code from now on: plan the first\n",
					"# file from it, record it with `adopt`, and edit the items below by hand.\n",
				]
			} else {
				[
					"# Written by `MigrateCli import` from the ${profile.title} catalog. It is your\n",
					"# code from now on: plan the first file from it, record it with `adopt`,\n",
					"# and edit the items below by hand.\n",
				]
			}
		m = profile.dialect_module
		uses_postgres = !natives.is_empty() or $rows.any(|r| r.contains("Postgres."))
		modules = if (m != "Postgres" and uses_postgres) [m, "Postgres"] else [m]
		listed =
			if notes.is_empty() {
				["#\n", "# Everything in the catalog is written.\n"]
			} else {
				["#\n", "# Not written as it is in the database:\n"].concat(notes.map(|n| "# - ${n.replace_each("\n", " ")}\n"))
			}
		import_lines = ["import sql.Sql\n"].concat(modules.map(|x| "import sql.${x}\n")).append("\n")
		plugins = $plugins
		has_config = !natives.is_empty() or !plugins.is_empty()
		db =
			if !has_config {
				["\t## The database type.\n", "\tDb : ${m}.Db({})\n"]
			} else {
				items = natives.map(
					|n| match profile.natives {
						Created => "Postgres.native_type(${snake(n.roc)}_type, \"${n.sql}\", Code.prim(${module_name}.${n.roc}.is_eq))"
						Inline => "Mysql.enum_type(${snake(n.roc)}_type, [${Str.join_with(n.labels.map(roc_string), ", ")}], Code.prim(${module_name}.${n.roc}.is_eq))"
					},
				)
				config_items = (if (natives.is_empty()) [] else ["Postgres.native_types([${Str.join_with(items, ", ")}], [${Str.join_with($setup.map(roc_string), ", ")}])"]).concat(plugins)
				capabilities = (if (natives.is_empty()) [] else ["native_types : {}"]).concat(plugins.map(|p| "${p.split_on(".").last() ?? p} : {}"))
				db_doc =
					if natives.is_empty() {
						"\t## The database type: ${profile.title} with the plugins of the config.\n"
					} else {
						"\t## The database type: ${profile.title} with the database's own ${profile.native_kinds}.\n"
					}
				config_doc = match profile.natives {
					Created =>
						if natives.is_empty() {
							"\t## The config: the plugins of the types that the tables use (`Sql.setup` runs their statements).\n"
						} else {
							"\t## The config: the native types and the statements that make them (`Sql.setup`).\n"
						}
					Inline => "\t## The config: the native types (each an inline type of its columns).\n"
				}
				[
					db_doc,
					"\tDb : Sql.Db(${module_name}Dialect, ${m}.Caps({ ${Str.join_with(capabilities, ", ")} }))\n",
					"\n",
					config_doc,
					"\tconfig : Sql.Config\n",
					"\tconfig = ${m}.config([${Str.join_with(config_items, ", ")}])\n",
				]
			}
		schema_list = if ($defs.is_empty()) ["\tschema = []\n"] else ["\tschema = [\n"].concat($defs).append("\t]\n")
		body = ["${module_name} :: [].{\n", "\n"]
			.concat(db)
			.concat($blocks.map(|b| "\n${b}"))
			.concat(["\n", "\t## Every table, for `plan`, `verify!` and `adopt`.\n", "\tschema : List(Sql.Defined(${module_name}.Db))\n"])
			.concat(schema_list)
			.concat($rows.map(|r| "\n${r}"))
			.concat($codecs.map(|c| "\n${indented(c)}"))
			.append("}\n")
		dialect =
			if !has_config {
				[]
			} else {
				["\n", "${module_name}Dialect :: {}.{\n", "\tsql_config : {} -> Sql.Config\n", "\tsql_config = |{}| ${module_name}.config\n", "}\n"]
			}
		proxies = natives.map(|n| "\n${snake(n.roc)}_type : Code.Proxy(${module_name}.${n.roc})\n${snake(n.roc)}_type = Code.proxy()\n")
		text = Str.join_with(
			header
				.concat(listed)
				.concat(import_lines)
				.concat(body)
				.concat(dialect)
				.concat(proxies),
			"",
		)
		{ text, unwritten: notes }
	}
}

## A `CREATE TYPE` or `CREATE DOMAIN` statement that is safe to run twice
## (`Sql.create` runs the setup statements of a database that has them).
rerunnable : [DoBlock, IfNotExists], Str -> Str
rerunnable = |how, statement| match how {
	DoBlock => "DO $$ BEGIN ${statement}; EXCEPTION WHEN duplicate_object THEN NULL; END $$"
	IfNotExists => "CREATE TYPE IF NOT EXISTS ${statement.drop_prefix("CREATE TYPE ")}"
}

## The upper bound of a `U128`, which `Postgres.u128` and `Mysql.u128` check.
u128_max : Str
u128_max = "340282366920938463463374607431768211455"

## The domain that `Postgres.u128` makes: `u128` over `numeric(39,0)` with
## the one check `VALUE >= 0 AND VALUE <= 2^128 - 1`, no default.
is_u128_domain : Import.Domain -> Bool
is_u128_domain = |d| {
	checked = |c| squeezed(c.text).replace_each("::numeric", "").replace_each("'", "") == "value>=0andvalue<=${u128_max}"
	d.name == "u128" and d.current and d.base == "numeric(39,0)" and !d.not_null and d.default == "" and d.checks.len() == 1 and d.checks.all(checked)
}

## The Roc type of a column: a native type of `types`, a built-in type, or a
## list of one of them.
column_type : Import.Column, List({ sql : Str, roc : Str, tags : Bool }), (Str -> Import.Mapped) -> Import.Mapped
column_type = |c, types, scalar| {
	array = c.ty.ends_with("[]")
	one =
		if c.kind == "e" or c.kind == "d" {
			match types.find_first(|t| t.sql == c.base) {
				Ok(t) => { roc: t.roc, numeric: "", varchar: "", note: "" }
				Err(_) => { roc: "Str", numeric: "", varchar: "", note: "the type ${c.base} is not written (see above, or its schema was not read: `--schema`); written `Str`" }
			}
		} else if c.kind == "b" {
			scalar(c.ty.drop_suffix("[]"))
		} else {
			{ roc: "Str", numeric: "", varchar: "", note: "${c.ty} has no Roc type in the package; written `Str`" }
		}
	if array {
		note =
			if one.note != "" {
				one.note
			} else if one.roc == "I32" or one.roc == "I16" {
				"${c.ty} is written `List(I64)`, whose column is BIGINT[]: a list of a narrower integer has no column type"
			} else if one.numeric != "" {
				"${c.ty} is written `List(Sql.Numeric)`, whose column is NUMERIC[]"
			} else if one.varchar != "" {
				"${c.ty} is written `List(Str)`, whose column is TEXT[]"
			} else {
				""
			}
		item = if (one.roc == "I32" or one.roc == "I16") "I64" else one.roc
		{ roc: "List(${item})", numeric: "", varchar: "", note }
	} else {
		one
	}
}

## The Roc type of a column of the table `t` (`column_type`, then
## `package_type`), and the name of the package's check it stands for ("").
column_of : Import.Profile, List({ sql : Str, roc : Str, tags : Bool }), Import.Table, Import.Column -> (Import.Mapped, Str)
column_of = |profile, types, t, c| {
	(m, check) = package_type(profile, t, c, column_type(c, types, profile.scalar))
	# A text column whose default is a new UUID holds UUIDs: SQLite has no
	# UUID type, and the package writes a `Sql.Uuid` there as `TEXT`.
	if m.roc == "Str" and m.note == "" and Dialect.is_new_uuid(c.default) {
		({ ..m, roc: "Sql.Uuid" }, check)
	} else {
		(m, check)
	}
}

## How the database makes the values of a column whose Roc type is `base`:
## `Engine` for an identity of an `I64`, `I32` or `I16`, and `Default` for a
## `Sql.Uuid` whose default is a new UUID, except on MySQL, which cannot give
## such a key back (27 R539).
generated_by : Import.Profile, Import.Column, Str -> [Engine, Default, NotGenerated]
generated_by = |profile, c, base|
	if c.identity and ["I64", "I32", "I16"].contains(base) {
		Engine
	} else if base == "Sql.Uuid" and Dialect.is_new_uuid(c.default) and profile.dialect_module != "Mysql" {
		Default
	} else {
		NotGenerated
	}

## An integer column with the check that the package writes for a narrower
## Roc type: the check `<t>_<c>_check` is `c IN (0, 1)` (a `Bool`)
## or `c BETWEEN lo AND hi` (SQL Server: `c >= lo AND c <= hi`) with the
## range of an `I8`, `U8`, `U16` or `U32`, and the column's type is the one
## the package writes for it; on SQLite (`one_integer`) also an `I16` and an
## `I32`. Gives the mapped type and the check's name, or the type as it is
## and "".
package_type : Import.Profile, Import.Table, Import.Column, Import.Mapped -> (Import.Mapped, Str)
package_type = |profile, t, c, m| {
	check_name = "${t.name}_${c.name}_check"
	if !profile.package_checks or m.note != "" or c.kind != "b" {
		return (m, "")
	}
	match t.keys.find_first(|k| k.kind == "c" and k.name == check_name) {
		Err(_) => (m, "")
		Ok(k) => {
			text = squeezed(k.text)
			col = c.name
			range = |lo, hi| text == "${col}between${lo}and${hi}" or text == "${col}>=${lo}and${col}<=${hi}"
			wide = profile.one_integer and m.roc == "I64"
			roc =
				if text == "${col}in0,1" and (m.roc == "Bool" or wide) {
					"Bool"
				} else if range("-128", "127") and (m.roc == "I16" or wide) {
					"I8"
				} else if range("0", "255") and (m.roc == "I16" or wide) {
					"U8"
				} else if range("0", "65535") and (m.roc == "I32" or wide) {
					"U16"
				} else if range("0", "4294967295") and m.roc == "I64" {
					"U32"
				} else if range("-32768", "32767") and wide {
					"I16"
				} else if range("-2147483648", "2147483647") and wide {
					"I32"
				} else if m.roc == "Sql.Numeric" and m.numeric == "39, 0" and profile.dialect_module == "Mysql" and range("0", u128_max) {
					# `Mysql.u128`: a `DECIMAL(39, 0)` with its check (27 R544).
					"U128"
				} else if m.roc == "List(U8)" and profile.dialect_module == "Sqlite" and text == "length${col}=16" {
					# `Sqlite.u128`: a `BLOB` of 16 bytes.
					"U128"
				} else {
					""
				}
			# A text column with the check `length(c) <= n` (`varchar`, SQLite and DuckDB).
			limit = text.drop_prefix("length${col}<=")
			is_varchar = m.roc == "Str" and text.starts_with("length${col}<=") and limit != "" and limit.to_utf8().all(|b| b >= '0' and b <= '9')
			if roc == "U128" {
				({ ..m, roc, numeric: "" }, k.name)
			} else if roc != "" {
				({ ..m, roc }, k.name)
			} else if is_varchar {
				({ ..m, varchar: limit }, k.name)
			} else {
				(m, "")
			}
		}
	}
}

## A check's text without `CHECK`, case, spaces, quotes, brackets and
## parentheses: `CHECK ("u8" BETWEEN 0 AND 255)` is `u8between0and255`.
squeezed : Str -> Str
squeezed = |text| {
	bytes = text.with_ascii_lowercased().trim().drop_prefix("check").to_utf8()
	kept = bytes.keep_if(|b| !([' ', '"', '`', '[', ']', '(', ')'].contains(b)))
	Str.from_utf8(kept) ?? text
}

## The stored types a typed key may have.
key_storage : List(Str)
key_storage = ["I64", "I32", "I16", "Str", "Sql.Uuid"]

## The Roc type of the column `c` of `t`: its key type (`keyed`), or `m`.
typed_column : List({ schema : Str, table : Str, column : Str, roc : Str, base : Str, own : Bool }), Import.Table, Import.Column, Import.Mapped -> Import.Mapped
typed_column = |keyed, t, c, m| match keyed.find_first(|x| x.schema == t.schema and x.table == t.name and x.column == c.name) {
	Ok(x) => { ..m, roc: x.roc }
	Err(_) => m
}

## The Roc code of a literal default for a column of the Roc type `roc`.
## The Roc integer types whose literal default is written as it is.
int_types : List(Str)
int_types = ["I64", "I32", "I16", "I8", "U8", "U16", "U32"]

default_code : Str, Str, List({ sql : Str, roc : Str, tags : Bool }) -> Try(Str, [NotLiteral])
default_code = |text, roc, _types| {
	quoted = quoted_literal(text)
	int_ok = |s| s.to_utf8().all(|b| (b >= '0' and b <= '9') or b == '-') and I64.from_str(s).is_ok()
	match quoted {
		Ok(inner) =>
			if roc == "Str" and !text.ends_with("[]") {
				Ok(roc_string(inner))
			} else if int_types.contains(roc) and int_ok(inner) {
				Ok(inner)
			} else {
				Err(NotLiteral)
			}
		Err(_) =>
			if roc == "Bool" and (text == "true" or text == "1") {
				Ok("Bool.True")
			} else if roc == "Bool" and (text == "false" or text == "0") {
				Ok("Bool.False")
			} else if int_types.contains(roc) and int_ok(text) {
				Ok(text)
			} else {
				Err(NotLiteral)
			}
	}
}

## The text inside `'..'` (quotes undoubled) of `'..'` or `'..'::type`.
quoted_literal : Str -> Try(Str, [NotQuoted])
quoted_literal = |text| {
	bytes = text.to_utf8()
	if bytes.first() != Ok('\'') {
		return Err(NotQuoted)
	}
	var $i = 1
	var $out = []
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b == '\'' {
			if bytes.get($i + 1) == Ok('\'') {
				$out = $out.append(b)
				$i = $i + 2
			} else {
				rest = Str.from_utf8(bytes.drop_first($i + 1)) ?? "?"
				return if (rest == "" or (rest.starts_with("::") and !rest.contains(" ") and !rest.contains("("))) Str.from_utf8($out).map_err(|_| NotQuoted) else Err(NotQuoted)
			}
		} else {
			$out = $out.append(b)
			$i = $i + 1
		}
	}
	Err(NotQuoted)
}

## A Roc string literal of the text.
roc_string : Str -> Str
roc_string = |s| "\"${s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("$", "\\$").replace_each("\n", "\\n").replace_each("\t", "\\t")}\""

## An enum whose labels are tag names: an opaque tag union, with its codecs
## as its label's text.
tag_enum_text : Import.Enum, Str, Str -> Str
tag_enum_text = |e, tname, q| {
	tags = "[${Str.join_with(e.labels, ", ")}]"
	Str.join_with(
		[
			"## The enum ${e.shown}: one of its labels. `from_tag` and `tag` convert;\n",
			"## `==` is SQL's `=` in a lambda.\n",
			"${tname} :: ${tags}.{\n",
			"\tfrom_tag : ${tags} -> ${q}\n",
			"\tfrom_tag = |t| ${tname}.(t)\n",
			"\n",
			"\ttag : ${q} -> ${tags}\n",
			"\ttag = |${tname}.(t)| t\n",
			"\n",
			"\t## The label.\n",
			"\tto_str : ${q} -> Str\n",
			"\tto_str = |${tname}.(t)| match t {\n",
		]
			.concat(e.labels.map(|l| "\t\t${l} => ${roc_string(l)}\n"))
			.concat([
				"\t}\n",
				"\n",
				"\tfrom_str : Str -> Try(${q}, [NotALabel(Str)])\n",
				"\tfrom_str = |text| match text {\n",
			])
			.concat(e.labels.map(|l| "\t\t${roc_string(l)} => Ok(${tname}.(${l}))\n"))
			.concat([
				"\t\t_ => Err(NotALabel(text))\n",
				"\t}\n",
				"\n",
				"\tis_eq : ${q}, ${q} -> Bool\n",
				"\tis_eq = |${tname}.(a), ${tname}.(b)| a == b\n",
			])
			.concat(codecs_text(q, "${q}.from_str(got.value)"))
			.append("}\n"),
		"",
	)
}

## The codecs of a native type: bound as text (`$1::name`), read from the
## text of a column through `parse`, a call that gives a `Try` of the type.
codecs_text : Str, Str -> List(Str)
codecs_text = |q, parse| [
	"\n",
	"\tencoder_for : Sql.BindFormat -> (${q}, List(U8) -> Try(List(U8), []))\n",
	"\tencoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)\n",
	"\n",
	"\tparser_for : encoding -> (state -> Try({ value : ${q}, rest : state }, err))\n",
	"\t\twhere [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]\n",
	"\tparser_for = |encoding| |state| {\n",
	"\t\tgot = encoding.parse_str(state)?\n",
	"\t\tmatch ${parse} {\n",
	"\t\t\tOk(v) => Ok({ value: v, rest: got.rest })\n",
	"\t\t\tErr(_) => Err(encoding.invalid_value(state))\n",
	"\t\t}\n",
	"\t}\n",
]

## An enum with a label that is not a tag name: an opaque `Str`.
str_enum_text : Import.Enum, Str, Str -> Str
str_enum_text = |e, bare, t|
	Str.join_with(
		[
			"## The enum ${e.shown}. A label is not a Roc tag name, so a value is its\n",
			"## label as text; `from_str` checks it.\n",
			"${bare} :: Str.{\n",
			"\n",
			"\t## The labels, in the enum's order.\n",
			"\tlabels : List(Str)\n",
			"\tlabels = [${Str.join_with(e.labels.map(roc_string), ", ")}]\n",
			"\n",
			"\tfrom_str : Str -> Try(${t}, [NotALabel(Str)])\n",
			"\tfrom_str = |text| if (${t}.labels.contains(text)) Ok(${bare}.(text)) else Err(NotALabel(text))\n",
			"\n",
			"\tto_str : ${t} -> Str\n",
			"\tto_str = |${bare}.(text)| text\n",
			"\n",
			"\tis_eq : ${t}, ${t} -> Bool\n",
			"\tis_eq = |a, b| a.to_str() == b.to_str()\n",
			"\n",
			"\tencoder_for : Sql.BindFormat -> (${t}, List(U8) -> Try(List(U8), []))\n",
			"\tencoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)\n",
			"\n",
			"\tparser_for : encoding -> (state -> Try({ value : ${t}, rest : state }, err))\n",
			"\t\twhere [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]\n",
			"\tparser_for = |encoding| |state| {\n",
			"\t\tgot = encoding.parse_str(state)?\n",
			"\t\tmatch ${t}.from_str(got.value) {\n",
			"\t\t\tOk(v) => Ok({ value: v, rest: got.rest })\n",
			"\t\t\tErr(_) => Err(encoding.invalid_value(state))\n",
			"\t\t}\n",
			"\t}\n",
			"}\n",
		],
		"",
	)

## A domain: an opaque type over the Roc type of its base, bound as the
## base's text and read as the base is read.
domain_text : Import.Domain, Str, Str, Str -> Str
domain_text = |d, tname, q, base| {
	to_text = match base {
		"Str" => "v"
		"Bool" => "if (v) \"true\" else \"false\""
		_ => "v.to_str()"
	}
	parse = "parse_${base.with_ascii_lowercased()}"
	Str.join_with(
		[
			"## The domain ${d.shown} over ${d.base}. `from_value` and `value` convert;\n",
			"## `==` is SQL's `=` in a lambda.\n",
			"${tname} :: ${base}.{\n",
			"\tfrom_value : ${base} -> ${q}\n",
			"\tfrom_value = |v| ${tname}.(v)\n",
			"\n",
			"\tvalue : ${q} -> ${base}\n",
			"\tvalue = |${tname}.(v)| v\n",
			"\n",
			"\t## The value as PostgreSQL reads it.\n",
			"\tto_str : ${q} -> Str\n",
			"\tto_str = |${tname}.(v)| ${to_text}\n",
			"\n",
			"\tis_eq : ${q}, ${q} -> Bool\n",
			"\tis_eq = |${tname}.(a), ${tname}.(b)| a == b\n",
			"\n",
			"\tencoder_for : Sql.BindFormat -> (${q}, List(U8) -> Try(List(U8), []))\n",
			"\tencoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)\n",
			"\n",
			"\tparser_for : encoding -> (state -> Try({ value : ${q}, rest : state }, err))\n",
			"\t\twhere [encoding.${parse} : encoding, state -> Try({ value : ${base}, rest : state }, err)]\n",
			"\tparser_for = |encoding| |state| {\n",
			"\t\tgot = encoding.${parse}(state)?\n",
			"\t\tOk({ value: ${tname}.(got.value), rest: got.rest })\n",
			"\t}\n",
			"}\n",
		],
		"",
	)
}

## Whether a domain over this Roc type is written (its value has a text form here).
domain_base_ok : Str -> Bool
domain_base_ok = |base| ["I64", "I32", "I16", "F64", "F32", "Bool", "Str"].contains(base)

## A key in a note: its name, or its columns when the catalog has no name.
key_shown : Str, Import.Key -> Str
key_shown = |what, k| if (k.name == "") "${what} (${Str.join_with(k.columns, ", ")})" else "${what} ${k.name}"

## The text before a last ` COLLATE name` (any case), when no quote follows it.
without_collate : Str -> Try(Str, [NoCollate])
without_collate = |text| match text.with_ascii_lowercased().split_last(" collate ") {
	Ok(x) if !x.after.contains("'") and !x.after.contains(" ") and !x.after.contains(")") =>
		Str.from_utf8(text.to_utf8().take_first(x.before.count_utf8_bytes())).map_ok(|s| s.trim()).map_err(|_| NoCollate)
	_ => Err(NoCollate)
}

## Whether the parenthesis at the start of `text` closes at its end.
enclosed : Str -> Bool
enclosed = |text| {
	var $depth = 0
	var $quoted = Bool.False
	var $i = 0
	bytes = text.to_utf8()
	n = bytes.len()
	while $i < n {
		b = bytes.get($i) ?? 0
		if b == '\'' {
			$quoted = !$quoted
		} else if !$quoted and b == '(' {
			$depth = $depth + 1
		} else if !$quoted and b == ')' {
			$depth = $depth - 1
			if $depth == 0 and $i + 1 < n {
				return Bool.False
			}
		}
		$i = $i + 1
	}
	$depth == 0
}

action_of : Str -> Str
action_of = |code| match code {
	"r" => "Restrict"
	"c" => "Cascade"
	"n" => "SetNull"
	"d" => "SetDefault"
	_ => "NoAction"
}

## The fields after `on_delete` of a foreign key's `references_with`
## record, each one that is not the default ("" when none is): `on_update`,
## `deferrable`, and `name` when the catalog has a name other than the
## package's `package_name`.
fk_options : Import.Key, Str -> Str
fk_options = |k, package_name| {
	on_update = if (k.on_update == "a") "" else ", on_update: ${action_of(k.on_update)}"
	deferrable = match k.deferrable {
		"DEFERRABLE" => ", deferrable: Deferrable"
		"DEFERRABLE INITIALLY DEFERRED" => ", deferrable: InitiallyDeferred"
		_ => ""
	}
	named = if (k.name == package_name or !portable_name(k.name)) "" else ", name: \"${k.name}\""
	"${on_update}${deferrable}${named}"
}

## Whether a foreign key's name is one that `references_with` takes: 1 to
## 63 ASCII letters, digits and `_`.
portable_name : Str -> Bool
portable_name = |name| {
	bytes = name.to_utf8()
	!bytes.is_empty() and bytes.len() <= 63 and bytes.all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_')
}

shown_table : Import.Table -> Str
shown_table = |t| if (t.current) t.name else "${t.schema}.${t.name}"

## The table's value in the module: its name, after its schema's for a
## table outside the session's schema; `_table` after a name the module uses.
table_value : Import.Table -> Str
table_value = |t| {
	v = if (t.current) t.name else "${t.schema}_${t.name}"
	if (["config", "schema"].contains(v)) "${v}_table" else v
}

## The Roc name of a type: its schema's name first when it is not the session's.
type_name : Str, Str, Bool -> Str
type_name = |schema, name, current| if (current) camel(name) else "${camel(schema)}${camel(name)}"

## `task_state` as `TaskState`.
camel : Str -> Str
camel = |s| Str.join_with(s.split_on("_").map(capital), "")

capital : Str -> Str
capital = |part| match part.to_utf8() {
	[first, .. as rest] if first >= 'a' and first <= 'z' => Str.from_utf8([first - 32].concat(rest)) ?? part
	_ => part
}

## `TaskState` as `task_state`.
snake : Str -> Str
snake = |s| {
	var $out = []
	for b in s.to_utf8() {
		if b >= 'A' and b <= 'Z' {
			$out = (if ($out.is_empty()) $out else $out.append('_')).append(b + 32)
		} else {
			$out = $out.append(b)
		}
	}
	Str.from_utf8($out) ?? s
}

## A name that is a Roc field or value name as it is: lowercase ASCII
## letters, digits and `_`, starting with a letter, and not a keyword.
ident_ok : Str -> Bool
ident_ok = |s| match s.to_utf8() {
	[first, ..] if first >= 'a' and first <= 'z' => s.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '_') and !keywords.contains(s)
	_ => Bool.False
}

## A SQL name that a Roc name can be made of: lowercase ASCII letters,
## digits and `_`, starting with a letter (a keyword is fine: `app`).
name_ok : Str -> Bool
name_ok = |s| match s.to_utf8() {
	[first, ..] if first >= 'a' and first <= 'z' => s.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '_')
	_ => Bool.False
}

## A label that is a Roc tag name: an ASCII capital, then letters and digits.
tag_ok : Str -> Bool
tag_ok = |s| match s.to_utf8() {
	[first, ..] if first >= 'A' and first <= 'Z' => s.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9'))
	_ => Bool.False
}

keywords : List(Str)
keywords = ["if", "then", "else", "when", "is", "as", "match", "expect", "dbg", "import", "exposing", "crash", "return", "var", "for", "in", "while", "break", "continue", "and", "or", "not", "app", "package", "platform", "module", "interface", "hosted", "requires", "provides", "to", "with", "where", "implements", "generates", "exposes", "packages", "imports"]

expect camel("task_state") == "TaskState"
expect snake("AppTaskState") == "app_task_state"
expect type_name("app", "task_state", Bool.False) == "AppTaskState"
expect ident_ok("owner_id") and !ident_ok("Owner") and !ident_ok("in") and !ident_ok("2x") and !ident_ok("")
expect tag_ok("Calm") and !tag_ok("in_progress") and !tag_ok("Ok_now")
expect quoted_literal("'it''s'::text") == Ok("it's")
expect quoted_literal("'a'") == Ok("a")
expect quoted_literal("'a' || 'b'").is_err()
expect quoted_literal("now()").is_err()
expect roc_string("a\"b\\c\$d") == "\"a\\\"b\\\\c\\\$d\""
expect default_code("'Calm'::mood", "Schema.Mood", [{ sql: "mood", roc: "Schema.Mood", tags: Bool.True }]) == Err(NotLiteral)
expect default_code("true", "Bool", []) == Ok("Bool.True")
expect default_code("'-1'::integer", "I32", []) == Ok("-1")
expect default_code("now()", "Postgres.Timestamptz", []) == Err(NotLiteral)
expect default_code("'{}'::text[]", "List(Str)", []) == Err(NotLiteral)
expect name_ok("app") and !ident_ok("app")

## Each line that is not empty, one tab further in.
indented : Str -> Str
indented = |text| Str.join_with(text.split_on("\n").map(|l| if (l == "") l else "\t${l}"), "\n")

expect indented("a\n\nb\n") == "\ta\n\n\tb\n"
expect Import.literal("(N'Silver' COLLATE Latin1_General_100_BIN2)") == "'Silver'"
expect Import.literal("((1))") == "1"
expect Import.literal("CAST('a' AS VARCHAR)") == "'a'"
expect Import.literal("TRUE") == "true"
expect Import.literal("(1) + (2)") == "(1) + (2)"
expect Import.literal("'it''s'") == "'it''s'"
expect Import.labels_of("'Calm','it''s','a, b'") == ["Calm", "it's", "a, b"]
expect Import.action_code("SET_NULL") == "n" and Import.action_code("NO ACTION") == "a"
expect Import.schemas_ok(["app"]) == Ok({}) and Import.schemas_ok(["App"]).is_err()
expect default_code("1", "Bool", []) == Ok("Bool.True")
expect key_shown("the check", { name: "", kind: "c", columns: ["a", "b"], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: "" }) == "the check (a, b)"

# A foreign key with the defaults is written `references`; each option that
# is not the default is a field of `references_with`'s record.
expect {
	k = { name: "t_a_fkey", kind: "f", columns: ["a"], ref_schema: "", ref_table: "p", ref_columns: ["id"], on_delete: "c", on_update: "a", deferrable: "", text: "" }
	fk_options(k, "t_a_fkey") == "" and fk_options({ ..k, name: "" }, "t_a_fkey") == ""
}
expect {
	k = { name: "t_link", kind: "f", columns: ["a"], ref_schema: "", ref_table: "p", ref_columns: ["id"], on_delete: "c", on_update: "n", deferrable: "DEFERRABLE INITIALLY DEFERRED", text: "" }
	fk_options(k, "t_a_fkey") == ", on_update: SetNull, deferrable: InitiallyDeferred, name: \"t_link\"" and fk_options({ ..k, on_update: "a", deferrable: "DEFERRABLE", name: "t_a_fkey" }, "t_a_fkey") == ", deferrable: Deferrable"
}
expect squeezed("CHECK ([u8]>=(0) AND [u8]<=(255))") == "u8>=0andu8<=255"
expect squeezed("CHECK (\"b\" IN (0, 1))") == "bin0,1"
expect Import.literal("((N'Silver') collate Latin1_General_100_BIN2)") == "'Silver'"
expect Import.literal("((-1))") == "-1" and Import.literal("-(1)") == "-1"

# A type's statement is safe to run twice (27 F-27.16).
expect rerunnable(DoBlock, "CREATE TYPE mood AS ENUM ('a')") == "DO $$ BEGIN CREATE TYPE mood AS ENUM ('a'); EXCEPTION WHEN duplicate_object THEN NULL; END $$"
expect rerunnable(IfNotExists, "CREATE TYPE mood AS ENUM ('a')") == "CREATE TYPE IF NOT EXISTS mood AS ENUM ('a')"

# The length of `varchar(n)` and the like: digits only.
expect Import.length_of("varchar(40)", ["varchar"]) == "40"
expect Import.length_of("VARCHAR(40)", ["varchar"]) == "40"
expect Import.length_of("character varying(8)", ["varchar", "character varying"]) == "8"
expect Import.length_of("varchar(max)", ["varchar"]) == ""
expect Import.length_of("varchar", ["varchar"]) == ""
expect Import.length_of("nvarchar(4)", ["varchar"]) == ""

# The domain that `Postgres.u128` makes, as `pg_get_constraintdef` writes it.
expect {
	d = { schema: "public", name: "u128", current: Bool.True, shown: "u128", base: "numeric(39,0)", base_kind: "b", not_null: Bool.False, default: "", checks: [{ name: "u128_check", text: "CHECK (((VALUE >= (0)::numeric) AND (VALUE <= '340282366920938463463374607431768211455'::numeric)))" }] }
	other = { ..d, checks: [{ name: "u128_check", text: "CHECK (((VALUE >= (0)::numeric) AND (VALUE <= '999'::numeric)))" }] }
	is_u128_domain(d) and !is_u128_domain(other) and !is_u128_domain({ ..d, name: "wide" }) and !is_u128_domain({ ..d, base: "numeric(38,0)" })
}
