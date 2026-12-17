## The SQL Server dialect (2022). Built only from the public
## `Sql`, `Dialect` and `Ast` surface, as a third-party dialect would be.
##
## The package is a query builder only for SQL Server: it writes the
## SQL, the types and the migrations; the application gives the `Dialect.Driver`.
## The spelling is `Dialect.standard` with these lowerings: predicates and
## values in their own contexts, `[..]` identifiers (at most 128
## characters), `@pN` placeholders with slot casts, `OFFSET .. FETCH`,
## no `ORDER BY` in a subquery without a limit, `FILTER` as `CASE`, `COUNT_BIG`
## and the casts of `SUM` and `AVG`, `NULLS FIRST`/`LAST` as a key, `CONCAT`,
## `WITH` without `RECURSIVE` and `OPTION (MAXRECURSION 0)`, `OUTPUT` for
## `RETURNING`, `MERGE .. WITH (HOLDLOCK)` for an upsert, binary text columns
## and literals, identity as a sequence, and the plan's statements.
import Sql
import Dialect
import Ast

Mssql :: {}.{

	## The capabilities of SQL Server 2022. `extra` adds a plugin's. No
	## `row_locks` (table hints only) and no `distinct_on`.
	## `schemas`: `Sql.table_in`.
	Caps(extra) : { mssql : {}, returning : {}, right_join : {}, on_conflict : {}, savepoints : {}, schemas : {}, ..extra }

	## The database type of an application with no plugins: `Ms : Mssql.Db({})`.
	Db(extra) : Sql.Db(Mssql.Plain, Mssql.Caps(extra))

	## Placeholders are `@p1`, `@p2` (reuse allowed). The driver declares each
	## parameter from its `Param`; the compiler casts a slot whose type
	## the declaration does not give, and every bytes slot.
	spec : Dialect.Spec
	spec = {
		name: "mssql",
		quote_ident: Mssql.ident,
		placeholder: |k| "@p${(k + 1).to_str()}",
		typed_placeholder: Bool.False,
		literal: Mssql.literal,
		null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" },
		compiler: Mssql.compiler,
		adapter: {
			begin_atomic: "BEGIN TRANSACTION",
			begin: Mssql.begin,
			list_param: JsonArray,
			default_in_values: Bool.True,
			# 2,100 arguments of `sp_executesql`, less its statement and declarations (20 P6).
			max_params: 2098,
			# `INSERT .. VALUES` takes at most 1,000 rows (10738, 03 R184).
			max_rows: 1000,
			savepoints: SaveTransaction,
			# `OUTPUT` of a multi-row insert has no fixed order (03 R121, R145).
			returning_in_order: Bool.False,
		},
		migrations: {
			transactional_ddl: Bool.True,
			alter: InPlace,
			rebuild_outside: { before: [], after: [] },
			drop_dependents: Bool.True,
			identity: Sequence,
			lock: Mssql.migration_lock,
			catalog: Mssql.catalog,
			# T-SQL has no `CREATE TABLE IF NOT EXISTS` (19 G53, 03 R155).
			# A unique key holds one NULL (03 R180): `unique_index` is filtered (03 R192).
			unique_nulls: One,
			# A second path of foreign key actions is error 1785: `Schema.text` refuses it (03 R542).
			cascade_paths: One,
			history_table: "IF OBJECT_ID(N'_reify_sql_migration', N'U') IS NULL CREATE TABLE [_reify_sql_migration] ([name] NVARCHAR(450) COLLATE ${Mssql.collation} NOT NULL, [checksum] NVARCHAR(64) COLLATE ${Mssql.collation} NOT NULL, [sections] INT NOT NULL, [done] INT NOT NULL, [kind] NVARCHAR(16) COLLATE ${Mssql.collation} NOT NULL, [applied_at] DATETIME2(6), CONSTRAINT [_reify_sql_migration_pkey] PRIMARY KEY ([name]))",
		},
		capabilities: ["mssql", "returning", "right_join", "on_conflict", "savepoints", "schemas"],
		# No `Postgres.Timestamptz`: `DATETIMEOFFSET` keeps the offset (03 R123).
		types: [],
		# `XACT_ABORT` stays off; `QUOTED_IDENTIFIER` and `ANSI_NULLS` are on in every current client (19 §4).
		on_connect: [],
		classify: Mssql.classify,
		# A captured `Sql.Numeric` is a `DECIMAL(38, 18)` (03 R407).
		numeric_any: { precision: 38, scale: 18 },
		# Above precision 38 the engine cuts the scale of `+`, `-` and `*`
		# (`DECIMAL(38, 20) * DECIMAL(38, 20)` has 6 places), and `ROUND`
		# keeps the input's scale (`1.560`): none gives Roc's result (03 R408).
		refused_prims: Mssql.refused_prims,
	}

	## The `Sql.Numeric` operations a lambda cannot use on SQL Server: `+`, `-`, `*` and `round_to`. The comparisons and unary `-`
	## (which keeps its operand's type) stay; do the arithmetic in Roc after
	## the read, or use `Dec`.
	refused_prims : List({ prim : Code.PrimId, why : Str })
	refused_prims = {
		cut = "SQL Server cuts the scale of a result above 38 digits of precision (do the arithmetic in Roc after the read, or use Dec)"
		[
			{ prim: Code.prim(Sql.Numeric.plus), why: cut },
			{ prim: Code.prim(Sql.Numeric.minus), why: cut },
			{ prim: Code.prim(Sql.Numeric.times), why: cut },
			{ prim: Code.prim(Sql.Numeric.round_to), why: "SQL Server's ROUND keeps the input's scale (1.560, not 1.56)" },
		]
	}

	## The collation of every text column and literal: case and accent exact.
	## No collation counts trailing spaces.
	collation : Str
	collation = "Latin1_General_100_BIN2"

	## A bracket identifier, `]` doubled. SQL Server allows 128 characters
	## (UTF-16 units); a longer name is refused, never cut.
	ident : Str -> Try(Str, Dialect.RenderError)
	ident = |s| {
		bytes = s.to_utf8()
		units = bytes.keep_if(|b| b < 128 or b >= 192).len() + bytes.keep_if(|b| b >= 240).len()
		if s.is_empty() {
			Err(Invalid("an identifier is empty"))
		} else if bytes.contains(0) {
			Err(Invalid("the identifier ${s} contains the byte 0"))
		} else if units > 128 {
			Err(NoForm({ what: "the identifier `${s}` (${units.to_str()} characters; SQL Server allows 128)", dialect: "mssql" }))
		} else {
			Ok("[${s.replace_each("]", "]]")}]")
		}
	}

	## A literal: booleans `1` and `0` (a predicate context writes
	## `(1 = 1)`), a float with `E0` (a plain `1.5` is a `DECIMAL`), text
	## `N'..'` with the binary collation, bytes `0x..`.
	literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
	literal = |l| {
		text = match l {
			Null => "NULL"
			Bool(b) => if (b) "1" else "0"
			Int(n) => Dialect.int_text(n)?
			Dec(d) => d.to_str()
			Float(f) => {
				x = Dialect.float_text(f)?
				if (x.contains("e") or x.contains("E")) x else "${x}E0"
			}
			Text(s) => "N${Dialect.sql_string(s)?} COLLATE ${Mssql.collation}"
			Bytes(b) => "0x${Dialect.hex(b)}"
		}
		Ok(t(text))
	}

	## The `BEGIN TRANSACTION` of `conn.transaction!`. T-SQL keeps
	## the isolation level for the session, so `leave` sets the default again.
	## A read-only transaction has no form: refused before `BEGIN`.
	begin : Dialect.TxMode -> Try(Dialect.TxStart, Str)
	begin = |m| {
		if m.read_only {
			return Err("a read-only transaction has no form on mssql")
		}
		level = match m.isolation {
			Default => ""
			ReadCommitted => "READ COMMITTED"
			RepeatableRead => "REPEATABLE READ"
			Serializable => "SERIALIZABLE"
		}
		if level == "" {
			Ok({ begin: "BEGIN TRANSACTION", enter: [], leave: [] })
		} else {
			Ok({ begin: "SET TRANSACTION ISOLATION LEVEL ${level}", enter: ["BEGIN TRANSACTION"], leave: ["SET TRANSACTION ISOLATION LEVEL READ COMMITTED"] })
		}
	}

	## SQL Server's classification: the driver puts the error number
	## in `code`. The names are read from the message: a key's
	## or a constraint's name, the table's schema and name, the column, and
	## the duplicate value in `detail`; a field the driver gave is kept. A
	## 547 names the referenced table for an `INSERT` or `UPDATE` (`FOREIGN
	## KEY`), the referencing table for a `DELETE` (`REFERENCE`). A
	## message in another language leaves the names "".
	classify : Dialect.ServerFailure -> Dialect.ServerError
	classify = |f| {
		base = Dialect.info_of(f)
		m = f.message
		match f.code {
			"2627" => {
				k = quoted_after(m, "constraint '")
				Unique({ constraint: k, info: filled(base, object_name(between(m, "object '", "'")), "", k, duplicate_value(m)) })
			}
			"2601" => {
				k = quoted_after(m, "unique index '")
				Unique({ constraint: k, info: filled(base, object_name(between(m, "object '", "'")), "", k, duplicate_value(m)) })
			}
			"547" if m.contains("FOREIGN KEY") or m.contains("REFERENCE") => {
				k = between(m, "constraint \"", "\"")
				ForeignKey({ constraint: k, info: filled(base, object_name(between(m, "table \"", "\"")), between(m, "column '", "'"), k, "") })
			}
			"547" if m.contains("CHECK") => {
				k = between(m, "constraint \"", "\"")
				Check({ constraint: k, info: filled(base, object_name(between(m, "table \"", "\"")), between(m, "column '", "'"), k, "") })
			}
			"515" => {
				c = between(m, "column '", "'")
				# `table 'D.S.T'`: the database first.
				whole = between(m, "table '", "'")
				in_db = match whole.split_first(".") {
					Ok(x) => x.after
					Err(_) => whole
				}
				NotNull({ column: c, info: filled(base, object_name(in_db), c, "", "") })
			}
			"1205" => Deadlock({ info: base })
			"3960" => Serialization({ info: base })
			"1222" => LockNotAvailable({ info: base })
			_ => Other(base)
		}
	}

	## The runners' lock: an application lock owned by the
	## session, polled; result 0 or 1 is granted.
	migration_lock : Dialect.MigrationLock
	migration_lock = {
		poll: Ok(
			Dialect.LockPoll.from({
				take: { sql: "DECLARE @reify_r INT; EXEC @reify_r = sp_getapplock @Resource = N'reify_sql_migration', @LockMode = N'Exclusive', @LockOwner = N'Session', @LockTimeout = 0; SELECT CASE WHEN @reify_r >= 0 THEN 1 ELSE 0 END AS [locked];", params: [], columns: ["locked"], returns_rows: Bool.True },
				granted: |reply| reply.rows.any(|r| Dialect.cell_int(r, "locked") == 1),
				give: "EXEC sp_releaseapplock @Resource = N'reify_sql_migration', @LockOwner = N'Session'",
			}),
		),
		in_tx: [],
	}

	## The catalog that `verify!` reads: `sys.tables`, `sys.columns`,
	## the keys and the indexes, of every schema but SQL Server's own; a table
	## of `SCHEMA_NAME()` is the session's. Identity is a sequence
	## default, which the catalog does not show as identity.
	catalog : Dialect.Catalog
	catalog = Dialect.Catalog.from({ requests: catalog_requests, read: |replies| Ok(live_tables(replies)), column_type: catalog_type, reports: { identity: Bool.False, strict: Bool.False, fk_names: Bool.True } })

	## The standard renderer with SQL Server's differences.
	compiler : Dialect.Compiler
	compiler = {
		..Dialect.standard,
		stmt: |r, s| match fixed(s) {
			Select(q) => select(r, q)
			Compound(c) => compound(r, c)
			Insert(x) => insert(r, x)
			Update(x) => update(r, x)
			Delete(x) => delete(r, x)
			other => (Dialect.standard.stmt)(r, other)
		},
		expr: |r, e| match e {
			Slot(s) => slot(r, e, s.ty)
			Extra(x) => slot(r, e, x.ty)
			# A list bound as one JSON text (19 §4).
			InSlot(i) => {
				mark = (Dialect.standard.expr)(r, Slot({ at: i.at, ty: ArrayOf(i.item) }))?
				Ok(cat([t("("), r.expr(i.value)?, t(" IN (SELECT "), r.ident("j")?, t("."), r.ident("v")?, t(" FROM OPENJSON("), mark, t(") WITH ("), r.ident("v")?, t(" "), json_type(r, i.item)?, t(" '$') AS "), r.ident("j")?, t("))")]))
			}
			# The pseudo-tables of `OUTPUT` (19 G27).
			Column({ source: "INSERTED", name }) => Ok(cat([t("INSERTED."), r.ident(name)?]))
			Column({ source: "DELETED", name }) => Ok(cat([t("DELETED."), r.ident(name)?]))
			# `||` (19 G15): `CONCAT` takes two arguments or more.
			Call({ name: "||", args, distinct: Bool.False }) => {
				parts = args.map_try(|a| r.expr(a))?
				more = if (parts.len() < 2) [t("N''")] else []
				Ok(cat([t("CONCAT("), Dialect.Pieces.join(parts.concat(more), ", "), t(")")]))
			}
			# Character counts in UTF-16 units, as `SUBSTRING` and `RIGHT` count; `LEN` drops trailing spaces (19 G16).
			Call({ name: "length", args: [x], distinct: Bool.False }) => Ok(cat([t("(DATALENGTH("), r.expr(x)?, t(") / 2)")]))
			Call({ name: "substr", args: [x, a, n], distinct: Bool.False }) => Ok(cat([t("SUBSTRING("), r.expr(x)?, t(", "), r.expr(a)?, t(", "), r.expr(n)?, t(")")]))
			# `CHARINDEX` with the binary collation (03 R115) matches trailing spaces
			# too, but gives 0 for the empty needle: that one is found at 1.
			Call({ name: "strpos", args: [x, y], distinct: Bool.False }) => {
				needle = r.expr(y)?
				Ok(cat([t("(CASE WHEN DATALENGTH("), needle, t(") = 0 THEN 1 ELSE CHARINDEX("), needle, t(", "), r.expr(x)?, t(") END)")]))
			}
			# UTF-8 bytes (03 R131): the collation only names the code page of the cast.
			Call({ name: "octet_length", args: [x], distinct: Bool.False }) => Ok(cat([t("DATALENGTH(CAST("), r.expr(x)?, t(" COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS VARCHAR(MAX)))")]))
			# A nested list (03 R250).
			Call({ name: "json_list", args: [Scalar(Select(q))], distinct: _ }) => Dialect.json_list(r, q, Mssql)
			# The sequence of an identity column (19 G36).
			Call({ name: "nextval", args: [Literal(Text(seq))], distinct: Bool.False }) => Ok(cat([t("NEXT VALUE FOR "), r.ident(seq)?]))
			Aggregate(a) => aggregate(r, a)
			# `SUM` of an `INT` overflows at 2^31 and `AVG` of integers truncates: the value is cast first (19 G3).
			Cast({ value: Aggregate(a), to }) if a.name == "sum" or a.name == "avg" =>
				Ok(cat([t("CAST("), aggregate(r, { ..a, args: a.args.map(|x| Cast({ value: x, to })) })?, t(" AS "), r.sql_type(to)?, t(")")]))
			Cast({ value: Window({ call: Call(c), over }), to }) if c.name == "sum" or c.name == "avg" =>
				Ok(cat([t("CAST("), r.expr(Window({ call: Call({ ..c, args: c.args.map(|x| Cast({ value: x, to })) }), over }))?, t(" AS "), r.sql_type(to)?, t(")")]))
			# Not the session time zone (19 §4).
			Keyword(k) =>
				Ok(
					t(
						match k {
							CurrentTimestamp => "SYSUTCDATETIME()"
							CurrentDate => "CAST(SYSUTCDATETIME() AS DATE)"
							CurrentTime => "CAST(SYSUTCDATETIME() AS TIME(6))"
							NewUuid => "LOWER(CONVERT(CHAR(36), NEWID()))"
						},
					),
				)
			Window(w) => window(r, w)
			_ => (Dialect.standard.expr)(r, e)
		},
		source: |r, s| match s {
			# `LATERAL` is `APPLY` (19 G14).
			Join({ kind, left, right: Derived(d), on }) if d.lateral => {
				apply = match (kind, on) {
					(Inner, NoCondition) | (Cross, NoCondition) | (Inner, On(Literal(Bool(Bool.True)))) => "CROSS APPLY"
					(Left, On(Literal(Bool(Bool.True)))) | (Left, NoCondition) => "OUTER APPLY"
					_ => return Err(NoForm({ what: "a LATERAL join with a condition", dialect: r.dialect() }))
				}
				Ok(cat([r.source(left)?, t(" ${apply} ("), r.stmt(d.body)?, t(") AS "), r.ident(d.alias)?]))
			}
			Join({ on: Using(_), .. }) | Join({ on: Natural, .. }) => Err(NoForm({ what: "a join with USING or NATURAL", dialect: r.dialect() }))
			# T-SQL needs `ON` after `JOIN`.
			Join(j) if j.kind != Cross and is_no_condition(j.on) => (Dialect.standard.source)(r, Join({ ..j, on: On(true_test) }))
			_ => (Dialect.standard.source)(r, s)
		},
		sql_type: |r, ty| match ty {
			Boolean => Ok(t("BIT"))
			Integer => Ok(t("INT"))
			Double => Ok(t("FLOAT"))
			# The widest DECIMAL has 38 digits: a `Dec` holds 20 integer digits (19 §2.5).
			Numeric(n) if n.precision == 0 => Err(NoForm({ what: Dialect.numeric_refused, dialect: r.dialect() }))
			# `(39, 18)` is `Dec`'s form, kept as `DECIMAL(38, 18)`; any other
			# precision above 38 is refused, never cut (03 R406).
			Numeric(n) if n.precision == 39 and n.scale == 18 => Ok(t("DECIMAL(38, 18)"))
			Numeric(n) if n.precision > 38 => Err(NoForm({ what: "`DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()})` (SQL Server's most precision is 38: `Def.numeric(c, p, s)` with p at most 38)", dialect: r.dialect() }))
			Numeric(n) => Ok(t("DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()})"))
			Text | Json | Jsonb => Ok(t("NVARCHAR(MAX)"))
			Varchar(n) => Ok(t("NVARCHAR(${n.to_str()})"))
			Bytes => Ok(t("VARBINARY(MAX)"))
			Time => Ok(t("TIME(6)"))
			Timestamp => Ok(t("DATETIME2(6)"))
			TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ (DATETIMEOFFSET keeps the offset)", dialect: r.dialect() }))
			Uuid => Ok(t("CHAR(36)"))
			ArrayOf(_) => Err(NoForm({ what: "an array type (use Sql.JsonOf(List(a)))", dialect: r.dialect() }))
			_ => (Dialect.standard.sql_type)(r, ty)
		},
		ddl: |r, d| ddl(r, d),
	}

	## The config of SQL Server with these plugins. Call it in a top-level
	## constant, so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Mssql.spec, plugins)

	## As `config`, with the table shapes that plugin transforms see (`Sql.shape`).
	config_with : List(Dialect.Plugin), List(Dialect.TableShape) -> Sql.Config
	config_with = |plugins, tables| Sql.config_with(Mssql.spec, plugins, tables)

	## `U128` columns as `BINARY(16)`, big-endian (so that `<`, `ORDER BY` and
	## keys follow the number; `VARBINARY(MAX)` cannot be in a key). Comparisons
	## only; capability `u128`: `Mssql.Caps({ u128 : {} })`.
	u128 : Dialect.Plugin
	u128 = Dialect.u128({ dialect: "mssql", name: "u128", sql_type: Named("BINARY(16)"), checks: [], ddl: [], stored: Bytes })

	## SQL Server with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Mssql.plain_config
	}

	plain_config : Sql.Config
	plain_config = Mssql.config([])
}

