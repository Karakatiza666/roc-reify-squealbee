import sql.Dialect
import Import

## The PostgreSQL reader of `MigrateCli import`: the catalog
## requests of a PostgreSQL database, the catalog read from their rows, and
## the profile of the writer (`Import.module_text`): PostgreSQL's type map
## (`format_type`'s texts), enums and domains made by `CREATE` statements.
## Pure, so its expects run without a database.
PgImport :: [].{

	## The writer's profile of PostgreSQL.
	profile : Import.Profile
	profile = {
		title: "PostgreSQL",
		dialect_module: "Postgres",
		schemas: Bool.True,
		scalar,
		natives: Created,
		native_kinds: "enum and domain types",
		rename_key: " (ALTER TABLE .. RENAME CONSTRAINT)",
		rename_index: " (ALTER INDEX .. RENAME TO)",
		package_checks: Bool.False,
		one_integer: Bool.False,
		u128_plugin: |ty| if (ty == "uint16") "Postgres.uint128" else "Postgres.u128",
		rerun: DoBlock,
	}

	## The catalog requests for the session's schema (`current_schema()`)
	## and the schemas `extra`; a schema name is letters, digits and `_`.
	requests : List(Str) -> Try(List(Str), Str)
	requests = |extra| {
		Import.schemas_ok(extra)?
		list = Str.join_with(["current_schema()::text"].concat(extra.map(|s| "'${s}'")), ", ")
		mine = "n.nspname = ANY (ARRAY[${list}])"
		cols = |of, at| "array_to_string(ARRAY(SELECT a.attname::text FROM unnest(${of}) WITH ORDINALITY AS k(n, i) JOIN pg_attribute a ON a.attrelid = ${at} AND a.attnum = k.n ORDER BY k.i), ',')"
		Ok([
			"SELECT n.nspname::text AS \"schema\", c.relname::text AS \"table\", n.nspname = current_schema() AS \"current\" FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind = 'r' AND NOT c.relispartition AND ${mine} AND c.relname <> '_reify_sql_migration' ORDER BY 3 DESC, 1, 2",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", a.attname::text AS \"column\", format_type(a.atttypid, a.atttypmod) AS \"type\", COALESCE(et.typtype, ty.typtype)::text AS \"kind\", format_type(COALESCE(et.oid, ty.oid), NULL) AS \"base\", a.attnotnull AS \"not_null\", a.attidentity IN ('a', 'd') AS \"identity\", COALESCE(pg_get_expr(d.adbin, d.adrelid), '') AS \"default\" FROM pg_attribute a JOIN pg_class t ON t.oid = a.attrelid JOIN pg_namespace n ON n.oid = t.relnamespace JOIN pg_type ty ON ty.oid = a.atttypid LEFT JOIN pg_type et ON et.oid = ty.typelem AND ty.typcategory = 'A' LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum WHERE t.relkind = 'r' AND ${mine} AND a.attnum > 0 AND NOT a.attisdropped ORDER BY 1, 2, a.attnum",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", c.conname::text AS \"name\", c.contype::text AS \"kind\", ${cols("c.conkey", "c.conrelid")} AS \"columns\", COALESCE(fn.nspname::text, '') AS \"ref_schema\", COALESCE(f.relname::text, '') AS \"ref_table\", ${cols("c.confkey", "c.confrelid")} AS \"ref_columns\", c.confdeltype::text AS \"on_delete\", c.confupdtype::text AS \"on_update\", CASE WHEN c.condeferred THEN 'DEFERRABLE INITIALLY DEFERRED' WHEN c.condeferrable THEN 'DEFERRABLE' ELSE '' END AS \"deferrable\", pg_get_constraintdef(c.oid) AS \"text\" FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid JOIN pg_namespace n ON n.oid = t.relnamespace LEFT JOIN pg_class f ON f.oid = c.confrelid LEFT JOIN pg_namespace fn ON fn.oid = f.relnamespace WHERE ${mine} AND c.contype IN ('p', 'u', 'f', 'c') ORDER BY 1, 2, 3",
			"SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", i.relname::text AS \"name\", x.indisunique AS \"unique\", (x.indexprs IS NULL AND x.indpred IS NULL AND m.amname = 'btree' AND x.indnkeyatts = x.indnatts) AS \"plain\", ${cols("x.indkey::int2[]", "x.indrelid")} AS \"columns\", pg_get_indexdef(x.indexrelid) AS \"text\" FROM pg_index x JOIN pg_class i ON i.oid = x.indexrelid JOIN pg_am m ON m.oid = i.relam JOIN pg_class t ON t.oid = x.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE ${mine} AND t.relkind = 'r' AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = x.indexrelid AND c.contype IN ('p', 'u', 'x')) ORDER BY 1, 2, 3",
			"SELECT n.nspname::text AS \"schema\", t.typname::text AS \"name\", n.nspname = current_schema() AS \"current\", format_type(t.oid, NULL) AS \"shown\", e.enumlabel::text AS \"label\" FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace JOIN pg_enum e ON e.enumtypid = t.oid WHERE ${mine} ORDER BY 1, 2, e.enumsortorder",
			"SELECT n.nspname::text AS \"schema\", t.typname::text AS \"name\", n.nspname = current_schema() AS \"current\", format_type(t.oid, NULL) AS \"shown\", format_type(t.typbasetype, t.typtypmod) AS \"base\", bt.typtype::text AS \"base_kind\", t.typnotnull AS \"not_null\", COALESCE(t.typdefault, '') AS \"default\", COALESCE(c.conname::text, '') AS \"check_name\", COALESCE(pg_get_constraintdef(c.oid), '') AS \"check\" FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace JOIN pg_type bt ON bt.oid = t.typbasetype LEFT JOIN pg_constraint c ON c.contypid = t.oid AND c.contype = 'c' WHERE t.typtype = 'd' AND ${mine} ORDER BY 1, 2, 9",
		])
	}

	## The catalog, from the rows of the replies to `requests`, in order.
	read : List(List(Dialect.Row)) -> Import.Catalog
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
				columns: mine(rows(1), tr).map(|r| { name: text(r, "column"), ty: text(r, "type"), kind: text(r, "kind"), base: text(r, "base"), not_null: flag(r, "not_null"), identity: flag(r, "identity"), never_reused: Bool.False, default: text(r, "default") }),
				keys: mine(rows(2), tr).map(|r| { name: text(r, "name"), kind: text(r, "kind"), columns: split(text(r, "columns")), ref_schema: text(r, "ref_schema"), ref_table: text(r, "ref_table"), ref_columns: split(text(r, "ref_columns")), on_delete: text(r, "on_delete"), on_update: text(r, "on_update"), deferrable: text(r, "deferrable"), text: text(r, "text") }),
				indexes: mine(rows(3), tr).map(|r| { name: text(r, "name"), unique: flag(r, "unique"), plain: flag(r, "plain") and !plain_words(text(r, "text")), columns: split(text(r, "columns")), text: text(r, "text") }),
				notes: [],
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
}

