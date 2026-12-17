## The DuckDB dialect (2.0.1, pinned). Built only from the
## public `Sql`, `Dialect` and `Ast` surface, as a third-party dialect would be.
##
## The package is a query builder only for DuckDB: it writes the SQL,
## the types and the migrations; the application gives the `Dialect.Driver`.
## The spelling is PostgreSQL's (`Dialect.standard`) with these lowerings:
## `$N::T` placeholders, a list parameter through a JSON cast, `strlen` for a
## byte count, UTC forms of the time keywords, the repeated-key guard of an
## upsert, and DuckDB's DDL (sequences for identity columns, no
## foreign key actions, no partial index, the `Copy` plan).
import Sql
import Dialect
import Ast
import Postgres
import Sqlite
import Render
import Batch

Duckdb :: {}.{

	## The capabilities of DuckDB 2.0.1. `extra` adds a plugin's. No `row_locks`
	## and no `savepoints`. `schemas`: `Sql.table_in`, without a foreign key to another schema or a move.
	Caps(extra) : { duckdb : {}, returning : {}, distinct_on : {}, right_join : {}, on_conflict : {}, schemas : {}, ..extra }

	## The database type of an application with no plugins: `Duck : Duckdb.Db({})`.
	Db(extra) : Sql.Db(Duckdb.Plain, Duckdb.Caps(extra))

	## Placeholders are `$N::T`: the compiler writes the cast itself
	## (`typed_placeholder` is false), so that a list parameter can be cast
	## from JSON.
	spec : Dialect.Spec
	spec = {
		name: "duckdb",
		quote_ident: Dialect.sql_ident,
		placeholder: |k| "$${(k + 1).to_str()}",
		typed_placeholder: Bool.False,
		literal: Duckdb.literal,
		null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" },
		compiler: Duckdb.compiler,
		adapter: {
			begin_atomic: "BEGIN",
			begin: |m| Ok(Duckdb.begin(m)),
			list_param: JsonArray,
			default_in_values: Bool.True,
			max_params: 65535,
			# DuckDB has no SAVEPOINT; any error aborts the whole transaction, so
			# an inline `atomic()` stays all or nothing (19 G44, 03 R119).
			savepoints: NoSavepoints,
			# The COMMIT of an aborted transaction succeeds and keeps nothing (03 R134).
			error_aborts: Bool.True,
			# Two captured rows with one upsert key: the first is kept with no
			# error, so `Batch.expand` refuses them (03 R147).
			repeated_upsert_key: KeepsFirst,
			# An upsert of several rows returns its rows in no fixed order (03 R150).
			upsert_returning_in_order: Bool.False,
		},
		migrations: {
			transactional_ddl: Bool.True,
			alter: Copy,
			sequence_in_schema: Bool.True,
			rebuild_outside: { before: [], after: [] },
			drop_dependents: Bool.False,
			identity: Sequence,
			# One writer process per file; two connections of one process meet a
			# write-write conflict on the history row and retry (03 R118).
			lock: { poll: Err(None), in_tx: [] },
			catalog: Duckdb.catalog,
		},
		capabilities: ["duckdb", "returning", "distinct_on", "right_join", "on_conflict", "schemas"],
		# `Postgres.Timestamptz` is DuckDB's `TIMESTAMPTZ`, an instant (03 R123).
		types: Postgres.spec.types,
		functions: Postgres.spec.?functions ?? [],
		# `TIMESTAMPTZ` text is read in the session's time zone (19 §4).
		on_connect: ["SET TimeZone = 'UTC'"],
		classify: Duckdb.classify,
		# A captured `Sql.Numeric` is `DECIMAL(38, 18)`, the widest form (03 R407).
		numeric_any: { precision: 38, scale: 18 },
	}

	## The `BEGIN` of `conn.transaction!`. DuckDB has snapshot isolation only,
	## so `isolation` is ignored; a read-only transaction is
	## `BEGIN TRANSACTION READ ONLY`.
	begin : Dialect.TxMode -> Dialect.TxStart
	begin = |m| { begin: if (m.read_only) "BEGIN TRANSACTION READ ONLY" else "BEGIN", enter: [], leave: [] }

	## DuckDB's classification: the driver puts the
	## error type in `code` (`Constraint Error`) and the rest in `message`;
	## both are read with ASCII case ignored. No form names the constraint, so
	## `Unique` has `""`.
	##
	## The fields of `info` that the driver left empty are filled from the
	## English message, never over the driver's: a repeated
	## key's columns (`column` `a, b`, `detail` `Duplicate key "a: 1, b: x"`),
	## a foreign key's columns as the message names them (`detail` the whole
	## sentence), a check's table (`detail` `CHECK((age > 0))`), a not-null
	## column's table and name. A value with `, ` or `: ` in it can make the
	## columns of a key wrong; the class is still right.
	classify : Dialect.ServerFailure -> Dialect.ServerError
	classify = |f| {
		info = Dialect.info_of(f)
		code = f.code.with_ascii_lowercased()
		text = f.message.with_ascii_lowercased()
		if code == "constraint error" {
			if text.contains("duplicate key") {
				# `Duplicate key "id: 1" violates primary key constraint.`
				detail = match f.message.split_last("\" ") {
					Ok(x) if x.before.contains("key \"") => "${x.before}\""
					_ => ""
				}
				Unique({ constraint: "", info: fill(info, { table: "", column: key_columns(f.message), constraint: "", detail }) })
			} else if text.contains("foreign key") {
				# `Violates foreign key constraint because key "id: 9" does not exist in the referenced table`
				ForeignKey({ constraint: "", info: fill(info, { table: "", column: key_columns(f.message), constraint: "", detail: f.message }) })
			} else if text.contains("check constraint") {
				# `CHECK constraint failed on table "a" with expression CHECK((age > 0))`
				table = match f.message.split_first("table \"") {
					Ok(x) => x.after.split_first("\" ").map_ok(|y| y.before) ?? ""
					Err(_) => ""
				}
				detail = f.message.split_first(" with expression ").map_ok(|x| x.after) ?? ""
				Check({ constraint: "", info: fill(info, { table, column: "", constraint: "", detail }) })
			} else if text.contains("not null") {
				# `NOT NULL constraint failed: a.n`
				(table, cname) = match f.message.split_last(": ") {
					Ok(x) =>
						match x.after.split_last(".") {
							Ok(y) => (y.before, y.after)
							Err(_) => ("", x.after)
						}
					Err(_) => ("", "")
				}
				filled = fill(info, { table, column: cname, constraint: "", detail: "" })
				NotNull({ column: filled.column, info: filled })
			} else {
				Other(info)
			}
		} else if code == "transactioncontext error" and text.contains("failed to commit") and text.contains("duplicate key") {
			# Two transactions that insert one key: the second COMMIT fails (20 Q-12.2.2).
			Unique({ constraint: "", info })
		} else if code == "transactioncontext error" and text.contains("conflict") {
			Serialization({ info: info })
		} else {
			Other(info)
		}
	}

	## The catalog that `verify!` reads: `duckdb_tables()`,
	## `duckdb_columns()`, `duckdb_constraints()` and `duckdb_indexes()` of
	## the current database, every schema but `information_schema` and
	## `pg_catalog`; `current` is `current_schema()`. A native enum
	## column has its type's name. The catalog shows no identity (a
	## sequence default) and no foreign key action.
	catalog : Dialect.Catalog
	catalog = Dialect.Catalog.from({ requests: catalog_requests, read: |replies| Ok(live_tables(replies)), column_type: catalog_type, reports: { identity: Bool.False, strict: Bool.False } })

	## The standard renderer with DuckDB's differences.
	compiler : Dialect.Compiler
	compiler = {
		..Dialect.standard,
		stmt: |r, s| match s {
			Insert(x) => insert(r, x)
			_ => (Dialect.standard.stmt)(r, s)
		},
		expr: |r, e| match e {
			# A list is bound as one JSON array text (`list_param: JsonArray`):
			# DuckDB reads `'{..}'` as no list, and only its JSON cast reads
			# every element form (03 R420).
			Slot({ ty: ArrayOf(item), .. }) => Ok(cat([t("CAST(CAST("), (Dialect.standard.expr)(r, e)?, t(" AS JSON) AS "), r.sql_type(ArrayOf(item))?, t(")")]))
			Slot(s) => typed(r, e, s.ty)
			Extra(x) => typed(r, e, x.ty)
			# A list bound as one JSON text (20 P4): `$1` is the bare placeholder.
			InSlot(i) => {
				mark = (Dialect.standard.expr)(r, Slot({ at: i.at, ty: ArrayOf(i.item) }))?
				Ok(cat([t("("), r.expr(i.value)?, t(" IN (SELECT unnest(CAST(CAST("), mark, t(" AS JSON) AS "), r.sql_type(ArrayOf(i.item))?, t("))))")]))
			}
			# A nested list (03 R250).
			Call({ name: "json_list", args: [Scalar(Select(q))], distinct: _ }) => Dialect.json_list(r, q, Duckdb)
			# DuckDB's `octet_length` takes a BLOB only; `strlen` counts UTF-8 bytes (19 G16).
			Call({ name: "octet_length", args: [x], distinct: Bool.False }) => Ok(cat([t("strlen("), r.expr(x)?, t(")")]))
			# Not the session time zone (19 §4, 20 P8).
			Keyword(k) => {
				to = match k {
					CurrentTimestamp => "TIMESTAMP"
					CurrentDate => "DATE"
					CurrentTime => "TIME"
					NewUuid => return Ok(t("gen_random_uuid()"))
				}
				Ok(t("CAST(now() AT TIME ZONE 'UTC' AS ${to})"))
			}
			_ => (Dialect.standard.expr)(r, e)
		},
		sql_type: |r, ty| match ty {
			Text | Varchar(_) => Ok(t("VARCHAR"))
			Double => Ok(t("DOUBLE"))
			Numeric(n) if n.precision == 0 => Err(NoForm({ what: Dialect.numeric_refused, dialect: r.dialect() }))
			# DuckDB's widest DECIMAL has 38 digits. `Dec` is `(39, 18)`, which
			# keeps the form `DECIMAL(38, 18)` (20 integer digits, 19 §2.5); any
			# other precision above 38 is refused, not clamped (03 R406).
			Numeric({ precision: 39, scale: 18 }) => Ok(t("DECIMAL(38, 18)"))
			Numeric(n) if n.precision > 38 => Err(NoForm({ what: "`DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()})` (the most precision is 38: `Def.numeric`)", dialect: r.dialect() }))
			Numeric(n) => Ok(t("DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()})"))
			Bytes => Ok(t("BLOB"))
			Jsonb => Ok(t("JSON"))
			_ => (Dialect.standard.sql_type)(r, ty)
		},
		ddl: |r, d| match d {
			CreateTable(x) => {
				constraints = x.constraints.map_try(|k| fk_action(r, x.schema, k))?
				(Dialect.standard.ddl)(r, CreateTable({ ..x, constraints }))
			}
			CreateSnapTable(x) if x.constraints.any(|k| k.kind == ForeignKey and k.ref_schema != x.schema) => Err(NoForm({ what: other_schema_fk, dialect: r.dialect() }))
			CreateIndex(x) if x.filter.is_ok() => Err(NoForm({ what: "a partial index (an index with a filter)", dialect: r.dialect() }))
			CreateSnapTable(x) => (Dialect.standard.ddl)(r, CreateSnapTable({ ..x, columns: x.columns.map(|c| sequence_column(x.schema, x.name, c)) }))
			AlterColumn({ change: DropIdentity, .. }) | AlterColumn({ change: AddIdentity, .. }) => Err(NoForm({ what: "a change of an identity column in place", dialect: r.dialect() }))
			AddConstraint(_) | DropConstraint(_) | RenameConstraint(_) => Err(NoForm({ what: "ALTER TABLE .. ADD, DROP or RENAME CONSTRAINT", dialect: r.dialect() }))
			RenameIndex(_) => Err(NoForm({ what: "ALTER INDEX .. RENAME", dialect: r.dialect() }))
			# DuckDB 2.0.1 has no `ALTER TABLE .. SET SCHEMA` (03 R403).
			SetSchema(_) => Err(NoForm({ what: "moving a table to another schema (DuckDB has no ALTER TABLE .. SET SCHEMA)", dialect: r.dialect() }))
			# The sequence of an identity column of a table of a schema is in
			# that schema: its name is `<schema>.<table>_<column>_seq`, as
			# `nextval` reads it (`Dialect.sequence_name_in`).
			CreateSequence(x) => Ok(cat([t("CREATE SEQUENCE "), sequence_ident(r, x.name)?]))
			DropSequence(x) => Ok(cat([t("DROP SEQUENCE "), sequence_ident(r, x.name)?]))
			_ => (Dialect.standard.ddl)(r, d)
		},
	}

	## A literal: booleans as `TRUE` and `FALSE`, bytes as a `BLOB` with `\x` escapes.
	literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
	literal = |l| match l {
		Bytes(b) => Ok(t("'${b.map(|x| "\\x${Dialect.hex([x])}").fold("", Str.concat)}'::BLOB"))
		_ => Postgres.literal(l)
	}

	## The config of DuckDB with these plugins. Call it in a top-level constant,
	## so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Duckdb.spec, plugins)

	## As `config`, with the table shapes that plugin transforms see (`Sql.shape`).
	config_with : List(Dialect.Plugin), List(Dialect.TableShape) -> Sql.Config
	config_with = |plugins, tables| Sql.config_with(Duckdb.spec, plugins, tables)

	## `U128` columns as `UHUGEINT`, which holds exactly 0 to 2^128 - 1.
	## Comparisons only; capability `u128`: `Duckdb.Caps({ u128 : {} })`.
	u128 : Dialect.Plugin
	u128 = Dialect.u128({ dialect: "duckdb", name: "u128", sql_type: Named("UHUGEINT"), checks: [], ddl: [], stored: Digits })

	## DuckDB with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Duckdb.plain_config
	}

	plain_config : Sql.Config
	plain_config = Duckdb.config([])
}

