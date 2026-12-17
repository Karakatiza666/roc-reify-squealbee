import sql.Dialect
import sql.Duckdb
import Import

## The DuckDB reader of `MigrateCli import`: the requests of
## `verify!`'s catalog (`Duckdb.catalog`: `duckdb_tables()`,
## `duckdb_columns()`, `duckdb_constraints()`, `duckdb_indexes()`), one of
## the indexes' expressions and one of the enum types (`duckdb_types()`);
## the catalog of the session's schema and the schemas named, read from
## their rows; and the writer's profile. An `ENUM(..)` column is the enum
## type with the same labels (as `verify!` reads it), written as
## PostgreSQL's (`Postgres.native_type`, `CREATE TYPE`). DuckDB keeps no
## name of a key, so the module's keys get the package's names.
DuckImport :: [].{

	## The writer's profile of DuckDB.
	profile : Import.Profile
	profile = {
		title: "DuckDB",
		dialect_module: "Duckdb",
		schemas: Bool.True,
		scalar,
		natives: Created,
		native_kinds: "enum types",
		rename_key: "",
		rename_index: " (drop it and create it again)",
		package_checks: Bool.True,
		one_integer: Bool.False,
		u128_plugin: |_| "Duckdb.u128",
		rerun: IfNotExists,
	}

	## The catalog requests; a schema name is letters, digits and `_`.
	requests : List(Str) -> Try(List(Str), Str)
	requests = |schemas| {
		Import.schemas_ok(schemas)?
		Ok(catalog_texts.concat([index_request, enum_request]))
	}

	## The catalog of the session's schema and of `schemas`, from the rows
	## of the replies to `requests`, in order.
	read : List(Str), List(List(Dialect.Row)) -> Try(Import.Catalog, Str)
	read = |schemas, replies| {
		n = catalog_texts.len()
		live = Dialect.Catalog.read(Duckdb.catalog, replies.take_first(n).map(|rows| { rows, affected: 0, tag: "" }))?
		index_rows = replies.get(n) ?? []
		text = Dialect.cell_text
		enums = (replies.get(n + 1) ?? [])
			.map(|r| { schema: text(r, "schema"), name: text(r, "name"), current: Dialect.cell_bool(r, "current"), shown: "", labels: Import.labels_of(text(r, "labels")) })
			.keep_if(|e| e.current or schemas.contains(e.schema))
			.map(|e| { ..e, shown: if (e.current) e.name else "${e.schema}.${e.name}" })
		tables = live
			.keep_if(|t| (t.current or schemas.contains(t.schema)) and t.name != "_reify_sql_migration")
			.map(|t| table_of(t, index_rows, enums))
		Ok({ tables, enums, domains: [] })
	}
}

## The texts of `verify!`'s catalog requests.
catalog_texts : List(Str)
catalog_texts = Dialect.Catalog.requests(Duckdb.catalog).map(|r| r.sql)

## Each index of `CREATE INDEX`: its expressions (`[a, b]`) and its statement.
index_request : Str
index_request = "SELECT schema_name AS \"schema\", table_name AS \"table\", index_name AS \"name\", is_unique AS \"unique\", expressions AS \"expressions\", COALESCE(sql, '') AS \"text\" FROM duckdb_indexes() WHERE database_name = current_database() AND schema_name NOT IN ('information_schema', 'pg_catalog') ORDER BY 1, 2, 3"

## Each enum type and its labels, quoted (`'a','it''s'`).
enum_request : Str
enum_request = "SELECT schema_name AS \"schema\", type_name AS \"name\", schema_name = current_schema() AS \"current\", array_to_string(list_transform(labels, lambda x: concat(chr(39), replace(x, chr(39), chr(39) || chr(39)), chr(39))), ',') AS \"labels\" FROM duckdb_types() WHERE database_name = current_database() AND logical_type = 'ENUM' AND NOT internal ORDER BY 1, 2"