t : Str -> Dialect.Pieces
t = |s| Dialect.Pieces.text(s)

cat : List(Dialect.Pieces) -> Dialect.Pieces
cat = |ps| Dialect.Pieces.concat(ps)

idents : Dialect.Renderer, List(Str) -> Try(Dialect.Pieces, Dialect.RenderError)
idents = |r, names| Ok(Dialect.Pieces.join(names.map_try(|n| r.ident(n))?, ", "))

## The text between `'` after `before` in a message: the key of error 2627.
quoted_after : Str, Str -> Str
quoted_after = |message, before| match message.split_first(before) {
	Ok(parts) =>
		match parts.after.split_first("'") {
			Ok(x) => x.before
			Err(_) => parts.after
		}
	Err(_) => ""
}

## The text between `before` and the next `close` in `message`, or "".
between : Str, Str, Str -> Str
between = |message, before, close| match message.split_first(before) {
	Ok(parts) =>
		match parts.after.split_first(close) {
			Ok(x) => x.before
			Err(_) => ""
		}
	Err(_) => ""
}

## An object's name as a message writes it, `dbo.users`: its schema and its
## name (no schema: "").
object_name : Str -> { schema : Str, table : Str }
object_name = |text| match text.split_first(".") {
	Ok(x) => { schema: x.before, table: x.after }
	Err(_) => { schema: "", table: text }
}

## `The duplicate key value is (V).`, the end of a 2627 or 2601: a data
## value, so it goes to `detail` only.
duplicate_value : Str -> Str
duplicate_value = |message| match message.split_first("The duplicate key value is ") {
	Ok(x) => "The duplicate key value is ${x.after}"
	Err(_) => ""
}

## The info with the names a message gave, where the driver left "".
filled : Dialect.ServerInfo, { schema : Str, table : Str }, Str, Str, Str -> Dialect.ServerInfo
filled = |i, object, cname, constraint, detail| {
	keep = |given, found| if (given == "") found else given
	{
		..i,
		schema: keep(i.schema, object.schema),
		table: keep(i.table, object.table),
		column: keep(i.column, cname),
		constraint: keep(i.constraint, constraint),
		detail: keep(i.detail, detail),
	}
}

## Whether the renderer writes the canonical snapshot (`Sql.schema_text`
## replaces `quote_ident` by `Dialect.sql_ident`).
canonical : Dialect.Renderer -> Bool
canonical = |r| (r.spec.quote_ident)("x") == Ok("\"x\"")

is_no_condition : [On(Ast.Expr), Using(List(Str)), Natural, NoCondition] -> Bool
is_no_condition = |on| match on {
	NoCondition => Bool.True
	_ => Bool.False
}

## `(1 = 1)`: TRUE in a predicate context.
true_test : Ast.Expr
true_test = Compare({ op: Eq, left: Literal(Int(1)), right: Literal(Int(1)) })

# ------------------------------------------------------------------ contexts

## The statement with each expression in its context:
## a value in a predicate position is `(x = 1)`, a predicate in a value
## position is `CASE WHEN p THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END`.
## Exact polarity makes `p` never unknown there, so `ELSE` is right. A
## subquery loses an `ORDER BY` with no limit, which T-SQL refuses and which
## has no meaning there. The walk is idempotent: a nested statement
## that the renderer reaches again is already fixed.
fixed : Ast.Stmt -> Ast.Stmt
fixed = |s| match s {
	Select(q) => Select(fix_select(q))
	Compound(c) => Compound({ ..c, left: nested(c.left), right: nested(c.right), order_by: c.order_by.map(|o| { ..o, key: value(o.key) }) })
	Insert(x) => Insert({
		..x,
		ctes: fix_ctes(x.ctes),
		rows: match x.rows {
			Values(rows) => Values(
				rows.map(
					|row| row.map(
						|cell| match cell {
							Value(e) => Value(value(e))
							Default => Default
						},
					),
				),
			)
			Query(body) => Query(nested(body))
			DefaultValues => DefaultValues
		},
		conflict: x.conflict.map_ok(
			|c| {
				..c,
				action: match c.action {
					Set(sets) => Set(sets.map(|a| { ..a, value: value(a.value) }))
					Nothing => Nothing
				},
				filter: c.filter.map_ok(pred),
			},
		),
		returning: x.returning.map(|o| { ..o, value: value(o.value) }),
	})
	Update(x) => Update({
		..x,
		ctes: fix_ctes(x.ctes),
		set: x.set.map(|a| { ..a, value: value(a.value) }),
		from: x.from.map_ok(fix_source),
		filter: x.filter.map_ok(pred),
		returning: x.returning.map(|o| { ..o, value: value(o.value) }),
	})
	Delete(x) => Delete({
		..x,
		ctes: fix_ctes(x.ctes),
		using: x.using.map_ok(fix_source),
		filter: x.filter.map_ok(pred),
		returning: x.returning.map(|o| { ..o, value: value(o.value) }),
	})
	Ddl(d) => Ddl(fix_ddl(d))
	Ext(n) => Ext({ ..n, args: n.args.map(value) })
}

fix_select : Ast.Select -> Ast.Select
fix_select = |q| {
	..q,
	ctes: fix_ctes(q.ctes),
	outputs: q.outputs.map(|o| { ..o, value: value(o.value) }),
	source: q.source.map_ok(fix_source),
	filter: q.filter.map_ok(pred),
	group_by: q.group_by.map(value),
	having: q.having.map_ok(pred),
	windows: q.windows.map(|w| { ..w, spec: fix_window(w.spec) }),
	order_by: q.order_by.map(|o| { ..o, key: value(o.key) }),
	limit: q.limit.map_ok(value),
	offset: q.offset.map_ok(value),
}

fix_ctes : List(Ast.Cte) -> List(Ast.Cte)
fix_ctes = |ctes| ctes.map(|c| { ..c, body: nested(c.body) })

## A statement inside another: no `ORDER BY` without a limit.
nested : Ast.Stmt -> Ast.Stmt
nested = |s| match s {
	Select(q) if q.limit.is_err() and q.offset.is_err() => fixed(Select({ ..q, order_by: [] }))
	Compound(c) if c.limit.is_err() and c.offset.is_err() => fixed(Compound({ ..c, order_by: [] }))
	other => fixed(other)
}

fix_source : Ast.Source -> Ast.Source
fix_source = |s| match s {
	Table(x) => Table(x)
	Derived(x) => Derived({ ..x, body: nested(x.body) })
	Join(j) => Join({
		..j,
		left: fix_source(j.left),
		right: fix_source(j.right),
		on: match j.on {
			On(e) => On(pred(e))
			other => other
		},
	})
	Ext(x) => Ext({ ..x, node: { ..x.node, args: x.node.args.map(value) } })
}

fix_window : Ast.WindowSpec -> Ast.WindowSpec
fix_window = |w| Ast.map_window(w, value)

fix_column : Ast.ColumnDef -> Ast.ColumnDef
fix_column = |c| {
	..c,
	default: c.default.map_ok(value),
	generated: match c.generated {
		Stored(e) => Stored(value(e))
		other => other
	},
}

fix_ddl : Ast.Ddl -> Ast.Ddl
fix_ddl = |d| match d {
	CreateTable(x) => CreateTable({
		..x,
		columns: x.columns.map(fix_column),
		constraints: x.constraints.map(
			|k| match k {
				Check(c) => Check({ ..c, test: pred(c.test) })
				other => other
			},
		),
	})
	AddColumn(x) => AddColumn({ ..x, column: fix_column(x.column) })
	CreateIndex(x) => CreateIndex({ ..x, keys: x.keys.map(value), filter: x.filter.map_ok(pred) })
	other => other
}