t : Str -> Dialect.Pieces
t = |s| Dialect.Pieces.text(s)

## The fields of `info` the driver left empty, from the message.
fill : Dialect.ServerInfo, { table : Str, column : Str, constraint : Str, detail : Str } -> Dialect.ServerInfo
fill = |info, more| {
	or_else = |given, found| if (given.is_empty()) found else given
	{
		..info,
		table: or_else(info.table, more.table),
		column: or_else(info.column, more.column),
		constraint: or_else(info.constraint, more.constraint),
		detail: or_else(info.detail, more.detail),
	}
}

## The columns of the key that a constraint message quotes, `key "a: 1, b: x"`:
## `a, b`; "" when it quotes none.
key_columns : Str -> Str
key_columns = |message| match message.split_first("key \"") {
	Ok(x) => {
		quoted = x.after.split_last("\"").map_ok(|y| y.before) ?? x.after
		names = quoted.split_on(", ").keep_oks(|part| part.split_first(": ").map_ok(|y| y.before)).keep_if(|n| !n.is_empty() and !n.contains(" "))
		Str.join_with(names, ", ")
	}
	Err(_) => ""
}

cat : List(Dialect.Pieces) -> Dialect.Pieces
cat = |ps| Dialect.Pieces.concat(ps)

## A placeholder with its cast, `$1::BIGINT`.
typed : Dialect.Renderer, Ast.Expr, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
typed = |r, e, ty| Ok(cat([(Dialect.standard.expr)(r, e)?, t("::"), r.sql_type(ty)?]))

