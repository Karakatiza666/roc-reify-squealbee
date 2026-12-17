## The SQLite dialect (3.37 and newer). Built only from the public `Sql` and
## `Dialect` surface, as a third-party dialect would be.
##
## Features newer than 3.37 or optional at 3.37 are capabilities that an
## application adds when its SQLite has them: `json1` (a list bound as
## one parameter reads it with `json_each`, which a plain 3.37 build lacks),
## `right_join` (`RIGHT` and `FULL JOIN`, from 3.39), and later
## `IS DISTINCT FROM`, `->`, `->>`.
import Sql
import Dialect
import Ast
import Canon
import Sort

Sqlite :: {}.{

	## The capabilities of SQLite 3.37. `extra` adds a plugin's or a newer version's.
	Caps(extra) : { sqlite : {}, returning : {}, on_conflict : {}, savepoints : {}, ..extra }

	## The database type of an application with no plugins: `Lite : Sqlite.Db({})`.
	Db(extra) : Sql.Db(Sqlite.Plain, Sqlite.Caps(extra))

	## `IS` and `IS NOT` are the null-safe forms: the long forms are missing at 3.37.2.
	## A statement has at most 32,766 parameters, the default of a 3.37 build.
	spec : Dialect.Spec
	spec = {
		name: "sqlite",
		quote_ident: Dialect.sql_ident,
		placeholder: |k| "?${(k + 1).to_str()}",
		typed_placeholder: Bool.False,
		literal: Sqlite.literal,
		null_safe_eq: { same: "IS", not_same: "IS NOT" },
		compiler: Sqlite.compiler,
		adapter: {
			begin_atomic: "BEGIN IMMEDIATE",
			begin: |m| Ok(Sqlite.begin(m)),
			list_param: JsonArray,
			default_in_values: Bool.False,
			max_params: 32766,
			# Two rows of one upsert with one key are applied in turn (03 R168).
			repeated_upsert_key: EachInTurn,
		},
		# A rebuild turns foreign keys off around its transaction (05 §9.5).
		# Two runners: `BEGIN IMMEDIATE` takes the write lock, so no lock statement.
		migrations: {
			transactional_ddl: Bool.True,
			alter: Rebuild,
			rebuild_outside: { before: ["PRAGMA foreign_keys = OFF", "PRAGMA legacy_alter_table = ON"], after: ["PRAGMA legacy_alter_table = OFF", "PRAGMA foreign_keys = ON"] },
			drop_dependents: Bool.False,
			identity: Inline,
			lock: { poll: Err(None), in_tx: [] },
			catalog: Sqlite.catalog,
		},
		capabilities: ["sqlite", "returning", "on_conflict", "savepoints"],
		types: [],
		# Foreign keys are off by default on SQLite (05 §11).
		on_connect: ["PRAGMA foreign_keys = ON"],
		classify: Dialect.sqlite_classify,
	}

	## The `BEGIN` of `conn.transaction!`: the locking mode
	## (`BEGIN IMMEDIATE` by default, since in WAL mode a deferred read that
	## later writes fails at once with `SQLITE_BUSY_SNAPSHOT`). SQLite has no
	## isolation levels (it is serialisable), so `isolation` is ignored. A
	## read-only transaction is `BEGIN DEFERRED` (it never takes the write
	## lock) with `PRAGMA query_only` on for its length, so a write fails as
	## on PostgreSQL.
	begin : Dialect.TxMode -> Dialect.TxStart
	begin = |m|
		if m.read_only {
			{ begin: "BEGIN DEFERRED", enter: ["PRAGMA query_only = ON"], leave: ["PRAGMA query_only = OFF"] }
		} else {
			text = match m.sqlite_mode {
				Deferred => "BEGIN DEFERRED"
				Immediate => "BEGIN IMMEDIATE"
				Exclusive => "BEGIN EXCLUSIVE"
			}
			{ begin: text, enter: [], leave: [] }
		}

	## The catalog that `verify!` reads: `pragma_table_list`,
	## `pragma_table_xinfo`, `pragma_foreign_key_list` and `pragma_index_list`,
	## and the `CHECK`s of each `CREATE TABLE` text in `sqlite_schema`.
	## Column types are compared as the snapshot writes them; the catalog
	## shows `STRICT` and no identity (an identity column is the rowid).
	catalog : Dialect.Catalog
	catalog = Dialect.Catalog.from({ requests: catalog_requests, read: |replies| Ok(live_tables(replies)), column_type: |ty| ty, reports: { identity: Bool.False, strict: Bool.True } })

	## The standard renderer with SQLite's differences: `LIMIT -1` before a lone
	## `OFFSET`, list parameters through `json_each` (capability `json1`), the
	## `STRICT` column types, identity columns as `INTEGER PRIMARY KEY`, and the
	## guard of a multi-row upsert.
	compiler : Dialect.Compiler
	compiler = {
		..Dialect.standard,
		stmt: |r, s| match s {
			# `OFFSET` without `LIMIT` is a syntax error on SQLite.
			Select(q) if offset_only(q.offset, q.limit) => (Dialect.standard.stmt)(r, Select({ ..q, limit: Ok(Literal(Int(-1))) }))
			Compound(c) if offset_only(c.offset, c.limit) => (Dialect.standard.stmt)(r, Compound({ ..c, limit: Ok(Literal(Int(-1))) }))
			# A repeated key of a multi-row upsert fails, as on PostgreSQL (03 R168).
			Insert(x) if guarded(x) => insert(r, x)
			_ => (Dialect.standard.stmt)(r, s)
		},
		expr: |r, e| match e {
			InSlot(i) =>
				if r.supports("json1") {
					Ok(Dialect.Pieces.concat([Dialect.Pieces.text("("), r.expr(i.value)?, Dialect.Pieces.text(" IN (SELECT value FROM json_each("), r.expr(Slot({ at: i.at, ty: ArrayOf(i.item) }))?, Dialect.Pieces.text(")))")]))
				} else {
					Err(NeedsCapability({ what: "a list bound as one parameter (`IN` over a captured list)", capability: "json1", dialect: r.dialect() }))
				}
			# A `Dec` value bound as a parameter would be a REAL: refused until the
			# `Dec` storage choices of 05 §8 exist (03 R5). The translator refuses
			# it first, at the capture; this is for a hand-built statement.
			Slot({ at: _, ty: Numeric(n) }) => Err(NoForm({ what: numeric_reason(n), dialect: r.dialect() }))
			# A nested list (03 R250) is JSON: `json_group_array` needs JSON1 (03 R253).
			Call({ name: "json_list", args: [Scalar(Select(q))], distinct: _ }) =>
				if r.supports("json1") {
					Dialect.json_list(r, q, Sqlite)
				} else {
					Err(NeedsCapability({ what: "a nested list (another table's rows read into a list field)", capability: "json1", dialect: r.dialect() }))
				}
			# Before 3.43 SQLite has no `octet_length`, and it has no `right`.
			Call({ name: "octet_length", args: [x], distinct: Bool.False }) => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("length(CAST("), r.expr(x)?, Dialect.Pieces.text(" AS BLOB))")]))
			Call({ name: "right", args: [x, n], distinct: Bool.False }) => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("substr("), r.expr(x)?, Dialect.Pieces.text(", -("), r.expr(n)?, Dialect.Pieces.text("))")]))
			# No `strpos`: `instr` counts characters and finds the empty needle at 1.
			Call({ name: "strpos", args: [x, y], distinct: Bool.False }) => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("instr("), r.expr(x)?, Dialect.Pieces.text(", "), r.expr(y)?, Dialect.Pieces.text(")")]))
			# No `translate`; `lower` and `upper` would follow an ICU build's locale.
			Call({ name: "translate", args: [x, Literal(Text(from)), Literal(Text(to))], distinct: Bool.False }) => r.expr(Dialect.translated(x, from, to))
			# The package's fixed-width text (`YYYY-MM-DDTHH:MM:SS.ffffffZ`):
			# `%f` has milliseconds, so the microseconds are `000`.
			Keyword(CurrentTimestamp) => Ok(Dialect.Pieces.text("strftime('%Y-%m-%dT%H:%M:%f000Z', 'now')"))
			Keyword(NewUuid) => Ok(Dialect.Pieces.text(uuid_v4))
			_ => (Dialect.standard.expr)(r, e)
		},
		sql_type: |r, ty| match ty {
			Boolean | SmallInt | Integer | BigInt => Ok(Dialect.Pieces.text("INTEGER"))
			Real | Double => Ok(Dialect.Pieces.text("REAL"))
			Text | Varchar(_) | Date | Time | Timestamp | Uuid | Json | Jsonb => Ok(Dialect.Pieces.text("TEXT"))
			Bytes => Ok(Dialect.Pieces.text("BLOB"))
			Numeric(n) => Err(NoForm({ what: numeric_reason(n), dialect: r.dialect() }))
			TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ", dialect: r.dialect() }))
			ArrayOf(_) => Err(NoForm({ what: "an array type (use Sql.JsonOf(List(a)))", dialect: r.dialect() }))
			Named(_) => (Dialect.standard.sql_type)(r, ty)
		},
		ddl: |r, d| match d {
			CreateTable(table) => {
				immediate_refused(r, table.constraints)?
				# Every integer is stored in 64 bits, so each narrower type keeps
				# its range as a CHECK; a JSON column checks that it holds JSON.
				json_checks = table.columns.keep_if(|c| is_json(c.ty)).map(|c| Check({ name: "${table.name}_${c.name}_json", test: Call({ name: "json_valid", args: [Column({ source: "", name: c.name })], distinct: Bool.False }) }))
				if !json_checks.is_empty() and !r.supports("json1") {
					return Err(NeedsCapability({ what: "a Sql.JsonOf column (its CHECK calls json_valid)", capability: "json1", dialect: r.dialect() }))
				}
				x = { ..table, columns: table.columns.map(strict_column), constraints: table.constraints.concat(json_checks) }
				# An identity column is exactly `INTEGER PRIMARY KEY`, the rowid
				# alias; `BIGINT PRIMARY KEY` is not one (05 §5.5). An `I32` or
				# `I16` identity keeps the range `CHECK` of its type.
				identity = x.columns.keep_oks(
					|c| match c.generated {
						Identity => Ok((c.name, "INTEGER PRIMARY KEY"))
						IdentityNeverReused => Ok((c.name, "INTEGER PRIMARY KEY AUTOINCREMENT"))
						_ => Err(NotIdentity)
					},
				)
				match identity {
					[] => Ok(Dialect.Pieces.concat([(Dialect.standard.ddl)(r, CreateTable(x))?, Dialect.Pieces.text(" STRICT")]))
					[(key, key_type)] => {
						columns = x.columns.map(|c| if (c.name == key) { ..c, ty: Named(key_type), nullable: Bool.True, default: Err(None), generated: No } else c)
						constraints = x.constraints.drop_if(
							|k| match k {
								PrimaryKey(cols) => cols == [key]
								_ => Bool.False
							},
						)
						if constraints.any(
							|k| match k {
								PrimaryKey(_) => Bool.True
								_ => Bool.False
							},
						) {
							Err(Invalid("the identity column ${key} of ${x.name} must be the whole primary key"))
						} else {
							Ok(Dialect.Pieces.concat([(Dialect.standard.ddl)(r, CreateTable({ ..x, columns, constraints }))?, Dialect.Pieces.text(" STRICT")]))
						}
					}
					_ => Err(Invalid("the table ${x.name} has more than one identity column"))
				}
			}
			AddColumn(x) => (Dialect.standard.ddl)(r, AddColumn({ ..x, column: strict_column(x.column) }))
			_ => (Dialect.standard.ddl)(r, d)
		},
	}

	## Why `Dec` has no form on SQLite: SQLite has no exact
	## decimal type, and the storage choices `Sqlite.DecText`, `DecScaled` and
	## `DecReal` do not exist yet. Literals, column reads, captures,
	## results and `NUMERIC` columns all give this reason.
	dec_refused : Str
	dec_refused = "Dec (SQLite has no exact decimal type yet; store an I64 in fixed units or an F64)"

	## Why `Sql.Numeric` has no form on SQLite: a column (with or
	## without `Def.numeric`) or a captured value. `Dec` keeps its own text
	## (`Sqlite.dec_refused`).
	numeric_refused : Str
	numeric_refused = "`Sql.Numeric` (SQLite has no exact decimal type; store an I64 in fixed units, or use another dialect)"

	## A literal: booleans as `1` and `0`, bytes as `X'..'`. A `Dec` is refused:
	## SQLite would read `2.25` as a REAL.
	literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
	literal = |l| {
		text = match l {
			Null => "NULL"
			Bool(b) => if (b) "1" else "0"
			Int(n) => Dialect.int_text(n)?
			Dec(_) => return Err(NoForm({ what: Sqlite.dec_refused, dialect: "sqlite" }))
			Float(f) => Dialect.float_text(f)?
			Text(s) => Dialect.sql_string(s)?
			Bytes(b) => "X'${Dialect.hex(b)}'"
		}
		Ok(Dialect.Pieces.text(text))
	}

	## The capability `json1`: SQLite was built with JSON1 (always from 3.38). It
	## lets a list be bound as one parameter. Add it to the config and the caps:
	## `Sqlite.config([Sqlite.json1])` and `Sqlite.Caps({ json1 : {} })`.
	json1 : Dialect.Plugin
	json1 = Dialect.plugin("json1", "json1")

	## The capability `right_join`: `RIGHT` and `FULL JOIN`, from SQLite 3.39.
	## Add it to the config and the caps, as `json1`.
	right_join : Dialect.Plugin
	right_join = Dialect.plugin("right_join", "right_join")

	## The config of SQLite with these plugins. Call it in a top-level constant,
	## so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Sqlite.spec, plugins)

	## As `config`, with the table shapes that plugin transforms see (`Sql.shape`).
	config_with : List(Dialect.Plugin), List(Dialect.TableShape) -> Sql.Config
	config_with = |plugins, tables| Sql.config_with(Sqlite.spec, plugins, tables)

	## `U128` columns as a `BLOB` of 16 bytes big-endian (so that `<`, `ORDER BY`
	## and keys follow the number), with a `CHECK` of the length. Comparisons
	## only; capability `u128`: `Sqlite.Caps({ u128 : {} })`.
	u128 : Dialect.Plugin
	u128 = Dialect.u128({ dialect: "sqlite", name: "u128", sql_type: Bytes, checks: [Width(16)], ddl: [], stored: Bytes })

	## SQLite with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Sqlite.plain_config
	}

	plain_config : Sql.Config
	plain_config = Sqlite.config([])

	## SQLite with JSON1: `Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))`.
	Json1 :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Sqlite.json1_config
	}

	json1_config : Sql.Config
	json1_config = Sqlite.config([Sqlite.json1])
}