## An expression in a predicate position.
pred : Ast.Expr -> Ast.Expr
pred = |e| match e {
	Not(x) => Not(pred(x))
	And([]) => true_test
	And(xs) => And(xs.map(pred))
	Or([]) => Compare({ op: Eq, left: Literal(Int(1)), right: Literal(Int(0)) })
	Or(xs) => Or(xs.map(pred))
	Compare(c) => Compare({ ..c, left: value(c.left), right: value(c.right) })
	IsNull(x) => IsNull(value(x))
	InList({ items: [], .. }) => Compare({ op: Eq, left: Literal(Int(1)), right: Literal(Int(0)) })
	InList(i) => InList({ value: value(i.value), items: i.items.map(value) })
	InSlot(i) => InSlot({ ..i, value: value(i.value) })
	InQuery(i) => InQuery({ value: value(i.value), body: nested(i.body) })
	Exists(s) => Exists(nested(s))
	Literal(Bool(b)) => Compare({ op: Eq, left: Literal(Int(1)), right: Literal(Int(if (b) 1 else 0)) })
	other => Compare({ op: Eq, left: value(other), right: Literal(Int(1)) })
}

## An expression in a value position.
value : Ast.Expr -> Ast.Expr
value = |e| match e {
	InList({ items: [], .. }) => Literal(Bool(Bool.False))
	Not(_) | And(_) | Or(_) | Compare(_) | IsNull(_) | InList(_) | InSlot(_) | InQuery(_) | Exists(_) => {
		bit = |n| Cast({ value: Literal(Int(n)), to: Boolean })
		Case({ arms: [{ test: pred(e), value: bit(1) }], otherwise: Ok(bit(0)) })
	}
	Case(c) => Case({ arms: c.arms.map(|a| { test: pred(a.test), value: value(a.value) }), otherwise: c.otherwise.map_ok(value) })
	Aggregate(a) => Aggregate({ ..a, args: a.args.map(value), filter: a.filter.map_ok(pred) })
	Window(w) => Window({ call: value(w.call), over: fix_window(w.over) })
	# A nested list keeps its `ORDER BY`: `FOR JSON` takes one (03 R250).
	Call({ name: "json_list", args: [Scalar(Select(q))], distinct }) => Call({ name: "json_list", args: [Scalar(Select(fix_select(q)))], distinct })
	other => Ast.map_children(other, value, nested)
}

# ------------------------------------------------------------------ expressions

## A slot, cast where the declaration of its `Param` does not give its type;
## a bytes slot always, so that a `NULL` goes into a bytes column; text with the binary collation.
slot : Dialect.Renderer, Ast.Expr, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
slot = |r, e, ty| {
	mark = (Dialect.standard.expr)(r, e)?
	match ty {
		Text | Varchar(_) => Ok(cat([mark, t(" COLLATE ${Mssql.collation}")]))
		Bytes | Date | Time | Timestamp | Numeric(_) => Ok(cat([t("CAST("), mark, t(" AS "), r.sql_type(ty)?, t(")")]))
		TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ (DATETIMEOFFSET keeps the offset)", dialect: r.dialect() }))
		_ => Ok(mark)
	}
}

## The column type of an `OPENJSON` column for a list item.
json_type : Dialect.Renderer, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
json_type = |r, ty| match ty {
	Text | Varchar(_) | Uuid => Ok(t("NVARCHAR(MAX) COLLATE ${Mssql.collation}"))
	Bytes => Err(NoForm({ what: "a list of bytes bound as one parameter", dialect: r.dialect() }))
	_ => r.sql_type(ty)
}

## `COUNT_BIG` for `count`; `FILTER (WHERE f)` as `agg(CASE WHEN f
## THEN x END)`, `COUNT(*)` counting `1`.
aggregate : Dialect.Renderer, { name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) } -> Try(Dialect.Pieces, Dialect.RenderError)
aggregate = |r, a| {
	name = if (a.name == "count") "COUNT_BIG" else a.name
	match a.filter {
		Err(_) => (Dialect.standard.expr)(r, Aggregate({ ..a, name }))
		Ok(f) => {
			args = if (a.args.is_empty()) [Literal(Int(1))] else a.args
			guarded = args.map(|x| Case({ arms: [{ test: f, value: x }], otherwise: Err(None) }))
			(Dialect.standard.expr)(r, Aggregate({ ..a, name, args: guarded, filter: Err(None) }))
		}
	}
}

## A window call: `NULL` placement; no `GROUPS` frame, no `EXCLUDE`, no
## `RANGE` with an offset; a ranking function, `lag` and `lead`
## need an `ORDER BY` (`ORDER BY (SELECT NULL)` when there is none).
window : Dialect.Renderer, { call : Ast.Expr, over : Ast.WindowSpec } -> Try(Dialect.Pieces, Dialect.RenderError)
window = |r, w| {
	spec = window_spec(r, w.over)?
	ordered = match w.call {
		Call(c) => ["row_number", "rank", "dense_rank", "lag", "lead", "ntile", "percent_rank", "cume_dist"].contains(c.name)
		_ => Bool.False
	}
	call = match w.call {
		Call({ name: "nth_value", .. }) => return Err(NoForm({ what: "nth_value", dialect: r.dialect() }))
		other => other
	}
	if ordered and spec.order_by.is_empty() and spec.base.is_err() {
		inner = (Dialect.standard.expr)(r, Window({ call, over: spec }))?
		parts = Dialect.Pieces.parts(inner)
		# The standard text ends with `OVER ()` or `OVER (PARTITION BY ..)`: the order goes before its `)`.
		match parts.last() {
			Ok(Text(s)) if s.ends_with(")") => Ok(cat([rebuilt(r, parts.drop_last(1))?, t("${s.drop_suffix(")")}${if (s.ends_with("()")) "" else " "}ORDER BY (SELECT NULL))")]))
			_ => Err(Invalid("a window function with no ORDER BY"))
		}
	} else {
		(Dialect.standard.expr)(r, Window({ call, over: spec }))
	}
}

## The pieces again from their parts: a placeholder is rendered again by
## the standard renderer, which gives the same placeholder.
rebuilt : Dialect.Renderer, List([Text(Str), Placeholder({ from : [Input(U64), Extra(Str)], ty : Ast.SqlType })]) -> Try(Dialect.Pieces, Dialect.RenderError)
rebuilt = |r, parts| {
	ps = parts.map_try(
		|p| match p {
			Text(s) => Ok(t(s))
			Placeholder({ from: Input(k), ty }) => (Dialect.standard.expr)(r, Slot({ at: k, ty }))
			Placeholder({ from: Extra(name), ty }) => (Dialect.standard.expr)(r, Extra({ name, ty }))
		},
	)?
	Ok(cat(ps))
}

## Orderings with SQL Server's `NULL` placement: `NULL` sorts first
## ascending and last descending, so `Asc` with `Last` and `Desc` with
## `First` add the key `CASE WHEN x IS NULL THEN 1 ELSE 0 END` before `x`.
nulls_placed : List(Ast.Ordering) -> List(Ast.Ordering)
nulls_placed = |os| os.join_map(
	|o| match (o.direction, o.nulls) {
		(Asc, Last) | (Desc, First) => {
			key = Case({ arms: [{ test: IsNull(o.key), value: Literal(Int(1)) }], otherwise: Ok(Literal(Int(0))) })
			[{ key, direction: o.direction, nulls: Default }, { ..o, nulls: Default }]
		}
		_ => [{ ..o, nulls: Default }]
	},
)

window_spec : Dialect.Renderer, Ast.WindowSpec -> Try(Ast.WindowSpec, Dialect.RenderError)
window_spec = |r, w| match w.frame {
	Ok({ units: Groups, .. }) => Err(NoForm({ what: "a GROUPS window frame", dialect: r.dialect() }))
	Ok({ exclude: CurrentRow, .. }) | Ok({ exclude: Group, .. }) | Ok({ exclude: Ties, .. }) => Err(NoForm({ what: "EXCLUDE in a window frame", dialect: r.dialect() }))
	Ok({ units: Range, start: Preceding(_), .. }) | Ok({ units: Range, start: Following(_), .. }) | Ok({ units: Range, end: Preceding(_), .. }) | Ok({ units: Range, end: Following(_), .. }) =>
		Err(NoForm({ what: "a RANGE window frame with an offset", dialect: r.dialect() }))
	_ => Ok({ ..w, order_by: nulls_placed(w.order_by) })
}

# ------------------------------------------------------------------ statements

## The CTEs: `WITH` with no `RECURSIVE` keyword.
ctes_text : Dialect.Renderer, List(Ast.Cte) -> Try(Dialect.Pieces, Dialect.RenderError)
ctes_text = |r, ctes|
	if ctes.is_empty() {
		Ok(t(""))
	} else {
		parts = ctes.map_try(
			|c| {
				cols = if (c.columns.is_empty()) t("") else cat([t("("), idents(r, c.columns)?, t(")")])
				match c.materialized {
					Default => Ok(cat([r.ident(c.name)?, cols, t(" AS ("), r.stmt(c.body)?, t(")")]))
					_ => Err(NeedsCapability({ what: "a CTE materialization hint", capability: "cte_hints", dialect: r.dialect() }))
				}
			},
		)?
		Ok(cat([t("WITH "), Dialect.Pieces.join(parts, ", "), t(" ")]))
	}

## The end of a statement with a recursive CTE: no depth limit (the default
## stops at 100 levels).
option_text : List(Ast.Cte) -> Dialect.Pieces
option_text = |ctes| if (ctes.any(|c| c.recursive)) t(" OPTION (MAXRECURSION 0)") else t("")

## `OFFSET n ROWS FETCH NEXT m ROWS ONLY`; `LIMIT` alone is `OFFSET 0 ROWS`.
paging : Dialect.Renderer, Try(Ast.Expr, [None]), Try(Ast.Expr, [None]) -> Try(Dialect.Pieces, Dialect.RenderError)
paging = |r, limit, offset| {
	skip = match offset {
		Ok(e) => cat([t(" OFFSET "), r.expr(e)?, t(" ROWS")])
		Err(_) => t(" OFFSET 0 ROWS")
	}
	take = match limit {
		Ok(e) => cat([t(" FETCH NEXT "), r.expr(e)?, t(" ROWS ONLY")])
		Err(_) => t("")
	}
	Ok(cat([skip, take]))
}

## A `SELECT`: the order with `NULL` placement, the paging, the CTEs.
select : Dialect.Renderer, Ast.Select -> Try(Dialect.Pieces, Dialect.RenderError)
select = |r, q| {
	windows = q.windows.map_try(|w| Ok({ ..w, spec: window_spec(r, w.spec)? }))?
	order = nulls_placed(q.order_by)
	paged = q.limit.is_ok() or q.offset.is_ok()
	body = (Dialect.standard.stmt)(r, Select({ ..q, ctes: [], windows, order_by: order, limit: Err(None), offset: Err(None) }))?
	tail =
		if paged {
			# OFFSET needs an ORDER BY; with none, the order is the engine's (as on the others).
			by = if (order.is_empty()) t(" ORDER BY (SELECT NULL)") else t("")
			cat([by, paging(r, q.limit, q.offset)?])
		} else {
			t("")
		}
	Ok(cat([ctes_text(r, q.ctes)?, body, tail, option_text(q.ctes)]))
}

## Whether an ordering needs the `NULL` key.
needs_key : Ast.Ordering -> Bool
needs_key = |o| match (o.direction, o.nulls) {
	(Asc, Last) | (Desc, First) => Bool.True
	_ => Bool.False
}

## A set operation. An `ORDER BY` with a `NULL` key, or a limit, is over a
## derived table, since T-SQL orders a set operation by names only.
compound : Dialect.Renderer, Ast.Compound -> Try(Dialect.Pieces, Dialect.RenderError)
compound = |r, c| {
	match c.op {
		IntersectAll => return Err(NoForm({ what: "INTERSECT ALL", dialect: r.dialect() }))
		ExceptAll => return Err(NoForm({ what: "EXCEPT ALL", dialect: r.dialect() }))
		_ => {}
	}
	if c.order_by.any(needs_key) or c.limit.is_ok() or c.offset.is_ok() {
		arm = "arm"
		outer = |e| match e {
			Column({ source: "", name }) => Column({ source: arm, name })
			other => other
		}
		names = output_names(c.left)
		select(
			r,
			{
				..Ast.select,
				outputs: names.map(|n| { alias: n, value: Column({ source: arm, name: n }) }),
				source: Ok(Derived({ body: Compound({ ..c, order_by: [], limit: Err(None), offset: Err(None) }), alias: arm, lateral: Bool.False })),
				order_by: c.order_by.map(|o| { ..o, key: outer(o.key) }),
				limit: c.limit,
				offset: c.offset,
			},
		)
	} else {
		(Dialect.standard.stmt)(r, Compound(c))
	}
}

output_names : Ast.Stmt -> List(Str)
output_names = |s| match s {
	Select(q) => q.outputs.map(|o| o.alias)
	Compound(c) => output_names(c.left)
	_ => []
}

## A column of the written table, read through `INSERTED` or `DELETED` in `OUTPUT`.
pseudo : Ast.Expr, List(Str), Str -> Ast.Expr
pseudo = |e, names, table| match e {
	Column(c) if names.contains(c.source) => Column({ ..c, source: table })
	other => Ast.map_children(other, |x| pseudo(x, names, table), |s| s)
}

