import sql.Dialect
import sql.Mssql
import Import

## The SQL Server reader of `MigrateCli import`: the requests of
## `verify!`'s catalog (`Mssql.catalog`: `sys.tables`, `sys.columns`,
## `sys.types`, `sys.default_constraints`, `sys.key_constraints`,
## `sys.foreign_keys`, `sys.indexes`, `sys.check_constraints`), one of the
## indexes' key columns, and one of the identity and alias type columns;
## the catalog of the session's schema (`SCHEMA_NAME()`) and the schemas
## named, read from their rows; and the writer's profile. SQL Server has no
## enums. A column whose default is `NEXT VALUE FOR [s]` is an identity
## (the package's `identity` is a sequence); an `IDENTITY` column
## and a column of an alias type (its base type) are listed. A key's
## `NVARCHAR(450)` and `VARBINARY(900)` are the package's `Str` and
## `List(U8)` of a key column, and the filtered unique index that the
## package writes for nullable columns is a `unique_index`.
MsImport :: [].{

	## The writer's profile of SQL Server.
	profile : Import.Profile
	profile = {
		title: "SQL Server",
		dialect_module: "Mssql",
		schemas: Bool.True,
		scalar,
		natives: Created,
		native_kinds: "",
		rename_key: " (EXEC sp_rename)",
		rename_index: " (EXEC sp_rename .., N'INDEX')",
		package_checks: Bool.True,
		one_integer: Bool.False,
		u128_plugin: |_| "Mssql.u128",
		rerun: DoBlock,
	}

	## The catalog requests; a schema name is letters, digits and `_`.
	requests : List(Str) -> Try(List(Str), Str)
	requests = |schemas| {
		Import.schemas_ok(schemas)?
		Ok(catalog_texts.concat([index_request, column_request]))
	}

	## The catalog of the session's schema and of `schemas`, from the rows
	## of the replies to `requests`, in order.
	read : List(Str), List(List(Dialect.Row)) -> Try(Import.Catalog, Str)
	read = |schemas, replies| {
		n = catalog_texts.len()
		live = Dialect.Catalog.read(Mssql.catalog, replies.take_first(n).map(|rows| { rows, affected: 0, tag: "" }))?
		key_rows = replies.get(2) ?? []
		index_rows = replies.get(n) ?? []
		column_rows = replies.get(n + 1) ?? []
		tables = live
			.keep_if(|t| (t.current or schemas.contains(t.schema)) and t.name != "_reify_sql_migration")
			.map(|t| table_of(t, key_rows, index_rows, column_rows))
		Ok({ tables, enums: [], domains: [] })
	}
}

## The texts of `verify!`'s catalog requests.
catalog_texts : List(Str)
catalog_texts = Dialect.Catalog.requests(Mssql.catalog).map(|r| r.sql)

user_schemas : Str
user_schemas = "t.is_ms_shipped = 0 AND SCHEMA_NAME(t.schema_id) NOT IN (N'sys', N'INFORMATION_SCHEMA', N'guest') AND SCHEMA_NAME(t.schema_id) NOT LIKE N'db[_]%'"

## The key columns of each index that no key makes, in order, with its filter.
index_request : Str
index_request = "SELECT SCHEMA_NAME(t.schema_id) AS [schema], t.name AS [table], i.name AS [name], CAST(i.is_unique AS BIT) AS [unique], CAST(CASE WHEN ic.is_descending_key = 0 AND i.type = 2 AND NOT EXISTS (SELECT 1 FROM sys.index_columns AS x WHERE x.object_id = i.object_id AND x.index_id = i.index_id AND x.is_included_column = 1) THEN 1 ELSE 0 END AS BIT) AS [plain], c.name AS [column], c.name + CASE WHEN ic.is_descending_key = 1 THEN N' DESC' ELSE N'' END AS [part], N'' AS [text], COALESCE(i.filter_definition, N'') AS [filter], CAST(c.is_nullable AS BIT) AS [nullable] FROM sys.indexes AS i JOIN sys.tables AS t ON t.object_id = i.object_id JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id WHERE i.is_primary_key = 0 AND i.is_unique_constraint = 0 AND i.type > 0 AND ic.key_ordinal > 0 AND ${user_schemas} ORDER BY 1, 2, 3, ic.key_ordinal"