## A new random UUID, version 4, as lowercase text: SQLite has no UUID
## function. `random() & 3` picks the variant digit (`8`, `9`, `a` or `b`)
## without `abs`, which fails on the lowest `random()` value.
uuid_v4 : Str
uuid_v4 = "(lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6))))"

## A column of a `STRICT` table: `BOOLEAN`, `SMALLINT` and `INTEGER` are all
## stored as a 64-bit `INTEGER`, so the column keeps the range its Roc type
## allows as a `CHECK`: the type's own range when the Roc type gave
## none (`I16` in a `SMALLINT`), `IN (0, 1)` for a `Bool`.
strict_column : Ast.ColumnDef -> Ast.ColumnDef
strict_column = |c| {
	has_range = c.checks.any(
		|k| match k {
			Range(_) => Bool.True
			OneOf(_) => Bool.False
			MaxLength(_) => Bool.False
			Exact(_) => Bool.False
			Width(_) => Bool.False
		},
	)
	width = match c.ty {
		Boolean => Ok({ min: 0, max: 1 })
		SmallInt => Ok({ min: -32768, max: 32767 })
		Integer => Ok({ min: -2147483648, max: 2147483647 })
		_ => Err(None)
	}
	match width {
		Ok(range) => { ..c, ty: BigInt, checks: if (has_range) c.checks else [Range(range)].concat(c.checks) }
		Err(_) => c
	}
}