## The Roc type of a built-in type, as `format_type` writes it.
scalar : Str -> Import.Mapped
scalar = |ty| {
	ok = |r| { roc: r, numeric: "", varchar: "", note: "" }
	as_str = |why| { roc: "Str", numeric: "", varchar: "", note: why }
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
		"uint16" => ok("U128")
		_ =>
			if ty.starts_with("numeric(") {
				match ty.drop_prefix("numeric(").drop_suffix(")").split_on(",") {
					[p, s] => { roc: "Sql.Numeric", numeric: "${p}, ${s}", varchar: "", note: "" }
					_ => as_str("${ty} has no Roc type in the package; written `Str`")
				}
			} else if Import.length_of(ty, ["character varying"]) != "" {
				{ roc: "Str", numeric: "", varchar: Import.length_of(ty, ["character varying"]), note: "" }
			} else if ty.starts_with("character varying") or ty.starts_with("character") {
				as_str("${ty} is written `Str`, whose column is TEXT")
			} else if ty == "jsonb" or ty == "json" {
				as_str("${ty} is written `Str`, whose column is TEXT; `Sql.JsonOf(a)` reads a JSON value of a Roc type")
			} else {
				as_str("${ty} has no Roc type in the package; written `Str`")
			}
	}
}

## Words of an index definition that `index` cannot write: an order, a
## collation, an operator class, `INCLUDE`.
plain_words : Str -> Bool
plain_words = |text| [" DESC", " NULLS ", " COLLATE ", "_ops", " INCLUDE "].any(|w| text.contains(w))

expect scalar("numeric(30,2)") == { roc: "Sql.Numeric", numeric: "30, 2", varchar: "", note: "" }
expect scalar("character varying(40)") == { roc: "Str", numeric: "", varchar: "40", note: "" }
expect scalar("character varying").note == "character varying is written `Str`, whose column is TEXT"
expect scalar("character(8)").note == "character(8) is written `Str`, whose column is TEXT"
expect scalar("uint16").roc == "U128"
expect PgImport.requests(["app"]).map_ok(|r| r.len()) == Ok(6)
expect PgImport.requests(["App"]).is_err()