## A table of the catalog: a column whose default is `nextval('..')` is an
## identity (the package's `identity` on DuckDB is a sequence).
table_of : Dialect.LiveTable, List(Dialect.Row), List(Import.Enum) -> Import.Table
table_of = |t, index_rows, enums| {
	var $notes = []
	var $columns = []
	for c in t.columns {
		identity = c.default.starts_with("nextval('")
		if identity {
			sequence = c.default.drop_prefix("nextval('").drop_suffix("')")
			package_seq = "${t.name}_${c.name}_seq"
			if sequence != package_seq and sequence != "${t.schema}.${package_seq}" {
				$notes = $notes.append("${c.name}: its default ${c.default} is written `identity`, whose sequence the package names ${package_seq}")
			}
		}
		# `verify!`'s catalog writes an enum column with its type's name.
		# The first enum of the table's schema, else the first of another
		# (a loop, not a `List.sort_with`: 08 §7 item 5).
		named = enums.keep_if(|e| e.name == c.ty)
		enum = match named.find_first(|e| e.schema == t.schema) {
			Ok(e) => Ok(e)
			Err(_) => named.first()
		}
		(kind, base) = match enum {
			Ok(e) => ("e", e.shown)
			Err(_) => ("b", "")
		}
		$columns = $columns.append({ name: c.name, ty: c.ty, kind, base, not_null: c.not_null, identity, never_reused: Bool.False, default: if (identity) "" else Import.literal(c.default) })
	}
	columns = $columns
	names = columns.map(|c| c.name)
	indexes = index_rows
		.keep_if(|r| Dialect.cell_text(r, "schema") == t.schema and Dialect.cell_text(r, "table") == t.name)
		.map(
			|r| {
				items = expression_items(Dialect.cell_text(r, "expressions"))
				{ name: Dialect.cell_text(r, "name"), unique: Dialect.cell_bool(r, "unique"), plain: !items.is_empty() and items.all(|i| names.contains(i)), columns: items, text: Dialect.cell_text(r, "text").drop_suffix(";") }
			},
		)
	{ schema: t.schema, name: t.name, current: t.current, columns, keys: Import.live_keys(t, |_| ""), indexes, notes: $notes }
}

## The items of `duckdb_indexes()`'s `expressions`, `[a, '"b"']`, without
## their quotes: a column is its name.
expression_items : Str -> List(Str)
expression_items = |text| {
	inner = text.trim().drop_prefix("[").drop_suffix("]")
	if inner == "" {
		[]
	} else {
		inner.split_on(", ").map(|i| i.trim().drop_prefix("'").drop_suffix("'").drop_prefix("\"").drop_suffix("\""))
	}
}

## The Roc type of a type of `duckdb_columns()`.
scalar : Str -> Import.Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", varchar: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", varchar: "", note: why }
	match ty {
		"BIGINT" => ok("I64")
		"INTEGER" => ok("I32")
		"SMALLINT" => ok("I16")
		"BOOLEAN" => ok("Bool")
		"DOUBLE" => ok("F64")
		"FLOAT" => ok("F32")
		"VARCHAR" => ok("Str")
		"BLOB" => ok("List(U8)")
		"DATE" => ok("Sql.Date")
		"TIME" => ok("Sql.Time")
		"TIMESTAMP" => ok("Sql.Timestamp")
		"TIMESTAMP WITH TIME ZONE" => ok("Postgres.Timestamptz")
		"UUID" => ok("Sql.Uuid")
		"UHUGEINT" => ok("U128")
		"DECIMAL(38,18)" => ok("Dec")
		"JSON" => as_str("JSON is written `Str`, whose column is VARCHAR; `Sql.JsonOf(a)` reads a JSON value of a Roc type")
		_ =>
			if ty.starts_with("DECIMAL(") {
				match ty.drop_prefix("DECIMAL(").drop_suffix(")").split_on(",") {
					[p, s] => { roc: "Sql.Numeric", numeric: "${p}, ${s}", varchar: "", note: "" }
					_ => as_str("${ty} has no Roc type in the package; written `Str`")
				}
			} else {
				as_str("${ty} has no Roc type in the package; written `Str`")
			}
	}
}

expect scalar("DECIMAL(30,2)") == { roc: "Sql.Numeric", numeric: "30, 2", varchar: "", note: "" }
expect scalar("DECIMAL(38,18)").roc == "Dec"
expect scalar("UHUGEINT").roc == "U128"
expect expression_items("[title, n]") == ["title", "n"]
expect expression_items("['\"name\"']") == ["name"]
expect expression_items("['(lower(email))']") == ["(lower(email))"]
expect DuckImport.requests(["app"]).map_ok(|r| r.len()) == Ok(7)

# `UHUGEINT` is a `U128` (`Duckdb.u128`), and the enum's `CREATE TYPE` is safe to run twice.
expect {
	column = |name, ty| { name, ty, kind: "b", base: "", not_null: Bool.True, identity: Bool.False, never_reused: Bool.False, default: "" }
	key = { name: "", kind: "p", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: "" }
	table = { schema: "main", name: "wide", current: Bool.True, columns: [column("id", "BIGINT"), column("n", "UHUGEINT"), { ..column("mood", "mood"), kind: "e", base: "mood" }], keys: [key], indexes: [], notes: [] }
	cat = { tables: [table], enums: [{ schema: "main", name: "mood", current: Bool.True, shown: "mood", labels: ["Calm"] }], domains: [] }
	out = Import.module_text(DuckImport.profile, "Schema", [], cat)
	wanted = [
		"Db : Sql.Db(SchemaDialect, Duckdb.Caps({ native_types : {}, u128 : {} }))",
		"\"CREATE TYPE IF NOT EXISTS mood AS ENUM ('Calm')\"",
		"Duckdb.u128])",
		"n : U128",
	]
	wanted.all(|line| out.text.contains(line)) and out.unwritten.is_empty()
}