## ` OUTPUT INSERTED.[c] AS [a], ..`.
output_text : Dialect.Renderer, List({ alias : Str, value : Ast.Expr }), List(Str), Str -> Try(Dialect.Pieces, Dialect.RenderError)
output_text = |r, rs, names, table|
	if rs.is_empty() {
		Ok(t(""))
	} else if !r.supports("returning") {
		Err(NeedsCapability({ what: "RETURNING", capability: "returning", dialect: r.dialect() }))
	} else {
		parts = rs.map_try(|o| Ok(cat([r.expr(pseudo(o.value, names, table))?, t(" AS "), r.ident(o.alias)?])))?
		Ok(cat([t(" OUTPUT "), Dialect.Pieces.join(parts, ", ")]))
	}

filter_text : Dialect.Renderer, Try(Ast.Expr, [None]) -> Try(Dialect.Pieces, Dialect.RenderError)
filter_text = |r, filter| match filter {
	Ok(e) => Ok(cat([t(" WHERE "), r.expr(e)?]))
	Err(_) => Ok(t(""))
}

## The filter of an index. A filtered index takes only simple comparisons
## joined by `AND`, with no `NOT` (error 156), so the test that a column is
## present, `NOT (c IS NULL)`, is written `c IS NOT NULL`. Any other
## filter is written as a `WHERE`.
index_filter : Dialect.Renderer, Try(Ast.Expr, [None]) -> Try(Dialect.Pieces, Dialect.RenderError)
index_filter = |r, filter| match filter {
	Ok(And(xs)) => {
		var $parts = []
		for x in xs {
			$parts = $parts.append(index_test(r, x)?)
		}
		Ok(cat([t(" WHERE "), Dialect.Pieces.join($parts, " AND ")]))
	}
	Ok(e) => Ok(cat([t(" WHERE "), index_test(r, e)?]))
	Err(_) => Ok(t(""))
}

index_test : Dialect.Renderer, Ast.Expr -> Try(Dialect.Pieces, Dialect.RenderError)
index_test = |r, e| match e {
	Not(IsNull(x)) => Ok(cat([r.expr(x)?, t(" IS NOT NULL")]))
	other => r.expr(other)
}

## The CTEs of an insert and of its query: T-SQL has `WITH` only at the start.
insert_ctes : Ast.Insert -> { ctes : List(Ast.Cte), rows : [Values(List(List(Ast.Cell))), Query(Ast.Stmt), DefaultValues] }
insert_ctes = |x| match x.rows {
	Query(Select(q)) if !q.ctes.is_empty() => { ctes: x.ctes.concat(q.ctes), rows: Query(Select({ ..q, ctes: [] })) }
	other => { ctes: x.ctes, rows: other }
}

## An insert: no table alias, `OUTPUT` after the columns, an upsert as `MERGE`.
insert : Dialect.Renderer, Ast.Insert -> Try(Dialect.Pieces, Dialect.RenderError)
insert = |r, x| {
	moved = insert_ctes(x)
	match x.conflict {
		Ok(c) => merge(r, { ..x, ctes: moved.ctes, rows: moved.rows }, c)
		Err(_) => {
			cols = if (x.columns.is_empty()) t("") else cat([t(" ("), idents(r, x.columns)?, t(")")])
			output = output_text(r, x.returning, [x.alias, x.table], "INSERTED")?
			body = match moved.rows {
				# `Render.template` cuts a captured insert here: its rows go in place of ` DEFAULT VALUES`.
				DefaultValues => t(" DEFAULT VALUES")
				Values(rows) => cat([t(" VALUES "), Dialect.Pieces.join(rows.map_try(|row| row_text(r, row))?, ", ")])
				Query(q) => cat([t(" "), r.stmt(q)?])
			}
			Ok(cat([ctes_text(r, moved.ctes)?, t("INSERT INTO "), r.qualified(x.schema, x.table)?, cols, output, body, option_text(moved.ctes)]))
		}
	}
}

row_text : Dialect.Renderer, List(Ast.Cell) -> Try(Dialect.Pieces, Dialect.RenderError)
row_text = |r, row| {
	cells = row.map_try(
		|cell| match cell {
			Value(e) => r.expr(e)
			Default => Ok(t("DEFAULT"))
		},
	)?
	Ok(cat([t("("), Dialect.Pieces.join(cells, ", "), t(")")]))
}

## A column of the upsert: the proposed row (`excluded`) is the source `reify_src`.
from_source : Ast.Expr -> Ast.Expr
from_source = |e| match e {
	Column(c) if c.source == "excluded" => Column({ ..c, source: "reify_src" })
	other => Ast.map_children(other, from_source, |s| s)
}

## Whether a cell is `DEFAULT`.
is_default : Ast.Cell -> Bool
is_default = |cell| match cell {
	Default => Bool.True
	Value(_) => Bool.False
}

## An upsert: `MERGE INTO t WITH (HOLDLOCK) AS t1 USING
## (VALUES ..) AS reify_src (..) ON t1.k = reify_src.k WHEN MATCHED [AND f]
## THEN UPDATE SET .. WHEN NOT MATCHED THEN INSERT (..) VALUES (..) [OUTPUT ..];`.
## `HOLDLOCK` stops two concurrent upserts from both inserting. A column that
## every row leaves out (`DEFAULT`) is left out of the insert, so it gets its
## default; rows that leave out different columns have no form. The rows of a
## captured list go where `DEFAULT VALUES` is (`Render.template`).
merge : Dialect.Renderer, Ast.Insert, Ast.Conflict -> Try(Dialect.Pieces, Dialect.RenderError)
merge = |r, x, c| {
	if c.target.is_empty() {
		return Err(Invalid("ON CONFLICT DO UPDATE needs a conflict target"))
	}
	src = r.ident("reify_src")?
	(columns, source) =
		match x.rows {
			Values(rows) => {
				first = rows.first() ?? []
				absent = first.map(is_default)
				if rows.any(|row| row.map(is_default) != absent) {
					return Err(NoForm({ what: "an upsert whose rows leave out different fields (MERGE has no DEFAULT in its source rows)", dialect: r.dialect() }))
				}
				keep = |list| list.map_with_index(|item, i| (item, i)).keep_if(|(_, i)| !(absent.get(i) ?? Bool.False)).map(|(item, _)| item)
				names = keep(x.columns)
				parts = rows.map_try(|row| row_text(r, keep(row)))?
				(names, cat([t(" USING (VALUES "), Dialect.Pieces.join(parts, ", "), t(") AS "), src, t(" ("), idents(r, names)?, t(")")]))
			}
			Query(q) => (x.columns, cat([t(" USING ("), r.stmt(q)?, t(") AS "), src, t(" ("), idents(r, x.columns)?, t(")")]))
			# The form that `Render.template` cuts: captured rows go after `USING` (Batch `Source`).
			DefaultValues => (x.columns, cat([t(" USING DEFAULT VALUES AS "), src, t(" ("), idents(r, x.columns)?, t(")")]))
		}
	on = Dialect.Pieces.join(c.target.map_try(|k| Ok(cat([r.ident(x.alias)?, t("."), r.ident(k)?, t(" = "), src, t("."), r.ident(k)?])))?, " AND ")
	matched = match c.action {
		Nothing => t("")
		Set(sets) => {
			cond = match c.filter {
				Ok(f) => cat([t(" AND "), r.expr(from_source(f))?])
				Err(_) => t("")
			}
			parts = sets.map_try(|a| Ok(cat([r.ident(a.column)?, t(" = "), r.expr(from_source(a.value))?])))?
			cat([t(" WHEN MATCHED"), cond, t(" THEN UPDATE SET "), Dialect.Pieces.join(parts, ", ")])
		}
	}
	insert_part =
		if columns.is_empty() {
			t(" WHEN NOT MATCHED THEN INSERT DEFAULT VALUES")
		} else {
			values = Dialect.Pieces.join(columns.map_try(|n| Ok(cat([src, t("."), r.ident(n)?])))?, ", ")
			cat([t(" WHEN NOT MATCHED THEN INSERT ("), idents(r, columns)?, t(") VALUES ("), values, t(")")])
		}
	output = output_text(r, x.returning, [x.alias, x.table], "INSERTED")?
	Ok(cat([ctes_text(r, x.ctes)?, t("MERGE INTO "), r.qualified(x.schema, x.table)?, t(" WITH (HOLDLOCK) AS "), r.ident(x.alias)?, source, t(" ON ("), on, t(")"), matched, insert_part, output, option_text(x.ctes), t(";")]))
}

