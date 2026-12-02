## The PostgreSQL dialect (15 and newer). Built only from the public `Sql` and
## `Dialect` surface, as a third-party dialect would be.
import Sql
import Dialect
import Ast
import Clock

Postgres :: {}.{

	## The capabilities of PostgreSQL. `extra` adds a plugin's: `Postgres.Caps({ pgvector : {} })`.
	Caps(extra) : { postgres : {}, returning : {}, row_locks : {}, distinct_on : {}, right_join : {}, on_conflict : {}, savepoints : {}, schemas : {}, ..extra }

	## The database type of an application with no plugins: `Pg : Postgres.Db({})`.
	Db(extra) : Sql.Db(Postgres.Plain, Postgres.Caps(extra))

	spec : Dialect.Spec
	spec = {
		name: "postgres",
		quote_ident: Postgres.quote_ident,
		placeholder: |k| "$${(k + 1).to_str()}",
		typed_placeholder: Bool.True,
		literal: Postgres.literal,
		null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" },
		compiler: Postgres.compiler,
		adapter: {
			begin_atomic: "BEGIN",
			begin: |m| Ok(Postgres.begin(m)),
			list_param: ArrayLiteral,
			default_in_values: Bool.True,
			max_params: 65535,
		},
		migrations: {
			transactional_ddl: Bool.True,
			alter: InPlace,
			rebuild_outside: { before: [], after: [] },
			drop_dependents: Bool.False,
			identity: Inline,
			lock: Postgres.migration_lock,
			catalog: Postgres.catalog,
		},
		capabilities: ["postgres", "returning", "row_locks", "distinct_on", "right_join", "on_conflict", "savepoints", "schemas"],
		types: [{ type: Code.type_id(timestamptz_proxy), name: "Postgres.Timestamptz", sql_type: TimestampTz }],
		functions: [
			{ prim: Code.prim(Postgres.Timestamptz.is_eq), name: "Postgres.Timestamptz.is_eq", lower: same_instant },
			{ prim: Code.prim(Postgres.Timestamptz.is_lt), name: "Postgres.Timestamptz.is_lt", lower: ordered(Lt, Bool.False) },
			{ prim: Code.prim(Postgres.Timestamptz.is_lte), name: "Postgres.Timestamptz.is_lte", lower: ordered(Le, Bool.False) },
			{ prim: Code.prim(Postgres.Timestamptz.is_gt), name: "Postgres.Timestamptz.is_gt", lower: ordered(Lt, Bool.True) },
			{ prim: Code.prim(Postgres.Timestamptz.is_gte), name: "Postgres.Timestamptz.is_gte", lower: ordered(Le, Bool.True) },
			{ prim: Code.prim(Postgres.ilike), name: "Postgres.ilike", lower: |l| Ok(Call({ name: "ilike", args: l.args, distinct: Bool.False })) },
			{ prim: Code.prim(Postgres.now_tz), name: "Postgres.now_tz", lower: |_| Ok(Call({ name: "now", args: [], distinct: Bool.False })) },
		],
		# Timestamps are read and written in UTC (05 §8.1). The package's
		# PostgreSQL drivers send TimeZone=UTC at login and name this statement
		# in `Connection.preset`, so it runs only for other drivers (03 R376).
		on_connect: ["SET TimeZone = 'UTC'"],
		classify: Dialect.postgres_classify,
	}

	## `text ILIKE pattern`: a match that ignores case by the database's
	## locale (Unicode letters too, unlike `with_ascii_lowercased`), in a
	## lambda of `filter_with` or `select_with`. `%` and `_` in `pattern` are
	## wildcards, and a backslash escapes them: a user's search text goes
	## through `Postgres.like_escaped` first, in the caller of the statement
	## function (a value computed inside it becomes part of the lambda).
	##
	## named = |pattern| Sql.from(users).filter_with(|s, u| Postgres.ilike(s, u.name, pattern)).ready()
	## named("%${Postgres.like_escaped(q)}%")
	ilike : Sql.Scope(Sql.Db(d, { postgres : {}, ..c })), Str, Str -> Bool

	## The text with each backslash, `%` and `_` escaped, so that `ilike`
	## matches it literally.
	like_escaped : Str -> Str
	like_escaped = |text| text.replace_each("\\", "\\\\").replace_each("%", "\\%").replace_each("_", "\\_")

	## The database clock as a `Postgres.Timestamptz` (`now()`, the time the
	## transaction started), in a lambda that gets a `Sql.Scope`, on
	## PostgreSQL and DuckDB. The session is in UTC, so its offset is 0.
	## `Sql.now` gives a `Sql.Timestamp`.
	now_tz : Sql.Scope(Sql.Db(d, c)) -> Postgres.Timestamptz

	## The `BEGIN` of `conn.transaction!` (05 §6.3): the isolation level and
	## `READ ONLY` go on `BEGIN` itself (`SET TRANSACTION` must come first, so
	## it is never sent). `sqlite_mode` does not apply.
	##
	## `{ isolation: Serializable, read_only: Bool.True, .. }` gives
	## `BEGIN ISOLATION LEVEL SERIALIZABLE, READ ONLY`.
	begin : Dialect.TxMode -> Dialect.TxStart
	begin = |m| {
		level = match m.isolation {
			Default => []
			ReadCommitted => ["ISOLATION LEVEL READ COMMITTED"]
			RepeatableRead => ["ISOLATION LEVEL REPEATABLE READ"]
			Serializable => ["ISOLATION LEVEL SERIALIZABLE"]
		}
		modes = if (m.read_only) level.append("READ ONLY") else level
		text = if (modes.is_empty()) "BEGIN" else "BEGIN ${Str.join_with(modes, ", ")}"
		{ begin: text, enter: [], leave: [] }
	}

	## The migration runners' lock (05 §9.4, 03 R82): the session advisory
	## lock `pg_try_advisory_lock(k)`, polled before each transaction of the
	## runner, and `pg_advisory_xact_lock(k)` at the start of each section's
	## transaction, on the same key.
	migration_lock : Dialect.MigrationLock
	migration_lock = {
		poll: Ok(
			Dialect.LockPoll.from({
				take: { sql: "SELECT pg_try_advisory_lock(${lock_key}) AS \"locked\"", params: [], columns: ["locked"], returns_rows: Bool.True },
				granted: |reply| reply.rows.any(|r| Dialect.cell_bool(r, "locked")),
				give: "SELECT pg_advisory_unlock(${lock_key})",
			}),
		),
		in_tx: ["SELECT pg_advisory_xact_lock(${lock_key})"],
	}

	## The catalog that `verify!` reads (05 §9.6): `pg_class`, `pg_attribute`,
	## `pg_attrdef`, `pg_constraint` and `pg_index` of every schema but PostgreSQL's own (03 R304).
	## Column types are `format_type`'s text, so a snapshot's type is
	## compared in that form; defaults and checks are `pg_get_expr`'s text.
	catalog : Dialect.Catalog
	catalog = Dialect.Catalog.from({ requests: catalog_requests, read: |replies| Ok(live_tables(replies)), column_type: pg_type, reports: { identity: Bool.True, strict: Bool.False } })

	## A point in time with an offset: `TIMESTAMPTZ` (05 §8.3, 03 R24). SQLite
	## has no such type. PostgreSQL stores the instant only, and the session is
	## in UTC (`SET TimeZone = 'UTC'`), so a value read back has offset 0. Two
	## values are equal, and ordered, by their instant, as in PostgreSQL.
	Timestamptz :: { micros : I64, offset_minutes : I16 }.{

		## `==` of the instants, also in a lambda.
		is_eq : Postgres.Timestamptz, Postgres.Timestamptz -> Bool
		is_eq = |Timestamptz.(a), Timestamptz.(b)| a.micros == b.micros

		## The instant that many microseconds after 1970-01-01T00:00:00Z, in UTC.
		from_micros : I64 -> Postgres.Timestamptz
		from_micros = |m| Timestamptz.({ micros: m, offset_minutes: 0 })

		## The instant of a `Sql.Timestamp` (which is in UTC), in UTC.
		from_timestamp : Sql.Timestamp -> Postgres.Timestamptz
		from_timestamp = |t| Timestamptz.({ micros: t.micros(), offset_minutes: 0 })

		## From a date and a time joined by `T` or a space, then `Z` or an
		## offset (`+HH`, `+HH:MM`, `+HHMM`), as PostgreSQL writes it. A text
		## with no offset is refused: it names no instant.
		from_str : Str -> Try(Postgres.Timestamptz, [InvalidDate])
		from_str = |text| Clock.parse_timestamptz(text).map_ok(|p| Timestamptz.({ micros: p.micros, offset_minutes: p.offset.to_i16_wrap() }))

		## The same instant shown at another offset (minutes east of UTC), or
		## `Err(InvalidOffset)` beyond 15:59.
		at_offset : Postgres.Timestamptz, I64 -> Try(Postgres.Timestamptz, [InvalidOffset])
		at_offset = |Timestamptz.(t), minutes| if (minutes < -959 or minutes > 959) Err(InvalidOffset) else Ok(Timestamptz.({ micros: t.micros, offset_minutes: minutes.to_i16_wrap() }))

		## Microseconds since 1970-01-01T00:00:00Z of the instant.
		micros : Postgres.Timestamptz -> I64
		micros = |Timestamptz.(t)| t.micros

		## The offset in minutes east of UTC.
		offset_minutes : Postgres.Timestamptz -> I64
		offset_minutes = |Timestamptz.(t)| t.offset_minutes.to_i64()

		## The instant as a `Sql.Timestamp` (in UTC).
		to_timestamp : Postgres.Timestamptz -> Sql.Timestamp
		to_timestamp = |Timestamptz.(t)| Sql.Timestamp.from_micros(t.micros)

		## `YYYY-MM-DDTHH:MM:SS.ffffff+HH:MM`, the local time at the offset.
		to_str : Postgres.Timestamptz -> Str
		to_str = |Timestamptz.(t)| Clock.timestamptz_text(t.micros, t.offset_minutes.to_i64())

		to_inspect : Postgres.Timestamptz -> Str
		to_inspect = |t| t.to_str()

		is_lt : Postgres.Timestamptz, Postgres.Timestamptz -> Bool
		is_lt = |Timestamptz.(a), Timestamptz.(b)| a.micros < b.micros

		is_lte : Postgres.Timestamptz, Postgres.Timestamptz -> Bool
		is_lte = |Timestamptz.(a), Timestamptz.(b)| a.micros <= b.micros

		is_gt : Postgres.Timestamptz, Postgres.Timestamptz -> Bool
		is_gt = |Timestamptz.(a), Timestamptz.(b)| a.micros > b.micros

		is_gte : Postgres.Timestamptz, Postgres.Timestamptz -> Bool
		is_gte = |Timestamptz.(a), Timestamptz.(b)| a.micros >= b.micros

		## A captured value binds as its text with its offset, `$1::TIMESTAMPTZ`.
		encoder_for : Sql.BindFormat -> (Postgres.Timestamptz, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Postgres.Timestamptz, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				match Postgres.Timestamptz.from_str(parsed.value) {
					Ok(v) => Ok({ value: v, rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## The standard renderer, with a list parameter as `= ANY($1::T[])`.
	compiler : Dialect.Compiler
	compiler = {
		..Dialect.standard,
		expr: |r, e| match e {
			InSlot(i) => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("("), r.expr(i.value)?, Dialect.Pieces.text(" = ANY("), r.expr(Slot({ at: i.at, ty: ArrayOf(i.item) }))?, Dialect.Pieces.text("))")]))
			# A `TIMESTAMP` in UTC, whatever the session's time zone (05 §8.1):
			# `CURRENT_TIMESTAMP` alone is a `TIMESTAMPTZ`.
			Keyword(CurrentTimestamp) => Ok(Dialect.Pieces.text("(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')"))
			# `Postgres.ilike`.
			Call({ name: "ilike", args: [x, p], distinct: Bool.False }) => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("("), r.expr(x)?, Dialect.Pieces.text(" ILIKE "), r.expr(p)?, Dialect.Pieces.text(")")]))
			_ => (Dialect.standard.expr)(r, e)
		},
	}

	## A quoted identifier. PostgreSQL truncates a name longer than 63 bytes, so two
	## long aliases could collide: refused (05 §5.5).
	quote_ident : Str -> Try(Str, Dialect.RenderError)
	quote_ident = |name| {
		n = name.count_utf8_bytes()
		if n > 63 {
			Err(Invalid("the identifier ${name} is ${n.to_str()} bytes; PostgreSQL truncates names longer than 63 bytes"))
		} else {
			Dialect.sql_ident(name)
		}
	}

	## A literal: booleans as `TRUE` and `FALSE`, bytes as a `BYTEA` hex string.
	literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
	literal = |l| {
		text = match l {
			Null => "NULL"
			Bool(b) => if (b) "TRUE" else "FALSE"
			Int(n) => Dialect.int_text(n)?
			Dec(d) => d.to_str()
			Float(f) => Dialect.float_text(f)?
			Text(s) => Dialect.sql_string(s)?
			Bytes(b) => "'\\x${Dialect.hex(b)}'::BYTEA"
		}
		Ok(Dialect.Pieces.text(text))
	}

	## The config of PostgreSQL with these plugins. Call it in a top-level
	## constant, so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Postgres.spec, plugins)

	## As `config`, with the table shapes that plugin transforms see (`Sql.shape`).
	config_with : List(Dialect.Plugin), List(Dialect.TableShape) -> Sql.Config
	config_with = |plugins, tables| Sql.config_with(Postgres.spec, plugins, tables)

	## A column type that the database defines (`CREATE TYPE mood AS ENUM ..`,
	## `CREATE DOMAIN ..`), for the plugin of `native_types` (03 R305): a
	## column of the Roc type `t` is written `name` in DDL, with no `CHECK` of
	## the package, and a captured value binds as `$n::name`. `t` is an opaque
	## type of your own over a tag union without payloads whose tag names are
	## the enum's labels exactly (`Mood :: [Calm, Happy]`), over a `Str` for
	## labels that are not tag names (`in_progress`), or over the base type of
	## a domain (`PositiveInt :: I32`). Its `encoder_for` and `parser_for` are
	## its own: bound as text (`Sql.bind_text`), read with `parse_str` (an
	## enum) or the base's parser (`parse_i32`); derived ones have no
	## parameter form. `name` is the type's name as SQL writes it:
	## `mood`, or `app.state` for a type of another schema.
	##
	## `equal` is `Code.prim(T.is_eq)` of the type's own `is_eq`, written by
	## hand (`is_eq = |Mood.(a), Mood.(b)| a == b`): a function of an opaque
	## type reaches the translator by name, so `==` on the type in a lambda
	## is SQL's `=`. A derived `is_eq : _` has no name for `Code.prim`.
	##
	## ```roc
	## mood : Code.Proxy(Mood)
	## mood = Code.proxy()
	##
	## Postgres.native_type(mood, "mood", Code.prim(Mood.is_eq))
	## ```
	native_type : Code.Proxy(t), Str, Code.PrimId -> Postgres.NativeType
	native_type = |_, name, equal| {
		proxy : Code.Proxy(t)
		proxy = Code.proxy()
		column = native_column(Code.ty_of(proxy), Code.type_id(proxy), name)
		{ column, equal: { prim: equal, name: "${column.name}.is_eq", lower: same_instant } }
	}

	## A native column type (`native_type`): the column type, and the type's
	## `==` as SQL's `=` (Roc's meaning for absent values, 03 U7).
	NativeType : { column : Dialect.ColumnType, equal : Dialect.Function }

	## The plugin of the database's own column types (`native_type`) and the
	## statements that make them (`CREATE TYPE`, `CREATE DOMAIN`), which
	## `Sql.setup` runs in order; a migration file holds them by hand (03
	## R62). Its capability is `native_types`:
	## `Sql.Db(AppDialect, Postgres.Caps({ native_types : {} }))`. PostgreSQL
	## only: on another dialect it is a plugin conflict.
	native_types : List(Postgres.NativeType), List(Str) -> Dialect.Plugin
	native_types = |types, setup| {
		..Dialect.plugin("native_types", "native_types"),
		types: types.map(|x| x.column),
		functions: types.map(|x| x.equal),
		nodes: [native_setup_node],
		ddl: setup.map(|text| Ext({ plugin: "native_types", name: "setup", args: [], attrs: [{ key: "sql", value: text }] })),
	}

	## PostgreSQL with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Postgres.plain_config
	}

	plain_config : Sql.Config
	plain_config = Postgres.config([])
}