## What DuckDB 2.0.1 refuses: "Creating foreign keys across different
## schemas or catalogs is not supported".
other_schema_fk : Str
other_schema_fk = "a foreign key to a table of another schema (DuckDB: not supported)"

## A sequence's name, `"s"."t_id_seq"` when it has a schema (`s.t_id_seq`).
sequence_ident : Dialect.Renderer, Str -> Try(Dialect.Pieces, Dialect.RenderError)
sequence_ident = |r, name| match name.split_first(".") {
	Ok(x) => r.qualified(x.before, x.after)
	Err(_) => r.ident(name)
}

## DuckDB has only `NO ACTION` and `RESTRICT`, which act the same with no
## deferred checks: `RESTRICT` is written `NO ACTION`, the others are refused,
## on delete and on update, and so is a deferrable key.
## A foreign key to a table of another schema is refused.
fk_action : Dialect.Renderer, Str, Ast.TableConstraint -> Try(Ast.TableConstraint, Dialect.RenderError)
fk_action = |r, schema, k| match k {
	ForeignKey(f) if f.schema != schema => Err(NoForm({ what: other_schema_fk, dialect: r.dialect() }))
	ForeignKey(f) => {
		match f.deferrable {
			NotDeferrable => {}
			Deferrable | InitiallyDeferred => return Err(NoForm({ what: "a deferrable foreign key (DuckDB checks a foreign key at each statement)", dialect: r.dialect() }))
		}
		Ok(ForeignKey({ ..f, on_delete: duck_action(r, "DELETE", f.on_delete)?, on_update: duck_action(r, "UPDATE", f.on_update)? }))
	}
	other => Ok(other)
}

## An action of a foreign key on DuckDB, for `ON <event>`: `NO ACTION`, or refused.
duck_action : Dialect.Renderer, Str, Ast.RefAction -> Try(Ast.RefAction, Dialect.RenderError)
duck_action = |r, event, a| match a {
	NoAction | Restrict => Ok(NoAction)
	Cascade => Err(NoForm({ what: "ON ${event} CASCADE", dialect: r.dialect() }))
	SetNull => Err(NoForm({ what: "ON ${event} SET NULL", dialect: r.dialect() }))
	SetDefault => Err(NoForm({ what: "ON ${event} SET DEFAULT", dialect: r.dialect() }))
}

## An identity column of a snapshot as DuckDB's sequence default: the canonical `GENERATED BY DEFAULT AS IDENTITY` becomes
## `DEFAULT (nextval('<t>_<c>_seq'))`. A copy's new table (`<t>_reify_new`) uses the sequence of the table it replaces.
sequence_column : Str, Str, Ast.SnapColumn -> Ast.SnapColumn
sequence_column = |schema, table, c|
	if c.identity {
		seq = Dialect.sequence_name_in(schema, table.drop_suffix("_reify_new"), c.name)
		{ ..c, text: "${c.text.replace_first(" GENERATED BY DEFAULT AS IDENTITY", "")} DEFAULT (nextval(${Dialect.sql_string(seq) ?? "''"}))" }
	} else {
		c
	}