## The columns that are `IDENTITY` or of an alias type, with the base type
## as `verify!`'s catalog writes a type.
column_request : Str
column_request = "SELECT SCHEMA_NAME(t.schema_id) AS [schema], t.name AS [table], c.name AS [column], CAST(c.is_identity AS BIT) AS [identity], CASE WHEN y.is_user_defined = 1 THEN y.name ELSE N'' END AS [alias], LOWER(CASE WHEN b.name IN (N'nvarchar', N'nchar') THEN b.name + N'(' + CASE WHEN c.max_length = -1 THEN N'max' ELSE CAST(c.max_length / 2 AS NVARCHAR(10)) END + N')' WHEN b.name IN (N'varbinary', N'binary', N'varchar', N'char') THEN b.name + N'(' + CASE WHEN c.max_length = -1 THEN N'max' ELSE CAST(c.max_length AS NVARCHAR(10)) END + N')' WHEN b.name IN (N'decimal', N'numeric') THEN b.name + N'(' + CAST(c.precision AS NVARCHAR(10)) + N',' + CAST(c.scale AS NVARCHAR(10)) + N')' WHEN b.name IN (N'datetime2', N'time', N'datetimeoffset') THEN b.name + N'(' + CAST(c.scale AS NVARCHAR(10)) + N')' ELSE b.name END) AS [base] FROM sys.columns AS c JOIN sys.tables AS t ON t.object_id = c.object_id JOIN sys.types AS y ON y.user_type_id = c.user_type_id JOIN sys.types AS b ON b.user_type_id = c.system_type_id WHERE (c.is_identity = 1 OR y.is_user_defined = 1) AND ${user_schemas} ORDER BY 1, 2, 3"