## An update. With an alias or another table (`update_from`): `UPDATE t1 SET
## .. FROM t AS t1, o AS t2`; `OUTPUT` after `SET`.
update : Dialect.Renderer, Ast.Update -> Try(Dialect.Pieces, Dialect.RenderError)
update = |r, x| {
	sets = Dialect.Pieces.join(x.set.map_try(|a| Ok(cat([r.ident(a.column)?, t(" = "), r.expr(a.value)?])))?, ", ")
	output = output_text(r, x.returning, [x.alias, x.table], "INSERTED")?
	(target, from) = match x.from {
		Ok(src) => (r.ident(x.alias)?, cat([t(" FROM "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?, t(", "), r.source(src)?]))
		Err(_) if x.alias != x.table => (r.ident(x.alias)?, cat([t(" FROM "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?]))
		Err(_) => (r.qualified(x.schema, x.table)?, t(""))
	}
	Ok(cat([ctes_text(r, x.ctes)?, t("UPDATE "), target, t(" SET "), sets, output, from, filter_text(r, x.filter)?, option_text(x.ctes)]))
}

## A delete: `DELETE t1 FROM t AS t1 WHERE ..`, `OUTPUT DELETED..`
## before `FROM`. A joined delete is `WHERE EXISTS`, as on every dialect.
delete : Dialect.Renderer, Ast.Delete -> Try(Dialect.Pieces, Dialect.RenderError)
delete = |r, x| {
	filter = match x.using {
		Ok(src) => cat([t(" WHERE EXISTS (SELECT 1 FROM "), r.source(src)?, filter_text(r, x.filter)?, t(")")])
		Err(_) => filter_text(r, x.filter)?
	}
	output = output_text(r, x.returning, [x.alias, x.table], "DELETED")?
	head =
		if x.alias == x.table {
			cat([t("DELETE FROM "), r.qualified(x.schema, x.table)?, output])
		} else {
			cat([t("DELETE "), r.ident(x.alias)?, output, t(" FROM "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?])
		}
	Ok(cat([ctes_text(r, x.ctes)?, head, filter, option_text(x.ctes)]))
}

# ------------------------------------------------------------------ DDL

## Whether a column holds exactly this range, so it needs no `CHECK`.
natural : Ast.SqlType, { min : I128, max : I128 } -> Bool
natural = |ty, range| match ty {
	Boolean => range.min == 0 and range.max == 1
	SmallInt => range.min == -32768 and range.max == 32767
	Integer => range.min == -2147483648 and range.max == 2147483647
	BigInt => range.min == -9223372036854775808 and range.max == 9223372036854775807
	_ => Bool.False
}

## The longest name of a tag union column, in characters (at least 1).
widest : List(Str) -> U64
widest = |names| names.fold(1, |m, n| if (n.count_utf8_bytes() > m) n.count_utf8_bytes() else m)

## A column's type: text with the binary collation; text and bytes in a key
## or an index are bounded; a tag union is `NVARCHAR(n)`.
column_type : Dialect.Renderer, Ast.ColumnDef -> Try(Dialect.Pieces, Dialect.RenderError)
column_type = |r, c| {
	tags = c.checks.join_map(
		|k| match k {
			OneOf(names) => names
			_ => []
		},
	)
	match c.ty {
		Text if !tags.is_empty() => Ok(t("NVARCHAR(${widest(tags).to_str()}) COLLATE ${Mssql.collation}"))
		Text if c.keyed => Ok(t("NVARCHAR(450) COLLATE ${Mssql.collation}"))
		Text => Ok(t("NVARCHAR(MAX) COLLATE ${Mssql.collation}"))
		Varchar(n) => Ok(t("NVARCHAR(${n.to_str()}) COLLATE ${Mssql.collation}"))
		Uuid => Ok(t("CHAR(36) COLLATE ${Mssql.collation}"))
		Bytes if c.keyed => Ok(t("VARBINARY(900)"))
		ty => r.sql_type(ty)
	}
}

## A column definition. Each default is named `<t>_<c>_default` and each
## check `<t>_<c>_check`; JSON text is checked with `ISJSON`.
## Identity is the canonical form in a snapshot; elsewhere the
## schema gives a sequence default.
column_def : Dialect.Renderer, Str, Ast.ColumnDef -> Try(Dialect.Pieces, Dialect.RenderError)
column_def = |r, table, c| {
	name = r.ident(c.name)?
	generated = match c.generated {
		No => t("")
		Identity | IdentityNeverReused if canonical(r) => t(" GENERATED BY DEFAULT AS IDENTITY")
		Identity | IdentityNeverReused => return Err(NoForm({ what: "an identity column outside the schema (it is a sequence)", dialect: r.dialect() }))
		Stored(_) => return Err(NoForm({ what: "a stored generated column", dialect: r.dialect() }))
	}
	not_null = if (c.nullable) t("") else t(" NOT NULL")
	default = match c.default {
		Ok(e) => cat([t(" CONSTRAINT "), r.ident("${table}_${c.name}_default")?, t(" DEFAULT ("), r.expr(e)?, t(")")])
		Err(_) => t("")
	}
	json = match c.ty {
		Json | Jsonb => [cat([t("ISJSON("), name, t(") = 1")])]
		_ => []
	}
	tests = c.checks.map_try(
		|k| match k {
			Range(range) =>
				if natural(c.ty, range) {
					Ok([])
				} else {
					Ok([cat([name, t(" BETWEEN ${range.min.to_str()} AND ${range.max.to_str()}")])])
				}
			OneOf(names) => {
				items = names.map_try(|n| r.literal(Text(n)))?
				Ok([cat([name, t(" IN ("), Dialect.Pieces.join(items, ", "), t(")")])])
			}
			# The column type (`VARCHAR(n)`) holds the length.
			MaxLength(_) => Ok([])
			Exact(range) => Ok([cat([name, t(" BETWEEN ${range.min} AND ${range.max}")])])
			Width(n) => Ok([cat([t("DATALENGTH("), name, t(") = ${n.to_str()}")])])
		},
	)?
	all = json.concat(tests.join())
	check =
		if all.is_empty() {
			t("")
		} else {
			cat([t(" CONSTRAINT "), r.ident("${table}_${c.name}_check")?, t(" CHECK ("), Dialect.Pieces.join(all, " AND "), t(")")])
		}
	Ok(cat([name, t(" "), column_type(r, c)?, generated, not_null, default, check]))
}

## `RESTRICT` is `NO ACTION`: the same with no deferred checks.
action_text : Ast.RefAction -> Str
action_text = |a| match a {
	NoAction | Restrict => "NO ACTION"
	Cascade => "CASCADE"
	SetNull => "SET NULL"
	SetDefault => "SET DEFAULT"
}

## A table constraint. The primary key is named `<t>_pkey`, so that a plan
## can drop it by name; the snapshot has the canonical unnamed form.
table_constraint : Dialect.Renderer, Str, Ast.TableConstraint -> Try(Dialect.Pieces, Dialect.RenderError)
table_constraint = |r, table, k| match k {
	PrimaryKey(cols) if canonical(r) => Ok(cat([t("PRIMARY KEY ("), idents(r, cols)?, t(")")]))
	PrimaryKey(cols) => Ok(cat([t("CONSTRAINT "), r.ident("${table}_pkey")?, t(" PRIMARY KEY ("), idents(r, cols)?, t(")")]))
	Unique(u) => Ok(cat([t("CONSTRAINT "), r.ident(u.name)?, t(" UNIQUE ("), idents(r, u.columns)?, t(")")]))
	Check(c) => Ok(cat([t("CONSTRAINT "), r.ident(c.name)?, t(" CHECK ("), r.expr(c.test)?, t(")")]))
	ForeignKey(f) =>
		match f.deferrable {
			NotDeferrable => Ok(cat([t("CONSTRAINT "), r.ident(f.name)?, t(" FOREIGN KEY ("), idents(r, f.columns)?, t(") REFERENCES "), r.qualified(f.schema, f.table)?, t(" ("), idents(r, f.ref_columns)?, t(") ON DELETE ${action_text(f.on_delete)} ON UPDATE ${action_text(f.on_update)}")]))
			Deferrable | InitiallyDeferred => Err(NoForm({ what: "a deferrable foreign key (SQL Server checks a foreign key at each statement)", dialect: r.dialect() }))
		}
}

## An index key: a column. T-SQL indexes no expression.
index_key : Dialect.Renderer, Ast.Expr -> Try(Dialect.Pieces, Dialect.RenderError)
index_key = |r, e| match e {
	Column(_) => r.expr(e)
	_ => Err(NoForm({ what: "an index on an expression", dialect: r.dialect() }))
}

## A table's name in a statement built as text: `[s].[t]`, or `[t]` when
## `schema` is "" (the session's).
table_text : Dialect.Renderer, Str, Str -> Try(Str, Dialect.RenderError)
table_text = |r, schema, name|
	if schema.is_empty() {
		(r.spec.quote_ident)(name)
	} else {
		Ok("${(r.spec.quote_ident)(schema)?}.${(r.spec.quote_ident)(name)?}")
	}

## The name of an object of a schema as a T-SQL text: `N'[s].[t]'` (`N'[t]'`
## for the session's), for `OBJECT_ID` and `sp_rename`.
object_text : Dialect.Renderer, Str, Str -> Try(Str, Dialect.RenderError)
object_text = |r, schema, name| {
	quoted = table_text(r, schema, name)?
	Ok("N'${quoted.replace_each("'", "''")}'")
}

## A column or an index of a table as a T-SQL text: `N'[s].[t].[c]'`, for `sp_rename`.
member_text : Dialect.Renderer, Str, Str, Str -> Try(Str, Dialect.RenderError)
member_text = |r, schema, table, name| {
	quoted = "${table_text(r, schema, table)?}.${(r.spec.quote_ident)(name)?}"
	Ok("N'${quoted.replace_each("'", "''")}'")
}

## A plain T-SQL text literal.
nstring : Str -> Str
nstring = |s| "N'${s.replace_each("'", "''")}'"

## The statements that drop the constraints of one column of these kinds
## (`D` default, `C` check), found by the catalog, so that a renamed table or
## column keeps working (a constraint keeps its first name).
drop_column_constraints : Dialect.Renderer, Str, Str, Str, List(Str) -> Try(Str, Dialect.RenderError)
drop_column_constraints = |r, schema, table, cname, kinds| {
	obj = object_text(r, schema, table)?
	target = table_text(r, schema, table)?
	types = Str.join_with(kinds.map(|k| "'${k}'"), ", ")
	Ok("DECLARE @reify_sql NVARCHAR(MAX) = N''; SELECT @reify_sql = @reify_sql + N'ALTER TABLE ${target.replace_each("'", "''")} DROP CONSTRAINT ' + QUOTENAME(o.name) + N'; ' FROM sys.objects AS o JOIN sys.columns AS c ON c.object_id = o.parent_object_id WHERE o.parent_object_id = OBJECT_ID(${obj}) AND o.type IN (${types}) AND c.name = ${nstring(cname)} AND c.column_id = COALESCE((SELECT d.parent_column_id FROM sys.default_constraints AS d WHERE d.object_id = o.object_id), (SELECT k.parent_column_id FROM sys.check_constraints AS k WHERE k.object_id = o.object_id)); EXEC (@reify_sql)")
}

## The CHECK constraints of a table that read a column, kept in `@reify_add`
## and dropped: a type change refuses a column that a CHECK reads (5074). `EXEC (@reify_add)` makes them again after the change.
kept_checks : Dialect.Renderer, Str, Str, Str -> Try(Str, Dialect.RenderError)
kept_checks = |r, schema, table, cname| {
	target = table_text(r, schema, table)?.replace_each("'", "''")
	# `[column]` as the catalog writes it in a definition, as a LIKE pattern.
	like = "%\\[${cname.replace_each("]", "]]").replace_each("\\", "\\\\").replace_each("%", "\\%").replace_each("_", "\\_").replace_each("[", "\\[")}]%"
	Ok("DECLARE @reify_drop NVARCHAR(MAX) = N'', @reify_add NVARCHAR(MAX) = N''; SELECT @reify_drop = @reify_drop + N'ALTER TABLE ${target} DROP CONSTRAINT ' + QUOTENAME(k.name) + N'; ', @reify_add = @reify_add + N'ALTER TABLE ${target} ADD CONSTRAINT ' + QUOTENAME(k.name) + N' CHECK ' + k.definition + N'; ' FROM sys.check_constraints AS k WHERE k.parent_object_id = OBJECT_ID(${object_text(r, schema, table)?}) AND k.definition LIKE ${nstring(like)} ESCAPE N'\\'; EXEC (@reify_drop)")
}

## A snapshot type without a constraint name after it (`BIGINT CONSTRAINT "t_c_default"`).
bare_type : Str -> Str
bare_type = |ty| match ty.split_first(" CONSTRAINT ") {
	Ok(parts) => parts.before
	Err(_) => ty
}

## A snapshot column as SQL Server runs it: identity is a sequence default.
column_text : Str, Ast.SnapColumn -> Str
column_text = |table, c|
	if c.identity {
		base = c.text.replace_first(" GENERATED BY DEFAULT AS IDENTITY", "")
		seq = Dialect.sequence_name(table, c.name)
		name = Dialect.sql_ident("${table}_${c.name}_default") ?? "\"\""
		"${base} CONSTRAINT ${name} DEFAULT (NEXT VALUE FOR ${Dialect.sql_ident(seq) ?? "\"\""})"
	} else {
		c.text
	}

## A snapshot constraint as SQL Server runs it: the primary key named `<t>_pkey`.
constraint_text : Str, Ast.SnapConstraint -> Str
constraint_text = |table, k| match k.kind {
	PrimaryKey => "CONSTRAINT ${Dialect.sql_ident("${table}_pkey") ?? "\"\""} ${k.text}"
	_ => k.text
}

## The default of a snapshot column, as a named constraint of `ALTER TABLE .. ADD`.
add_default : Dialect.Renderer, Str, Str, Ast.SnapColumn -> Try(Str, Dialect.RenderError)
add_default = |r, schema, table, c| {
	text = if (c.identity) "DEFAULT (NEXT VALUE FOR ${(r.spec.quote_ident)(Dialect.sequence_name(table, c.name))?})" else c.default
	Ok("ALTER TABLE ${table_text(r, schema, table)?} ADD CONSTRAINT ${(r.spec.quote_ident)("${table}_${c.name}_default")?} ${text} FOR ${(r.spec.quote_ident)(c.name)?}")
}

ddl : Dialect.Renderer, Ast.Ddl -> Try(Dialect.Pieces, Dialect.RenderError)
ddl = |r, d| match d {
	CreateTable(x) => {
		cols = x.columns.map_try(|c| column_def(r, x.name, c))?
		cons = x.constraints.map_try(|k| table_constraint(r, x.name, k))?
		create = cat([t("CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" ("), Dialect.Pieces.join(cols.concat(cons), ", "), t(")")])
		if x.if_absent {
			Ok(cat([t("IF OBJECT_ID(${object_text(r, x.schema, x.name)?}, N'U') IS NULL "), create]))
		} else {
			Ok(create)
		}
	}
	DropTable(x) => Ok(cat([t(if (x.if_present) "DROP TABLE IF EXISTS " else "DROP TABLE "), r.qualified(x.schema, x.name)?]))
	AddColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD "), column_def(r, x.table, x.column)?]))
	# The column's default and checks first: T-SQL refuses to drop a column they read (5074).
	DropColumn(x) => Ok(t("${drop_column_constraints(r, x.schema, x.table, x.column, ["D", "C"])?}; ALTER TABLE ${table_text(r, x.schema, x.table)?} DROP COLUMN ${(r.spec.quote_ident)(x.column)?}"))
	RenameColumn(x) => Ok(t("EXEC sp_rename ${member_text(r, x.schema, x.table, x.from)?}, ${nstring(x.to)}, N'COLUMN'"))
	CreateIndex(x) => {
		keys = x.keys.map_try(|k| index_key(r, k))?
		Ok(cat([t(if (x.unique) "CREATE UNIQUE INDEX " else "CREATE INDEX "), r.ident(x.name)?, t(" ON "), r.qualified(x.schema, x.table)?, t(" ("), Dialect.Pieces.join(keys, ", "), t(")"), index_filter(r, x.filter)?]))
	}
	DropIndex(x) => Ok(cat([t("DROP INDEX "), r.ident(x.name)?, t(" ON "), r.qualified(x.schema, x.table)?]))
	CreateSnapTable(x) => {
		parts = x.columns.map(|c| column_text(x.name, c)).concat(x.constraints.map(|k| constraint_text(x.name, k)))
		Ok(cat([t("CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" (${Str.join_with(parts, ", ")})")]))
	}
	CreateSnapIndex(x) => Ok(t(x.text))
	AddSnapColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD ${column_text(x.table, x.column)}")]))
	# One exact statement per change (03 R141): a type change keeps the old
	# nullability, a nullability change has the new type. A default blocks a
	# type change (5074): it is dropped first and made again after.
	AlterColumn(x) => {
		table = table_text(r, x.schema, x.table)?
		cname = (r.spec.quote_ident)(x.to.name)?
		alter = |ty, not_null| "ALTER TABLE ${table} ALTER COLUMN ${cname} ${bare_type(ty)}${if (not_null) " NOT NULL" else " NULL"}"
		match x.change {
			Type(_) => {
				drop = drop_column_constraints(r, x.schema, x.table, x.to.name, ["D"])?
				again = if (x.from.default == x.to.default and (x.to.default != "" or x.to.identity)) "; ${add_default(r, x.schema, x.table, x.to)?}" else ""
				checks = kept_checks(r, x.schema, x.table, x.from.name)?
				Ok(t("${checks}; ${drop}; ${alter(x.to.ty, x.from.not_null)}; EXEC (@reify_add)${again}"))
			}
			DropNotNull => Ok(t(alter(x.to.ty, Bool.False)))
			SetNotNull => Ok(t(alter(x.to.ty, Bool.True)))
			DropDefault => Ok(t(drop_column_constraints(r, x.schema, x.table, x.to.name, ["D"])?))
			SetDefault => Ok(t("${drop_column_constraints(r, x.schema, x.table, x.to.name, ["D"])?}; ${add_default(r, x.schema, x.table, x.to)?}"))
			DropIdentity | AddIdentity => Err(NoForm({ what: "a change of an identity column in place", dialect: r.dialect() }))
			Whole(_) => Err(NoForm({ what: "a change of a whole column (one statement for several changes)", dialect: r.dialect() }))
		}
	}
	AddConstraint(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD ${constraint_text(x.table, x.constraint)}")]))
	# Every constraint has a name (the primary key `<t>_pkey`): `kind` is not needed (03 R156).
	DropConstraint(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP CONSTRAINT "), r.ident(x.name)?]))
	# `sp_rename` paths name the schema when it is set (03 R405, supersedes R369).
	RenameTable(x) => Ok(t("EXEC sp_rename ${object_text(r, x.schema, x.from)?}, ${nstring(x.to)}"))
	RenameConstraint(x) => Ok(t("EXEC sp_rename ${object_text(r, x.schema, x.from)?}, ${nstring(x.to)}, N'OBJECT'"))
	RenameIndex(x) => Ok(t("EXEC sp_rename ${member_text(r, x.schema, x.table, x.from)?}, ${nstring(x.to)}, N'INDEX'"))
	# `CREATE SCHEMA` must be first in its batch (111): through `EXEC`, so that
	# it runs inside a plan's transaction (03 R405).
	CreateSchema(x) => Ok(t("IF SCHEMA_ID(${nstring(x.name)}) IS NULL EXEC(${nstring("CREATE SCHEMA ${(r.spec.quote_ident)(x.name)?}")})"))
	# A move: `ALTER SCHEMA .. TRANSFER`; to the session's schema (""), the
	# name `SCHEMA_NAME()` gives, through `EXEC`.
	SetSchema(x) =>
		if x.to.is_empty() {
			Ok(t("DECLARE @reify_to NVARCHAR(MAX) = N'ALTER SCHEMA ' + QUOTENAME(SCHEMA_NAME()) + ${nstring(" TRANSFER ${table_text(r, x.schema, x.table)?}")}; EXEC (@reify_to)"))
		} else {
			Ok(t("ALTER SCHEMA ${(r.spec.quote_ident)(x.to)?} TRANSFER ${table_text(r, x.schema, x.table)?}"))
		}
	# T-SQL starts a sequence at the lowest value of its type unless told (19 G36).
	CreateSequence(x) => Ok(cat([t("CREATE SEQUENCE "), r.ident(x.name)?, t(" AS BIGINT START WITH 1 INCREMENT BY 1")]))
	_ => (Dialect.standard.ddl)(r, d)
}

# ------------------------------------------------------------------ catalog

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |text, columns| { sql: text, params: [], columns, returns_rows: Bool.True }

## The type of a column as `catalog_type` writes a snapshot type: lower case, no spaces after commas.
type_text : Str
type_text = "LOWER(CASE WHEN y.name IN (N'nvarchar', N'nchar') THEN y.name + N'(' + CASE WHEN c.max_length = -1 THEN N'max' ELSE CAST(c.max_length / 2 AS NVARCHAR(10)) END + N')' WHEN y.name IN (N'varbinary', N'binary', N'varchar', N'char') THEN y.name + N'(' + CASE WHEN c.max_length = -1 THEN N'max' ELSE CAST(c.max_length AS NVARCHAR(10)) END + N')' WHEN y.name IN (N'decimal', N'numeric') THEN y.name + N'(' + CAST(c.precision AS NVARCHAR(10)) + N',' + CAST(c.scale AS NVARCHAR(10)) + N')' WHEN y.name IN (N'datetime2', N'time', N'datetimeoffset') THEN y.name + N'(' + CAST(c.scale AS NVARCHAR(10)) + N')' ELSE y.name END)"

## The schemas `verify!` reads: every one but SQL Server's own (`sys`,
## `INFORMATION_SCHEMA`, `guest` and the `db_*` roles), with
## `t` a `sys.tables` row.
user_schemas : Str
user_schemas = "t.is_ms_shipped = 0 AND SCHEMA_NAME(t.schema_id) NOT IN (N'sys', N'INFORMATION_SCHEMA', N'guest') AND SCHEMA_NAME(t.schema_id) NOT LIKE N'db[_]%'"

## The schema of the table `t` and whether it is the session's (`SCHEMA_NAME()`).
schema_cols : Str
schema_cols = "SCHEMA_NAME(t.schema_id) AS [schema]"

catalog_requests : List(Dialect.Request)
catalog_requests = [
	rows_request("SELECT ${schema_cols}, t.name AS [table], CAST(CASE WHEN t.schema_id = SCHEMA_ID() THEN 1 ELSE 0 END AS BIT) AS [current] FROM sys.tables AS t WHERE ${user_schemas} ORDER BY 1, 2", ["schema", "table", "current"]),
	rows_request("SELECT ${schema_cols}, t.name AS [table], c.name AS [column], ${type_text} AS [type], CAST(1 - c.is_nullable AS BIT) AS [not_null], CAST(0 AS BIT) AS [identity], COALESCE(d.definition, N'') AS [default] FROM sys.columns AS c JOIN sys.tables AS t ON t.object_id = c.object_id JOIN sys.types AS y ON y.user_type_id = c.user_type_id LEFT JOIN sys.default_constraints AS d ON d.parent_object_id = c.object_id AND d.parent_column_id = c.column_id WHERE ${user_schemas} ORDER BY 1, 2, c.column_id", ["schema", "table", "column", "type", "not_null", "identity", "default"]),
	rows_request("SELECT ${schema_cols}, t.name AS [table], CASE WHEN k.type = 'PK' THEN N'PRIMARY KEY' ELSE N'UNIQUE' END AS [kind], k.name AS [name], STRING_AGG(c.name, N',') WITHIN GROUP (ORDER BY ic.key_ordinal) AS [columns], N'' AS [ref_schema], N'' AS [ref_table], N'' AS [ref_columns], N'' AS [on_delete], N'' AS [on_update] FROM sys.key_constraints AS k JOIN sys.tables AS t ON t.object_id = k.parent_object_id JOIN sys.index_columns AS ic ON ic.object_id = k.parent_object_id AND ic.index_id = k.unique_index_id JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id WHERE ${user_schemas} GROUP BY t.schema_id, t.name, k.type, k.name UNION ALL SELECT ${schema_cols}, t.name, N'FOREIGN KEY', f.name, STRING_AGG(c.name, N',') WITHIN GROUP (ORDER BY fc.constraint_column_id), MAX(SCHEMA_NAME(rt.schema_id)), MAX(rt.name), STRING_AGG(rc.name, N',') WITHIN GROUP (ORDER BY fc.constraint_column_id), MAX(REPLACE(f.delete_referential_action_desc, N'_', N' ')), MAX(REPLACE(f.update_referential_action_desc, N'_', N' ')) FROM sys.foreign_keys AS f JOIN sys.tables AS t ON t.object_id = f.parent_object_id JOIN sys.tables AS rt ON rt.object_id = f.referenced_object_id JOIN sys.foreign_key_columns AS fc ON fc.constraint_object_id = f.object_id JOIN sys.columns AS c ON c.object_id = fc.parent_object_id AND c.column_id = fc.parent_column_id JOIN sys.columns AS rc ON rc.object_id = fc.referenced_object_id AND rc.column_id = fc.referenced_column_id WHERE ${user_schemas} GROUP BY t.schema_id, t.name, f.name ORDER BY 1, 2, 4", ["schema", "table", "kind", "name", "columns", "ref_schema", "ref_table", "ref_columns", "on_delete", "on_update"]),
	rows_request("SELECT ${schema_cols}, t.name AS [table], i.name AS [name] FROM sys.indexes AS i JOIN sys.tables AS t ON t.object_id = i.object_id WHERE i.is_primary_key = 0 AND i.is_unique_constraint = 0 AND i.type > 0 AND ${user_schemas} ORDER BY 1, 2, 3", ["schema", "table", "name"]),
	rows_request("SELECT ${schema_cols}, t.name AS [table], k.name AS [name], k.definition AS [check] FROM sys.check_constraints AS k JOIN sys.tables AS t ON t.object_id = k.parent_object_id WHERE ${user_schemas} ORDER BY 1, 2, 3", ["schema", "table", "name", "check"]),
]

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
						match kind {
							ForeignKey => { ..key, ref_schema: Dialect.cell_text(x, "ref_schema"), ref_table: Dialect.cell_text(x, "ref_table"), ref_columns: split(Dialect.cell_text(x, "ref_columns")), on_delete: Dialect.cell_text(x, "on_delete"), on_update: Dialect.cell_text(x, "on_update"), name: Dialect.cell_text(x, "name") }
							_ => key
						}
					},
				),
				indexes: mine(indexes).map(|x| Dialect.cell_text(x, "name")),
			}
		},
	)
}

## A snapshot type as the catalog query writes it: lower case, no collation,
## no constraint name, no space after a comma.
catalog_type : Str -> Str
catalog_type = |ty| {
	bare = match bare_type(ty).split_first(" COLLATE ") {
		Ok(parts) => parts.before
		Err(_) => bare_type(ty)
	}
	bare.replace_each(", ", ",").with_ascii_lowercased()
}

# ------------------------------------------------------------------ tests

Ms : Mssql.Db({})

users : Sql.Table(Ms, { id : I64 })
users = Sql.table("users")

## A table of the schema `app`.
app_users : Sql.Table(Ms, { id : I64, name : Str })
app_users = Sql.table_in("app", "users")

app_users_def : Sql.Defined(Ms)
app_users_def = app_users.define().identity(|u| u.id).done()

# `Sql.create` makes the schema first, in SQL Server's form (03 R405).
expect
	match Sql.create([app_users_def]).to_sql() {
		Ok(steps) => steps.map(|s| s.sql).take_first(2) == ["IF SCHEMA_ID(N'app') IS NULL EXEC(N'CREATE SCHEMA [app]')", "CREATE SEQUENCE [users_id_seq] AS BIGINT START WITH 1 INCREMENT BY 1"]
		Err(_) => Bool.False
	}

## The finished text of one statement, or the error's message.
sql : Ast.Stmt -> Str
sql = |s| match prepared(s).to_sql() {
	Ok([step]) => step.sql
	Ok(steps) => Str.join_with(steps.map(|x| x.sql), "; ")
	Err(Db(Unsupported(why))) => "ERROR: ${why}"
	Err(_) => "ERROR"
}

prepared : Ast.Stmt -> Sql.Prepared(Ms, {})
prepared = |s| Sql.from_ast(s, |_| Err(NotFound))

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

read : Ast.Expr -> Ast.Stmt
read = |filter| Select({ ..Ast.select, outputs: [{ alias: "id", value: col("id") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

out : Ast.Expr -> Ast.Stmt
out = |e| Select({ ..Ast.select, outputs: [{ alias: "v", value: e }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })

column : Str, Ast.SqlType -> Ast.ColumnDef
column = |name, ty| { name, ty, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }

## A node of a plan, as the plan writes it (`Migrate.stmt`).
planned : Ast.Ddl -> Str
planned = |d| match Dialect.renderer(Mssql.spec, []).ddl(d) {
	Ok(p) => Dialect.Pieces.finish(p, |_| "").sql
	Err(e) => "ERROR: ${e.message()}"
}

expect Sql.config_of(users).spec().name == "mssql"
expect Sql.config_of(users).capabilities() == ["mssql", "returning", "right_join", "on_conflict", "savepoints", "schemas"]

# Identifiers: brackets, `]` doubled; at most 128 characters (19 G23).
expect Mssql.ident("a]b") == Ok("[a]]b]")
expect Mssql.ident(Str.repeat("é", 128)).is_ok() and Mssql.ident(Str.repeat("a", 129)).is_err() and Mssql.ident(Str.repeat("😀", 65)).is_err()
expect sql(Select({ ..Ast.select, outputs: [{ alias: Str.repeat("a", 129), value: Literal(Int(1)) }] })).starts_with("ERROR: the identifier `aaaa")

# Placeholders `@pN`, reused; slot casts (19 G21, G22, 03 R133).
expect {
	s = read(And([Compare({ op: Eq, left: col("a"), right: Slot({ at: 0, ty: BigInt }) }), Compare({ op: Eq, left: col("b"), right: Slot({ at: 0, ty: BigInt }) }), Compare({ op: Lt, left: col("c"), right: Slot({ at: 1, ty: Timestamp }) }), Compare({ op: Eq, left: col("d"), right: Slot({ at: 2, ty: Bytes }) }), Compare({ op: Eq, left: col("e"), right: Slot({ at: 3, ty: Text }) })]))
	sql(s) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE (([t1].[a] = @p1) AND ([t1].[b] = @p1) AND ([t1].[c] < CAST(@p2 AS DATETIME2(6))) AND ([t1].[d] = CAST(@p3 AS VARBINARY(MAX))) AND ([t1].[e] = @p4 COLLATE Latin1_General_100_BIN2))"
}

# A list parameter through OPENJSON (19 §4).
expect sql(read(InSlot({ value: col("a"), at: 0, item: Text }))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE ([t1].[a] IN (SELECT [j].[v] FROM OPENJSON(@p1) WITH ([v] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 '$') AS [j]))"

# Predicate and value contexts (19 G19, G20, 03 R114).
expect sql(read(col("active"))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE ([t1].[active] = 1)"
expect sql(read(Not(col("active")))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE (NOT ([t1].[active] = 1))"
expect sql(read(And([]))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE (1 = 1)"
expect sql(read(InList({ value: col("a"), items: [] }))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE (1 = 0)"
expect sql(out(Compare({ op: Same, left: col("a"), right: col("c") }))) == "SELECT CASE WHEN ([t1].[a] IS NOT DISTINCT FROM [t1].[c]) THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS [v] FROM [t] AS [t1]"
expect sql(out(Exists(read(col("b"))))) == "SELECT CASE WHEN EXISTS (SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE ([t1].[b] = 1)) THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS [v] FROM [t] AS [t1]"
expect sql(out(Literal(Bool(Bool.True)))) == "SELECT 1 AS [v] FROM [t] AS [t1]"

# FILTER as CASE; COUNT_BIG; the casts of SUM and AVG; CONCAT; lengths (19 G2, G3, G15, G16, 03 R131).
expect {
	f = Ok(Compare({ op: Gt, left: col("a"), right: Literal(Int(1)) }))
	sql(out(Aggregate({ name: "count", args: [], distinct: Bool.False, filter: f }))) == "SELECT COUNT_BIG(CASE WHEN ([t1].[a] > 1) THEN 1 END) AS [v] FROM [t] AS [t1]"
		and sql(out(Coalesce([Cast({ value: Aggregate({ name: "sum", args: [col("a")], distinct: Bool.False, filter: Err(None) }), to: BigInt }), Literal(Int(0))]))) == "SELECT COALESCE(CAST(sum(CAST([t1].[a] AS BIGINT)) AS BIGINT), 0) AS [v] FROM [t] AS [t1]"
		and sql(out(Cast({ value: Aggregate({ name: "avg", args: [col("a")], distinct: Bool.False, filter: Err(None) }), to: Double }))) == "SELECT CAST(avg(CAST([t1].[a] AS FLOAT)) AS FLOAT) AS [v] FROM [t] AS [t1]"
		and sql(out(Call({ name: "||", args: [col("a"), col("b")], distinct: Bool.False }))) == "SELECT CONCAT([t1].[a], [t1].[b]) AS [v] FROM [t] AS [t1]"
		and sql(out(Call({ name: "length", args: [col("a")], distinct: Bool.False }))) == "SELECT (DATALENGTH([t1].[a]) / 2) AS [v] FROM [t] AS [t1]"
		and sql(out(Call({ name: "strpos", args: [col("a"), Slot({ at: 0, ty: Text })], distinct: Bool.False }))) == "SELECT (CASE WHEN DATALENGTH(@p1 COLLATE Latin1_General_100_BIN2) = 0 THEN 1 ELSE CHARINDEX(@p1 COLLATE Latin1_General_100_BIN2, [t1].[a]) END) AS [v] FROM [t] AS [t1]"
		and sql(out(Call({ name: "octet_length", args: [col("a")], distinct: Bool.False }))) == "SELECT DATALENGTH(CAST([t1].[a] COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS VARCHAR(MAX))) AS [v] FROM [t] AS [t1]"
		and sql(out(Keyword(CurrentTimestamp))) == "SELECT SYSUTCDATETIME() AS [v] FROM [t] AS [t1]"
}

# NULLS placement as a key; OFFSET .. FETCH with ORDER BY (SELECT NULL) (19 G4, G13).
expect {
	q = |direction, nulls| sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), order_by: [{ key: col("a"), direction, nulls }], offset: Ok(Literal(Int(2))) }))
	q(Asc, First) == "SELECT [t1].[a] AS [a] FROM [t] AS [t1] ORDER BY [t1].[a] ASC OFFSET 2 ROWS"
		and q(Asc, Last) == "SELECT [t1].[a] AS [a] FROM [t] AS [t1] ORDER BY CASE WHEN ([t1].[a] IS NULL) THEN 1 ELSE 0 END ASC, [t1].[a] ASC OFFSET 2 ROWS"
		and q(Desc, First) == "SELECT [t1].[a] AS [a] FROM [t] AS [t1] ORDER BY CASE WHEN ([t1].[a] IS NULL) THEN 1 ELSE 0 END DESC, [t1].[a] DESC OFFSET 2 ROWS"
}
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), limit: Ok(Slot({ at: 0, ty: BigInt })) })) == "SELECT [t1].[a] AS [a] FROM [t] AS [t1] ORDER BY (SELECT NULL) OFFSET 0 ROWS FETCH NEXT @p1 ROWS ONLY"

# No ORDER BY in a subquery without a limit (19 G9).
expect {
	inner = Select({ ..Ast.select, outputs: [{ alias: "x", value: Column({ source: "v", name: "x" }) }], source: Ok(Table({ schema: "", name: "vals", alias: "v" })), order_by: [{ key: Column({ source: "v", name: "x" }), direction: Asc, nulls: Default }] })
	sql(read(InQuery({ value: col("a"), body: inner }))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE ([t1].[a] IN (SELECT [v].[x] AS [x] FROM [vals] AS [v]))"
}

# WITH without RECURSIVE, and OPTION (MAXRECURSION 0) (19 G7).
expect {
	seed = Select({ ..Ast.select, outputs: [{ alias: "n", value: Literal(Int(0)) }] })
	cte = { name: "c", columns: ["n"], recursive: Bool.True, materialized: Default, body: seed }
	sql(Select({ ..Ast.select, ctes: [cte], outputs: [{ alias: "n", value: Column({ source: "c", name: "n" }) }], source: Ok(Table({ schema: "", name: "c", alias: "c" })) })) == "WITH [c]([n]) AS (SELECT CAST(0 AS BIGINT) AS [n]) SELECT [c].[n] AS [n] FROM [c] AS [c] OPTION (MAXRECURSION 0)"
}

# No GROUPS frame, no RANGE with an offset, no row locks, no DISTINCT ON (19 G5, G12, §3.5).
expect sql(out(Window({ call: Call({ name: "sum", args: [col("a")], distinct: Bool.False }), over: { base: Err(None), partition: [], order_by: [], frame: Ok({ units: Groups, start: UnboundedPreceding, end: Current, exclude: NoOthers }) } }))) == "ERROR: a GROUPS window frame has no form on mssql"
expect sql(out(Window({ call: Call({ name: "sum", args: [col("a")], distinct: Bool.False }), over: { base: Err(None), partition: [], order_by: [{ key: col("a"), direction: Asc, nulls: Default }], frame: Ok({ units: Range, start: Preceding(Literal(Int(1))), end: Current, exclude: NoOthers }) } }))) == "ERROR: a RANGE window frame with an offset has no form on mssql"
expect sql(out(Window({ call: Call({ name: "row_number", args: [], distinct: Bool.False }), over: { base: Err(None), partition: [col("b")], order_by: [], frame: Err(None) } }))) == "SELECT row_number() OVER (PARTITION BY [t1].[b] ORDER BY (SELECT NULL)) AS [v] FROM [t] AS [t1]"
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: Update, of: [], wait: Wait }] })) == "ERROR: a row lock needs the capability `row_locks`, which this mssql database type does not declare"
expect sql(Select({ ..Ast.select, distinct: DistinctOn([col("a")]), outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })) == "ERROR: DISTINCT ON needs the capability `distinct_on`, which this mssql database type does not declare"

# Literals: N'..' with the binary collation, a float with E0, bytes 0x.. (19 G25, G26).
expect {
	lit = |l| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Literal(l) }] }))
	lit(Float(1.5)) == "SELECT 1.5E0 AS [v]" and lit(Text("it's")) == "SELECT N'it''s' COLLATE Latin1_General_100_BIN2 AS [v]" and lit(Bytes([0, 255])) == "SELECT 0x00ff AS [v]"
}