## An upsert with `DO UPDATE` and more than one source row: DuckDB applies the
## first of two rows with one key and gives no error, where PostgreSQL fails.
## The source becomes the CTE `reify_src`, and the `SELECT`
## from it is guarded so that a repeated key fails on both engines.
## A `NULL` key never conflicts, so it is not counted.
insert : Dialect.Renderer, Ast.Insert -> Try(Dialect.Pieces, Dialect.RenderError)
insert = |r, x| match x.conflict {
	# The rows of a multi-row upsert come back in no fixed order (03 R150, 20 F-12.2b.1).
	Ok(c) if guarded(c, x.rows) and !x.returning.is_empty() and given_rows(x.rows) =>
		Err(NoForm({ what: "an upsert of several rows with RETURNING; give the rows as a list", dialect: r.dialect() }))
	Ok(c) if guarded(c, x.rows) => {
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
		guard = cat([t("(SELECT CASE WHEN count(*) = count(DISTINCT ("), keys, t(")) THEN TRUE ELSE error('reify: ON CONFLICT DO UPDATE would change one row twice') END FROM "), src, t(" WHERE "), present, t(")")])
		ctes = x.ctes.map_try(|q| cte(r, q))?
		mine = cat([src, t(" ("), cols, t(") AS ("), body, t(")")])
		recursive = if (x.ctes.any(|q| q.recursive)) "RECURSIVE " else ""
		prefix = cat([t("WITH ${recursive}"), Dialect.Pieces.join(ctes.append(mine), ", "), t(" ")])
		Ok(cat([prefix, t("INSERT INTO "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?, t(" ("), cols, t(") SELECT "), cols, t(" FROM "), src, t(" WHERE "), guard, conflict(r, c)?, returning(r, x)?]))
	}
	_ => (Dialect.standard.stmt)(r, Insert(x))
}

## Rows given in the statement (`VALUES`), which have an input order.
given_rows : [Values(List(List(Ast.Cell))), Query(Ast.Stmt), DefaultValues] -> Bool
given_rows = |rows| match rows {
	Values(_) => Bool.True
	Query(_) | DefaultValues => Bool.False
}

## `DO UPDATE` with more than one source row: a multi-row `VALUES`, or a query.
guarded : Ast.Conflict, [Values(List(List(Ast.Cell))), Query(Ast.Stmt), DefaultValues] -> Bool
guarded = |c, rows| if (c.target.is_empty()) Bool.False else match (c.action, rows) {
	(Set(_), Values(rs)) => rs.len() > 1
	(Set(_), Query(_)) => Bool.True
	_ => Bool.False
}

## A cell of a guarded upsert. `DEFAULT` has no meaning in a CTE, and the
## compiler does not know the column's default.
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

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |text, columns| { sql: text, params: [], columns, returns_rows: Bool.True }

## The tables of the current database, of every schema but DuckDB's own;
## DuckDB lists its own views in `duckdb_columns()` too.
here : Str
here = "${user_schemas} AND NOT internal"

user_schemas : Str
user_schemas = "database_name = current_database() AND schema_name NOT IN ('information_schema', 'pg_catalog')"

## A column's type, with an `ENUM(..)` written as the name of the enum type
## of `duckdb_types()` with the same labels: the catalog writes a
## native enum column with its labels, the snapshot with the type's name.
## Of two such types, the one of the table's schema, then the first by name.
column_type : Str
column_type = "COALESCE((SELECT ty.type_name FROM duckdb_types() AS ty WHERE ty.database_name = current_database() AND ty.logical_type = 'ENUM' AND NOT ty.internal AND concat('ENUM(', array_to_string(list_transform(ty.labels, lambda x: concat(chr(39), replace(x, chr(39), chr(39) || chr(39)), chr(39))), ', '), ')') = c.data_type ORDER BY ty.schema_name <> c.schema_name, ty.type_name LIMIT 1), c.data_type)"

catalog_requests : List(Dialect.Request)
catalog_requests = [
	rows_request("SELECT schema_name AS \"schema\", table_name AS \"table\", schema_name = current_schema() AS \"current\" FROM duckdb_tables() WHERE ${here} ORDER BY 1, 2", ["schema", "table", "current"]),
	rows_request("SELECT c.schema_name AS \"schema\", c.table_name AS \"table\", c.column_name AS \"column\", ${column_type} AS \"type\", NOT c.is_nullable AS \"not_null\", COALESCE(c.column_default, '') AS \"default\" FROM duckdb_columns() AS c JOIN duckdb_tables() AS t ON t.table_oid = c.table_oid WHERE t.database_name = current_database() AND t.schema_name NOT IN ('information_schema', 'pg_catalog') AND NOT t.internal ORDER BY c.schema_name, c.table_name, c.column_index", ["schema", "table", "column", "type", "not_null", "default"]),
	# A foreign key references a table of its own schema (DuckDB refuses others).
	rows_request("SELECT schema_name AS \"schema\", table_name AS \"table\", constraint_type AS \"kind\", array_to_string(constraint_column_names, ',') AS \"columns\", COALESCE(referenced_table, '') AS \"ref_table\", array_to_string(referenced_column_names, ',') AS \"ref_columns\" FROM duckdb_constraints() WHERE ${user_schemas} AND constraint_type IN ('PRIMARY KEY', 'UNIQUE', 'FOREIGN KEY') ORDER BY 1, 2, constraint_index", ["schema", "table", "kind", "columns", "ref_table", "ref_columns"]),
	rows_request("SELECT schema_name AS \"schema\", table_name AS \"table\", index_name AS \"name\" FROM duckdb_indexes() WHERE ${user_schemas} ORDER BY 1, 2, 3", ["schema", "table", "name"]),
	rows_request("SELECT schema_name AS \"schema\", table_name AS \"table\", constraint_name AS \"name\", expression AS \"check\" FROM duckdb_constraints() WHERE ${user_schemas} AND constraint_type = 'CHECK' ORDER BY 1, 2, 3", ["schema", "table", "name", "check"]),
]

## The live tables of the replies of `catalog_requests`. A foreign key's
## action is not in the catalog; DuckDB has only `NO ACTION`.
live_tables : List(Dialect.Reply) -> List(Dialect.LiveTable)
live_tables = |replies| {
	rows = |k| replies.get(k).map_ok(|x| x.rows) ?? []
	columns = rows(1)
	keys = rows(2)
	indexes = rows(3)
	checks = rows(4)
	split = |s| if (s == "") [] else s.split_on(",")
	rows(0).map(
		|tr| {
			schema = Dialect.cell_text(tr, "schema")
			name = Dialect.cell_text(tr, "table")
			mine = |list| list.keep_if(|x| Dialect.cell_text(x, "table") == name and Dialect.cell_text(x, "schema") == schema)
			{
				schema,
				current: Dialect.cell_bool(tr, "current"),
				name,
				strict: Bool.False,
				columns: mine(columns).map(|x| { name: Dialect.cell_text(x, "column"), ty: Dialect.cell_text(x, "type"), not_null: Dialect.cell_bool(x, "not_null"), identity: Bool.False, default: Dialect.cell_text(x, "default") }),
				checks: mine(checks).map(|x| { name: Dialect.cell_text(x, "name"), text: Dialect.cell_text(x, "check") }),
				keys: mine(keys).map(
					|x| {
						kind = match Dialect.cell_text(x, "kind") {
							"PRIMARY KEY" => PrimaryKey
							"UNIQUE" => Unique
							_ => ForeignKey
						}
						key = Dialect.plain_key(kind, split(Dialect.cell_text(x, "columns")))
						# DuckDB has only `NO ACTION` (written for `RESTRICT` too).
						match kind {
							ForeignKey => { ..key, ref_schema: schema, ref_table: Dialect.cell_text(x, "ref_table"), ref_columns: split(Dialect.cell_text(x, "ref_columns")), on_delete: "NO ACTION", on_update: "NO ACTION" }
							_ => key
						}
					},
				),
				indexes: mine(indexes).map(|x| Dialect.cell_text(x, "name")),
			}
		},
	)
}

## A snapshot type as `duckdb_columns()` writes it.
catalog_type : Str -> Str
catalog_type = |ty| match ty {
	"REAL" => "FLOAT"
	"TIMESTAMPTZ" => "TIMESTAMP WITH TIME ZONE"
	"TEXT" => "VARCHAR"
	_ => if (ty.starts_with("DECIMAL(")) ty.replace_each(", ", ",") else ty
}

Duck : Duckdb.Db({})

users : Sql.Table(Duck, { id : I64 })
users = Sql.table("users")

## The finished text of one statement, or the error's message.
sql : Ast.Stmt -> Str
sql = |s| match prepared(s).to_sql() {
	Ok([step]) => step.sql
	Ok(steps) => Str.join_with(steps.map(|x| x.sql), "; ")
	Err(Db(Unsupported(why))) => "ERROR: ${why}"
	Err(_) => "ERROR"
}

prepared : Ast.Stmt -> Sql.Prepared(Duck, {})
prepared = |s| Sql.from_ast(s, |_| Err(NotFound))

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

read : Ast.Expr -> Ast.Stmt
read = |filter| Select({ ..Ast.select, outputs: [{ alias: "id", value: col("id") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

column : Str, Ast.SqlType -> Ast.ColumnDef
column = |name, ty| { name, ty, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }

expect (Duckdb.spec.placeholder)(0) == "$1"
expect Sql.config_of(users).spec().name == "duckdb"
expect Sql.config_of(users).capabilities() == ["duckdb", "returning", "distinct_on", "right_join", "on_conflict", "schemas"]

# Placeholders: `$N::T`, numbered densely by first use; DuckDB's type names.
expect sql(read(And([Compare({ op: Lt, left: Slot({ at: 1, ty: BigInt }), right: col("a") }), Compare({ op: Gt, left: Slot({ at: 0, ty: Text }), right: col("b") }), Compare({ op: Eq, left: col("c"), right: Slot({ at: 1, ty: BigInt }) }), Compare({ op: Eq, left: col("d"), right: Slot({ at: 2, ty: Bytes }) }), Compare({ op: Eq, left: col("e"), right: Slot({ at: 3, ty: Numeric({ precision: 39, scale: 18 }) }) })]))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (($1::BIGINT < \"t1\".\"a\") AND ($2::VARCHAR > \"t1\".\"b\") AND (\"t1\".\"c\" = $1::BIGINT) AND (\"t1\".\"d\" = $3::BLOB) AND (\"t1\".\"e\" = $4::DECIMAL(38, 18)))"

# A list parameter is one JSON text, cast to a list (20 P4); the plan keeps the list type.
expect sql(read(InSlot({ value: col("a"), at: 0, item: Text }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (\"t1\".\"a\" IN (SELECT unnest(CAST(CAST($1 AS JSON) AS VARCHAR[]))))"
expect prepared(read(InSlot({ value: col("a"), at: 0, item: BigInt }))).to_sql().map_ok(|steps| steps.map(|s| s.plan)) == Ok([[{ from: Input(0), ty: ArrayOf(BigInt) }]])

# Null lowering: the long forms.
expect sql(read(Not(Compare({ op: MaybeEq, left: col("a"), right: col("c") })))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (NOT (\"t1\".\"a\" IS NOT DISTINCT FROM \"t1\".\"c\"))"

# Literals; a byte count is `strlen`; the time keywords in UTC.
expect {
	lit = |l| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Literal(l) }] }))
	lit(Bool(Bool.True)) == "SELECT TRUE AS \"v\"" and lit(Bytes([0, 255, 39])) == "SELECT '\\x00\\xff\\x27'::BLOB AS \"v\"" and lit(Text("it's")) == "SELECT 'it''s' AS \"v\""
}
expect sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Call({ name: "octet_length", args: [Literal(Text("é"))], distinct: Bool.False }) }] })) == "SELECT strlen('é') AS \"v\""
expect sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Keyword(CurrentTimestamp) }] })) == "SELECT CAST(now() AT TIME ZONE 'UTC' AS TIMESTAMP) AS \"v\""