lock_key : Str
lock_key = "7239431266073416525"

## The column type of `native_type`: the type's identity and name (its
## `Named` form where it is described from inside its own module), written
## `name`.
native_column : Code.Ty, Code.TypeId, Str -> Dialect.ColumnType
native_column = |ty, id, name| {
	if !native_name_ok(name) {
		crash "Postgres.native_type: `${name}` is not a type name: letters, digits and `_`, with one `.` after a schema"
	}
	match ty {
		Opaque(n, _, _) | Named(n, _, _) => { type: id, name: n, sql_type: Named(name) }
		_ => crash "Postgres.native_type: the type ${ty.name()} has no name of its own; a native type is an opaque (`::`) type"
	}
}

## A setup statement of `native_types`, written as it is.
native_setup_node : Dialect.Node
native_setup_node = {
	name: "setup",
	dialects: ["postgres"],
	render: |_, node, _| match node.attrs {
		[{ key: "sql", value }] => Ok(Dialect.Pieces.text(value))
		_ => Err(Invalid("a setup statement of native_types has one `sql` text"))
	},
}

## A type name of `native_type`: `name` or `schema.name`, each part letters,
## digits and `_`, not starting with a digit.
native_name_ok : Str -> Bool
native_name_ok = |name| {
	part_ok = |p| match p.to_utf8() {
		[first, ..] if !(first >= '0' and first <= '9') => p.to_utf8().all(|b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_')
		_ => Bool.False
	}
	match name.split_on(".") {
		[one] => part_ok(one)
		[schema, one] => part_ok(schema) and part_ok(one)
		_ => Bool.False
	}
}

expect native_name_ok("mood") and native_name_ok("app.task_state") and native_name_ok("_x1")
expect !native_name_ok("") and !native_name_ok("1x") and !native_name_ok("a.b.c") and !native_name_ok("mood; DROP") and !native_name_ok("a.")

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |sql, columns| { sql, params: [], columns, returns_rows: Bool.True }

catalog_requests : List(Dialect.Request)
catalog_requests = [
	rows_request("SELECT n.nspname::text AS \"schema\", c.relname::text AS \"table\", n.nspname = current_schema() AS \"current\", FALSE AS \"strict\" FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind = 'r' AND ${user_schemas} ORDER BY 1, 2", ["schema", "table", "current", "strict"]),
	rows_request("SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", a.attname::text AS \"column\", format_type(a.atttypid, a.atttypmod) AS \"type\", a.attnotnull AS \"not_null\", a.attidentity IN ('a', 'd') AS \"identity\", COALESCE(pg_get_expr(d.adbin, d.adrelid), '') AS \"default\" FROM pg_attribute a JOIN pg_class t ON t.oid = a.attrelid JOIN pg_namespace n ON n.oid = t.relnamespace LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum WHERE t.relkind = 'r' AND ${user_schemas} AND a.attnum > 0 AND NOT a.attisdropped ORDER BY n.nspname, t.relname, a.attnum", ["schema", "table", "column", "type", "not_null", "identity", "default"]),
	rows_request("SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", c.contype::text AS \"kind\", array_to_string(ARRAY(SELECT a.attname::text FROM unnest(c.conkey) WITH ORDINALITY AS k(n, i) JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.n ORDER BY k.i), ',') AS \"columns\", COALESCE(fn.nspname::text, '') AS \"ref_schema\", COALESCE(f.relname::text, '') AS \"ref_table\", array_to_string(ARRAY(SELECT a.attname::text FROM unnest(c.confkey) WITH ORDINALITY AS k(n, i) JOIN pg_attribute a ON a.attrelid = c.confrelid AND a.attnum = k.n ORDER BY k.i), ',') AS \"ref_columns\", c.confdeltype::text AS \"on_delete\" FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid JOIN pg_namespace n ON n.oid = t.relnamespace LEFT JOIN pg_class f ON f.oid = c.confrelid LEFT JOIN pg_namespace fn ON fn.oid = f.relnamespace WHERE ${user_schemas} AND c.contype IN ('p', 'u', 'f') ORDER BY 1, 2, c.conname", ["schema", "table", "kind", "columns", "ref_schema", "ref_table", "ref_columns", "on_delete"]),
	rows_request("SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", i.relname::text AS \"name\" FROM pg_index x JOIN pg_class i ON i.oid = x.indexrelid JOIN pg_class t ON t.oid = x.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE ${user_schemas} AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = x.indexrelid AND c.contype IN ('p', 'u')) ORDER BY 1, 2, 3", ["schema", "table", "name"]),
	rows_request("SELECT n.nspname::text AS \"schema\", t.relname::text AS \"table\", c.conname::text AS \"name\", pg_get_expr(c.conbin, c.conrelid) AS \"check\" FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE ${user_schemas} AND c.contype = 'c' ORDER BY 1, 2, 3", ["schema", "table", "name", "check"]),
]

## The schemas `verify!` reads: every one but PostgreSQL's own (03 R304).
## `Migrate.drift` compares the session's and those the definitions name.
user_schemas : Str
user_schemas = "left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'"

## The live tables of the replies of `catalog_requests`.
live_tables : List(Dialect.Reply) -> List(Dialect.LiveTable)
live_tables = |replies| {
	rows = |k| replies.get(k).map_ok(|r| r.rows) ?? []
	columns = rows(1)
	keys = rows(2)
	indexes = rows(3)
	checks = rows(4)
	split = |s| if (s == "") [] else s.split_on(",")
	rows(0).map(
		|tr| {
			schema = Dialect.cell_text(tr, "schema")
			name = Dialect.cell_text(tr, "table")
			mine = |list| list.keep_if(|r| Dialect.cell_text(r, "table") == name and Dialect.cell_text(r, "schema") == schema)
			{
				schema,
				current: Dialect.cell_bool(tr, "current"),
				name,
				strict: Bool.False,
				columns: mine(columns).map(|r| { name: Dialect.cell_text(r, "column"), ty: Dialect.cell_text(r, "type"), not_null: Dialect.cell_bool(r, "not_null"), identity: Dialect.cell_bool(r, "identity"), default: Dialect.cell_text(r, "default") }),
				checks: mine(checks).map(|r| { name: Dialect.cell_text(r, "name"), text: Dialect.cell_text(r, "check") }),
				keys: mine(keys).map(
					|r| {
						kind = match Dialect.cell_text(r, "kind") {
							"p" => PrimaryKey
							"u" => Unique
							_ => ForeignKey
						}
						on_delete = match kind {
							ForeignKey =>
								match Dialect.cell_text(r, "on_delete") {
									"r" => "RESTRICT"
									"c" => "CASCADE"
									"n" => "SET NULL"
									"d" => "SET DEFAULT"
									_ => "NO ACTION"
								}
							_ => ""
						}
						{ kind, columns: split(Dialect.cell_text(r, "columns")), ref_schema: Dialect.cell_text(r, "ref_schema"), ref_table: Dialect.cell_text(r, "ref_table"), ref_columns: split(Dialect.cell_text(r, "ref_columns")), on_delete }
					},
				),
				indexes: mine(indexes).map(|r| Dialect.cell_text(r, "name")),
			}
		},
	)
}

## A snapshot type as PostgreSQL's `format_type` writes it.
pg_type : Str -> Str
pg_type = |ty|
	if ty.ends_with("[]") {
		"${pg_type(ty.drop_suffix("[]"))}[]"
	} else {
		match ty {
			"TIMESTAMP" => "timestamp without time zone"
			"TIMESTAMPTZ" => "timestamp with time zone"
			"TIME" => "time without time zone"
			_ =>
				if ty.starts_with("NUMERIC(") {
					ty.with_ascii_lowercased().replace_each(", ", ",")
				} else if ty.starts_with("VARCHAR(") {
					ty.with_ascii_lowercased().replace_first("varchar", "character varying")
				} else {
					ty.with_ascii_lowercased()
				}
		}
	}

timestamptz_proxy : Code.Proxy(Postgres.Timestamptz)
timestamptz_proxy = Code.proxy()

## `==` of two instants: as `==` of the builtins (03 U7), by which sides may be absent.
same_instant : Dialect.Lowering -> Try(Ast.Expr, Str)
same_instant = |l| match (l.args, l.nullable) {
	([a, b], [Bool.True, Bool.True]) => Ok(Compare({ op: Same, left: a, right: b }))
	([a, b], [Bool.False, Bool.False]) => Ok(Compare({ op: Eq, left: a, right: b }))
	([a, b], _) => Ok(Compare({ op: MaybeEq, left: a, right: b }))
	_ => Err("`==` takes two values")
}

## `<` or `<=`, its operands swapped for `>` and `>=`; an absent operand is refused.
ordered : [Lt, Le], Bool -> (Dialect.Lowering -> Try(Ast.Expr, Str))
ordered = |op, swap| |l| match (l.args, l.nullable) {
	([a, b], [Bool.False, Bool.False]) => {
		(left, right) = if (swap) (b, a) else (a, b)
		Ok(
			match op {
				Lt => Compare({ op: Lt, left, right })
				Le => Compare({ op: Le, left, right })
			},
		)
	}
	([_, _], _) => Err("this operand may be absent here; unwrap it with `??` or a `match` first")
	_ => Err("a comparison takes two values")
}

Pg : Postgres.Db({})

users : Sql.Table(Pg, { id : I64 }, { id : I64 })
users = Sql.table("users")

## The finished text of one statement, or the error's message.
sql : Ast.Stmt -> Str
sql = |s| match prepared(s).to_sql() {
	Ok([step]) => step.sql
	Ok(steps) => Str.join_with(steps.map(|x| x.sql), "; ")
	Err(Unsupported(why)) => "ERROR: ${why}"
	Err(_) => "ERROR"
}

prepared : Ast.Stmt -> Sql.Prepared(Pg, {})
prepared = |s| Sql.from_ast(s, |_| Err(NotFound))

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

read : List({ alias : Str, value : Ast.Expr }), Ast.Expr -> Ast.Stmt
read = |outputs, filter| Select({ ..Ast.select, outputs, source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

expect (Postgres.spec.placeholder)(0) == "$1"
expect (Postgres.spec.placeholder)(9) == "$10"
expect Postgres.Plain.sql_config({}).spec().name == "postgres"
expect Sql.config_of(users).spec().name == "postgres"
expect Sql.config_of(users).capabilities() == ["postgres", "returning", "row_locks", "distinct_on", "right_join", "on_conflict", "savepoints", "schemas"]

# Placeholders: typed, numbered densely by first use; one input read twice is one placeholder.
expect sql(read([{ alias: "id", value: col("id") }], And([Compare({ op: Lt, left: Slot({ at: 1, ty: BigInt }), right: col("a") }), Compare({ op: Gt, left: Slot({ at: 0, ty: Text }), right: col("b") }), Compare({ op: Eq, left: col("c"), right: Slot({ at: 1, ty: BigInt }) })]))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (($1::BIGINT < \"t1\".\"a\") AND ($2::TEXT > \"t1\".\"b\") AND (\"t1\".\"c\" = $1::BIGINT))"
expect {
	plan = prepared(read([{ alias: "id", value: col("id") }], And([Compare({ op: Lt, left: Slot({ at: 1, ty: BigInt }), right: col("a") }), Compare({ op: Eq, left: Extra({ name: "tenant", ty: BigInt }), right: col("b") }), Compare({ op: Eq, left: col("c"), right: Slot({ at: 1, ty: BigInt }) })]))).to_sql()
	plan == Ok([{ sql: "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (($1::BIGINT < \"t1\".\"a\") AND ($2::BIGINT = \"t1\".\"b\") AND (\"t1\".\"c\" = $1::BIGINT))", plan: [{ from: Input(1), ty: BigInt }, { from: Extra("tenant"), ty: BigInt }], columns: ["id"], kind: Read }])
}

# Null lowering in the pipeline: MaybeEq is `=` in a filter, null-safe under NOT.
expect sql(read([{ alias: "id", value: col("id") }], Not(Compare({ op: MaybeEq, left: col("a"), right: col("c") })))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (NOT (\"t1\".\"a\" IS NOT DISTINCT FROM \"t1\".\"c\"))"

# Identifiers: quotes doubled; longer than 63 bytes refused.
expect sql(Select({ ..Ast.select, outputs: [{ alias: "we\"ird", value: Column({ source: "t1", name: "a\"b" }) }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })) == "SELECT \"t1\".\"a\"\"b\" AS \"we\"\"ird\" FROM \"t\" AS \"t1\""
expect sql(Select({ ..Ast.select, outputs: [{ alias: Str.repeat("x", 64), value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })) == "ERROR: the identifier ${Str.repeat("x", 64)} is 64 bytes; PostgreSQL truncates names longer than 63 bytes"
expect sql(Select({ ..Ast.select, outputs: [{ alias: Str.repeat("x", 63), value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })).starts_with("SELECT")

# Literals.
expect {
	lit = |l| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Literal(l) }] }))
	lit(Null) == "SELECT NULL AS \"v\""
		and lit(Bool(Bool.True)) == "SELECT TRUE AS \"v\""
		and lit(Text("it's")) == "SELECT 'it''s' AS \"v\""
		and lit(Bytes([0, 255, 16])) == "SELECT '\\x00ff10'::BYTEA AS \"v\""
		and lit(Float(1.5)) == "SELECT 1.5 AS \"v\""
		and lit(Int(170141183460469231731687303715884105727)) == "ERROR: the integer literal 170141183460469231731687303715884105727 does not fit 64 bits"
		and lit(Float(F64.nan)) == "ERROR: the float literal nan has no SQL form"
		and lit(Text("a\u(0)b")) == "ERROR: a text literal contains the byte 0"
}

# An integer literal in an output position is typed (05 §5.5).
expect sql(Select({ ..Ast.select, outputs: [{ alias: "n", value: Literal(Int(0)) }] })) == "SELECT CAST(0 AS BIGINT) AS \"n\""

# A list parameter is one typed array parameter.
expect sql(read([{ alias: "id", value: col("id") }], InSlot({ value: col("a"), at: 0, item: BigInt }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (\"t1\".\"a\" = ANY($1::BIGINT[]))"

# `jsonb_exists`, never the `?` operator.
expect sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Call({ name: "jsonb_exists", args: [Literal(Text("{}")), Literal(Text("k"))], distinct: Bool.False }) }] })) == "SELECT jsonb_exists('{}', 'k') AS \"v\""
expect sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Call({ name: "?", args: [], distinct: Bool.False }) }] })) == "ERROR: `?` is not a function name; operators are nodes, and `?` is written `jsonb_exists`"

# An identity column.
expect sql(Ddl(CreateTable({ schema: "", name: "items", if_absent: Bool.False, columns: [{ name: "id", ty: BigInt, nullable: Bool.False, default: Err(None), generated: Identity, checks: [], keyed: Bool.True }, { name: "name", ty: Text, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [PrimaryKey(["id"])] }))) == "CREATE TABLE \"items\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"name\" TEXT NOT NULL, PRIMARY KEY (\"id\"))"

# Column checks (05 §8.2): a range the column type has exactly is left out.
expect {
	c = |name, ty, checks| { name, ty, nullable: Bool.False, default: Err(None), generated: No, checks, keyed: Bool.False }
	stmt = Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: [c("b", Boolean, [Range({ min: 0, max: 1 })]), c("m", SmallInt, [Range({ min: -32768, max: 32767 })]), c("n", SmallInt, [Range({ min: 0, max: 255 })]), c("u", BigInt, [Range({ min: 0, max: 4294967295 })]), c("t", Text, [OneOf(["A", "it's"])])], constraints: [] }))
	sql(stmt) == "CREATE TABLE \"k\" (\"b\" BOOLEAN NOT NULL, \"m\" SMALLINT NOT NULL, \"n\" SMALLINT NOT NULL CHECK (\"n\" BETWEEN 0 AND 255), \"u\" BIGINT NOT NULL CHECK (\"u\" BETWEEN 0 AND 4294967295), \"t\" TEXT NOT NULL CHECK (\"t\" IN ('A', 'it''s')))"
}

# Row locks and DISTINCT ON are PostgreSQL capabilities.
expect sql(Select({ ..Ast.select, distinct: DistinctOn([col("a")]), outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: Update, of: ["t1"], wait: SkipLocked }] })) == "SELECT DISTINCT ON (\"t1\".\"a\") \"t1\".\"a\" AS \"a\" FROM \"t\" AS \"t1\" FOR UPDATE OF \"t1\" SKIP LOCKED"

