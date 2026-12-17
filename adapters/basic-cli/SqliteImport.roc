import sql.Dialect
import sql.Sqlite
import Import

## The SQLite reader of `MigrateCli import`: the requests of
## `verify!`'s catalog (`Sqlite.catalog`: `pragma_table_list`,
## `pragma_table_xinfo`, `pragma_foreign_key_list`, `pragma_index_list`,
## the `CREATE TABLE` texts for the checks) and one of the indexes' key
## columns; the catalog read from their rows; and the writer's profile.
## SQLite has no schemas and no enums. A `STRICT` table's types are exact
## (`INTEGER`, `REAL`, `TEXT`, `BLOB`); a table that is not `STRICT` is
## listed. An `INTEGER` column with the package's check of a narrower type
## is that type: a `Bool`, `I32` or `U8` column of the package
## comes back as it was written.
SqliteImport :: [].{

	## The writer's profile of SQLite.
	profile : Import.Profile
	profile = {
		title: "SQLite",
		dialect_module: "Sqlite",
		schemas: Bool.False,
		scalar,
		natives: Created,
		native_kinds: "",
		rename_key: "",
		rename_index: " (drop it and create it again; SQLite has no ALTER INDEX .. RENAME)",
		package_checks: Bool.True,
		one_integer: Bool.True,
		u128_plugin: |_| "Sqlite.u128",
		rerun: DoBlock,
	}

	## The catalog requests; `--schema` is refused (SQLite has no schemas here).
	requests : List(Str) -> Try(List(Str), Str)
	requests = |schemas|
		if schemas.is_empty() {
			Ok(catalog_texts.append(index_request))
		} else {
			Err("`--schema`: SQLite has no schemas here; `import` reads the tables of the database")
		}

	## The catalog, from the rows of the replies to `requests`, in order.
	read : List(Str), List(List(Dialect.Row)) -> Try(Import.Catalog, Str)
	read = |_, replies| {
		n = catalog_texts.len()
		live = Dialect.Catalog.read(Sqlite.catalog, replies.take_first(n).map(|rows| { rows, affected: 0, tag: "" }))?
		index_rows = replies.get(n) ?? []
		tables = live.keep_if(|t| t.name != "_reify_sql_migration").map(|t| table_of(t, index_rows))
		Ok({ tables, enums: [], domains: [] })
	}
}

## The texts of `verify!`'s catalog requests.
catalog_texts : List(Str)
catalog_texts = Dialect.Catalog.requests(Sqlite.catalog).map(|r| r.sql)

## The key columns of each index of `CREATE INDEX` (`origin` `c`), in order.
index_request : Str
index_request = "SELECT 'main' AS \"schema\", m.\"name\" AS \"table\", l.\"name\" AS \"name\", l.\"unique\" AS \"unique\", (NOT l.\"partial\" AND x.\"cid\" >= 0 AND NOT x.\"desc\" AND COALESCE(x.\"coll\", 'BINARY') = 'BINARY') AS \"plain\", COALESCE(x.\"name\", '') AS \"column\", '' AS \"part\", COALESCE((SELECT s.\"sql\" FROM sqlite_schema AS s WHERE s.\"type\" = 'index' AND s.\"name\" = l.\"name\"), '') AS \"text\" FROM sqlite_schema AS m, pragma_index_list(m.\"name\") AS l, pragma_index_xinfo(l.\"name\") AS x WHERE m.\"type\" = 'table' AND l.\"origin\" = 'c' AND x.\"key\" = 1 ORDER BY 2, 3, x.\"seqno\""

## A table of the catalog: its integer primary key alone is its identity
## (the rowid, as the package writes `identity`). `verify!`'s catalog gives
## its type as `INTEGER AUTOINCREMENT` when the table says `AUTOINCREMENT`.
table_of : Dialect.LiveTable, List(Dialect.Row) -> Import.Table
table_of = |t, index_rows| {
	pk = t.keys.find_first(|k| k.kind == PrimaryKey).map_ok(|k| k.columns) ?? []
	columns = t.columns.map(
		|c| {
			never_reused = c.ty.with_ascii_uppercased() == "INTEGER AUTOINCREMENT"
			ty = if (never_reused) c.ty.drop_suffix(" AUTOINCREMENT") else c.ty
			identity = pk == [c.name] and ty.with_ascii_uppercased() == "INTEGER"
			{ name: c.name, ty, kind: "b", base: "", not_null: c.not_null or identity, identity, never_reused, default: if (identity) "" else Import.literal(c.default) }
		},
	)
	notes = if (t.strict) [] else ["the table is not STRICT: the package writes STRICT tables, so `verify!` reports it; each column's type is read from its declared type"]
	{ schema: "main", name: t.name, current: Bool.True, columns, keys: Import.live_keys(t, |_| "").map(|k| if (k.kind == "f") { ..k, ref_schema: "main" } else k), indexes: Import.indexes_of(index_rows, "main", t.name), notes }
}