# No row locks (19 §1.1).
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: Update, of: [], wait: Wait }] })) == "ERROR: a row lock needs the capability `row_locks`, which this duckdb database type does not declare"

# DDL: DuckDB's types; RESTRICT is NO ACTION, CASCADE is refused; no partial index (19 G38, G39).
expect sql(Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: [column("s", Text), column("f", Double), column("d", Numeric({ precision: 39, scale: 18 })), column("b", Bytes), column("j", Jsonb), column("z", TimestampTz)], constraints: [] }))) == "CREATE TABLE \"k\" (\"s\" VARCHAR NOT NULL, \"f\" DOUBLE NOT NULL, \"d\" DECIMAL(38, 18) NOT NULL, \"b\" BLOB NOT NULL, \"j\" JSON NOT NULL, \"z\" TIMESTAMPTZ NOT NULL)"
expect {
	fk = |action| Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: action, on_update: NoAction, deferrable: NotDeferrable })] }))
	sql(fk(Restrict)) == "CREATE TABLE \"c\" (\"p\" BIGINT NOT NULL, CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\") ON DELETE NO ACTION ON UPDATE NO ACTION)"
		and sql(fk(Cascade)) == "ERROR: ON DELETE CASCADE has no form on duckdb"
}
# On update as on delete: RESTRICT is NO ACTION, and the others are refused. No deferral (27 K6).
expect {
	fk = |on_update, deferrable| sql(Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_link", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: NoAction, on_update, deferrable })] })))
	fk(Restrict, NotDeferrable) == "CREATE TABLE \"c\" (\"p\" BIGINT NOT NULL, CONSTRAINT \"c_link\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\") ON DELETE NO ACTION ON UPDATE NO ACTION)"
		and fk(Cascade, NotDeferrable) == "ERROR: ON UPDATE CASCADE has no form on duckdb"
		and fk(SetNull, NotDeferrable) == "ERROR: ON UPDATE SET NULL has no form on duckdb"
		and fk(NoAction, InitiallyDeferred) == "ERROR: a deferrable foreign key (DuckDB checks a foreign key at each statement) has no form on duckdb"
}
expect sql(Ddl(CreateIndex({ schema: "", name: "i", table: "t", unique: Bool.False, keys: [Column({ source: "", name: "a" })], filter: Ok(Literal(Bool(Bool.True))) }))) == "ERROR: a partial index (an index with a filter) has no form on duckdb"

# `Def.numeric` (03 R406): `DECIMAL(p, s)` up to 38; `(39, 18)` is `Dec`'s
# `DECIMAL(38, 18)`; another precision above 38 is refused, not clamped.
expect {
	ty = |p, s| sql(Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: [column("d", Numeric({ precision: p, scale: s }))], constraints: [] })))
	ty(30, 2) == "CREATE TABLE \"k\" (\"d\" DECIMAL(30, 2) NOT NULL)"
		and ty(38, 38) == "CREATE TABLE \"k\" (\"d\" DECIMAL(38, 38) NOT NULL)"
		and ty(39, 18) == "CREATE TABLE \"k\" (\"d\" DECIMAL(38, 18) NOT NULL)"
		and ty(40, 2) == "ERROR: `DECIMAL(40, 2)` (the most precision is 38: `Def.numeric`) has no form on duckdb"
		and ty(39, 2) == "ERROR: `DECIMAL(39, 2)` (the most precision is 38: `Def.numeric`) has no form on duckdb"
}