## SQLite has no `SET CONSTRAINTS`, so a foreign key that is checked at
## each statement cannot be deferred later: `Deferrable` is refused.
## `InitiallyDeferred` is checked at `COMMIT`.
immediate_refused : Dialect.Renderer, List(Ast.TableConstraint) -> Try({}, Dialect.RenderError)
immediate_refused = |r, constraints| {
	deferrable = |k| match k {
		ForeignKey({ deferrable: Deferrable, .. }) => Bool.True
		_ => Bool.False
	}
	if constraints.any(deferrable) {
		Err(NoForm({ what: "a foreign key deferrable later (`Deferrable`: SQLite has no SET CONSTRAINTS; use `InitiallyDeferred`, checked at COMMIT)", dialect: r.dialect() }))
	} else {
		Ok({})
	}
}

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |text, columns| { sql: text, params: [], columns, returns_rows: Bool.True }

catalog_requests : List(Dialect.Request)
catalog_requests = [
	rows_request("SELECT \"name\" AS \"table\", \"strict\" AS \"strict\" FROM pragma_table_list WHERE \"schema\" = 'main' AND \"type\" = 'table' AND \"name\" NOT LIKE 'sqlite_%' ORDER BY 1", ["table", "strict"]),
	rows_request("SELECT m.\"name\" AS \"table\", c.\"name\" AS \"column\", c.\"type\" AS \"type\", c.\"notnull\" AS \"not_null\", c.\"pk\" AS \"pk\", c.\"dflt_value\" AS \"default\" FROM sqlite_schema AS m, pragma_table_xinfo(m.\"name\") AS c WHERE m.\"type\" = 'table' AND m.\"name\" NOT LIKE 'sqlite_%' ORDER BY m.\"name\", c.\"cid\"", ["table", "column", "type", "not_null", "pk", "default"]),
	rows_request("SELECT m.\"name\" AS \"table\", f.\"id\" AS \"id\", f.\"seq\" AS \"seq\", f.\"table\" AS \"ref_table\", f.\"from\" AS \"from\", f.\"to\" AS \"to\", f.\"on_delete\" AS \"on_delete\", f.\"on_update\" AS \"on_update\" FROM sqlite_schema AS m, pragma_foreign_key_list(m.\"name\") AS f WHERE m.\"type\" = 'table' ORDER BY 1, 2, 3", ["table", "id", "seq", "ref_table", "from", "to", "on_delete", "on_update"]),
	rows_request("SELECT m.\"name\" AS \"table\", l.\"name\" AS \"name\", l.\"origin\" AS \"origin\", i.\"name\" AS \"column\" FROM sqlite_schema AS m, pragma_index_list(m.\"name\") AS l, pragma_index_info(l.\"name\") AS i WHERE m.\"type\" = 'table' ORDER BY 1, 2, i.\"seqno\"", ["table", "name", "origin", "column"]),
	rows_request("SELECT \"name\" AS \"table\", \"sql\" AS \"sql\" FROM sqlite_schema WHERE \"type\" = 'table' AND \"name\" NOT LIKE 'sqlite_%' ORDER BY 1", ["table", "sql"]),
]

