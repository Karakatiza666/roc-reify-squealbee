import sql.Dialect
import sql.Mysql
import Import

## The MySQL reader of `MigrateCli import`: the requests of
## `verify!`'s catalog (`Mysql.catalog`: `information_schema` `TABLES`,
## `COLUMNS`, `TABLE_CONSTRAINTS` with `KEY_COLUMN_USAGE` and
## `REFERENTIAL_CONSTRAINTS`, `STATISTICS`, `CHECK_CONSTRAINTS`) and one of
## the indexes' key columns; the catalog of the session's database
## (`DATABASE()`) and the databases named (`--schema`), read from
## their rows; and the writer's profile. Each distinct `enum(..)` column
## type is one enum, written with `Mysql.enum_type` and named
## after its first column. A key's `VARCHAR(255)` and `VARBINARY(255)` are
## the package's `Str` and `List(U8)` of a key column.
MyImport :: [].{

	## The writer's profile of MySQL.
	profile : Import.Profile
	profile = {
		title: "MySQL",
		dialect_module: "Mysql",
		schemas: Bool.True,
		scalar,
		natives: Inline,
		native_kinds: "enum types",
		rename_key: " (ALTER TABLE .. RENAME INDEX)",
		rename_index: " (ALTER TABLE .. RENAME INDEX)",
		package_checks: Bool.True,
		one_integer: Bool.False,
		u128_plugin: |_| "Mysql.u128",
		rerun: DoBlock,
	}

	## The catalog requests; a database name is letters, digits and `_`.
	requests : List(Str) -> Try(List(Str), Str)
	requests = |schemas| {
		Import.schemas_ok(schemas)?
		Ok(catalog_texts.append(index_request))
	}

	## The catalog of the session's database and of `schemas`, from the rows
	## of the replies to `requests`, in order.
	read : List(Str), List(List(Dialect.Row)) -> Try(Import.Catalog, Str)
	read = |schemas, replies| {
		n = catalog_texts.len()
		live = Dialect.Catalog.read(Mysql.catalog, replies.take_first(n).map(|rows| { rows, affected: 0, tag: "" }))?
		key_rows = replies.get(2) ?? []
		index_rows = replies.get(n) ?? []
		kept = live.keep_if(|t| (t.current or schemas.contains(t.schema)) and t.name != "_reify_sql_migration")
		# One enum per distinct `enum(..)` type, named after its first column.
		enums = kept.fold(
			[],
			|acc, t| t.columns.fold(
				acc,
				|got, c| {
					if !c.ty.starts_with("enum(") or got.any(|e| e.shown == c.ty) {
						got
					} else {
						name = if (got.any(|e| e.name == c.name)) "${t.name}_${c.name}" else c.name
						got.append({ schema: "inline", name, current: Bool.True, shown: c.ty, labels: Import.labels_of(c.ty.drop_prefix("enum(").drop_suffix(")")) })
					}
				},
			),
		)
		Ok({ tables: kept.map(|t| table_of(t, key_rows, index_rows)), enums, domains: [] })
	}
}

## The texts of `verify!`'s catalog requests.
catalog_texts : List(Str)
catalog_texts = Dialect.Catalog.requests(Mysql.catalog).map(|r| r.sql)

## The key columns of each index that no key makes, in order.
index_request : Str
index_request = "SELECT s.TABLE_SCHEMA AS `schema`, s.TABLE_NAME AS `table`, s.INDEX_NAME AS `name`, s.NON_UNIQUE = 0 AS `unique`, (s.COLUMN_NAME IS NOT NULL AND COALESCE(s.COLLATION, 'A') = 'A' AND s.SUB_PART IS NULL AND s.INDEX_TYPE = 'BTREE') AS `plain`, COALESCE(s.COLUMN_NAME, '') AS `column`, CONCAT(COALESCE(s.COLUMN_NAME, CONCAT('(', s.EXPRESSION, ')')), IF(s.SUB_PART IS NULL, '', CONCAT('(', s.SUB_PART, ')')), IF(s.COLLATION = 'D', ' DESC', '')) AS `part`, '' AS `text` FROM information_schema.STATISTICS AS s WHERE s.TABLE_SCHEMA NOT IN ('mysql', 'sys', 'information_schema', 'performance_schema') AND s.INDEX_NAME <> 'PRIMARY' AND NOT EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS AS c WHERE c.TABLE_SCHEMA = s.TABLE_SCHEMA AND c.TABLE_NAME = s.TABLE_NAME AND c.CONSTRAINT_NAME = s.INDEX_NAME) ORDER BY 1, 2, 3, s.SEQ_IN_INDEX"