# A captured `Sql.Numeric` (precision 0) is `DECIMAL(38, 18)` (03 R407), and
# the plan carries that form for the bind check.
expect sql(read(Compare({ op: Gt, left: col("a"), right: Slot({ at: 0, ty: Numeric({ precision: 0, scale: 0 }) }) }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (\"t1\".\"a\" > $1::DECIMAL(38, 18))"

# A list value is bound as JSON text and cast through JSON (03 R420).
expect sql(read(Compare({ op: Eq, left: col("a"), right: Slot({ at: 0, ty: ArrayOf(Text) }) }))) == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE (\"t1\".\"a\" = CAST(CAST($1 AS JSON) AS VARCHAR[]))"
expect prepared(read(Compare({ op: Eq, left: col("a"), right: Slot({ at: 0, ty: ArrayOf(BigInt) }) }))).to_sql().map_ok(|steps| steps.map(|s| s.plan)) == Ok([[{ from: Input(0), ty: ArrayOf(BigInt) }]])

# Schemas (03 R402, R403): qualified names; `CREATE SCHEMA`; no move to
# another schema; no foreign key to a table of another schema; the sequence
# of an identity column in the table's schema.
expect sql(Ddl(CreateSchema({ name: "app" }))) == "CREATE SCHEMA IF NOT EXISTS \"app\""
expect sql(Ddl(SetSchema({ schema: "app", table: "t", to: "audit" }))) == "ERROR: moving a table to another schema (DuckDB has no ALTER TABLE .. SET SCHEMA) has no form on duckdb"
expect sql(Ddl(CreateSequence({ name: "app.t_id_seq" }))) == "CREATE SEQUENCE \"app\".\"t_id_seq\"" and sql(Ddl(DropSequence({ name: "t_id_seq" }))) == "DROP SEQUENCE \"t_id_seq\""
expect Dialect.sequence_name_in("app", "t", "id") == "app.t_id_seq" and Dialect.sequence_name_in("", "t", "id") == "t_id_seq"
expect {
	fk = |home, there| Ddl(CreateTable({ schema: home, name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: there, table: "p", ref_columns: ["id"], on_delete: NoAction, on_update: NoAction, deferrable: NotDeferrable })] }))
	sql(fk("app", "app")) == "CREATE TABLE \"app\".\"c\" (\"p\" BIGINT NOT NULL, CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"app\".\"p\" (\"id\") ON DELETE NO ACTION ON UPDATE NO ACTION)"
		and sql(fk("app", "")) == "ERROR: a foreign key to a table of another schema (DuckDB: not supported) has no form on duckdb"
		and sql(fk("", "app")) == "ERROR: a foreign key to a table of another schema (DuckDB: not supported) has no form on duckdb"
}
expect {
	fk = { key: "c_p_fkey", kind: ForeignKey, text: "CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\")", columns: ["p"], ref_schema: "", ref_table: "p", ref_columns: ["id"], refs: "\"p\" (\"id\")", on_delete: "NO ACTION", on_update: "NO ACTION", deferrable: "" }
	id = { name: "id", text: "\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.True }
	sql(Ddl(CreateSnapTable({ schema: "app", name: "c", columns: [], constraints: [fk], strict: Bool.False }))) == "ERROR: a foreign key to a table of another schema (DuckDB: not supported) has no form on duckdb"
		and sql(Ddl(CreateSnapTable({ schema: "app", name: "items", columns: [id], constraints: [], strict: Bool.False }))) == "CREATE TABLE \"app\".\"items\" (\"id\" BIGINT NOT NULL DEFAULT (nextval('app.items_id_seq')))"
}

# A plan's new table: the canonical identity is a sequence default (19 G36);
# a copy's new table uses the sequence of the table it replaces (03 R132).
expect {
	id = { name: "id", text: "\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.True }
	snap = |name| Ddl(CreateSnapTable({ schema: "", name, columns: [id], constraints: [], strict: Bool.False }))
	sql(snap("items")) == "CREATE TABLE \"items\" (\"id\" BIGINT NOT NULL DEFAULT (nextval('items_id_seq')))"
		and sql(snap("items_reify_new")) == "CREATE TABLE \"items_reify_new\" (\"id\" BIGINT NOT NULL DEFAULT (nextval('items_id_seq')))"
}

# An upsert of several rows is guarded against a repeated key (03 R136); one row is not.
# With RETURNING its rows come back in no fixed order, so it is refused (03 R150).
expect {
	sets = Set([{ column: "a", value: Arith({ op: Add, left: Column({ source: "excluded", name: "a" }), right: col("a") }) }])
	row = |id, a| [Value(Literal(Int(id))), Value(Literal(Int(a)))]
	up = |rows, ret| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values(rows), conflict: Ok({ target: ["id"], action: sets, filter: Err(None) }), returning: ret })
	id_out = [{ alias: "id", value: col("id") }]
	sql(up([row(1, 100), row(9, 9)], [])) == "WITH \"reify_src\" (\"id\", \"a\") AS (VALUES (1, 100), (9, 9)) INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") SELECT \"id\", \"a\" FROM \"reify_src\" WHERE (SELECT CASE WHEN count(*) = count(DISTINCT (\"id\")) THEN TRUE ELSE error('reify: ON CONFLICT DO UPDATE would change one row twice') END FROM \"reify_src\" WHERE \"id\" IS NOT NULL) ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\")"
		and sql(up([row(1, 100), row(9, 9)], id_out)) == "ERROR: an upsert of several rows with RETURNING; give the rows as a list has no form on duckdb"
		and sql(up([row(1, 100)], id_out)) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 100) ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\") RETURNING \"id\" AS \"id\""
		and sql(up([row(1, 100), [Value(Literal(Int(2))), Default]], [])) == "ERROR: an upsert (ON CONFLICT DO UPDATE) of several rows with an absent field has no form on duckdb"
}