expect Postgres.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.False }) == { begin: "BEGIN", enter: [], leave: [] }
expect Postgres.begin({ isolation: Serializable, sqlite_mode: Deferred, read_only: Bool.True }).begin == "BEGIN ISOLATION LEVEL SERIALIZABLE, READ ONLY"
expect Postgres.begin({ isolation: ReadCommitted, sqlite_mode: Exclusive, read_only: Bool.False }).begin == "BEGIN ISOLATION LEVEL READ COMMITTED"
expect Postgres.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.True }).begin == "BEGIN READ ONLY"

# Two captured rows of one upsert with one key: 21000 is `Other` (03 R147).
expect (Postgres.spec.classify)({ code: "21000", message: "ON CONFLICT DO UPDATE command cannot affect row a second time" }) == Other(Dialect.info_of({ code: "21000", message: "ON CONFLICT DO UPDATE command cannot affect row a second time" }))

# A unique violation names its key: the last double-quoted name of the message.
expect {
	f : Dialect.ServerFailure
	f = { code: "23505", message: "duplicate key value violates unique constraint \"customers_email_unique\"" }
	(Postgres.spec.classify)(f) == Unique({ constraint: "customers_email_unique", info: Dialect.info_of(f) })
}

# Tables of a schema (03 R304): every statement writes `"app"."users"`.
pg_ddl : Ast.Ddl -> Str
pg_ddl = |d| match Dialect.renderer(Postgres.spec, []).ddl(d) {
	Ok(pieces) => Dialect.Pieces.finish(pieces, |_| "").sql
	Err(e) => "ERROR: ${e.message()}"
}

expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Join({ kind: Inner, left: Table({ schema: "app", name: "users", alias: "t1" }), right: Table({ schema: "audit", name: "users", alias: "t2" }), on: NoCondition })) })) == "SELECT \"t1\".\"a\" AS \"a\" FROM \"app\".\"users\" AS \"t1\" JOIN \"audit\".\"users\" AS \"t2\""
expect sql(Insert({ ctes: [], schema: "app", table: "w", alias: "t1", columns: ["id"], rows: Values([[Value(Literal(Int(1)))]]), conflict: Err(None), returning: [] })) == "INSERT INTO \"app\".\"w\" AS \"t1\" (\"id\") VALUES (1)"
expect sql(Update({ ctes: [], schema: "app", table: "w", alias: "t1", set: [{ column: "a", value: Literal(Int(2)) }], from: Err(None), filter: Err(None), returning: [] })) == "UPDATE \"app\".\"w\" AS \"t1\" SET \"a\" = 2"
expect sql(Delete({ ctes: [], schema: "app", table: "w", alias: "t1", using: Err(None), filter: Err(None), returning: [] })) == "DELETE FROM \"app\".\"w\" AS \"t1\""
expect {
	fk = ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "app", table: "p", ref_columns: ["id"], on_delete: Cascade, on_update: NoAction })
	pg_ddl(CreateTable({ schema: "audit", name: "c", if_absent: Bool.False, columns: [{ name: "p", ty: BigInt, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.True }], constraints: [fk] }))
		== "CREATE TABLE \"audit\".\"c\" (\"p\" BIGINT NOT NULL, CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"app\".\"p\" (\"id\") ON DELETE CASCADE ON UPDATE NO ACTION)"
}
expect pg_ddl(CreateIndex({ schema: "app", name: "i", table: "t", unique: Bool.False, keys: [Column({ source: "", name: "a" })], filter: Err(None) })) == "CREATE INDEX \"i\" ON \"app\".\"t\" (\"a\")"
expect pg_ddl(DropIndex({ schema: "app", name: "i", table: "t" })) == "DROP INDEX \"app\".\"i\""
expect pg_ddl(DropTable({ schema: "app", name: "t", if_present: Bool.False })) == "DROP TABLE \"app\".\"t\""
expect pg_ddl(RenameTable({ schema: "app", from: "a", to: "b" })) == "ALTER TABLE \"app\".\"a\" RENAME TO \"b\""
expect pg_ddl(RenameIndex({ schema: "app", table: "t", from: "a", to: "b" })) == "ALTER INDEX \"app\".\"a\" RENAME TO \"b\""
expect pg_ddl(CreateSchema({ name: "app" })) == "CREATE SCHEMA IF NOT EXISTS \"app\""
expect pg_ddl(SetSchema({ schema: "app", table: "t", to: "audit" })) == "ALTER TABLE \"app\".\"t\" SET SCHEMA \"audit\""
expect pg_ddl(DropConstraint({ schema: "app", table: "t", name: "k", kind: Unique })) == "ALTER TABLE \"app\".\"t\" DROP CONSTRAINT \"k\""