## A table of the catalog, with its keys' names, its indexes, its identity
## columns and the base types of alias type columns.
table_of : Dialect.LiveTable, List(Dialect.Row), List(Dialect.Row), List(Dialect.Row) -> Import.Table
table_of = |t, key_rows, index_rows, column_rows| {
	text = Dialect.cell_text
	mine = |rows| rows.keep_if(|r| text(r, "schema") == t.schema and text(r, "table") == t.name)
	nullable = mine(index_rows).keep_if(|r| Dialect.cell_bool(r, "nullable")).map(|r| text(r, "column"))
	# The package's filtered unique index: `[c] IS NOT NULL` for each nullable key column.
	package_filter = |cols| {
		tests = cols.keep_if(|c| nullable.contains(c)).map(|c| "[${c}] IS NOT NULL")
		if (tests.is_empty()) "" else "(${Str.join_with(tests, " AND ")})"
	}
	filter_of = |name| mine(index_rows).find_first(|r| text(r, "name") == name).map_ok(|r| text(r, "filter")) ?? ""
	indexes = Import.indexes_of(index_rows, t.schema, t.name).map(
		|i| {
			filter = filter_of(i.name)
			if filter == "" {
				i
			} else if i.unique and filter == package_filter(i.columns) {
				i
			} else {
				{ ..i, plain: Bool.False, text: "${i.text} WHERE ${filter}" }
			}
		},
	)
	keyed = t.keys.join_map(|k| k.columns).concat(indexes.join_map(|i| i.columns))
	extra = mine(column_rows)
	var $notes = []
	var $columns = []
	for c in t.columns {
		more = extra.find_first(|r| text(r, "column") == c.name)
		alias = more.map_ok(|r| text(r, "alias")) ?? ""
		declared = if (alias == "") c.ty else more.map_ok(|r| text(r, "base")) ?? c.ty
		if alias != "" {
			$notes = $notes.append("${c.name}: the alias type ${alias} is read as its base type ${declared}, which `verify!` reports")
		}
		ty =
			if keyed.contains(c.name) and declared == "nvarchar(450)" {
				"nvarchar(max)"
			} else if keyed.contains(c.name) and declared == "varbinary(900)" {
				"varbinary(max)"
			} else {
				declared
			}
		default = Import.literal(c.default)
		next_value = default.starts_with("NEXT VALUE FOR ")
		is_identity = more.map_ok(|r| Dialect.cell_bool(r, "identity")) ?? Bool.False
		if next_value {
			sequence = default.drop_prefix("NEXT VALUE FOR ").replace_each("[", "").replace_each("]", "")
			package_seq = "${t.name}_${c.name}_seq"
			if sequence != package_seq and sequence != "${t.schema}.${package_seq}" {
				$notes = $notes.append("${c.name}: its default ${default} is written `identity`, whose sequence the package names ${package_seq}")
			}
		}
		if is_identity {
			$notes = $notes.append("${c.name}: an IDENTITY column is written `identity`, which the package writes as a default NEXT VALUE FOR a sequence; `verify!` reports its default")
		}
		identity = next_value or is_identity
		$columns = $columns.append({ name: c.name, ty, kind: "b", base: "", not_null: c.not_null, identity, never_reused: Bool.False, default: if (identity) "" else default })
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

## The Roc type of a type as `verify!`'s catalog writes it.
scalar : Str -> Import.Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", varchar: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", varchar: "", note: why }
	match ty {
		"bigint" => ok("I64")
		"int" => ok("I32")
		"smallint" => ok("I16")
		"bit" => ok("Bool")
		"float" => ok("F64")
		"real" => ok("F32")
		"nvarchar(max)" => ok("Str")
		"varbinary(max)" => ok("List(U8)")
		"date" => ok("Sql.Date")
		"time(6)" => ok("Sql.Time")
		"datetime2(6)" => ok("Sql.Timestamp")
		"char(36)" => ok("Sql.Uuid")
		"decimal(38,18)" => ok("Dec")
		"binary(16)" => as_str("binary(16) is written `Str`, whose column is NVARCHAR(MAX); it is a `U128` when it is the column of `Mssql.u128`, which has no check to tell it by: change the type by hand then")
		"uniqueidentifier" => as_str("uniqueidentifier is written `Str`, whose column is NVARCHAR(MAX) (the package's `Sql.Uuid` is CHAR(36))")
		_ =>
			if ty.starts_with("decimal(") {
				match ty.drop_prefix("decimal(").drop_suffix(")").split_on(",") {
					[p, s] => { roc: "Sql.Numeric", numeric: "${p}, ${s}", varchar: "", note: "" }
					_ => as_str("${ty} has no Roc type in the package; written `Str`")
				}
			} else if Import.length_of(ty, ["nvarchar"]) != "" {
				{ roc: "Str", numeric: "", varchar: Import.length_of(ty, ["nvarchar"]), note: "" }
			} else if Import.length_of(ty, ["varchar"]) != "" {
				{ roc: "Str", numeric: "", varchar: Import.length_of(ty, ["varchar"]), note: "${ty} is written `Str` with `varchar`, whose column is NVARCHAR(${Import.length_of(ty, ["varchar"])})" }
			} else if ty.starts_with("nvarchar(") or ty.starts_with("varchar(") or ty.starts_with("nchar(") or ty.starts_with("char(") {
				as_str("${ty} is written `Str`, whose column is NVARCHAR(MAX)")
			} else {
				as_str("${ty} has no Roc type in the package; written `Str`")
			}
	}
}

expect scalar("decimal(30,2)") == { roc: "Sql.Numeric", numeric: "30, 2", varchar: "", note: "" }
expect scalar("nvarchar(40)") == { roc: "Str", numeric: "", varchar: "40", note: "" }
expect scalar("varchar(40)").note == "varchar(40) is written `Str` with `varchar`, whose column is NVARCHAR(40)"
expect scalar("varchar(max)").note == "varchar(max) is written `Str`, whose column is NVARCHAR(MAX)"
expect scalar("binary(16)").note == "binary(16) is written `Str`, whose column is NVARCHAR(MAX); it is a `U128` when it is the column of `Mssql.u128`, which has no check to tell it by: change the type by hand then"
expect scalar("binary(8)").note == "binary(8) has no Roc type in the package; written `Str`"
expect MsImport.requests(["app"]).map_ok(|r| r.len()) == Ok(7)