# `DO NOTHING` of several rows with RETURNING is one row per step (03 R150, 20 F-12.2b.1).
expect {
	row = |id| [Value(Literal(Int(id))), Value(Literal(Int(0)))]
	ignore = |ret| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values([row(1), row(2)]), conflict: Ok({ target: ["id"], action: Nothing, filter: Err(None) }), returning: ret })
	sql(ignore([{ alias: "id", value: col("id") }])) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 0) ON CONFLICT (\"id\") DO NOTHING RETURNING \"id\" AS \"id\"; INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (2, 0) ON CONFLICT (\"id\") DO NOTHING RETURNING \"id\" AS \"id\""
		and sql(ignore([])) == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 0), (2, 0) ON CONFLICT (\"id\") DO NOTHING"
}

# The check of captured upsert rows (03 R147): the template's `repeat_check`.
up_ins : List(Str), Bool -> Ast.Insert
up_ins = |target, update| {
	action = if (update) Set([{ column: "a", value: Column({ source: "excluded", name: "a" }) }]) else Nothing
	{ ctes: [], schema: "", table: "w", alias: "t1", columns: [], rows: DefaultValues, conflict: Ok({ target, action, filter: Err(None) }), returning: [] }
}

up_fields : List({ name : Str, index : U64, optional : Bool, ty : Ast.SqlType })
up_fields = [{ name: "a", index: 0, optional: Bool.False, ty: BigInt }, { name: "f", index: 1, optional: Bool.False, ty: Double }, { name: "id", index: 2, optional: Bool.True, ty: BigInt }, { name: "k", index: 3, optional: Bool.False, ty: Text }]

check_of : Dialect.Spec, List(Dialect.Plugin), Ast.Insert -> Str
check_of = |spec, plugins, x| check_many(spec, plugins, x, Bool.True)

## The check of a captured record (`many: false`) or list: the function value is not shown.
check_many : Dialect.Spec, List(Dialect.Plugin), Ast.Insert, Bool -> Str
check_many = |spec, plugins, x, many| match Render.template(spec, plugins, [], x, { source: Input(0), many, fields: up_fields }) {
	Ok(tpl) =>
		match tpl.repeat_check {
			Off => "Off"
			AnyTwo(w) => "AnyTwo(${Str.inspect(w)})"
			Keys(k) => "Keys(${Str.inspect(key_places(tpl.columns))}, ${Str.inspect(k.when)})"
		}
	Err(e) => Str.inspect(e)
}

## The places of the columns marked `key`.
key_places : List(Batch.Column) -> List(U64)
key_places = |columns| {
	var $out = []
	var $i = 0
	for c in columns {
		match c.cell {
			Field(f) if f.key => {
				$out = $out.append($i)
			}
			_ => {}
		}
		$i = $i + 1
	}
	$out
}

## A transform that writes the column `tenant` as a value of the connection (`Fixed`).
tenant_plugin : Dialect.Plugin
tenant_plugin = {
	..Dialect.plugin("tenancy", "tenancy"),
	extras: [{ name: "tenant", ty: BigInt }],
	transforms: [
		|_, s| match s {
			Insert(x) =>
				match x.rows {
					Values([row]) => Insert({ ..x, columns: x.columns.append("tenant"), rows: Values([row.append(Value(Extra({ name: "tenant", ty: BigInt })))]) })
					_ => s
				}
			_ => s
		},
	],
}

# DuckDB `Keys` with `Always` (places in the columns a, f, id, k); PostgreSQL
# `Keys` with `Split` (03 R167); `DO NOTHING` `Off`.
expect check_of(Duckdb.spec, [], up_ins(["k"], Bool.True)) == "Keys([3], Always)"
expect check_of(Duckdb.spec, [], up_ins(["k", "a"], Bool.True)) == "Keys([0, 3], Always)"
expect check_of(Postgres.spec, [], up_ins(["k"], Bool.True)) == "Keys([3], Split)"
# SQLite applies the rows in turn (03 R168): `Always`.
expect check_of(Sqlite.spec, [], up_ins(["k"], Bool.True)) == "Keys([3], Always)"
expect check_of(Duckdb.spec, [], up_ins(["k"], Bool.False)) == "Off"
# A single captured record: one row cannot repeat a key (03 R166 (2)).
expect check_many(Duckdb.spec, [], up_ins(["k"], Bool.True), Bool.False) == "Off"
expect check_many(Postgres.spec, [], up_ins(["f"], Bool.True), Bool.False) == "Off"
# A float key, and a key column the insert does not write, cannot be compared.
expect check_of(Duckdb.spec, [], up_ins(["f"], Bool.True)) == "AnyTwo(Always)"
expect check_of(Duckdb.spec, [], up_ins(["z"], Bool.True)) == "AnyTwo(Always)"
expect check_of(Postgres.spec, [], up_ins(["f"], Bool.True)) == "AnyTwo(Split)"
# A `Fixed` tenant column is left out; alone, nothing is left to compare.
expect check_of(Duckdb.spec, [tenant_plugin], up_ins(["tenant", "k"], Bool.True)) == "Keys([3], Always)"
expect check_of(Duckdb.spec, [tenant_plugin], up_ins(["tenant"], Bool.True)) == "AnyTwo(Always)"

## `Batch.expand` of rows `(a, f, id, k)` on the template of `target`, with
## `returning` when `ret`: the statements' count, or the error.
expanded_rows : List(Str), Bool, List(Code.Value) -> Str
expanded_rows = |target, ret, rows| expanded_on(Duckdb.spec, target, ret, rows)

## The same on another dialect.
expanded_on : Dialect.Spec, List(Str), Bool, List(Code.Value) -> Str
expanded_on = |spec, target, ret, rows| {
	x = { ..up_ins(target, Bool.True), returning: if (ret) [{ alias: "a", value: col("a") }] else [] }
	match Render.template(spec, [], [], x, { source: Input(0), many: Bool.True, fields: up_fields }) {
		Ok(tpl) =>
			match Batch.expand(tpl, List(rows), 0) {
				Ok(e) => "${e.steps.len().to_str()} steps"
				Err(why) => why
			}
		Err(e) => Str.inspect(e)
	}
}