## The live tables of the replies of `catalog_requests`: the primary key from
## the columns' `pk` order, unique keys from the indexes that a `UNIQUE`
## made (`origin` `u`), foreign keys by `id`, and the indexes of `CREATE INDEX`.
live_tables : List(Dialect.Reply) -> List(Dialect.LiveTable)
live_tables = |replies| {
	rows = |k| replies.get(k).map_ok(|r| r.rows) ?? []
	columns = rows(1)
	keys = rows(2)
	indexes = rows(3)
	texts = rows(4)
	distinct = |xs| xs.fold([], |acc, x| if (acc.contains(x)) acc else acc.append(x))
	rows(0).map(
		|tr| {
			name = Dialect.cell_text(tr, "table")
			mine = |list| list.keep_if(|r| Dialect.cell_text(r, "table") == name)
			cols = mine(columns)
			pk_rows = cols.keep_if(|r| Dialect.cell_int(r, "pk") > 0)
			pk_cols = Sort.by_int(pk_rows, pk_rows.map(|r| Dialect.cell_int(r, "pk"))).map(|r| Dialect.cell_text(r, "column"))
			pk = if (pk_cols.is_empty()) [] else [Dialect.plain_key(PrimaryKey, pk_cols)]
			index_rows = mine(indexes)
			index_names = distinct(index_rows.map(|r| Dialect.cell_text(r, "name")))
			made_by = |i, origin| index_rows.any(|r| Dialect.cell_text(r, "name") == i and Dialect.cell_text(r, "origin") == origin)
			uniques = index_names.keep_if(|i| made_by(i, "u")).map(|i| Dialect.plain_key(Unique, index_rows.keep_if(|r| Dialect.cell_text(r, "name") == i).map(|r| Dialect.cell_text(r, "column"))))
			fk_rows = mine(keys)
			fks = distinct(fk_rows.map(|r| Dialect.cell_int(r, "id"))).map(
				|id| {
					parts = fk_rows.keep_if(|r| Dialect.cell_int(r, "id") == id)
					first = parts.first() ?? []
					{ ..Dialect.plain_key(ForeignKey, parts.map(|r| Dialect.cell_text(r, "from"))), ref_table: Dialect.cell_text(first, "ref_table"), ref_columns: parts.map(|r| Dialect.cell_text(r, "to")), on_delete: Dialect.cell_text(first, "on_delete"), on_update: Dialect.cell_text(first, "on_update") }
				},
			)
			# Only the rowid alias (`INTEGER PRIMARY KEY`) may be `AUTOINCREMENT`,
			# so the word in the table's text marks its one-column primary key.
			autoincrement = mine(texts).any(|r| Canon.has_word(Dialect.cell_text(r, "sql"), "autoincrement"))
			column_type = |r| {
				ty = Dialect.cell_text(r, "type")
				if (autoincrement and pk_cols == [Dialect.cell_text(r, "column")]) "${ty} AUTOINCREMENT" else ty
			}
			{
				schema: "",
				current: Bool.True,
				name,
				strict: Dialect.cell_bool(tr, "strict"),
				columns: cols.map(|r| { name: Dialect.cell_text(r, "column"), ty: column_type(r), not_null: Dialect.cell_bool(r, "not_null"), identity: Bool.False, default: Dialect.cell_text(r, "default") }),
				checks: mine(texts).join_map(|r| table_checks(name, Dialect.cell_text(r, "sql"))),
				keys: pk.concat(uniques).concat(fks),
				indexes: index_names.keep_if(|i| made_by(i, "c")),
			}
		},
	)
}