## A table of the catalog, with its keys' names, its indexes, and a key
## column's bounded text and bytes read as the package's `Str` and `List(U8)`.
table_of : Dialect.LiveTable, List(Dialect.Row), List(Dialect.Row) -> Import.Table
table_of = |t, key_rows, index_rows| {
	text = Dialect.cell_text
	indexes = Import.indexes_of(index_rows, t.schema, t.name)
	keyed = t.keys.join_map(|k| k.columns).concat(indexes.join_map(|i| i.columns))
	var $notes = []
	var $columns = []
	for c in t.columns {
		ty =
			if keyed.contains(c.name) and c.ty == "varchar(255)" {
				"longtext"
			} else if keyed.contains(c.name) and c.ty == "varbinary(255)" {
				"longblob"
			} else {
				c.ty
			}
		bool_check = t.checks.any(|k| k.name == "${t.name}_${c.name}_check")
		if ty == "tinyint" and !bool_check {
			$notes = $notes.append("${c.name}: a TINYINT without the package's check IN (0, 1); written `Bool`, whose column has that check")
		}
		(kind, base) = if (ty.starts_with("enum(")) ("e", ty) else ("b", "")
		$columns = $columns.append({ name: c.name, ty, kind, base, not_null: c.not_null, identity: c.identity, never_reused: Bool.False, default: if (c.identity) "" else Import.literal(unintroduced(c.default)) })
	}
	kind_word = |k| match k {
		PrimaryKey => "PRIMARY KEY"
		Unique => "UNIQUE"
		ForeignKey => "FOREIGN KEY"
	}
	name_of = |k| {
		found = key_rows.find_first(|r| text(r, "schema") == t.schema and text(r, "table") == t.name and text(r, "kind") == kind_word(k.kind) and text(r, "columns") == Str.join_with(k.columns, ","))
		match found {
			Ok(r) if k.kind != PrimaryKey => text(r, "name")
			_ => ""
		}
	}
	{ schema: t.schema, name: t.name, current: t.current, columns: $columns, keys: Import.live_keys(t, name_of), indexes, notes: $notes }
}

## The Roc type of a `COLUMN_TYPE`.
scalar : Str -> Import.Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", varchar: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", varchar: "", note: why }
	match ty {
		"bigint" => ok("I64")
		"int" => ok("I32")
		"smallint" => ok("I16")
		"tinyint" => ok("Bool")
		"tinyint(1)" => { roc: "Bool", numeric: "", varchar: "", note: "tinyint(1) is written `Bool`, whose column is TINYINT" }
		"double" => ok("F64")
		"float" => ok("F32")
		"longtext" => ok("Str")
		"longblob" => ok("List(U8)")
		"date" => ok("Sql.Date")
		"time(6)" => ok("Sql.Time")
		"datetime(6)" => ok("Sql.Timestamp")
		"char(36)" => ok("Sql.Uuid")
		"decimal(39,18)" => ok("Dec")
		"json" => as_str("json is written `Str`, whose column is LONGTEXT; `Sql.JsonOf(a)` reads a JSON value of a Roc type")
		_ =>
			if ty.starts_with("decimal(") {
				match ty.drop_prefix("decimal(").drop_suffix(")").split_on(",") {
					[p, s] => { roc: "Sql.Numeric", numeric: "${p}, ${s}", varchar: "", note: "" }
					_ => as_str("${ty} has no Roc type in the package; written `Str`")
				}
			} else if Import.length_of(ty, ["varchar"]) != "" {
				{ roc: "Str", numeric: "", varchar: Import.length_of(ty, ["varchar"]), note: "" }
			} else if ty.starts_with("varchar(") or ty.starts_with("char(") or ty.ends_with("text") {
				as_str("${ty} is written `Str`, whose column is LONGTEXT")
			} else {
				as_str("${ty} has no Roc type in the package; written `Str`")
			}
	}
}