# Writes: OUTPUT; no insert alias; UPDATE .. FROM; DELETE t1 FROM (19 G27, G30, G32, G33).
expect {
	row = |id, a| [Value(Literal(Int(id))), Value(Literal(Int(a)))]
	ins = |returning| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values([row(1, 100)]), conflict: Err(None), returning })
	sql(ins([])) == "INSERT INTO [w] ([id], [a]) VALUES (1, 100)"
		and sql(ins([{ alias: "id", value: col("id") }])) == "INSERT INTO [w] ([id], [a]) OUTPUT INSERTED.[id] AS [id] VALUES (1, 100)"
}
expect sql(Update({ ctes: [], schema: "", table: "w", alias: "t1", set: [{ column: "a", value: Arith({ op: Add, left: col("a"), right: Literal(Int(1)) }) }], from: Err(None), filter: Ok(col("on")), returning: [{ alias: "a", value: col("a") }] })) == "UPDATE [t1] SET [a] = ([t1].[a] + 1) OUTPUT INSERTED.[a] AS [a] FROM [w] AS [t1] WHERE ([t1].[on] = 1)"
expect sql(Update({ ctes: [], schema: "", table: "w", alias: "w", set: [{ column: "a", value: Column({ source: "t2", name: "a" }) }], from: Ok(Table({ schema: "", name: "o", alias: "t2" })), filter: Ok(Compare({ op: Eq, left: Column({ source: "w", name: "id" }), right: Column({ source: "t2", name: "id" }) })), returning: [] })) == "UPDATE [w] SET [a] = [t2].[a] FROM [w] AS [w], [o] AS [t2] WHERE ([w].[id] = [t2].[id])"
expect sql(Delete({ ctes: [], schema: "", table: "w", alias: "t1", using: Err(None), filter: Ok(Compare({ op: Eq, left: col("id"), right: Literal(Int(1)) })), returning: [{ alias: "id", value: col("id") }] })) == "DELETE [t1] OUTPUT DELETED.[id] AS [id] FROM [w] AS [t1] WHERE ([t1].[id] = 1)"