# Native enum and domain columns (03 R305): the plugin type wins over the
# TEXT-with-CHECK form of a union, in DDL and in the cast of a slot; `==` of
# the type is a `Prim` (a function of an opaque type), lowered to `=`.
NativeMood :: [Calm, Happy].{
	from_tag : [Calm, Happy] -> NativeMood
	from_tag = |t| NativeMood.(t)

	is_eq : NativeMood, NativeMood -> Bool
	is_eq = |NativeMood.(a), NativeMood.(b)| a == b

	parser_for : _
	encoder_for : _
}

NativeAge :: I32.{
	from_i32 : I32 -> NativeAge
	from_i32 = |n| NativeAge.(n)

	is_eq : NativeAge, NativeAge -> Bool
	is_eq = |NativeAge.(a), NativeAge.(b)| a == b

	parser_for : _
	encoder_for : _
}

native_mood : Code.Proxy(NativeMood)
native_mood = Code.proxy()

native_age : Code.Proxy(NativeAge)
native_age = Code.proxy()

native_config : Sql.Config
native_config = Postgres.config([Postgres.native_types([Postgres.native_type(native_mood, "mood", Code.prim(NativeMood.is_eq)), Postgres.native_type(native_age, "app.positive_int", Code.prim(NativeAge.is_eq))], ["CREATE TYPE mood AS ENUM ('Calm', 'Happy')", "CREATE DOMAIN app.positive_int AS integer CHECK (VALUE > 0)"])])

NativeDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| native_config
}

NativePg : Sql.Db(NativeDialect, Postgres.Caps({ native_types : {} }))

Feeling : { id : I64, mood : NativeMood, age : Try(NativeAge, [Null]), plain : [Calm, Happy] }

feelings : Sql.Table(NativePg, Feeling, { mood : NativeMood, age ?: NativeAge, plain : [Calm, Happy] })
feelings = Sql.table("feelings")

feelings_def : Sql.Defined(NativePg)
feelings_def = feelings.define().identity(|f| f.id).done()

by_mood : NativeMood -> Sql.Prepared(NativePg, List(I64))
by_mood = |m| Sql.from(feelings).filter(|f| f.mood == m).select(|f| f.id).ready()

by_age : Try(NativeAge, [Null]) -> Sql.Prepared(NativePg, List(I64))
by_age = |a| Sql.from(feelings).filter(|f| f.age == a).select(|f| f.id).ready()

add_feeling : NativeMood, NativeAge -> Sql.Prepared(NativePg, Sql.Written)
add_feeling = |mood, age| Sql.insert(feelings, { mood, age, plain: Happy }).ready()

native_setup : Sql.Prepared(NativePg, {})
native_setup = Sql.setup({})

sqls : Sql.Prepared(NativePg, out) -> List(Str)
sqls = |p| match p.to_sql() {
	Ok(steps) => steps.map(|s| s.sql)
	Err(e) => ["ERROR: ${Str.inspect(e)}"]
}