## The checks of a table's `CREATE TABLE` text. A column's check with no
## name gets the name PostgreSQL would give it, `<table>_<column>_check`. A
## text the reader cannot split is one check of the whole text, which
## `verify!` reports as not compared.
table_checks : Str, Str -> List(Dialect.LiveCheck)
table_checks = |table, ddl| match Canon.table_checks(ddl) {
	Ok(found) => found.map(|c| { name: if (c.name == "" and c.column != "") "${table}_${c.column}_check" else c.name, text: c.text })
	Err(_) => [{ name: "", text: ddl }]
}

is_json : Ast.SqlType -> Bool
is_json = |ty| match ty {
	Json | Jsonb => Bool.True
	_ => Bool.False
}

## `OFFSET` without `LIMIT`. A match, not `!= Err(None)`: comparing with `==`
## derives the equality of the whole `Ast.Expr`, a large function.
offset_only : Try(Ast.Expr, [None]), Try(Ast.Expr, [None]) -> Bool
offset_only = |offset, limit| match (offset, limit) {
	(Ok(_), Err(_)) => Bool.True
	_ => Bool.False
}

## Why a `Numeric` type has no form: `Dec`'s own text for its form
## `Numeric(39, 18)` (which `Def.numeric(c, 39, 18)` also is), the
## text of `Sql.Numeric` for every other.
numeric_reason : { precision : U16, scale : U16 } -> Str
numeric_reason = |n| if (n.precision == 39 and n.scale == 18) Sqlite.dec_refused else Sqlite.numeric_refused

Lite : Sqlite.Db({})

LiteJson : Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))

users : Sql.Table(Lite, { id : I64 })
users = Sql.table("users")

sql : Ast.Stmt -> Str
sql = |s| text_of(lite_only(s))

sql_json : Ast.Stmt -> Str
sql_json = |s| text_of(json_prepared(s))

json_prepared : Ast.Stmt -> Sql.Prepared(LiteJson, {})
json_prepared = |s| Sql.from_ast(s, |_| Err(NotFound))

text_of : Sql.Prepared(db, {}) -> Str
text_of = |p| match p.to_sql() {
	Ok([step]) => step.sql
	Ok(steps) => Str.join_with(steps.map(|x| x.sql), "; ")
	Err(Db(Unsupported(why))) => "ERROR: ${why}"
	Err(_) => "ERROR"
}

lite_only : Ast.Stmt -> Sql.Prepared(Lite, {})
lite_only = |s| Sql.from_ast(s, |_| Err(NotFound))

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