key_row : I128, Code.Value, Str -> Code.Value
key_row = |a, id, k| Record([Int(a), Frac(0.5), id, Str(k)])

refused = "reify: ON CONFLICT DO UPDATE would change one row twice"

# Distinct keys: one statement; a repeated key: refused before any statement.
expect expanded_rows(["k"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y")]) == "1 steps"
expect expanded_rows(["k"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y"), key_row(3, Int(3), "x")]) == refused
# Two cells: a repeat needs both; the byte counts keep `1` + `1x` apart from `11` + `x`.
expect expanded_rows(["k", "a"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "x")]) == "1 steps"
expect expanded_rows(["a", "k"], Bool.False, [key_row(1, Int(1), "1x"), key_row(11, Int(2), "x")]) == "1 steps"
expect expanded_rows(["a", "k"], Bool.False, [key_row(1, Int(1), "1:x"), key_row(1, Int(2), "1:x")]) == refused
# A NULL key never conflicts.
expect expanded_rows(["id"], Bool.False, [key_row(1, Tag("Err", []), "x"), key_row(2, Tag("Err", []), "y")]) == "1 steps"
# A key field left out (`DEFAULT`): refused with two rows, not with one.
expect expanded_rows(["id"], Bool.False, [key_row(1, Absent, "x"), key_row(2, Int(2), "y")]) == refused
expect expanded_rows(["id"], Bool.False, [key_row(1, Absent, "x")]) == "1 steps"
# A float key: two rows are refused, one is not.
expect expanded_rows(["f"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y")]) == refused
expect expanded_rows(["f"], Bool.False, [key_row(1, Int(1), "x")]) == "1 steps"
# With RETURNING: one row per step, after the check of all rows (03 R150).
expect expanded_rows(["k"], Bool.True, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y"), key_row(3, Int(3), "z")]) == "3 steps"
expect expanded_rows(["k"], Bool.True, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y"), key_row(3, Int(3), "x")]) == refused

## PostgreSQL with 7 placeholders a statement: one row of `(a, f, id, k)` is 4.
tiny_pg_spec : Dialect.Spec
tiny_pg_spec = { ..Postgres.spec, adapter: { ..Postgres.spec.adapter, max_params: 7 } }

# `Split` (03 R167): one statement is left to the engine; rows split into two
# statements are checked.
expect expanded_on(Postgres.spec, ["k"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "x")]) == "1 steps"
expect expanded_on(tiny_pg_spec, ["k"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "x")]) == refused
expect expanded_on(tiny_pg_spec, ["k"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y")]) == "2 steps"
expect expanded_on(tiny_pg_spec, ["f"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y")]) == refused
expect expanded_on(Postgres.spec, ["f"], Bool.False, [key_row(1, Int(1), "x"), key_row(2, Int(2), "y")]) == "1 steps"

expect Duckdb.begin({ isolation: Serializable, sqlite_mode: Immediate, read_only: Bool.False }) == { begin: "BEGIN", enter: [], leave: [] }
expect Duckdb.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.True }).begin == "BEGIN TRANSACTION READ ONLY"

# Classification by message text, case ignored (20 F-12.0.12, 03 R137), with
# the fields of `info` that the message gives (03 R397, R398; the probe texts).
classified : Str, Str -> Dialect.ServerError
classified = |code, message| Duckdb.classify({ code, message })

with_info : Str, Str, { table : Str, column : Str, detail : Str } -> Dialect.ServerInfo
with_info = |code, message, more| { ..Dialect.info_of({ code, message }), table: more.table, column: more.column, detail: more.detail }

expect {
	m = "Duplicate key \"id: 1\" violates primary key constraint."
	classified("Constraint Error", m) == Unique({ constraint: "", info: with_info("Constraint Error", m, { table: "", column: "id", detail: "Duplicate key \"id: 1\"" }) })
}
expect {
	m = "Duplicate key \"email: x@y\" violates unique constraint."
	classified("Constraint Error", m) == Unique({ constraint: "", info: with_info("Constraint Error", m, { table: "", column: "email", detail: "Duplicate key \"email: x@y\"" }) })
}
expect {
	m = "Duplicate key \"a: 1, b: x\" violates primary key constraint."
	classified("Constraint Error", m) == Unique({ constraint: "", info: with_info("Constraint Error", m, { table: "", column: "a, b", detail: "Duplicate key \"a: 1, b: x\"" }) })
}
expect {
	m = "PRIMARY KEY or UNIQUE constraint violation: duplicate key \"1, a\""
	classified("Constraint Error", m) == Unique({ constraint: "", info: Dialect.info_of({ code: "Constraint Error", message: m }) })
}
expect {
	m = "Violates foreign key constraint because key \"id: 9\" does not exist in the referenced table"
	classified("Constraint Error", m) == ForeignKey({ constraint: "", info: with_info("Constraint Error", m, { table: "", column: "id", detail: m }) })
}
expect {
	m = "Violates foreign key constraint because key \"a: 9, b: zz\" does not exist in the referenced table"
	classified("Constraint Error", m) == ForeignKey({ constraint: "", info: with_info("Constraint Error", m, { table: "", column: "a, b", detail: m }) })
}
expect {
	m = "CHECK constraint failed on table \"a\" with expression CHECK((age > 0))"
	classified("Constraint Error", m) == Check({ constraint: "", info: with_info("Constraint Error", m, { table: "a", column: "", detail: "CHECK((age > 0))" }) })
}
expect {
	m = "NOT NULL constraint failed: a.n"
	classified("Constraint Error", m) == NotNull({ column: "n", info: with_info("Constraint Error", m, { table: "a", column: "n", detail: "" }) })
}
# A field the driver gave is kept (03 R397).
expect {
	f : Dialect.ServerFailure
	f = { code: "Constraint Error", message: "NOT NULL constraint failed: a.n", table: "app.a", detail: "d" }
	Duckdb.classify(f) == NotNull({ column: "n", info: { ..Dialect.info_of(f), column: "n" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "TransactionContext Error", message: "Failed to commit: PRIMARY KEY or UNIQUE constraint violation: duplicate key \"3\"" }
	Duckdb.classify(f) == Unique({ constraint: "", info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "TransactionContext Error", message: "Conflict on update!" }
	Duckdb.classify(f) == Serialization({ info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "TransactionContext Error", message: "Current transaction is aborted (please ROLLBACK)" }
	Duckdb.classify(f) == Other(Dialect.info_of(f))
}