expect sqls(Sql.create([feelings_def])) == ["CREATE TABLE \"feelings\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"age\" app.positive_int, \"mood\" mood NOT NULL, \"plain\" TEXT NOT NULL CHECK (\"plain\" IN ('Calm', 'Happy')), PRIMARY KEY (\"id\"))"]
expect sqls(by_mood(NativeMood.from_tag(Calm))) == ["SELECT \"t1\".\"id\" AS \"value\" FROM \"feelings\" AS \"t1\" WHERE (\"t1\".\"mood\" = $1::mood)"]
expect sqls(by_age(Ok(NativeAge.from_i32(3)))) == ["SELECT \"t1\".\"id\" AS \"value\" FROM \"feelings\" AS \"t1\" WHERE (\"t1\".\"age\" IS NOT DISTINCT FROM $1::app.positive_int)"]
expect sqls(add_feeling(NativeMood.from_tag(Calm), NativeAge.from_i32(3))) == ["INSERT INTO \"feelings\" AS \"t1\" (\"age\", \"mood\", \"plain\") VALUES ($1::app.positive_int, $2::mood, $3::TEXT)"]
expect sqls(native_setup) == ["CREATE TYPE mood AS ENUM ('Calm', 'Happy')", "CREATE DOMAIN app.positive_int AS integer CHECK (VALUE > 0)"]
expect Sql.conflicts({ ..Postgres.spec, name: "sqlite" }, [Postgres.native_types([], [])]) == ["the plugin native_types (`Postgres.native_types`) is for PostgreSQL; sqlite has no native enum or domain types: use a tag union without payloads (a TEXT column with a CHECK)"]
expect Sql.conflicts(Postgres.spec, [Postgres.native_types([], [])]) == []