# An upsert is MERGE .. WITH (HOLDLOCK) (19 G29, 03 R122).
expect {
	row = |id, a| [Value(Literal(Int(id))), Value(Literal(Int(a)))]
	sets = Set([{ column: "a", value: Arith({ op: Add, left: Column({ source: "excluded", name: "a" }), right: col("a") }) }])
	ins = |action, returning| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values([row(1, 100), row(9, 9)]), conflict: Ok({ target: ["id"], action, filter: Err(None) }), returning })
	sql(ins(sets, [])) == "MERGE INTO [w] WITH (HOLDLOCK) AS [t1] USING (VALUES (1, 100), (9, 9)) AS [reify_src] ([id], [a]) ON ([t1].[id] = [reify_src].[id]) WHEN MATCHED THEN UPDATE SET [a] = ([reify_src].[a] + [t1].[a]) WHEN NOT MATCHED THEN INSERT ([id], [a]) VALUES ([reify_src].[id], [reify_src].[a]);"
		and sql(ins(Nothing, [])) == "MERGE INTO [w] WITH (HOLDLOCK) AS [t1] USING (VALUES (1, 100), (9, 9)) AS [reify_src] ([id], [a]) ON ([t1].[id] = [reify_src].[id]) WHEN NOT MATCHED THEN INSERT ([id], [a]) VALUES ([reify_src].[id], [reify_src].[a]);"
		# A MERGE with RETURNING that one row per step splits is refused (03 R176).
		and sql(ins(sets, [{ alias: "id", value: col("id") }])) == "ERROR: an upsert whose rows become more than one statement; give the rows as a list has no form on mssql"
}

# DDL: types, keyed text, named defaults and checks, the primary key's name (19 §2.5, G37, G41).
expect {
	cols = [{ ..column("e", Text), keyed: Bool.True }, { ..column("s", Text), nullable: Bool.True, default: Ok(Literal(Text("d"))) }, column("b", Boolean), { ..column("u", SmallInt), checks: [Range({ min: 0, max: 255 })] }, { ..column("k", Text), checks: [OneOf(["red", "green"])] }, column("x", Bytes), column("d", Numeric({ precision: 39, scale: 18 })), column("at", Timestamp), column("j", Jsonb), column("q", Uuid)]
	sql(Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: cols, constraints: [PrimaryKey(["e"])] })))
		== "CREATE TABLE [k] ([e] NVARCHAR(450) COLLATE Latin1_General_100_BIN2 NOT NULL, [s] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 CONSTRAINT [k_s_default] DEFAULT (N'd' COLLATE Latin1_General_100_BIN2), [b] BIT NOT NULL, [u] SMALLINT NOT NULL CONSTRAINT [k_u_check] CHECK ([u] BETWEEN 0 AND 255), [k] NVARCHAR(5) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [k_k_check] CHECK ([k] IN (N'red' COLLATE Latin1_General_100_BIN2, N'green' COLLATE Latin1_General_100_BIN2)), [x] VARBINARY(MAX) NOT NULL, [d] DECIMAL(38, 18) NOT NULL, [at] DATETIME2(6) NOT NULL, [j] NVARCHAR(MAX) NOT NULL CONSTRAINT [k_j_check] CHECK (ISJSON([j]) = 1), [q] CHAR(36) COLLATE Latin1_General_100_BIN2 NOT NULL, CONSTRAINT [k_pkey] PRIMARY KEY ([e]))"
}
expect {
	fk = |action| Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.True, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: action, on_update: NoAction, deferrable: NotDeferrable })] }))
	sql(fk(Restrict)) == "IF OBJECT_ID(N'[c]', N'U') IS NULL CREATE TABLE [c] ([p] BIGINT NOT NULL, CONSTRAINT [c_p_fkey] FOREIGN KEY ([p]) REFERENCES [p] ([id]) ON DELETE NO ACTION ON UPDATE NO ACTION)"
}
# A foreign key's options (27 K6): RESTRICT is NO ACTION on update too, and no deferral.
expect {
	fk = |on_update, deferrable| sql(Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_link", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: Cascade, on_update, deferrable })] })))
	fk(Restrict, NotDeferrable) == "CREATE TABLE [c] ([p] BIGINT NOT NULL, CONSTRAINT [c_link] FOREIGN KEY ([p]) REFERENCES [p] ([id]) ON DELETE CASCADE ON UPDATE NO ACTION)"
		and fk(SetDefault, NotDeferrable).ends_with(" ON DELETE CASCADE ON UPDATE SET DEFAULT)")
		and fk(Cascade, InitiallyDeferred) == "ERROR: a deferrable foreign key (SQL Server checks a foreign key at each statement) has no form on mssql"
		and planned(RenameConstraint({ schema: "", table: "c", from: "c_p_fkey", to: "c_link" })) == "EXEC sp_rename N'[c_p_fkey]', N'c_link', N'OBJECT'"
}
expect sql(Ddl(CreateTable({ schema: "", name: "z", if_absent: Bool.False, columns: [column("z", TimestampTz)], constraints: [] }))) == "ERROR: TIMESTAMPTZ (DATETIMEOFFSET keeps the offset) has no form on mssql"
expect sql(Ddl(CreateIndex({ schema: "", name: "i", table: "t", unique: Bool.False, keys: [Column({ source: "", name: "a" })], filter: Ok(IsNull(Column({ source: "", name: "a" }))) }))) == "CREATE INDEX [i] ON [t] ([a]) WHERE ([a] IS NULL)"

# The plan's statements (03 R141, R155, R156, R160).
expect {
	from = { name: "n", text: "\"n\" INT CONSTRAINT \"t_n_default\" DEFAULT (1)", ty: "INT CONSTRAINT \"t_n_default\"", not_null: Bool.False, default: "DEFAULT (1)", checks: "", identity: Bool.False }
	to = { ..from, text: "\"n\" BIGINT CONSTRAINT \"t_n_default\" DEFAULT (1)", ty: "BIGINT CONSTRAINT \"t_n_default\"" }
	planned(AlterColumn({ schema: "", table: "t", from, to, change: Type({ convert: Bool.False }) })).ends_with("; ALTER TABLE [t] ALTER COLUMN [n] BIGINT NULL; EXEC (@reify_add); ALTER TABLE [t] ADD CONSTRAINT [t_n_default] DEFAULT (1) FOR [n]")
		and planned(AlterColumn({ schema: "", table: "t", from, to, change: SetNotNull })) == "ALTER TABLE [t] ALTER COLUMN [n] BIGINT NOT NULL"
		and planned(DropConstraint({ schema: "", table: "t", name: "t_pkey", kind: PrimaryKey })) == "ALTER TABLE [t] DROP CONSTRAINT [t_pkey]"
		and planned(DropIndex({ schema: "", name: "i", table: "t" })) == "DROP INDEX [i] ON [t]"
		and planned(RenameIndex({ schema: "", table: "t", from: "a", to: "b" })) == "EXEC sp_rename N'[t].[a]', N'b', N'INDEX'"
		and planned(RenameTable({ schema: "", from: "a", to: "b" })) == "EXEC sp_rename N'[a]', N'b'"
		and planned(CreateSequence({ name: "t_id_seq" })) == "CREATE SEQUENCE [t_id_seq] AS BIGINT START WITH 1 INCREMENT BY 1"
}
expect {
	id = { name: "id", text: "\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.True }
	planned(CreateSnapTable({ schema: "", name: "items", columns: [id], constraints: [{ key: "PRIMARY KEY", kind: PrimaryKey, text: "PRIMARY KEY (\"id\")", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], refs: "", on_delete: "", on_update: "", deferrable: "" }], strict: Bool.False }))
		== "CREATE TABLE [items] (\"id\" BIGINT NOT NULL CONSTRAINT \"items_id_default\" DEFAULT (NEXT VALUE FOR \"items_id_seq\"), CONSTRAINT \"items_pkey\" PRIMARY KEY (\"id\"))"
}

expect Mssql.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.False }) == Ok({ begin: "BEGIN TRANSACTION", enter: [], leave: [] })
expect Mssql.begin({ isolation: Serializable, sqlite_mode: Immediate, read_only: Bool.False }) == Ok({ begin: "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE", enter: ["BEGIN TRANSACTION"], leave: ["SET TRANSACTION ISOLATION LEVEL READ COMMITTED"] })
expect Mssql.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.True }) == Err("a read-only transaction has no form on mssql")