expect scalar("decimal(30,2)") == { roc: "Sql.Numeric", numeric: "30, 2", varchar: "", note: "" }
expect scalar("varchar(40)") == { roc: "Str", numeric: "", varchar: "40", note: "" }
expect scalar("char(8)").note == "char(8) is written `Str`, whose column is LONGTEXT"
expect MyImport.requests(["audit"]).map_ok(|r| r.len()) == Ok(6)

## A string default without MySQL's character set introducer:
## `_utf8mb4'untitled'` is `'untitled'`.
unintroduced : Str -> Str
unintroduced = |text| match text.split_first("'") {
	Ok(x) if x.before.starts_with("_") and x.before.to_utf8().all(|b| b == '_' or (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9')) => "'${x.after}"
	_ => text
}

expect unintroduced("_utf8mb4'untitled'") == "'untitled'" and unintroduced("'a'") == "'a'" and unintroduced("1") == "1"

# MySQL cannot give a generated UUID back (27 R539): a UUID key whose default
# is `uuid()` is a key the app gives, with `default_uuid`. An `int` identity
# is a `Sql.GeneratedOf(Row, I32)`.
expect {
	column = |name, ty, identity, default| { name, ty, kind: "b", base: "", not_null: Bool.True, identity, never_reused: Bool.False, default }
	table = |name, columns| { schema: "app", name, current: Bool.True, columns, keys: [{ name: "", kind: "p", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: "" }], indexes: [], notes: [] }
	cat = {
		tables: [
			table("devices", [column("id", "char(36)", Bool.False, "uuid()"), column("label", "longtext", Bool.False, "")]),
			table("badges", [column("id", "int", Bool.True, "")]),
		],
		enums: [],
		domains: [],
	}
	out = Import.module_text(MyImport.profile, "Schema", [], cat)
	wanted = [
		"devices.define().primary_key(|r| r.id).default_uuid(|r| r.id).insert_type(devices_new).done(),",
		"Devices := { id : Sql.KeyOf(Schema.Devices, Sql.Uuid), label : Str }",
		"badges.define().identity(|r| r.id).done(),",
		"Badges := { id : Sql.GeneratedOf(Schema.Badges, I32) }",
	]
	wanted.all(|line| out.text.contains(line))
}

# A `DECIMAL(39, 0)` with the check of `Mysql.u128` is a `U128` with the plugin
# in the config; the same column without the check stays a `Sql.Numeric`;
# `varchar(n)` is `varchar`.
expect {
	column = |name, ty| { name, ty, kind: "b", base: "", not_null: Bool.True, identity: Bool.False, never_reused: Bool.False, default: "" }
	check = |name, text| { name, kind: "c", columns: [], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text }
	key = { name: "", kind: "p", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: "" }
	table = |name, columns, keys| { schema: "app", name, current: Bool.True, columns, keys, indexes: [], notes: [] }
	cat = {
		tables: [
			table("wide", [column("id", "bigint"), column("n", "decimal(39,0)"), column("tag", "varchar(12)")], [key, check("wide_n_check", "CHECK ((`n` between 0 and 340282366920938463463374607431768211455))")]),
			table("plain", [column("id", "bigint"), column("n", "decimal(39,0)")], [key]),
		],
		enums: [],
		domains: [],
	}
	out = Import.module_text(MyImport.profile, "Schema", [], cat)
	wanted = [
		"Db : Sql.Db(SchemaDialect, Mysql.Caps({ u128 : {} }))",
		"config = Mysql.config([Mysql.u128])",
		"wide.define().primary_key(|r| r.id).varchar(|r| r.tag, 12).done(),",
		"plain.define().primary_key(|r| r.id).numeric(|r| r.n, 39, 0).done(),",
		"Wide := { id : Sql.KeyOf(Schema.Wide, I64), n : U128, tag : Str }",
	]
	wanted.all(|line| out.text.contains(line)) and out.unwritten.is_empty()
}