read : Ast.Expr -> Ast.Stmt
read = |filter| Select({ ..Ast.select, outputs: [{ alias: "id", value: col("id") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

expect (Sqlite.spec.placeholder)(0) == "?1"
expect Sqlite.Plain.sql_config({}).spec().null_safe_eq.same == "IS"
expect Sql.config_of(users).spec().name == "sqlite"
expect Sqlite.Json1.sql_config({}).capabilities() == ["sqlite", "returning", "on_conflict", "savepoints", "json1"]

# Placeholders: untyped `?k`, numbered densely by first use.
expect sql(read(And([Compare({ op: Lt, left: Slot({ at: 1, ty: BigInt }), right: col("a") }), Compare({ op: Eq, left: col("c"), right: Slot({ at: 1, ty: BigInt }) }), Compare({ op: Gt, left: col("b"), right: Slot({ at: 0, ty: BigInt }) })]))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE ((?1 < \"t1\".\"a\") AND (\"t1\".\"c\" = ?1) AND (\"t1\".\"b\" > ?2))"

# The null-safe form is `IS`.
# `Str.contains` is `instr`: SQLite has no `strpos`.
expect sql(read(Compare({ op: Lt, left: Literal(Int(0)), right: Call({ name: "strpos", args: [col("a"), col("c")], distinct: Bool.False }) }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (0 < instr(\"t1\".\"a\", \"t1\".\"c\"))"
expect sql(read(Not(Compare({ op: MaybeEq, left: col("a"), right: col("c") })))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (NOT (\"t1\".\"a\" IS \"t1\".\"c\"))"

# Literals: booleans are 1 and 0, bytes are X''.
expect {
	lit = |l| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Literal(l) }] }))
	lit(Bool(Bool.False)) == "SELECT 0 AS \"v\"" and lit(Bytes([1, 171])) == "SELECT X'01ab' AS \"v\"" and lit(Text("a'b")) == "SELECT 'a''b' AS \"v\""
}

# A long alias is allowed: SQLite does not truncate names.
expect sql(Select({ ..Ast.select, outputs: [{ alias: Str.repeat("x", 64), value: Literal(Int(1)) }] })) == "SELECT CAST(1 AS INTEGER) AS \"${Str.repeat("x", 64)}\""

# `OFFSET` alone gets `LIMIT -1`.
expect sql(
	Select({ ..(
		match read(Literal(Bool(Bool.True))) {
			Select(q) => q
			_ => Ast.select
		}
	), filter: Err(None), offset: Ok(Slot({ at: 0, ty: BigInt })) }),
) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" LIMIT -1 OFFSET ?1"

# A nested list needs `json1` (03 R253): refused without it; with it, the rows
# in their order under `json_group_array`.
nested : Ast.Stmt
nested = {
	inner = Select({ ..Ast.select, outputs: [{ alias: "id", value: Column({ source: "s1", name: "id" }) }], source: Ok(Table({ schema: "", name: "c", alias: "s1" })), filter: Ok(Compare({ op: Eq, left: Column({ source: "s1", name: "post" }), right: col("id") })), order_by: [{ key: Column({ source: "s1", name: "id" }), direction: Desc, nulls: Default }] })
	Select({ ..Ast.select, outputs: [{ alias: "cs", value: Call({ name: "json_list", args: [Scalar(inner)], distinct: Bool.False }) }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })
}

expect sql(nested) == "ERROR: a nested list (another table's rows read into a list field) needs the capability `json1`, which this sqlite database type does not declare"
expect sql_json(nested) == "SELECT (SELECT COALESCE(json_group_array(json_object('id', \"s1j\".\"id\")), '[]') FROM (SELECT \"s1\".\"id\" AS \"id\" FROM \"c\" AS \"s1\" WHERE (\"s1\".\"post\" = \"t1\".\"id\") ORDER BY \"s1\".\"id\" DESC) AS \"s1j\") AS \"cs\" FROM \"t\" AS \"t1\""

# A list parameter needs `json1`: refused without it, `json_each` with it (03 P1).
expect sql(read(InSlot({ value: col("a"), at: 0, item: BigInt }))) == "ERROR: a list bound as one parameter (`IN` over a captured list) needs the capability `json1`, which this sqlite database type does not declare"
expect sql_json(read(InSlot({ value: col("a"), at: 0, item: BigInt }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (\"t1\".\"a\" IN (SELECT value FROM json_each(?1)))"
expect json_prepared(read(InSlot({ value: col("a"), at: 0, item: BigInt }))).to_sql().map_ok(|steps| steps.map(|s| s.plan)) == Ok([[{ from: Input(0), ty: ArrayOf(BigInt) }]])

# An identity column is exactly INTEGER PRIMARY KEY, and tables are STRICT.
expect sql(Ddl(CreateTable({ schema: "", name: "items", if_absent: Bool.False, columns: [{ name: "id", ty: BigInt, nullable: Bool.False, default: Err(None), generated: Identity, checks: [], keyed: Bool.True }, { name: "name", ty: Text, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [PrimaryKey(["id"])] }))) == "CREATE TABLE \"items\" (\"id\" INTEGER PRIMARY KEY, \"name\" TEXT NOT NULL) STRICT"

# Column checks (05 §8.2): every integer is a 64-bit INTEGER, so a SMALLINT
# keeps its own range, a U8 its narrower one, a Bool `IN (0, 1)`.
expect {
	c = |name, ty, checks| { name, ty, nullable: Bool.False, default: Err(None), generated: No, checks, keyed: Bool.False }
	stmt = Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: [c("b", Boolean, []), c("m", SmallInt, []), c("n", SmallInt, [Range({ min: 0, max: 255 })]), c("i", Integer, []), c("t", Text, [OneOf(["A", "B"])])], constraints: [] }))
	sql(stmt) == "CREATE TABLE \"k\" (\"b\" INTEGER NOT NULL CHECK (\"b\" IN (0, 1)), \"m\" INTEGER NOT NULL CHECK (\"m\" BETWEEN -32768 AND 32767), \"n\" INTEGER NOT NULL CHECK (\"n\" BETWEEN 0 AND 255), \"i\" INTEGER NOT NULL CHECK (\"i\" BETWEEN -2147483648 AND 2147483647), \"t\" TEXT NOT NULL CHECK (\"t\" IN ('A', 'B'))) STRICT"
}

# A JSON column checks `json_valid`, which needs `json1` (03 P1).
expect {
	stmt = Ddl(CreateTable({ schema: "", name: "d", if_absent: Bool.False, columns: [{ name: "j", ty: Jsonb, nullable: Bool.True, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] }))
	sql(stmt) == "ERROR: a Sql.JsonOf column (its CHECK calls json_valid) needs the capability `json1`, which this sqlite database type does not declare"
		and sql_json(stmt) == "CREATE TABLE \"d\" (\"j\" TEXT, CONSTRAINT \"d_j_json\" CHECK (json_valid(\"j\"))) STRICT"
}

# Absent fields: one step per run of consecutive rows of one shape, the absent
# columns left out, so the rows stay in input order (12 F-5.4).
expect {
	cells = |a, b| [Value(Literal(Int(a))), b]
	stmt = Insert({ ctes: [], schema: "", table: "t", alias: "t1", columns: ["id", "a"], rows: Values([cells(1, Default), cells(4, Default), cells(2, Value(Literal(Int(5)))), cells(3, Default)]), conflict: Err(None), returning: [] })
	sql(stmt) == "INSERT INTO \"t\" AS \"t1\" (\"id\") VALUES (1), (4); INSERT INTO \"t\" AS \"t1\" (\"id\", \"a\") VALUES (2, 5); INSERT INTO \"t\" AS \"t1\" (\"id\") VALUES (3)"
}

# Row locks and DISTINCT ON are not SQLite capabilities.
expect text_of(lite_only(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: Update, of: [], wait: Wait }] }))) == "ERROR: a row lock needs the capability `row_locks`, which this sqlite database type does not declare"

# A foreign key's options (27 K6): checked at COMMIT, or refused when a
# transaction would have to defer it (no SET CONSTRAINTS).
expect {
	fk = |on_update, deferrable| sql(Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [{ name: "p", ty: BigInt, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.True }], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: Cascade, on_update, deferrable })] })))
	fk(SetNull, InitiallyDeferred) == "CREATE TABLE \"c\" (\"p\" INTEGER NOT NULL, CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\") ON DELETE CASCADE ON UPDATE SET NULL DEFERRABLE INITIALLY DEFERRED) STRICT"
		and fk(Cascade, Deferrable) == "ERROR: a foreign key deferrable later (`Deferrable`: SQLite has no SET CONSTRAINTS; use `InitiallyDeferred`, checked at COMMIT) has no form on sqlite"
}

expect Sqlite.begin({ isolation: Serializable, sqlite_mode: Immediate, read_only: Bool.False }) == { begin: "BEGIN IMMEDIATE", enter: [], leave: [] }
expect Sqlite.begin({ isolation: Default, sqlite_mode: Deferred, read_only: Bool.False }).begin == "BEGIN DEFERRED"
expect Sqlite.begin({ isolation: Default, sqlite_mode: Exclusive, read_only: Bool.False }).begin == "BEGIN EXCLUSIVE"
expect Sqlite.begin({ isolation: Default, sqlite_mode: Exclusive, read_only: Bool.True }) == { begin: "BEGIN DEFERRED", enter: ["PRAGMA query_only = ON"], leave: ["PRAGMA query_only = OFF"] }

t : Str -> Dialect.Pieces
t = |x| Dialect.Pieces.text(x)

cat : List(Dialect.Pieces) -> Dialect.Pieces
cat = |ps| Dialect.Pieces.concat(ps)

## `DO UPDATE` with a target and more than one source row: a multi-row
## `VALUES`, or a query.
guarded : Ast.Insert -> Bool
guarded = |x| match x.conflict {
	Ok(c) if !c.target.is_empty() =>
		match (c.action, x.rows) {
			(Set(_), Values(rs)) => rs.len() > 1
			(Set(_), Query(_)) => Bool.True
			_ => Bool.False
		}
	_ => Bool.False
}

## An upsert with `DO UPDATE` and more than one source row: SQLite applies two
## rows with one key in turn, with no error, where PostgreSQL fails. The source becomes the CTE `reify_src`, and the `SELECT` from it
## is guarded, as on DuckDB; the `WHERE` also ends SQLite's
## parse ambiguity of `INSERT .. SELECT .. ON CONFLICT`. SQLite has no
## `error()`, and JSON1 is optional, so the guard fails with `integer overflow`
## from `abs`. Its operand reads `count(*)`: SQLite can compute a constant part
## once before the first row. A `NULL` key never conflicts, so it is not counted.
insert : Dialect.Renderer, Ast.Insert -> Try(Dialect.Pieces, Dialect.RenderError)
insert = |r, x| match x.conflict {
	Ok(c) => {
		body = match x.rows {
			Values(rows) => {
				parts = rows.map_try(|row| Ok(cat([t("("), Dialect.Pieces.join(row.map_try(|v| cell(r, v))?, ", "), t(")")])))?
				cat([t("VALUES "), Dialect.Pieces.join(parts, ", ")])
			}
			# `insert_from` of a whole table: `SELECT * FROM src`, as `Dialect.standard` writes it.
			Query(Select({ outputs: [], source: Ok(from), filter, .. })) => {
				cond = match filter {
					Ok(f) => cat([t(" WHERE "), r.expr(f)?])
					Err(_) => t("")
				}
				cat([t("SELECT * FROM "), r.source(from)?, cond])
			}
			Query(q) => r.stmt(q)?
			DefaultValues => return (Dialect.standard.stmt)(r, Insert(x))
		}
		cols = Dialect.Pieces.join(x.columns.map_try(|n| r.ident(n))?, ", ")
		keys = Dialect.Pieces.join(c.target.map_try(|n| r.ident(n))?, ", ")
		present = Dialect.Pieces.join(c.target.map_try(|n| Ok(cat([r.ident(n)?, t(" IS NOT NULL")])))?, " AND ")
		src = r.ident("reify_src")?
		guard = cat([t("(SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM "), src, t(" WHERE "), present, t(" GROUP BY "), keys, t(" HAVING count(*) > 1) THEN 1 ELSE abs(-9223372036854775807 - 1 - count(*) * 0) END FROM "), src, t(")")])
		ctes = x.ctes.map_try(|q| cte(r, q))?
		mine = cat([src, t(" ("), cols, t(") AS ("), body, t(")")])
		recursive = if (x.ctes.any(|q| q.recursive)) "RECURSIVE " else ""
		prefix = cat([t("WITH ${recursive}"), Dialect.Pieces.join(ctes.append(mine), ", "), t(" ")])
		Ok(cat([prefix, t("INSERT INTO "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?, t(" ("), cols, t(") SELECT "), cols, t(" FROM "), src, t(" WHERE "), guard, conflict(r, c)?, returning(r, x)?]))
	}
	Err(_) => (Dialect.standard.stmt)(r, Insert(x))
}

## A cell of a guarded upsert. `DEFAULT` has no meaning in a CTE (and SQLite
## has no `DEFAULT` in `VALUES`).
cell : Dialect.Renderer, Ast.Cell -> Try(Dialect.Pieces, Dialect.RenderError)
cell = |r, c| match c {
	Value(e) => r.expr(e)
	Default => Err(NoForm({ what: "an upsert (ON CONFLICT DO UPDATE) of several rows with an absent field", dialect: r.dialect() }))
}

cte : Dialect.Renderer, Ast.Cte -> Try(Dialect.Pieces, Dialect.RenderError)
cte = |r, c| {
	cols = if (c.columns.is_empty()) t("") else cat([t("("), Dialect.Pieces.join(c.columns.map_try(|n| r.ident(n))?, ", "), t(")")])
	match c.materialized {
		Default => Ok(cat([r.ident(c.name)?, cols, t(" AS ("), r.stmt(c.body)?, t(")")]))
		_ => Err(NeedsCapability({ what: "a CTE materialization hint", capability: "cte_hints", dialect: r.dialect() }))
	}
}

## ` ON CONFLICT (..) DO ..`, as `Dialect.standard` writes it.
conflict : Dialect.Renderer, Ast.Conflict -> Try(Dialect.Pieces, Dialect.RenderError)
conflict = |r, c| {
	target = Dialect.Pieces.join(c.target.map_try(|n| r.ident(n))?, ", ")
	action = match c.action {
		Nothing => t(" DO NOTHING")
		Set(sets) => {
			parts = sets.map_try(|a| Ok(cat([r.ident(a.column)?, t(" = "), r.expr(a.value)?])))?
			filter = match c.filter {
				Ok(f) => cat([t(" WHERE "), r.expr(f)?])
				Err(_) => t("")
			}
			cat([t(" DO UPDATE SET "), Dialect.Pieces.join(parts, ", "), filter])
		}
	}
	Ok(cat([t(" ON CONFLICT ("), target, t(")"), action]))
}

## ` RETURNING ..`, the written table's columns unqualified, as `Dialect.standard` writes it.
returning : Dialect.Renderer, Ast.Insert -> Try(Dialect.Pieces, Dialect.RenderError)
returning = |r, x|
	if x.returning.is_empty() {
		Ok(t(""))
	} else {
		parts = x.returning.map_try(|o| Ok(cat([r.expr(unqualified(o.value, [x.alias, x.table]))?, t(" AS "), r.ident(o.alias)?])))?
		Ok(cat([t(" RETURNING "), Dialect.Pieces.join(parts, ", ")]))
	}

unqualified : Ast.Expr, List(Str) -> Ast.Expr
unqualified = |e, names| match e {
	Column(c) if names.contains(c.source) => Column({ ..c, source: "" })
	other => Ast.map_children(other, |y| unqualified(y, names), |s| s)
}

# An upsert of several rows is guarded against a repeated key (03 R168); one
# row and `DO NOTHING` are not. A `DO UPDATE` of rows of two shapes (two
# statements) is refused, a `DO NOTHING` of two shapes is not (03 R176).
expect {
	sets = Set([{ column: "a", value: Arith({ op: Add, left: Column({ source: "excluded", name: "a" }), right: col("a") }) }])
	row = |id, a| [Value(Literal(Int(id))), Value(Literal(Int(a)))]
	up = |rows, action, ret| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values(rows), conflict: Ok({ target: ["id"], action, filter: Err(None) }), returning: ret })
	id_out = [{ alias: "id", value: col("id") }]
	sql(up([row(1, 100), row(9, 9)], sets, id_out)) == "WITH \"reify_src\" (\"id\", \"a\") AS (VALUES (1, 100), (9, 9)) INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") SELECT \"id\", \"a\" FROM \"reify_src\" WHERE (SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM \"reify_src\" WHERE \"id\" IS NOT NULL GROUP BY \"id\" HAVING count(*) > 1) THEN 1 ELSE abs(-9223372036854775807 - 1 - count(*) * 0) END FROM \"reify_src\") ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\") RETURNING \"id\" AS \"id\""
		and sql(up([row(1, 100)], sets, [])) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 100) ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\")"
		and sql(up([row(1, 100), row(9, 9)], Nothing, [])) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 100), (9, 9) ON CONFLICT (\"id\") DO NOTHING"
		and sql(up([row(1, 100), [Value(Literal(Int(1))), Default]], sets, [])) == "ERROR: an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite"
		and sql(up([row(1, 100), [Value(Literal(Int(2))), Default]], sets, [])) == "ERROR: an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite"
		and sql(up([row(1, 100), [Value(Literal(Int(1))), Default]], Nothing, [])) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 100) ON CONFLICT (\"id\") DO NOTHING; INSERT INTO \"w\" AS \"t1\" (\"id\") VALUES (1) ON CONFLICT (\"id\") DO NOTHING"
		and sql(up([[Value(Literal(Int(1))), Default], [Value(Literal(Int(2))), Default]], sets, [])) == "WITH \"reify_src\" (\"id\") AS (VALUES (1), (2)) INSERT INTO \"w\" AS \"t1\" (\"id\") SELECT \"id\" FROM \"reify_src\" WHERE (SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM \"reify_src\" WHERE \"id\" IS NOT NULL GROUP BY \"id\" HAVING count(*) > 1) THEN 1 ELSE abs(-9223372036854775807 - 1 - count(*) * 0) END FROM \"reify_src\") ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\")"
}

# `Sql.Numeric` has its own text (03 R411): a column with or without
# `Def.numeric`, and a captured value; `Dec`'s form keeps `dec_refused`.
expect {
	numeric = |ty| Ddl(CreateTable({ schema: "", name: "n", if_absent: Bool.False, columns: [{ name: "v", ty, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] }))
	why = "ERROR: `Sql.Numeric` (SQLite has no exact decimal type; store an I64 in fixed units, or use another dialect) has no form on sqlite"
	sql(numeric(Numeric({ precision: 0, scale: 0 }))) == why
		and sql(numeric(Numeric({ precision: 12, scale: 2 }))) == why
		and sql(numeric(Numeric({ precision: 39, scale: 18 }))) == "ERROR: ${Sqlite.dec_refused} has no form on sqlite"
		and sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Slot({ at: 0, ty: Numeric({ precision: 0, scale: 0 }) }) }] })) == why
}