## A column and a table of the catalog for the expects below.
test_column : Str, Str, Bool, Str -> Import.Column
test_column = |name, ty, identity, default| { name, ty, kind: "b", base: "", not_null: Bool.True, identity, never_reused: Bool.False, default }

test_table : Str, List(Import.Column) -> Import.Table
test_table = |name, columns| { schema: "public", name, current: Bool.True, columns, keys: [{ name: "", kind: "p", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], on_delete: "a", on_update: "a", deferrable: "", text: "" }], indexes: [], notes: [] }

# Keys and values that the database makes (27 R539):
# - an `integer` identity is a `Sql.GeneratedOf(Row, I32)`,
# - a UUID key whose default is a new UUID is a `Sql.GeneratedOf(Row, Sql.Uuid)` with `identity`,
# - another column with that default is `default_uuid`, and the insert type leaves it out.
expect {
	cat = {
		tables: [
			test_table("badges", [test_column("id", "integer", Bool.True, ""), test_column("name", "text", Bool.False, "")]),
			test_table("devices", [test_column("id", "uuid", Bool.False, "gen_random_uuid()"), test_column("secret", "uuid", Bool.False, "gen_random_uuid()")]),
		],
		enums: [],
		domains: [],
	}
	out = Import.module_text(PgImport.profile, "Schema", [], cat)
	wanted = [
		"badges.define().identity(|r| r.id).done(),",
		"devices.define().identity(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),",
		"Badges := { id : Sql.GeneratedOf(Schema.Badges, I32), name : Str }",
		"Devices := { id : Sql.GeneratedOf(Schema.Devices, Sql.Uuid), secret : Sql.Uuid }",
		"NewDevices : { secret ?: Sql.Uuid }",
	]
	wanted.all(|line| out.text.contains(line)) and out.unwritten.is_empty()
}

# With plain keys, a UUID key cannot be `identity`: it is the primary key
# with `default_uuid`, and the insert type may leave it out.
expect {
	cat = { tables: [test_table("devices", [test_column("id", "uuid", Bool.False, "gen_random_uuid()"), test_column("label", "text", Bool.False, "")])], enums: [], domains: [] }
	out = Import.module_text_with(PgImport.profile, "Schema", [], cat, { typed_keys: Bool.False })
	out.text.contains("devices.define().primary_key(|r| r.id).default_uuid(|r| r.id).insert_type(devices_new).done(),") and out.text.contains("NewDevices : { id ?: Sql.Uuid, label : Str }")
}

# The domain of `Postgres.u128` is a `U128` with the plugin in the config and no
# domain of its own; `uint16` is `Postgres.uint128`; `varchar(n)` is `varchar`;
# the statements of an enum and a domain are safe to run twice.
expect {
	check = "CHECK (((VALUE >= (0)::numeric) AND (VALUE <= '340282366920938463463374607431768211455'::numeric)))"
	cat = {
		tables: [
			test_table("wallets", [test_column("id", "bigint", Bool.True, ""), { ..test_column("balance", "u128", Bool.False, ""), kind: "d", base: "u128" }, test_column("tag", "character varying(12)", Bool.False, "")]),
			test_table("big", [test_column("id", "bigint", Bool.True, ""), test_column("n", "uint16", Bool.False, "")]),
		],
		enums: [{ schema: "public", name: "mood", current: Bool.True, shown: "mood", labels: ["Calm"] }],
		domains: [{ schema: "public", name: "u128", current: Bool.True, shown: "u128", base: "numeric(39,0)", base_kind: "b", not_null: Bool.False, default: "", checks: [{ name: "u128_check", text: check }] }],
	}
	out = Import.module_text(PgImport.profile, "Schema", [], cat)
	wanted = [
		"Db : Sql.Db(SchemaDialect, Postgres.Caps({ native_types : {}, u128 : {}, uint128 : {} }))",
		"Postgres.u128, Postgres.uint128])",
		"wallets.define().identity(|r| r.id).varchar(|r| r.tag, 12).done(),",
		"balance : U128",
		"n : U128",
		"\"DO \\$\\$ BEGIN CREATE TYPE mood AS ENUM ('Calm'); EXCEPTION WHEN duplicate_object THEN NULL; END \\$\\$\"",
	]
	wanted.all(|line| out.text.contains(line)) and !out.text.contains("CREATE DOMAIN") and out.unwritten.is_empty()
}
