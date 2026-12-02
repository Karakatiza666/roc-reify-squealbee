import sql.Dialect

## The importer of `MigrateCli import` (03 R306): the catalog requests of a
## PostgreSQL database, the catalog read from their rows, and the Roc module
## written from it. Pure, so its expects run without a database.
##
## The module has, per table, a row type, an insert type and a `define()`
## chain; per enum a tag union (labels that are tag names) or an opaque
## `Str`; per domain over a type of the package a wrapper type; and the
## `Postgres.native_types` plugin with their `CREATE` statements. What it
## cannot write is in `unwritten`, one line per item.
PgImport :: [].{

	## A column: `ty` is `format_type`'s text; `kind` is `typtype` of the
	## type (of the element type for an array), and `base` its name as
	## `format_type` writes it.
	Column : { name : Str, ty : Str, kind : Str, base : Str, not_null : Bool, identity : Bool, default : Str }

	## A constraint: `kind` is `p`, `u`, `f` or `c`; `text` is
	## `pg_get_constraintdef`'s.
	Key : { name : Str, kind : Str, columns : List(Str), ref_schema : Str, ref_table : Str, ref_columns : List(Str), on_delete : Str, on_update : Str, text : Str }

	## An index that no key makes: `plain` when its keys are columns in
	## the default order of a b-tree, with no `WHERE`.
	Index : { name : Str, unique : Bool, plain : Bool, columns : List(Str), text : Str }

	Table : { schema : Str, name : Str, current : Bool, columns : List(PgImport.Column), keys : List(PgImport.Key), indexes : List(PgImport.Index) }

	Enum : { schema : Str, name : Str, current : Bool, shown : Str, labels : List(Str) }

	Domain : { schema : Str, name : Str, current : Bool, shown : Str, base : Str, base_kind : Str, not_null : Bool, default : Str, checks : List({ name : Str, text : Str }) }

	Catalog : { tables : List(PgImport.Table), enums : List(PgImport.Enum), domains : List(PgImport.Domain) }

	## The catalog requests for the session's schema (`current_schema()`)
	## and the schemas `extra`; a schema name is letters, digits and `_`.
	requests : List(Str) -> Try(List(Str), Str)
	requests = |extra| {
		for s in extra {
			if !name_ok(s) {
				return Err("`--schema ${s}`: a schema name here is lowercase letters, digits and `_`, starting with a letter")
			}
		}
		list = Str.join_with(["current_schema()::text"].concat(extra.map(|s| "'${s}'")), ", ")
		mine = "n.nspname = ANY (ARRAY[${list}])"
		cols = |of, at| "array_to_string(ARRAY(SELECT a.attname::text FROM unnest(${of}) WITH ORDINALITY AS k(n, i) JOIN pg_attribute a ON a.attrelid = ${at} AND a.attnum = k.n ORDER BY k.i), ',')"
		Ok([
			"SELECT n.nspname::text AS \"schema\", c.relname::text AS \"table\", n.nspname = current_schema() AS \"current\" FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind = 'r' AND NOT c.relispartition AND ${mine} AND c.relname <> '_reify_sql_migration' ORDER BY 3 DESC, 1, 2",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", a.attname::text AS \"column\", format_type(a.atttypid, a.atttypmod) AS \"type\", COALESCE(et.typtype, ty.typtype)::text AS \"kind\", format_type(COALESCE(et.oid, ty.oid), NULL) AS \"base\", a.attnotnull AS \"not_null\", a.attidentity IN ('a', 'd') AS \"identity\", COALESCE(pg_get_expr(d.adbin, d.adrelid), '') AS \"default\" FROM pg_attribute a JOIN pg_class t ON t.oid = a.attrelid JOIN pg_namespace n ON n.oid = t.relnamespace JOIN pg_type ty ON ty.oid = a.atttypid LEFT JOIN pg_type et ON et.oid = ty.typelem AND ty.typcategory = 'A' LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum WHERE t.relkind = 'r' AND ${mine} AND a.attnum > 0 AND NOT a.attisdropped ORDER BY 1, 2, a.attnum",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", c.conname::text AS \"name\", c.contype::text AS \"kind\", ${cols("c.conkey", "c.conrelid")} AS \"columns\", COALESCE(fn.nspname::text, '') AS \"ref_schema\", COALESCE(f.relname::text, '') AS \"ref_table\", ${cols("c.confkey", "c.confrelid")} AS \"ref_columns\", c.confdeltype::text AS \"on_delete\", c.confupdtype::text AS \"on_update\", pg_get_constraintdef(c.oid) AS \"text\" FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid JOIN pg_namespace n ON n.oid = t.relnamespace LEFT JOIN pg_class f ON f.oid = c.confrelid LEFT JOIN pg_namespace fn ON fn.oid = f.relnamespace WHERE ${mine} AND c.contype IN ('p', 'u', 'f', 'c') ORDER BY 1, 2, 3",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", i.relname::text AS \"name\", x.indisunique AS \"unique\", (x.indexprs IS NULL AND x.indpred IS NULL AND m.amname = 'btree' AND x.indnkeyatts = x.indnatts) AS \"plain\", ${cols("x.indkey::int2[]", "x.indrelid")} AS \"columns\", pg_get_indexdef(x.indexrelid) AS \"text\" FROM pg_index x JOIN pg_class i ON i.oid = x.indexrelid JOIN pg_am m ON m.oid = i.relam JOIN pg_class t ON t.oid = x.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE ${mine} AND t.relkind = 'r' AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = x.indexrelid AND c.contype IN ('p', 'u', 'x')) ORDER BY 1, 2, 3",
			"SELECT n.nspname::text AS \"schema\", t.typname::text AS \"name\", n.nspname = current_schema() AS \"current\", format_type(t.oid, NULL) AS \"shown\", e.enumlabel::text AS \"label\" FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace JOIN pg_enum e ON e.enumtypid = t.oid WHERE ${mine} ORDER BY 1, 2, e.enumsortorder",
			"SELECT n.nspname::text AS \"schema\", t.typname::text AS \"name\", n.nspname = current_schema() AS \"current\", format_type(t.oid, NULL) AS \"shown\", format_type(t.typbasetype, t.typtypmod) AS \"base\", bt.typtype::text AS \"base_kind\", t.typnotnull AS \"not_null\", COALESCE(t.typdefault, '') AS \"default\", COALESCE(c.conname::text, '') AS \"check_name\", COALESCE(pg_get_constraintdef(c.oid), '') AS \"check\" FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace JOIN pg_type bt ON bt.oid = t.typbasetype LEFT JOIN pg_constraint c ON c.contypid = t.oid AND c.contype = 'c' WHERE t.typtype = 'd' AND ${mine} ORDER BY 1, 2, 9",
		])
	}

	## The catalog, from the rows of the replies to `requests`, in order.
	read : List(List(Dialect.Row)) -> PgImport.Catalog
	read = |replies| {
		rows = |k| replies.get(k) ?? []
		text = Dialect.cell_text
		flag = Dialect.cell_bool
		split = |s| if (s == "") [] else s.split_on(",")
		mine = |list, tr| list.keep_if(|r| text(r, "table") == text(tr, "table") and text(r, "schema") == text(tr, "schema"))
		tables = rows(0).map(
			|tr| {
				schema: text(tr, "schema"),
				name: text(tr, "table"),
				current: flag(tr, "current"),
				columns: mine(rows(1), tr).map(|r| { name: text(r, "column"), ty: text(r, "type"), kind: text(r, "kind"), base: text(r, "base"), not_null: flag(r, "not_null"), identity: flag(r, "identity"), default: text(r, "default") }),
				keys: mine(rows(2), tr).map(|r| { name: text(r, "name"), kind: text(r, "kind"), columns: split(text(r, "columns")), ref_schema: text(r, "ref_schema"), ref_table: text(r, "ref_table"), ref_columns: split(text(r, "ref_columns")), on_delete: text(r, "on_delete"), on_update: text(r, "on_update"), text: text(r, "text") }),
				indexes: mine(rows(3), tr).map(|r| { name: text(r, "name"), unique: flag(r, "unique"), plain: flag(r, "plain") and !plain_words(text(r, "text")), columns: split(text(r, "columns")), text: text(r, "text") }),
			},
		)
		enums = rows(4).fold(
			[],
			|acc, r| {
				key = (text(r, "schema"), text(r, "name"))
				match acc.last() {
					Ok(e) if (e.schema, e.name) == key => acc.drop_last(1).append({ ..e, labels: e.labels.append(text(r, "label")) })
					_ => acc.append({ schema: key.0, name: key.1, current: flag(r, "current"), shown: text(r, "shown"), labels: [text(r, "label")] })
				}
			},
		)
		domains = rows(5).fold(
			[],
			|acc, r| {
				key = (text(r, "schema"), text(r, "name"))
				check = if (text(r, "check") == "") [] else [{ name: text(r, "check_name"), text: text(r, "check") }]
				match acc.last() {
					Ok(d) if (d.schema, d.name) == key => acc.drop_last(1).append({ ..d, checks: d.checks.concat(check) })
					_ => acc.append({ schema: key.0, name: key.1, current: flag(r, "current"), shown: text(r, "shown"), base: text(r, "base"), base_kind: text(r, "base_kind"), not_null: flag(r, "not_null"), default: text(r, "default"), checks: check })
				}
			},
		)
		{ tables, enums, domains }
	}

	## The Roc module `module_name` for the catalog (read from the schemas
	## `schemas`), and what it could not write.
	module_text : Str, List(Str), PgImport.Catalog -> { text : Str, unwritten : List(Str) }
	module_text = |module_name, schemas, cat| {
		var $notes = []
		var $types = []
		var $codecs = []
		var $natives = []
		var $setup = []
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
				$setup = $setup.append("CREATE TYPE ${e.shown} AS ENUM (${Str.join_with(e.labels.map(|l| "'${l.replace_each("'", "''")}'"), ", ")})")
				$natives = $natives.append((tname, e.shown))
				tags = !e.labels.is_empty() and e.labels.all(tag_ok)
				$types = $types.append({ sql: e.shown, roc: "${module_name}.${tname}", tags })
				$codecs = $codecs.append(if (tags) tag_enum_text(e, tname, "${module_name}.${tname}") else str_enum_text(e, tname, "${module_name}.${tname}"))
			}
		}
		for d in cat.domains {
			tname = type_name(d.schema, d.name, d.current)
			base = scalar(d.base)
			if !name_ok(d.name) or !name_ok(d.schema) {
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
				$setup = $setup.append("CREATE DOMAIN ${d.shown} AS ${d.base}${default}${not_null}${Str.join_with(checks, "")}")
				$natives = $natives.append((tname, d.shown))
				$types = $types.append({ sql: d.shown, roc: "${module_name}.${tname}", tags: Bool.False })
				$codecs = $codecs.append(domain_text(d, tname, "${module_name}.${tname}", base.roc))
			}
		}

		# Tables.
		taken = $natives.map(|(t, _)| t).concat([module_name, "${module_name}Dialect", "Db"])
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
		var $blocks = []
		var $rows = []
		var $defs = []
		for w in $written {
			t = w.table
			name = shown_table(t)
			var $row_fields = []
			var $new_fields = []
			var $chain = []
			var $roc_of = []
			pk = t.keys.find_first(|k| k.kind == "p")
			identity_pk = match pk {
				Ok(k) =>
					match k.columns {
						[one] => t.columns.any(|c| c.name == one and c.identity and c.ty == "bigint")
						_ => Bool.False
					}
				Err(_) => Bool.False
			}
			for c in t.columns {
				m = column_type(c, $types)
				if m.note != "" {
					$notes = $notes.append("${name}.${c.name}: ${m.note}")
				}
				$roc_of = $roc_of.append((c.name, m.roc))
				row_ty = if (c.not_null) m.roc else "Try(${m.roc}, [Null])"
				$row_fields = $row_fields.append("${c.name} : ${row_ty}")
				if m.numeric != "" {
					$chain = $chain.append(".numeric(|r| r.${c.name}, ${m.numeric})")
				}
				default =
					if c.default == "" {
						Err(None)
					} else {
						match default_code(c.default, m.roc, $types) {
							Ok(code) => Ok(if (c.not_null) code else "Ok(${code})")
							Err(_) => {
								$notes = $notes.append("${name}.${c.name}: the default ${c.default} is not a literal; not written")
								Err(None)
							}
						}
					}
				match default {
					Ok(code) => {
						$chain = $chain.append(".default(|r| r.${c.name}, ${code})")
					}
					Err(_) => {}
				}
				if c.identity and !(identity_pk) {
					$notes = $notes.append("${name}.${c.name}: an identity column that is not a BIGINT primary key alone; written as a column the insert gives")
				}
				if c.identity and identity_pk {
					{}
				} else if !c.not_null or default != Err(None) {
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
					if identity_pk {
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
						if k.name != package_name {
							$notes = $notes.append("${name}: the unique key ${k.name} is written `unique`, which the package names ${package_name}; rename it (ALTER TABLE .. RENAME CONSTRAINT) before a plan changes it")
						}
					}
					"f" => {
						target = $written.find_first(|x| x.table.schema == k.ref_schema and x.table.name == k.ref_table)
						types_of = |pairs, cols| cols.map(|c| pairs.find_first(|(n, _)| n == c).map_ok(|(_, ty)| ty) ?? "")
						action = action_of(k.on_delete)
						match target {
							Err(_) => {
								$notes = $notes.append("${name}: the foreign key ${k.name} references ${k.ref_schema}.${k.ref_table}, a table not written; not written")
							}
							Ok(x) => {
								theirs = x.table.columns.map(|c| (c.name, column_type(c, $types).roc))
								if types_of(roc_of, k.columns) != types_of(theirs, k.ref_columns) {
									$notes = $notes.append("${name}: the foreign key ${k.name}: its columns and the referenced columns have different Roc types; not written")
								} else {
									$chain = $chain.append(".references(${keys(k.columns)}, ${x.value}, ${keys(k.ref_columns)}, ${action})")
									package_name = "${t.name}_${Str.join_with(k.columns, "_")}_fkey"
									if k.name != package_name {
										$notes = $notes.append("${name}: the foreign key ${k.name} is written `references`, which the package names ${package_name}; rename it before a plan changes it")
									}
									if k.on_update != "a" {
										$notes = $notes.append("${name}: the foreign key ${k.name} has ON UPDATE ${action_sql(k.on_update)}; the package writes ON UPDATE NO ACTION")
									}
								}
							}
						}
					}
					"c" => {
						$notes = $notes.append("${name}: the check ${k.name} is not written: ${k.text}")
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
						$notes = $notes.append("${name}: the index ${i.name} is written `${kind}`, which the package names ${package_name}; rename it (ALTER INDEX .. RENAME TO), or `verify!` reports both")
					}
				} else {
					$notes = $notes.append("${name}: the index ${i.name} is not written: ${i.text}")
				}
			}
			handle = if (t.current) "Sql.table(\"${t.name}\")" else "Sql.table_in(\"${t.schema}\", \"${t.name}\")"
			$blocks = $blocks.append("\t${w.value} : Sql.Table(${module_name}.Db, ${module_name}.${w.row}, ${module_name}.New${w.row})\n\t${w.value} = ${handle}\n")
			$rows = $rows.append("\t## A row of ${name}.\n\t${w.row} : { ${Str.join_with($row_fields, ", ")} }\n\n\t## An insert into ${name}.\n\tNew${w.row} : { ${Str.join_with($new_fields, ", ")} }\n")
			$defs = $defs.append("\t\t${w.value}.define()${Str.join_with($chain, "")}.done(),\n")
		}

		notes = $notes
		natives = $natives
		header = [
			"# Written by `MigrateCli import` from the PostgreSQL catalog (schemas: the\n",
			"# session's${Str.join_with(schemas.map(|x| ", ${x}"), "")}). It is your code from now on: plan the first\n",
			"# file from it, record it with `adopt`, and edit the items below by hand.\n",
		]
		listed =
			if notes.is_empty() {
				["#\n", "# Everything in the catalog is written.\n"]
			} else {
				["#\n", "# Not written as it is in the database:\n"].concat(notes.map(|n| "# - ${n.replace_each("\n", " ")}\n"))
			}
		import_lines = ["import sql.Sql\n", "import sql.Postgres\n", "\n"]
		db =
			if natives.is_empty() {
				["\t## The database type.\n", "\tDb : Postgres.Db({})\n"]
			} else {
				items = natives.map(|(roc, sql)| "Postgres.native_type(${snake(roc)}_type, \"${sql}\", Code.prim(${module_name}.${roc}.is_eq))")
				[
					"\t## The database type: PostgreSQL with the database's own enum and domain types.\n",
					"\tDb : Sql.Db(${module_name}Dialect, Postgres.Caps({ native_types : {} }))\n",
					"\n",
					"\t## The config: the native types and the statements that make them (`Sql.setup`).\n",
					"\tconfig : Sql.Config\n",
					"\tconfig = Postgres.config([Postgres.native_types([${Str.join_with(items, ", ")}], [${Str.join_with($setup.map(roc_string), ", ")}])])\n",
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
			if natives.is_empty() {
				[]
			} else {
				["\n", "${module_name}Dialect :: {}.{\n", "\tsql_config : {} -> Sql.Config\n", "\tsql_config = |{}| ${module_name}.config\n", "}\n"]
			}
		proxies = natives.map(|(roc, _)| "\n${snake(roc)}_type : Code.Proxy(${module_name}.${roc})\n${snake(roc)}_type = Code.proxy()\n")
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

## A mapped column type: the Roc type, the `numeric` arguments ("" for
## none), and why it differs from the database's column ("" when it does not).
Mapped : { roc : Str, numeric : Str, note : Str }

## The Roc type of a built-in type, as `format_type` writes it.
scalar : Str -> Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", note: why }
	match ty {
		"bigint" => ok("I64")
		"integer" => ok("I32")
		"smallint" => ok("I16")
		"boolean" => ok("Bool")
		"double precision" => ok("F64")
		"real" => ok("F32")
		"text" => ok("Str")
		"bytea" => ok("List(U8)")
		"date" => ok("Sql.Date")
		"time without time zone" => ok("Sql.Time")
		"timestamp without time zone" => ok("Sql.Timestamp")
		"timestamp with time zone" => ok("Postgres.Timestamptz")
		"uuid" => ok("Sql.Uuid")
		"numeric" => ok("Sql.Numeric")
		"numeric(39,18)" => ok("Dec")
		_ =>
			if ty.starts_with("numeric(") {
				match ty.drop_prefix("numeric(").drop_suffix(")").split_on(",") {
					[p, s] => { roc: "Sql.Numeric", numeric: "${p}, ${s}", note: "" }
					_ => as_str("${ty} has no Roc type in the package; written `Str`")
				}
			} else if ty.starts_with("character varying") or ty.starts_with("character") {
				as_str("${ty} is written `Str`, whose column is TEXT")
			} else if ty == "jsonb" or ty == "json" {
				as_str("${ty} is written `Str`, whose column is TEXT; `Sql.JsonOf(a)` reads a JSON value of a Roc type")
			} else {
				as_str("${ty} has no Roc type in the package; written `Str`")
			}
	}
}

## The Roc type of a column: a native type of `types`, a built-in type, or a
## list of one of them.
column_type : PgImport.Column, List({ sql : Str, roc : Str, tags : Bool }) -> Mapped
column_type = |c, types| {
	array = c.ty.ends_with("[]")
	one =
		if c.kind == "e" or c.kind == "d" {
			match types.find_first(|t| t.sql == c.base) {
				Ok(t) => { roc: t.roc, numeric: "", note: "" }
				Err(_) => { roc: "Str", numeric: "", note: "the type ${c.base} is not written (see above, or its schema was not read: `--schema`); written `Str`" }
			}
		} else if c.kind == "b" {
			scalar(c.ty.drop_suffix("[]"))
		} else {
			{ roc: "Str", numeric: "", note: "${c.ty} has no Roc type in the package; written `Str`" }
		}
	if array {
		note =
			if one.note != "" {
				one.note
			} else if one.roc == "I32" or one.roc == "I16" {
				"${c.ty} is written `List(I64)`, whose column is BIGINT[]: a list of a narrower integer has no column type"
			} else if one.numeric != "" {
				"${c.ty} is written `List(Sql.Numeric)`, whose column is NUMERIC[]"
			} else {
				""
			}
		item = if (one.roc == "I32" or one.roc == "I16") "I64" else one.roc
		{ roc: "List(${item})", numeric: "", note }
	} else {
		one
	}
}

## The Roc code of a literal default for a column of the Roc type `roc`.
default_code : Str, Str, List({ sql : Str, roc : Str, tags : Bool }) -> Try(Str, [NotLiteral])
default_code = |text, roc, _types| {
	quoted = quoted_literal(text)
	int_ok = |s| s.to_utf8().all(|b| (b >= '0' and b <= '9') or b == '-') and I64.from_str(s).is_ok()
	match quoted {
		Ok(inner) =>
			if roc == "Str" and !text.ends_with("[]") {
				Ok(roc_string(inner))
			} else if (roc == "I64" or roc == "I32" or roc == "I16") and int_ok(inner) {
				Ok(inner)
			} else {
				Err(NotLiteral)
			}
		Err(_) =>
			if roc == "Bool" and text == "true" {
				Ok("Bool.True")
			} else if roc == "Bool" and text == "false" {
				Ok("Bool.False")
			} else if (roc == "I64" or roc == "I32" or roc == "I16") and int_ok(text) {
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
tag_enum_text : PgImport.Enum, Str, Str -> Str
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
			.concat(
				[
					"\t}\n",
					"\n",
					"\tfrom_str : Str -> Try(${q}, [NotALabel(Str)])\n",
					"\tfrom_str = |text| match text {\n",
				],
			)
			.concat(e.labels.map(|l| "\t\t${roc_string(l)} => Ok(${tname}.(${l}))\n"))
			.concat(
				[
					"\t\t_ => Err(NotALabel(text))\n",
					"\t}\n",
					"\n",
					"\tis_eq : ${q}, ${q} -> Bool\n",
					"\tis_eq = |${tname}.(a), ${tname}.(b)| a == b\n",
				],
			)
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
str_enum_text : PgImport.Enum, Str, Str -> Str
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
domain_text : PgImport.Domain, Str, Str, Str -> Str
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

action_of : Str -> Str
action_of = |code| match code {
	"r" => "Restrict"
	"c" => "Cascade"
	"n" => "SetNull"
	"d" => "SetDefault"
	_ => "NoAction"
}

action_sql : Str -> Str
action_sql = |code| match code {
	"r" => "RESTRICT"
	"c" => "CASCADE"
	"n" => "SET NULL"
	"d" => "SET DEFAULT"
	_ => "NO ACTION"
}

## Words of an index definition that `index` cannot write: an order, a
## collation, an operator class, `INCLUDE`.
plain_words : Str -> Bool
plain_words = |text| [" DESC", " NULLS ", " COLLATE ", "_ops", " INCLUDE "].any(|w| text.contains(w))

shown_table : PgImport.Table -> Str
shown_table = |t| if (t.current) t.name else "${t.schema}.${t.name}"

## The table's value in the module: its name, after its schema's for a
## table outside the session's schema; `_table` after a name the module uses.
table_value : PgImport.Table -> Str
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
expect scalar("numeric(30,2)") == { roc: "Sql.Numeric", numeric: "30, 2", note: "" }
expect scalar("character varying(40)").note == "character varying(40) is written `Str`, whose column is TEXT"
expect default_code("'Calm'::mood", "Schema.Mood", [{ sql: "mood", roc: "Schema.Mood", tags: Bool.True }]) == Err(NotLiteral)
expect default_code("true", "Bool", []) == Ok("Bool.True")
expect default_code("'-1'::integer", "I32", []) == Ok("-1")
expect default_code("now()", "Postgres.Timestamptz", []) == Err(NotLiteral)
expect default_code("'{}'::text[]", "List(Str)", []) == Err(NotLiteral)
expect PgImport.requests(["app"]).map_ok(|r| r.len()) == Ok(6)
expect PgImport.requests(["App"]).is_err()
expect name_ok("app") and !ident_ok("app")

## Each line that is not empty, one tab further in.
indented : Str -> Str
indented = |text| Str.join_with(text.split_on("\n").map(|l| if (l == "") l else "\t${l}"), "\n")

expect indented("a\n\nb\n") == "\ta\n\n\tb\n"