# Classification by error number (19 §2.8, 03 R120), with the names of the
# message in `info` (03 R397, R398; the texts of SQL Server 2022 CU28).
info : Dialect.ServerFailure, { schema : Str, table : Str, column : Str, constraint : Str, detail : Str } -> Dialect.ServerInfo
info = |f, x| { ..Dialect.info_of(f), schema: x.schema, table: x.table, column: x.column, constraint: x.constraint, detail: x.detail }

expect {
	f : Dialect.ServerFailure
	f = { code: "2627", message: "Violation of UNIQUE KEY constraint 'users_email_key'. Cannot insert duplicate key in object 'dbo.users'. The duplicate key value is (a)." }
	Mssql.classify(f) == Unique({ constraint: "users_email_key", info: info(f, { schema: "dbo", table: "users", column: "", constraint: "users_email_key", detail: "The duplicate key value is (a)." }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "2627", message: "Violation of PRIMARY KEY constraint 'PK__a__3213E83F'. Cannot insert duplicate key in object 'app.a'. The duplicate key value is (1)." }
	Mssql.classify(f) == Unique({ constraint: "PK__a__3213E83F", info: info(f, { schema: "app", table: "a", column: "", constraint: "PK__a__3213E83F", detail: "The duplicate key value is (1)." }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "2601", message: "Cannot insert duplicate key row in object 'dbo.a' with unique index 'a_n_index'. The duplicate key value is (m)." }
	Mssql.classify(f) == Unique({ constraint: "a_n_index", info: info(f, { schema: "dbo", table: "a", column: "", constraint: "a_n_index", detail: "The duplicate key value is (m)." }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1205", message: "Transaction (Process ID 52) was deadlocked on lock resources with another process and has been chosen as the deadlock victim. Rerun the transaction." }
	Mssql.classify(f) == Deadlock({ info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "3960", message: "Snapshot isolation transaction aborted due to update conflict." }
	Mssql.classify(f) == Serialization({ info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1222", message: "Lock request time out period exceeded." }
	Mssql.classify(f) == LockNotAvailable({ info: Dialect.info_of(f) })
}
# 547 of an INSERT names the referenced table; of a DELETE, the referencing one (03 R400).
expect {
	f : Dialect.ServerFailure
	f = { code: "547", message: "The INSERT statement conflicted with the FOREIGN KEY constraint \"b_a_fkey\". The conflict occurred in database \"p15probe\", table \"dbo.a\", column 'id'." }
	Mssql.classify(f) == ForeignKey({ constraint: "b_a_fkey", info: info(f, { schema: "dbo", table: "a", column: "id", constraint: "b_a_fkey", detail: "" }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "547", message: "The DELETE statement conflicted with the REFERENCE constraint \"b_a_fkey\". The conflict occurred in database \"p15probe\", table \"dbo.b\", column 'a_id'." }
	Mssql.classify(f) == ForeignKey({ constraint: "b_a_fkey", info: info(f, { schema: "dbo", table: "b", column: "a_id", constraint: "b_a_fkey", detail: "" }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "547", message: "The INSERT statement conflicted with the CHECK constraint \"a_age_check\". The conflict occurred in database \"p15probe\", table \"dbo.a\", column 'age'." }
	Mssql.classify(f) == Check({ constraint: "a_age_check", info: info(f, { schema: "dbo", table: "a", column: "age", constraint: "a_age_check", detail: "" }) })
}
# A table check names no column.
expect {
	f : Dialect.ServerFailure
	f = { code: "547", message: "The UPDATE statement conflicted with the CHECK constraint \"a_range\". The conflict occurred in database \"p15probe\", table \"app.a\"." }
	Mssql.classify(f) == Check({ constraint: "a_range", info: info(f, { schema: "app", table: "a", column: "", constraint: "a_range", detail: "" }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "515", message: "Cannot insert the value NULL into column 'n', table 'p15probe.dbo.a'; column does not allow nulls. INSERT fails." }
	Mssql.classify(f) == NotNull({ column: "n", info: info(f, { schema: "dbo", table: "a", column: "n", constraint: "", detail: "" }) })
}
# A field the driver gave is kept; a message in another language leaves the names "".
expect {
	f : Dialect.ServerFailure
	f = { code: "2627", message: "Violation of UNIQUE KEY constraint 'k'. Cannot insert duplicate key in object 'dbo.a'. The duplicate key value is (1).", table: "given", context: "line 1" }
	Mssql.classify(f) == Unique({ constraint: "k", info: info(f, { schema: "dbo", table: "given", column: "", constraint: "k", detail: "The duplicate key value is (1)." }) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "515", message: "Impossible d'insérer la valeur NULL dans la colonne." }
	Mssql.classify(f) == NotNull({ column: "", info: Dialect.info_of(f) })
}

# Schemas (03 R402, R405): a table's name, CREATE SCHEMA through EXEC, a
# move, and sp_rename paths with the schema.
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "app", name: "t", alias: "t1" })) })) == "SELECT [t1].[a] AS [a] FROM [app].[t] AS [t1]"
expect planned(CreateSchema({ name: "app" })) == "IF SCHEMA_ID(N'app') IS NULL EXEC(N'CREATE SCHEMA [app]')"
expect planned(CreateSchema({ name: "it's" })) == "IF SCHEMA_ID(N'it''s') IS NULL EXEC(N'CREATE SCHEMA [it''s]')"
expect planned(SetSchema({ schema: "app", table: "t", to: "audit" })) == "ALTER SCHEMA [audit] TRANSFER [app].[t]"
expect planned(SetSchema({ schema: "", table: "t", to: "audit" })) == "ALTER SCHEMA [audit] TRANSFER [t]"
expect planned(SetSchema({ schema: "app", table: "t", to: "" })) == "DECLARE @reify_to NVARCHAR(MAX) = N'ALTER SCHEMA ' + QUOTENAME(SCHEMA_NAME()) + N' TRANSFER [app].[t]'; EXEC (@reify_to)"
expect {
	planned(RenameTable({ schema: "app", from: "a", to: "b" })) == "EXEC sp_rename N'[app].[a]', N'b'"
		and planned(RenameColumn({ schema: "app", table: "t", from: "c", to: "d" })) == "EXEC sp_rename N'[app].[t].[c]', N'd', N'COLUMN'"
		and planned(RenameIndex({ schema: "app", table: "t", from: "i", to: "j" })) == "EXEC sp_rename N'[app].[t].[i]', N'j', N'INDEX'"
		and planned(RenameConstraint({ schema: "app", table: "t", from: "t_pkey", to: "u_pkey" })) == "EXEC sp_rename N'[app].[t_pkey]', N'u_pkey', N'OBJECT'"
		and planned(RenameColumn({ schema: "", table: "t", from: "c", to: "d" })) == "EXEC sp_rename N'[t].[c]', N'd', N'COLUMN'"
}
expect {
	fk = Ddl(CreateTable({ schema: "app", name: "c", if_absent: Bool.True, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "audit", table: "p", ref_columns: ["id"], on_delete: NoAction, on_update: NoAction, deferrable: NotDeferrable })] }))
	sql(fk) == "IF OBJECT_ID(N'[app].[c]', N'U') IS NULL CREATE TABLE [app].[c] ([p] BIGINT NOT NULL, CONSTRAINT [c_p_fkey] FOREIGN KEY ([p]) REFERENCES [audit].[p] ([id]) ON DELETE NO ACTION ON UPDATE NO ACTION)"
}
expect planned(DropColumn({ schema: "app", table: "t", column: "c" })).ends_with("; ALTER TABLE [app].[t] DROP COLUMN [c]") and planned(DropColumn({ schema: "app", table: "t", column: "c" })).contains("OBJECT_ID(N'[app].[t]')")
expect {
	from = { name: "n", text: "\"n\" INT CONSTRAINT \"t_n_default\" DEFAULT (1)", ty: "INT CONSTRAINT \"t_n_default\"", not_null: Bool.False, default: "DEFAULT (1)", checks: "", identity: Bool.False }
	to = { ..from, text: "\"n\" BIGINT CONSTRAINT \"t_n_default\" DEFAULT (1)", ty: "BIGINT CONSTRAINT \"t_n_default\"" }
	planned(AlterColumn({ schema: "app", table: "t", from, to, change: Type({ convert: Bool.False }) })).ends_with("; ALTER TABLE [app].[t] ALTER COLUMN [n] BIGINT NULL; EXEC (@reify_add); ALTER TABLE [app].[t] ADD CONSTRAINT [t_n_default] DEFAULT (1) FOR [n]")
}
expect live_tables([{ rows: [[{ name: "schema", cell: Text("app") }, { name: "table", cell: Text("t") }, { name: "current", cell: Bool(Bool.False) }], [{ name: "schema", cell: Text("dbo") }, { name: "table", cell: Text("t") }, { name: "current", cell: Bool(Bool.True) }]], affected: 0, tag: "" }, { rows: [[{ name: "schema", cell: Text("app") }, { name: "table", cell: Text("t") }, { name: "column", cell: Text("a") }, { name: "type", cell: Text("bigint") }]], affected: 0, tag: "" }]).map(|x| (x.schema, x.current, x.columns.len())) == [("app", Bool.False, 1), ("dbo", Bool.True, 0)]

# `Sql.Numeric` (03 R406, R407): `DECIMAL(p, s)` up to 38, `(39, 18)` is
# `Dec`'s `DECIMAL(38, 18)`, any other precision above 38 is refused; a
# captured value is a `DECIMAL(38, 18)`.
expect {
	table = |ty| sql(Ddl(CreateTable({ schema: "", name: "n", if_absent: Bool.False, columns: [column("x", ty)], constraints: [] })))
	table(Numeric({ precision: 30, scale: 2 })) == "CREATE TABLE [n] ([x] DECIMAL(30, 2) NOT NULL)"
		and table(Numeric({ precision: 38, scale: 38 })) == "CREATE TABLE [n] ([x] DECIMAL(38, 38) NOT NULL)"
		and table(Numeric({ precision: 39, scale: 18 })) == "CREATE TABLE [n] ([x] DECIMAL(38, 18) NOT NULL)"
		and table(Numeric({ precision: 40, scale: 2 })) == "ERROR: `DECIMAL(40, 2)` (SQL Server's most precision is 38: `Def.numeric(c, p, s)` with p at most 38) has no form on mssql"
		and table(Numeric({ precision: 39, scale: 2 })).starts_with("ERROR: `DECIMAL(39, 2)`")
}
expect sql(read(Compare({ op: Lt, left: col("a"), right: Slot({ at: 0, ty: Numeric({ precision: 0, scale: 0 }) }) }))) == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE ([t1].[a] < CAST(@p1 AS DECIMAL(38, 18)))"
expect Mssql.refused_prims.len() == 4 and Mssql.refused_prims.any(|x| x.prim == Code.prim(Sql.Numeric.times)) and !Mssql.refused_prims.any(|x| x.prim == Code.prim(Sql.Numeric.negate))
expect catalog_type("NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2") == "nvarchar(max)" and catalog_type("DECIMAL(38, 18) CONSTRAINT \"t_d_default\"") == "decimal(38,18)"