## The Roc type of a declared type.
scalar : Str -> Import.Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", varchar: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", varchar: "", note: why }
	match ty.with_ascii_uppercased() {
		"INTEGER" => ok("I64")
		"INT" => { roc: "I64", numeric: "", varchar: "", note: "${ty} is written `I64`, whose column is INTEGER" }
		"REAL" => ok("F64")
		"TEXT" => ok("Str")
		"BLOB" => ok("List(U8)")
		"ANY" => as_str("ANY is written `Str`, whose column is TEXT")
		_ if Import.length_of(ty, ["varchar", "character varying", "nvarchar"]) != "" =>
			{ roc: "Str", numeric: "", varchar: Import.length_of(ty, ["varchar", "character varying", "nvarchar"]), note: "${ty} is not a type of a STRICT table; written `Str` with `varchar`, whose column is TEXT with a check of the length" }
		_ => as_str("${ty} is not a type of a STRICT table; written `Str`, whose column is TEXT")
	}
}

expect scalar("INTEGER") == { roc: "I64", numeric: "", varchar: "", note: "" }
expect scalar("varchar(40)").varchar == "40"
expect scalar("VARCHAR(40)").note == "VARCHAR(40) is not a type of a STRICT table; written `Str` with `varchar`, whose column is TEXT with a check of the length"
expect scalar("varchar").note == "varchar is not a type of a STRICT table; written `Str`, whose column is TEXT"
expect SqliteImport.requests([]).map_ok(|r| r.len()) == Ok(6)
expect SqliteImport.requests(["app"]).is_err()

# A table that is not STRICT is listed; an INTEGER primary key alone is the identity.
expect {
	live : Dialect.LiveTable
	live = { schema: "", current: Bool.True, name: "t", strict: Bool.False, columns: [{ name: "id", ty: "INTEGER", not_null: Bool.False, identity: Bool.False, default: "" }, { name: "v", ty: "varchar(9)", not_null: Bool.True, identity: Bool.False, default: "'x'" }], keys: [Dialect.plain_key(PrimaryKey, ["id"])], indexes: [], checks: [] }
	t = table_of(live, [])
	t.notes.len() == 1 and t.columns.map(|c| (c.identity, c.not_null, c.default)) == [(Bool.True, Bool.True, ""), (Bool.False, Bool.True, "'x'")]
}

# `AUTOINCREMENT` (the catalog's `INTEGER AUTOINCREMENT`) is `identity_never_reused`
# (27 R539). The range check of an `I32` makes the key a `Sql.GeneratedOf(Row, I32)`.
# A `TEXT` column whose default is SQLite's new UUID is a `Sql.Uuid` with
# `default_uuid`.
expect {
	uuid = "lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6)))"
	live : Dialect.LiveTable
	live = {
		schema: "",
		current: Bool.True,
		name: "tickets",
		strict: Bool.True,
		columns: [{ name: "id", ty: "INTEGER AUTOINCREMENT", not_null: Bool.False, identity: Bool.False, default: "" }, { name: "secret", ty: "TEXT", not_null: Bool.True, identity: Bool.False, default: uuid }],
		keys: [Dialect.plain_key(PrimaryKey, ["id"])],
		indexes: [],
		checks: [{ name: "tickets_id_check", text: "\"id\" BETWEEN -2147483648 AND 2147483647" }],
	}
	t = table_of(live, [])
	out = Import.module_text(SqliteImport.profile, "Schema", [], { tables: [t], enums: [], domains: [] })
	wanted = [
		"tickets.define().identity_never_reused(|r| r.id).default_uuid(|r| r.secret).insert_type(tickets_new).done(),",
		"Tickets := { id : Sql.GeneratedOf(Schema.Tickets, I32), secret : Sql.Uuid }",
	]
	t.columns.map(|c| (c.ty, c.identity, c.never_reused)) == [("INTEGER", Bool.True, Bool.True), ("TEXT", Bool.False, Bool.False)] and wanted.all(|line| out.text.contains(line))
}

# A 16-byte `BLOB` with the check `length(c) = 16` is a `U128` (`Sqlite.u128`), a
# `TEXT` with `length(c) <= n` is a `varchar`; a `BLOB` with another check is bytes.
expect {
	live : Dialect.LiveTable
	live = {
		schema: "",
		current: Bool.True,
		name: "wide",
		strict: Bool.True,
		columns: [
			{ name: "id", ty: "INTEGER", not_null: Bool.False, identity: Bool.False, default: "" },
			{ name: "n", ty: "BLOB", not_null: Bool.True, identity: Bool.False, default: "" },
			{ name: "m", ty: "BLOB", not_null: Bool.True, identity: Bool.False, default: "" },
			{ name: "tag", ty: "TEXT", not_null: Bool.True, identity: Bool.False, default: "" },
		],
		keys: [Dialect.plain_key(PrimaryKey, ["id"])],
		indexes: [],
		checks: [{ name: "wide_n_check", text: "length(\"n\") = 16" }, { name: "wide_m_check", text: "length(\"m\") = 8" }, { name: "wide_tag_check", text: "length(\"tag\") <= 12" }],
	}
	out = Import.module_text(SqliteImport.profile, "Schema", [], { tables: [table_of(live, [])], enums: [], domains: [] })
	wanted = [
		"config = Sqlite.config([Sqlite.u128])",
		"wide.define().identity(|r| r.id).varchar(|r| r.tag, 12).done(),",
		"Wide := { id : Sql.Key(Schema.Wide), n : U128, m : List(U8), tag : Str }",
	]
	wanted.all(|line| out.text.contains(line)) and out.unwritten.len() == 1
}
