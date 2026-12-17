## The MySQL dialect (8.4 LTS). Built only from the public
## `Sql`, `Dialect` and `Ast` surface, as a third-party dialect would be.
##
## The package is a query builder only for MySQL: it writes the SQL,
## the types and the migrations; the application gives the `Dialect.Driver`.
## The spelling is `Dialect.standard` with these lowerings: backtick
## identifiers (at most 64 characters), positional `?`, MySQL's `CAST`
## targets, `FILTER` as `CASE`, `NULLS FIRST`/`LAST` as a key, `CONCAT`,
## `<=>`, a derived table for a `LIMIT` inside `IN`, the recursion hint, the
## CTEs of an insert after its columns, `ON DUPLICATE KEY UPDATE`, binary
## `NO PAD` text columns, `AUTO_INCREMENT`, and the plan's statements with the
## snapshot's identifiers spelled again.
import Sql
import Dialect
import Ast
import Canon
import Migrate
import Postgres

Mysql :: {}.{

	## The capabilities of MySQL 8.4. `extra` adds a plugin's. No `returning`,
	## no `on_conflict`, no `right_join` (no `FULL JOIN`), no `distinct_on`.
	## `schemas`: a schema of `Sql.table_in` is a MySQL
	## database.
	Caps(extra) : { mysql : {}, row_locks : {}, on_duplicate_key : {}, savepoints : {}, schemas : {}, ..extra }

	## The database type of an application with no plugins: `My : Mysql.Db({})`.
	Db(extra) : Sql.Db(Mysql.Plain, Mysql.Caps(extra))

	## Placeholders are `?`, one per use. The compiler casts a slot
	## whose type a bound text does not say.
	spec : Dialect.Spec
	spec = {
		name: "mysql",
		quote_ident: Mysql.ident,
		placeholder: |_| "?",
		typed_placeholder: Bool.False,
		positional_placeholders: Bool.True,
		literal: Mysql.literal,
		# `NotSame` is `(NOT (a <=> b))`, written by the compiler (19 G18).
		null_safe_eq: { same: "<=>", not_same: "<=>" },
		compiler: Mysql.compiler,
		adapter: {
			begin_atomic: "START TRANSACTION",
			begin: |m| Ok(Mysql.begin(m)),
			list_param: JsonArray,
			default_in_values: Bool.True,
			max_params: 65535,
		},
		migrations: {
			# Each DDL statement commits: one statement per section, each on
			# the no-transaction path (03 R117).
			transactional_ddl: Bool.False,
			alter: InPlace,
			rebuild_outside: { before: [], after: [] },
			drop_dependents: Bool.False,
			identity: Inline,
			lock: Mysql.migration_lock,
			catalog: Mysql.catalog,
			alter_column: WholeColumn,
			drop_linked_foreign_keys: Bool.True,
			history_table: "CREATE TABLE IF NOT EXISTS `_reify_sql_migration` (`name` VARCHAR(255) COLLATE utf8mb4_0900_bin NOT NULL, `checksum` VARCHAR(64) COLLATE utf8mb4_0900_bin NOT NULL, `sections` INT NOT NULL, `done` INT NOT NULL, `kind` VARCHAR(16) COLLATE utf8mb4_0900_bin NOT NULL, `applied_at` DATETIME(6), PRIMARY KEY (`name`)) ${Mysql.table_options}",
		},
		capabilities: ["mysql", "row_locks", "on_duplicate_key", "savepoints", "schemas"],
		# No `Postgres.Timestamptz`: MySQL has no type that keeps an instant (03 R123).
		types: [],
		# `DATETIME` does not convert; the package writes the `UTC_` functions.
		# Text of the session is binary, as the columns (03 R115).
		on_connect: ["SET time_zone = '+00:00'", "SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin"],
		classify: Mysql.classify,
		# MySQL caps a product's scale at 30 and gave a wrong product with no
		# error (03 R408); `+`, `-`, `round_to` and the comparisons are exact.
		refused_prims: [{ prim: Code.prim(Sql.Numeric.times), why: "MySQL caps the scale of a product at 30 places and can give a wrong product with no error; multiply in Roc after the read, or use `Dec`" }],
		# A captured `Sql.Numeric` is a `DECIMAL(65, 30)`, MySQL's widest (03 R407).
		numeric_any: { precision: 65, scale: 30 },
	}

	## The options of every table: InnoDB, binary `NO PAD` text.
	table_options : Str
	table_options = "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"

	## A backtick identifier, backticks doubled. MySQL allows 64 characters;
	## a longer name is refused, never cut.
	ident : Str -> Try(Str, Dialect.RenderError)
	ident = |s| {
		bytes = s.to_utf8()
		chars = bytes.keep_if(|b| b < 128 or b >= 192).len()
		if s.is_empty() {
			Err(Invalid("an identifier is empty"))
		} else if bytes.contains(0) {
			Err(Invalid("the identifier ${s} contains the byte 0"))
		} else if chars > 64 {
			Err(NoForm({ what: "the identifier `${s}` (${chars.to_str()} characters; MySQL allows 64)", dialect: "mysql" }))
		} else {
			Ok("`${s.replace_each("`", "``")}`")
		}
	}

	## A literal: booleans `TRUE` and `FALSE`, a float with `e0` (a plain
	## `1.5` is a `DECIMAL`), bytes `X'..'`. A text with `\` is hex, so that
	## `sql_mode` (`NO_BACKSLASH_ESCAPES`) cannot change it.
	literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
	literal = |l| {
		text = match l {
			Null => "NULL"
			Bool(b) => if (b) "TRUE" else "FALSE"
			Int(n) => Dialect.int_text(n)?
			Dec(d) => d.to_str()
			Float(f) => {
				x = Dialect.float_text(f)?
				if (x.contains("e") or x.contains("E")) x else "${x}e0"
			}
			Text(s) =>
				if s.contains("\\") {
					_ = Dialect.sql_string(s)?
					"_utf8mb4 X'${Dialect.hex(s.to_utf8())}' COLLATE utf8mb4_0900_bin"
				} else {
					Dialect.sql_string(s)?
				}
			Bytes(b) => "X'${Dialect.hex(b)}'"
		}
		Ok(t(text))
	}

	## The `START TRANSACTION` of `conn.transaction!`. MySQL takes
	## the isolation level only before the transaction, so `begin` is
	## `SET TRANSACTION ..` and `enter` starts it.
	begin : Dialect.TxMode -> Dialect.TxStart
	begin = |m| {
		level = match m.isolation {
			Default => []
			ReadCommitted => ["ISOLATION LEVEL READ COMMITTED"]
			RepeatableRead => ["ISOLATION LEVEL REPEATABLE READ"]
			Serializable => ["ISOLATION LEVEL SERIALIZABLE"]
		}
		parts = level.concat(if (m.read_only) ["READ ONLY"] else [])
		if parts.is_empty() {
			{ begin: "START TRANSACTION", enter: [], leave: [] }
		} else {
			{ begin: "SET TRANSACTION ${Str.join_with(parts, ", ")}", enter: ["START TRANSACTION"], leave: [] }
		}
	}

	## MySQL's classification: the driver puts the error number in
	## `code`. The names are read from the English message
	## and fill the `info` fields that the driver left empty; a value goes
	## only to `detail`. A server in another language still classifies by the
	## number, with the names `""`.
	##
	## | Code | Class | `info` filled |
	## | --- | --- | --- |
	## | 1062 | `Unique`: the key, or `<table>.PRIMARY` | `table`, `constraint`, `detail` (`Duplicate entry '..'`) |
	## | 1451, 1452 | `ForeignKey`: the constraint | `schema`, `table` (the referencing table), `column`, `constraint` |
	## | 3819 | `Check`: the constraint | `constraint` |
	## | 1048, 1364 | `NotNull`: the column | `column` |
	## | 1265, 1406, 1264, 1366 | `Other` | `column` |
	classify : Dialect.ServerFailure -> Dialect.ServerError
	classify = |f| {
		info = Dialect.info_of(f)
		m = f.message
		match f.code {
			"1062" => {
				(key, detail) = match m.split_last(" for key '") {
					Ok(x) => (x.after.drop_suffix("'"), if (x.before.starts_with("Duplicate entry '")) x.before else "")
					Err(_) => ("", "")
				}
				(table, name) = match key.split_first(".") {
					Ok(x) => (x.before, x.after)
					Err(_) => ("", key)
				}
				Unique({ constraint: key_name(m), info: filled(info, { schema: "", table, column: "", constraint: name, detail }) })
			}
			"1451" | "1452" => {
				fk = foreign_key_of(m)
				ForeignKey({ constraint: fk.constraint, info: filled(info, { schema: fk.schema, table: fk.table, column: fk.column, constraint: fk.constraint, detail: "" }) })
			}
			"3819" => {
				name = between(m, "Check constraint '", "' is violated.")
				Check({ constraint: name, info: filled(info, { schema: "", table: "", column: "", constraint: name, detail: "" }) })
			}
			"1048" | "1364" => {
				cname = if (f.code == "1048") between(m, "Column '", "' cannot be null") else between(m, "Field '", "' doesn't have a default value")
				NotNull({ column: cname, info: filled(info, { schema: "", table: "", column: cname, constraint: "", detail: "" }) })
			}
			"1213" => Deadlock({ info: info })
			"1205" | "3572" => LockNotAvailable({ info: info })
			"1265" | "1406" | "1264" | "1366" => {
				cname = match m.split_last("' at row ") {
					Ok(x) =>
						match x.before.split_last("for column '") {
							Ok(y) => y.after
							Err(_) => ""
						}
					Err(_) => ""
				}
				Other(filled(info, { schema: "", table: "", column: cname, constraint: "", detail: "" }))
			}
			_ => Other(info)
		}
	}

	## The runners' lock: a named session lock, polled.
	migration_lock : Dialect.MigrationLock
	migration_lock = {
		poll: Ok(
			Dialect.LockPoll.from({
				take: { sql: "SELECT GET_LOCK('reify_sql_migration', 0) AS `locked`", params: [], columns: ["locked"], returns_rows: Bool.True },
				granted: |reply| reply.rows.any(|r| Dialect.cell_int(r, "locked") == 1),
				give: "DO RELEASE_LOCK('reify_sql_migration')",
			}),
		),
		in_tx: [],
	}

	## The catalog that `verify!` reads: `information_schema` of
	## `DATABASE()`. It shows `AUTO_INCREMENT` as identity. The index of a
	## key or a foreign key has the key's name and is not an index of the schema.
	catalog : Dialect.Catalog
	catalog = Dialect.Catalog.from({ requests: catalog_requests, read: |replies| Ok(live_tables(replies)), column_type: catalog_type, reports: { identity: Bool.True, strict: Bool.False, fk_names: Bool.True } })

	## The standard renderer with MySQL's differences.
	compiler : Dialect.Compiler
	compiler = {
		..Dialect.standard,
		stmt: |r, s| match s {
			Select(q) => select(r, q)
			Compound(c) => compound(r, c)
			Insert(x) => insert(r, x)
			Update(x) => update(r, x)
			_ => (Dialect.standard.stmt)(r, s)
		},
		expr: |r, e| match e {
			Slot(s) => slot(r, e, s.ty)
			Extra(x) => slot(r, e, x.ty)
			# A list bound as one JSON text (19 §4, 20 P5).
			InSlot(i) => {
				mark = (Dialect.standard.expr)(r, Slot({ at: i.at, ty: ArrayOf(i.item) }))?
				Ok(cat([t("("), r.expr(i.value)?, t(" IN (SELECT "), r.ident("j")?, t("."), r.ident("v")?, t(" FROM JSON_TABLE("), mark, t(", '$[*]' COLUMNS ("), r.ident("v")?, t(" "), json_type(r, i.item)?, t(" PATH '$')) AS "), r.ident("j")?, t("))")]))
			}
			# MySQL has no infix form of `IS DISTINCT FROM` (19 G18).
			Compare({ op: NotSame, left, right }) => Ok(cat([t("(NOT ("), r.expr(left)?, t(" ${r.spec.null_safe_eq.same} "), r.expr(right)?, t("))")]))
			# `||` is `OR` unless `PIPES_AS_CONCAT` (19 G15).
			Call({ name: "||", args, distinct: Bool.False }) => Ok(cat([t("CONCAT("), Dialect.Pieces.join(args.map_try(|a| r.expr(a))?, ", "), t(")")]))
			# A nested list (03 R250).
			Call({ name: "json_list", args: [Scalar(Select(q))], distinct: _ }) => Dialect.json_list(r, q, Mysql)
			# `LENGTH` counts bytes on MySQL (19 G16).
			Call({ name: "length", args: [x], distinct: Bool.False }) => Ok(cat([t("CHAR_LENGTH("), r.expr(x)?, t(")")]))
			Call({ name: "octet_length", args: [x], distinct: Bool.False }) => Ok(cat([t("LENGTH("), r.expr(x)?, t(")")]))
			# No `strpos`; `INSTR` follows the operands' collation, binary here (03 R115).
			Call({ name: "strpos", args: [x, y], distinct: Bool.False }) => Ok(cat([t("INSTR("), r.expr(x)?, t(", "), r.expr(y)?, t(")")]))
			# No `translate`; `LOWER` and `UPPER` map every letter of Unicode.
			Call({ name: "translate", args: [x, Literal(Text(from)), Literal(Text(to))], distinct: Bool.False }) => r.expr(Dialect.translated(x, from, to))
			# `round_to` with places that are not a literal: MySQL keeps the
			# scale of the input (`ROUND(2.25, ?)` with 1 is `2.30`, Roc's is
			# `2.3`), so it has no exact form (03 R460).
			Call({ name: "round", args: [_, Cast({ to: Integer, .. })], distinct: Bool.False }) => Err(NoForm({ what: "`Sql.Numeric.round_to` with places that are not a literal (MySQL keeps the input's scale when the places are a parameter; write the places as a number)", dialect: r.dialect() }))
			Aggregate(a) => aggregate(r, a)
			Cast(c) => Ok(cat([t("CAST("), r.expr(c.value)?, t(" AS "), cast_type(r, c.to)?, t(")")]))
			# Not the session time zone (19 §4).
			Keyword(k) =>
				Ok(
					t(
						match k {
							CurrentTimestamp => "UTC_TIMESTAMP(6)"
							CurrentDate => "UTC_DATE()"
							CurrentTime => "UTC_TIME(6)"
							NewUuid => "UUID()"
						},
					),
				)
			Window(w) => (Dialect.standard.expr)(r, Window({ ..w, over: window_spec(r, w.over)? }))
			# Error 1235: no `LIMIT` in an `IN` subquery; a derived table takes it (19 G10).
			InQuery(i) if limited(i.body) => {
				name = first_output(i.body)?
				Ok(cat([t("("), r.expr(i.value)?, t(" IN (SELECT "), r.ident("d")?, t("."), r.ident(name)?, t(" FROM ("), r.stmt(i.body)?, t(") AS "), r.ident("d")?, t("))")]))
			}
			_ => (Dialect.standard.expr)(r, e)
		},
		source: |r, s| match s {
			Join({ kind: Full, .. }) => Err(NoForm({ what: "FULL JOIN", dialect: r.dialect() }))
			_ => (Dialect.standard.source)(r, s)
		},
		sql_type: |r, ty| match ty {
			Boolean => Ok(t("TINYINT"))
			Integer => Ok(t("INT"))
			Real => Ok(t("FLOAT"))
			Double => Ok(t("DOUBLE"))
			Numeric(n) => decimal(r, n)
			Text => Ok(t("LONGTEXT COLLATE utf8mb4_0900_bin"))
			Varchar(n) => Ok(t("VARCHAR(${n.to_str()}) COLLATE utf8mb4_0900_bin"))
			Bytes => Ok(t("LONGBLOB"))
			Time => Ok(t("TIME(6)"))
			Timestamp => Ok(t("DATETIME(6)"))
			TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ (MySQL has no type that keeps an instant)", dialect: r.dialect() }))
			Uuid => Ok(t("CHAR(36) COLLATE ascii_bin"))
			Json | Jsonb => Ok(t("JSON"))
			ArrayOf(_) => Err(NoForm({ what: "an array type (use Sql.JsonOf(List(a)))", dialect: r.dialect() }))
			_ => (Dialect.standard.sql_type)(r, ty)
		},
		ddl: |r, d| ddl(r, d),
	}

	## The config of MySQL with these plugins. Call it in a top-level constant,
	## so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Mysql.spec, plugins)

	## As `config`, with the table shapes that plugin transforms see (`Sql.shape`).
	config_with : List(Dialect.Plugin), List(Dialect.TableShape) -> Sql.Config
	config_with = |plugins, tables| Sql.config_with(Mysql.spec, plugins, tables)

	## `U128` columns as `DECIMAL(39)` with a `CHECK` of the exact range 0 to
	## 2^128 - 1. Comparisons only; capability `u128`: `Mysql.Caps({ u128 : {} })`.
	u128 : Dialect.Plugin
	u128 = Dialect.u128({ dialect: "mysql", name: "u128", sql_type: Numeric({ precision: 39, scale: 0 }), checks: [Exact({ min: "0", max: Dialect.u128_max })], ddl: [], stored: Digits })

	## A column of MySQL's inline enum type, `ENUM('happy','in_progress')`:
	## a column of the Roc type `t` is written with that type, with
	## no `CHECK` of the package; a captured value binds as text (MySQL
	## compares an enum with its label) and has no cast. `t` is as for
	## `Postgres.native_type`: an opaque type over a tag union of the labels or
	## over `Str`, with its own codecs and a hand-written `is_eq`, given as
	## `Code.prim(T.is_eq)`. For the plugin `Postgres.native_types(types, [])`
	## (no setup statement: the type is the column's own).
	##
	## The labels are a list that is not empty, each label not empty, with no
	## NUL, no `\`, no trailing space (MySQL drops it) and no repeat; else the
	## build stops.
	##
	## ```roc
	## Postgres.native_types([Mysql.enum_type(mood, ["happy", "in_progress"], Code.prim(Mood.is_eq))], [])
	## ```
	enum_type : Code.Proxy(t), List(Str), Code.PrimId -> Postgres.NativeType
	enum_type = |proxy, labels, equal| {
		# The name only passes `native_type`'s check; the column type is the enum's text.
		x = Postgres.native_type(proxy, "enum", equal)
		{ ..x, column: { ..x.column, sql_type: Named(enum_text(labels)) } }
	}

	## MySQL with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Mysql.plain_config
	}

	plain_config : Sql.Config
	plain_config = Mysql.config([])

	## A snapshot text (identifiers in double quotes) with
	## MySQL's backtick identifiers. String literals (`'..'`, with
	## `''` and `\` escapes) are kept as they are. A text the reader cannot
	## read is `Err`, and the plan asks a person for the statement.
	respell : Str -> Try(Str, Str)
	respell = |text| {
		bytes = text.to_utf8()
		n = bytes.len()
		var $out = []
		var $i = 0
		while $i < n {
			b = bytes.get($i) ?? 0
			if b == '"' {
				var $name = []
				var $j = $i + 1
				var $closed = Bool.False
				while $j < n and !$closed {
					c = bytes.get($j) ?? 0
					if c == '"' {
						if bytes.get($j + 1) == Ok('"') {
							$name = $name.append('"')
							$j = $j + 2
						} else {
							$closed = Bool.True
							$j = $j + 1
						}
					} else {
						$name = $name.append(c)
						$j = $j + 1
					}
				}
				if !$closed {
					return Err("an identifier is not closed")
				}
				quoted = Mysql.ident(Str.from_utf8($name) ?? "").map_err(|e| e.message())?
				$out = $out.concat(quoted.to_utf8())
				$i = $j
			} else if b == '\'' {
				$out = $out.append(b)
				var $j = $i + 1
				var $closed = Bool.False
				while $j < n and !$closed {
					c = bytes.get($j) ?? 0
					if c == '\\' {
						$out = $out.append(c).append(bytes.get($j + 1) ?? 0)
						$j = $j + 2
					} else if c == '\'' {
						$out = $out.append(c)
						if bytes.get($j + 1) == Ok('\'') {
							$out = $out.append(c)
							$j = $j + 2
						} else {
							$closed = Bool.True
							$j = $j + 1
						}
					} else {
						$out = $out.append(c)
						$j = $j + 1
					}
				}
				if !$closed {
					return Err("a string literal is not closed")
				}
				$i = $j
			} else if b == '`' {
				return Err("a backtick outside a string literal")
			} else {
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8($out).map_err(|_| "not UTF-8")
	}
}

t : Str -> Dialect.Pieces
t = |s| Dialect.Pieces.text(s)

cat : List(Dialect.Pieces) -> Dialect.Pieces
cat = |ps| Dialect.Pieces.concat(ps)

idents : Dialect.Renderer, List(Str) -> Try(Dialect.Pieces, Dialect.RenderError)
idents = |r, names| Ok(Dialect.Pieces.join(names.map_try(|n| r.ident(n))?, ", "))

## The info with the fields the message gave, where the driver gave none.
filled : Dialect.ServerInfo, { schema : Str, table : Str, column : Str, constraint : Str, detail : Str } -> Dialect.ServerInfo
filled = |i, x| {
	..i,
	schema: if (i.schema == "") x.schema else i.schema,
	table: if (i.table == "") x.table else i.table,
	column: if (i.column == "") x.column else i.column,
	constraint: if (i.constraint == "") x.constraint else i.constraint,
	detail: if (i.detail == "") x.detail else i.detail,
}

## The text between `open` and the last `close` of a message, or "": the
## name in `Column 'n' cannot be null`.
between : Str, Str, Str -> Str
between = |message, open, close| match message.split_first(open) {
	Ok(x) =>
		match x.after.split_last(close) {
			Ok(y) => y.before
			Err(_) => ""
		}
	Err(_) => ""
}

## The names of error 1451 or 1452, `.. fails (`d`.`t`, CONSTRAINT `k`
## FOREIGN KEY (`a`, `b`) REFERENCES ..`: the referencing table's database
## and name, the constraint, and its columns (`a, b`).
foreign_key_of : Str -> { schema : Str, table : Str, column : Str, constraint : Str }
foreign_key_of = |message| {
	none = { schema: "", table: "", column: "", constraint: "" }
	match message.split_first("foreign key constraint fails (") {
		Ok(x) => {
			head = match x.after.split_first(") REFERENCES ") {
				Ok(y) => y.before
				Err(_) => x.after
			}
			match backticked(head) {
				[schema, table, constraint, .. as columns] if !columns.is_empty() => { schema, table, constraint, column: Str.join_with(columns, ", ") }
				_ => none
			}
		}
		Err(_) => none
	}
}

## The backtick identifiers of a text, in order, a doubled backtick inside
## one read as one.
backticked : Str -> List(Str)
backticked = |text| {
	bytes = text.to_utf8()
	n = bytes.len()
	var $out = []
	var $i = 0
	while $i < n {
		if bytes.get($i) == Ok('`') {
			var $name = []
			var $j = $i + 1
			var $open = Bool.True
			while $j < n and $open {
				c = bytes.get($j) ?? 0
				if c == '`' and bytes.get($j + 1) == Ok('`') {
					$name = $name.append(c)
					$j = $j + 2
				} else if c == '`' {
					$open = Bool.False
					$j = $j + 1
				} else {
					$name = $name.append(c)
					$j = $j + 1
				}
			}
			$out = $out.append(Str.from_utf8($name) ?? "")
			$i = $j
		} else {
			$i = $i + 1
		}
	}
	$out
}

## The key's name of error 1062: `for key 'users.users_email_key'` gives
## `users_email_key`; the primary key, `for key 'users.PRIMARY'`, keeps its
## table: `users.PRIMARY`.
key_name : Str -> Str
key_name = |message| match message.split_last("for key '") {
	Ok(parts) => {
		inner = parts.after.drop_suffix("'")
		match inner.split_first(".") {
			# `PRIMARY` names no table: the primary key keeps its table (03 R271).
			Ok(x) if x.after == "PRIMARY" => inner
			Ok(x) => x.after
			Err(_) => inner
		}
	}
	Err(_) => ""
}

## Whether the renderer writes the canonical snapshot (`Sql.schema_text`
## replaces `quote_ident` by `Dialect.sql_ident`).
canonical : Dialect.Renderer -> Bool
canonical = |r| (r.spec.quote_ident)("x") == Ok("\"x\"")

## A slot, cast where the bound value's text does not say its type.
slot : Dialect.Renderer, Ast.Expr, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
slot = |r, e, ty| {
	mark = (Dialect.standard.expr)(r, e)?
	match ty {
		# A prepared `CAST(? AS TIME)` of a text gives 00:00:00 on 8.4.13; through CHAR it reads the text.
		Time => Ok(cat([t("CAST(CAST("), mark, t(" AS CHAR) AS TIME(6))")]))
		# A strict INSERT refuses the `Z` of the bound text (1292); a SELECT only warns.
		Timestamp => Ok(cat([t("CAST(TRIM(TRAILING 'Z' FROM "), mark, t(") AS DATETIME(6))")]))
		Date | Json | Jsonb | Numeric(_) => Ok(cat([t("CAST("), mark, t(" AS "), cast_type(r, ty)?, t(")")]))
		TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ (MySQL has no type that keeps an instant)", dialect: r.dialect() }))
		_ => Ok(mark)
	}
}

## A `CAST` target: MySQL has no `BIGINT`, `TEXT` or `DOUBLE PRECISION` target.
cast_type : Dialect.Renderer, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
cast_type = |r, ty| match ty {
	Boolean | SmallInt | Integer | BigInt => Ok(t("SIGNED"))
	Real => Ok(t("FLOAT"))
	Double => Ok(t("DOUBLE"))
	Numeric(n) => decimal(r, n)
	Text | Uuid => Ok(t("CHAR"))
	Varchar(n) => Ok(t("CHAR(${n.to_str()})"))
	Bytes => Ok(t("BINARY"))
	Date => Ok(t("DATE"))
	Time => Ok(t("TIME(6)"))
	Timestamp => Ok(t("DATETIME(6)"))
	Json | Jsonb => Ok(t("JSON"))
	TimestampTz => Err(NoForm({ what: "TIMESTAMPTZ (MySQL has no type that keeps an instant)", dialect: r.dialect() }))
	ArrayOf(_) => Err(NoForm({ what: "a cast to an array", dialect: r.dialect() }))
	# A native enum (`Mysql.enum_type`) is no `CAST` target: its label is text.
	Named(name) if is_enum(name) => Ok(t("CHAR"))
	Named(name) => Ok(t(name))
}

## Whether a `Named` column type is an enum of `Mysql.enum_type`.
is_enum : Str -> Bool
is_enum = |name| name.starts_with("ENUM(")

## The column type of `Mysql.enum_type`: `ENUM('a','it''s')`.
enum_text : List(Str) -> Str
enum_text = |labels| {
	if labels.is_empty() {
		crash "Mysql.enum_type: the list of labels is empty"
	}
	for label in labels {
		if label.is_empty() {
			crash "Mysql.enum_type: a label is empty"
		}
		if label.to_utf8().contains(0) or label.contains("\\") {
			crash "Mysql.enum_type: the label `${label}` has a NUL or a `\\`"
		}
		if label.ends_with(" ") {
			crash "Mysql.enum_type: the label `${label}` ends with a space, which MySQL drops"
		}
		if labels.keep_if(|l| l == label).len() > 1 {
			crash "Mysql.enum_type: the label `${label}` is there twice"
		}
	}
	quoted_labels = labels.map(|l| "'${l.replace_each("'", "''")}'")
	"ENUM(${Str.join_with(quoted_labels, ",")})"
}

## `DECIMAL(p, s)` of `Def.numeric`: MySQL allows a precision of 65 and a
## scale of 30 at most; above them the column is refused, never clamped. A precision of 0 (no `Def.numeric`) has no form.
decimal : Dialect.Renderer, { precision : U16, scale : U16 } -> Try(Dialect.Pieces, Dialect.RenderError)
decimal = |r, n| {
	form = "DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()})"
	if n.precision == 0 {
		Err(NoForm({ what: Dialect.numeric_refused, dialect: r.dialect() }))
	} else if n.precision > 65 or n.scale > 30 {
		Err(NoForm({ what: "`${form}` (MySQL allows a precision of 65 and a scale of 30 at most; `Def.numeric`)", dialect: r.dialect() }))
	} else {
		Ok(t(form))
	}
}

## The column type of a `JSON_TABLE` column for a list item.
json_type : Dialect.Renderer, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
json_type = |r, ty| match ty {
	Text | Varchar(_) | Uuid => Ok(t("LONGTEXT"))
	Bytes => Err(NoForm({ what: "a list of bytes bound as one parameter", dialect: r.dialect() }))
	_ => r.sql_type(ty)
}

## `FILTER (WHERE f)` as `agg(CASE WHEN f THEN x END)`; `COUNT(*)` counts `1`.
aggregate : Dialect.Renderer, { name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) } -> Try(Dialect.Pieces, Dialect.RenderError)
aggregate = |r, a| match a.filter {
	Err(_) => (Dialect.standard.expr)(r, Aggregate(a))
	Ok(f) => {
		args = if (a.args.is_empty()) [Literal(Int(1))] else a.args
		guarded = args.map(|x| Case({ arms: [{ test: f, value: x }], otherwise: Err(None) }))
		(Dialect.standard.expr)(r, Aggregate({ ..a, args: guarded, filter: Err(None) }))
	}
}

## Orderings with MySQL's `NULL` placement: `NULL` sorts first ascending and
## last descending, so `Asc` with `Last` and `Desc` with `First` add the key
## `(x IS NULL)` before `x`.
nulls_placed : List(Ast.Ordering) -> List(Ast.Ordering)
nulls_placed = |os| os.join_map(
	|o| match (o.direction, o.nulls) {
		(Asc, Last) | (Desc, First) => [{ key: IsNull(o.key), direction: o.direction, nulls: Default }, { ..o, nulls: Default }]
		_ => [{ ..o, nulls: Default }]
	},
)

## A window's spec: `NULL` placement; no `GROUPS` frame and no `EXCLUDE`.
window_spec : Dialect.Renderer, Ast.WindowSpec -> Try(Ast.WindowSpec, Dialect.RenderError)
window_spec = |r, w| match w.frame {
	Ok({ units: Groups, .. }) => Err(NoForm({ what: "a GROUPS window frame", dialect: r.dialect() }))
	Ok({ exclude: CurrentRow, .. }) | Ok({ exclude: Group, .. }) | Ok({ exclude: Ties, .. }) => Err(NoForm({ what: "EXCLUDE in a window frame", dialect: r.dialect() }))
	_ => Ok({ ..w, order_by: nulls_placed(w.order_by) })
}

## Whether a subquery has a `LIMIT` or `OFFSET`.
limited : Ast.Stmt -> Bool
limited = |s| match s {
	Select(q) => q.limit.is_ok() or q.offset.is_ok()
	Compound(c) => c.limit.is_ok() or c.offset.is_ok()
	_ => Bool.False
}

## The output names of a query.
output_names : Ast.Stmt -> List(Str)
output_names = |s| match s {
	Select(q) => q.outputs.map(|o| o.alias)
	Compound(c) => output_names(c.left)
	_ => []
}

first_output : Ast.Stmt -> Try(Str, Dialect.RenderError)
first_output = |s| match output_names(s).first() {
	Ok(name) => Ok(name)
	Err(_) => Err(Invalid("a subquery has no output column"))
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

## The CTEs, as `Dialect.standard` writes them.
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
		recursive = if (ctes.any(|c| c.recursive)) "RECURSIVE " else ""
		Ok(cat([t("WITH ${recursive}"), Dialect.Pieces.join(parts, ", "), t(" ")]))
	}

## The hint that lifts the recursion limit of 1,000 levels.
depth_hint : Str
depth_hint = "/*+ SET_VAR(cte_max_recursion_depth = 4294967295) */ "

## A `SELECT`: `NULL` placement, `OFFSET` alone, the lock forms MySQL has,
## and the recursion hint after the main `SELECT`.
select : Dialect.Renderer, Ast.Select -> Try(Dialect.Pieces, Dialect.RenderError)
select = |r, q| {
	for l in q.locks {
		match l.strength {
			NoKeyUpdate => return Err(NoForm({ what: "FOR NO KEY UPDATE", dialect: r.dialect() }))
			KeyShare => return Err(NoForm({ what: "FOR KEY SHARE", dialect: r.dialect() }))
			_ => {}
		}
	}
	windows = q.windows.map_try(|w| Ok({ ..w, spec: window_spec(r, w.spec)? }))?
	# `OFFSET` alone: MySQL needs a `LIMIT`; 2^63 - 1 rows is no limit.
	limit = if (q.offset.is_ok() and q.limit.is_err()) Ok(Literal(Int(9223372036854775807))) else q.limit
	fixed = { ..q, windows, order_by: nulls_placed(q.order_by), limit }
	if q.ctes.any(|c| c.recursive) {
		main = (Dialect.standard.stmt)(r, Select({ ..fixed, ctes: [] }))?
		# The first text that is not empty is the main `SELECT`.
		parts = Dialect.Pieces.parts(main).drop_if(
			|p| match p {
				Text("") => Bool.True
				_ => Bool.False
			},
		)
		hinted = match parts {
			[Text(s), .. as rest] if s.starts_with("SELECT ") => [Text("SELECT ${depth_hint}${s.drop_prefix("SELECT ")}")].concat(rest)
			other => other
		}
		Ok(cat([ctes_text(r, q.ctes)?, rebuilt(r, hinted)?]))
	} else {
		(Dialect.standard.stmt)(r, Select(fixed))
	}
}

## A set operation. An `ORDER BY` that needs a `NULL` key is over a derived
## table, since MySQL orders a set operation by names only.
compound : Dialect.Renderer, Ast.Compound -> Try(Dialect.Pieces, Dialect.RenderError)
compound = |r, c| {
	needs_key = c.order_by.any(
		|o| match (o.direction, o.nulls) {
			(Asc, Last) | (Desc, First) => Bool.True
			_ => Bool.False
		},
	)
	if needs_key or (c.offset.is_ok() and c.limit.is_err()) {
		names = output_names(c.left)
		arm = "arm"
		outer = |e| match e {
			Column({ source: "", name }) => Column({ source: arm, name })
			other => other
		}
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
		(Dialect.standard.stmt)(r, Compound({ ..c, order_by: nulls_placed(c.order_by) }))
	}
}

## A column of the written table, in `ON DUPLICATE KEY UPDATE`: the row
## there (`t1`) is the table's, the proposed row (`excluded`) is `new`.
upsert_expr : Ast.Expr, Str -> Ast.Expr
upsert_expr = |e, table| match e {
	Column(c) if c.source == "t1" => Column({ ..c, source: table })
	Column(c) if c.source == "excluded" => Column({ ..c, source: "new" })
	other => Ast.map_children(other, |y| upsert_expr(y, table), |s| s)
}

## An insert: no table alias (MySQL reads `AS` after `VALUES` as a row
## alias); the CTEs after the column list; the upsert as
## `.. AS new ON DUPLICATE KEY UPDATE ..`. No `RETURNING`.
insert : Dialect.Renderer, Ast.Insert -> Try(Dialect.Pieces, Dialect.RenderError)
insert = |r, x| {
	if !x.returning.is_empty() {
		return Err(NeedsCapability({ what: "RETURNING", capability: "returning", dialect: r.dialect() }))
	}
	sets = match x.conflict {
		Err(_) => []
		Ok({ target: [], action: Set(xs), filter: Err(_) }) => xs
		Ok({ target: [], action: Set(_), filter: Ok(_) }) => return Err(NoForm({ what: "ON DUPLICATE KEY UPDATE with a condition", dialect: r.dialect() }))
		Ok({ action: Nothing, .. }) => return Err(NoForm({ what: "ON CONFLICT DO NOTHING (INSERT IGNORE also hides data errors)", dialect: r.dialect() }))
		Ok(_) => return Err(NoForm({ what: "ON CONFLICT with a conflict target (ON DUPLICATE KEY UPDATE fires on any unique key)", dialect: r.dialect() }))
	}
	upsert = !sets.is_empty()
	cols = if (x.columns.is_empty()) t("") else cat([t(" ("), idents(r, x.columns)?, t(")")])
	head = cat([t("INSERT INTO "), r.qualified(x.schema, x.table)?])
	new_row = r.ident("new")?
	body = match x.rows {
		# `Render.template` cuts a captured insert here: its rows go in place of `() VALUES ()`.
		DefaultValues => if (upsert) cat([t(" () VALUES ()"), t(" AS "), new_row]) else t(" () VALUES ()")
		Values(rows) => {
			if !x.ctes.is_empty() {
				return Err(NoForm({ what: "WITH before an INSERT .. VALUES", dialect: r.dialect() }))
			}
			parts = rows.map_try(
				|row| {
					cells = row.map_try(
						|cell| match cell {
							Value(e) => r.expr(e)
							Default => Ok(t("DEFAULT"))
						},
					)?
					Ok(cat([t("("), Dialect.Pieces.join(cells, ", "), t(")")]))
				},
			)?
			row_alias = if (upsert) cat([t(" AS "), new_row]) else t("")
			cat([cols, t(" VALUES "), Dialect.Pieces.join(parts, ", "), row_alias])
		}
		Query(q) => {
			query = match q {
				Select(s) => r.stmt(Select({ ..s, ctes: x.ctes.concat(s.ctes) }))?
				_ => cat([ctes_text(r, x.ctes)?, r.stmt(q)?])
			}
			if upsert {
				cat([cols, t(" SELECT * FROM ("), query, t(") AS "), new_row])
			} else {
				cat([cols, t(" "), query])
			}
		}
	}
	on_dup =
		if upsert {
			parts = sets.map_try(|a| Ok(cat([r.ident(a.column)?, t(" = "), r.expr(upsert_expr(a.value, x.table))?])))?
			cat([t(" ON DUPLICATE KEY UPDATE "), Dialect.Pieces.join(parts, ", ")])
		} else {
			t("")
		}
	Ok(if (upsert) cat([head, body, on_dup]) else cat([head, body]))
}

## An update. With another table (`update_from`): `UPDATE t, o AS t2 SET t.c = ..`,
## the target's columns qualified.
update : Dialect.Renderer, Ast.Update -> Try(Dialect.Pieces, Dialect.RenderError)
update = |r, x| match x.from {
	Err(_) => (Dialect.standard.stmt)(r, Update(x))
	Ok(src) => {
		if !x.returning.is_empty() {
			return Err(NeedsCapability({ what: "RETURNING", capability: "returning", dialect: r.dialect() }))
		}
		target = if (x.alias == x.table) r.qualified(x.schema, x.table)? else cat([r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?])
		parts = x.set.map_try(|a| Ok(cat([r.ident(x.alias)?, t("."), r.ident(a.column)?, t(" = "), r.expr(a.value)?])))?
		filter = match x.filter {
			Ok(f) => cat([t(" WHERE "), r.expr(f)?])
			Err(_) => t("")
		}
		Ok(cat([ctes_text(r, x.ctes)?, t("UPDATE "), target, t(", "), r.source(src)?, t(" SET "), Dialect.Pieces.join(parts, ", "), filter]))
	}
}

# ------------------------------------------------------------------ DDL

## Whether a column holds exactly this range, so it needs no `CHECK`.
natural : Ast.SqlType, { min : I128, max : I128 } -> Bool
natural = |ty, range| match ty {
	SmallInt => range.min == -32768 and range.max == 32767
	Integer => range.min == -2147483648 and range.max == 2147483647
	BigInt => range.min == -9223372036854775808 and range.max == 9223372036854775807
	_ => Bool.False
}

## The longest name of a tag union column, in bytes (at least 1).
widest : List(Str) -> U64
widest = |names| names.fold(1, |m, n| if (n.count_utf8_bytes() > m) n.count_utf8_bytes() else m)

## A column's type: text and bytes in a key or an index are bounded, a tag
## union is `VARCHAR(n)`.
column_type : Dialect.Renderer, Ast.ColumnDef -> Try(Dialect.Pieces, Dialect.RenderError)
column_type = |r, c| {
	tags = c.checks.join_map(
		|k| match k {
			OneOf(names) => names
			_ => []
		},
	)
	match c.ty {
		Text if !tags.is_empty() => Ok(t("VARCHAR(${widest(tags).to_str()}) COLLATE utf8mb4_0900_bin"))
		Text if c.keyed => Ok(t("VARCHAR(255) COLLATE utf8mb4_0900_bin"))
		Bytes if c.keyed => Ok(t("VARBINARY(255)"))
		ty => r.sql_type(ty)
	}
}

## A column definition. A `Bool` is a `TINYINT` with `IN (0, 1)`; each check
## is named `<t>_<c>_check`, so that a plan can drop it. Identity is
## `AUTO_INCREMENT`, or the canonical form in a snapshot.
column_def : Dialect.Renderer, Str, Ast.ColumnDef -> Try(Dialect.Pieces, Dialect.RenderError)
column_def = |r, table, c| {
	name = r.ident(c.name)?
	generated = match c.generated {
		No => t("")
		Identity | IdentityNeverReused => t(if (canonical(r)) " GENERATED BY DEFAULT AS IDENTITY" else " AUTO_INCREMENT")
		Stored(e) => cat([t(" GENERATED ALWAYS AS ("), r.expr(e)?, t(") STORED")])
	}
	not_null = if (c.nullable) t("") else t(" NOT NULL")
	default = match c.default {
		Ok(e) => cat([t(" DEFAULT ("), r.expr(e)?, t(")")])
		Err(_) => t("")
	}
	bool_check = match c.ty {
		Boolean => [cat([name, t(" IN (0, 1)")])]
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
			Width(n) => Ok([cat([t("LENGTH("), name, t(") = ${n.to_str()}")])])
		},
	)?
	all = bool_check.concat(tests.join())
	check =
		if all.is_empty() {
			t("")
		} else {
			cat([t(" CONSTRAINT "), r.ident("${table}_${c.name}_check")?, t(" CHECK ("), Dialect.Pieces.join(all, " AND "), t(")")])
		}
	Ok(cat([name, t(" "), column_type(r, c)?, generated, not_null, default, check]))
}

## An action of a foreign key for `ON <event>` (`DELETE`, `UPDATE`).
action_text : Dialect.Renderer, Str, Ast.RefAction -> Try(Str, Dialect.RenderError)
action_text = |r, event, a| match a {
	NoAction => Ok("NO ACTION")
	Restrict => Ok("RESTRICT")
	Cascade => Ok("CASCADE")
	SetNull => Ok("SET NULL")
	# InnoDB rejects SET DEFAULT (19 G38).
	SetDefault => Err(NoForm({ what: "ON ${event} SET DEFAULT", dialect: r.dialect() }))
}

## MySQL checks a foreign key at each statement: a deferrable one is refused.
not_deferred : Dialect.Renderer, Ast.Deferral -> Try({}, Dialect.RenderError)
not_deferred = |r, x| match x {
	NotDeferrable => Ok({})
	Deferrable | InitiallyDeferred => Err(NoForm({ what: "a deferrable foreign key (MySQL checks a foreign key at each statement)", dialect: r.dialect() }))
}

## A foreign key of a table of the database `schema` to a table of
## `Sql.table` (`ref_schema` ""): MySQL reads the unqualified name in the
## referencing table's own database, not the session's (error 1824), and the
## package does not know the session's name at build time, so it is refused.
## The snapshot text (`canonical`) keeps it; its plan refuses it.
session_reference : Dialect.Renderer, Str, Str -> Try({}, Dialect.RenderError)
session_reference = |r, schema, ref_schema|
	if !canonical(r) and !schema.is_empty() and ref_schema.is_empty() {
		Err(NoForm({ what: "a foreign key from a table of the database `${schema}` to a table of `Sql.table` (MySQL looks for that table in `${schema}`; give it `Sql.table_in`)", dialect: r.dialect() }))
	} else {
		Ok({})
	}

table_constraint : Dialect.Renderer, Ast.TableConstraint -> Try(Dialect.Pieces, Dialect.RenderError)
table_constraint = |r, k| match k {
	PrimaryKey(cols) => Ok(cat([t("PRIMARY KEY ("), idents(r, cols)?, t(")")]))
	Unique(u) => Ok(cat([t("CONSTRAINT "), r.ident(u.name)?, t(" UNIQUE ("), idents(r, u.columns)?, t(")")]))
	Check(c) => Ok(cat([t("CONSTRAINT "), r.ident(c.name)?, t(" CHECK ("), r.expr(c.test)?, t(")")]))
	ForeignKey(f) => {
		not_deferred(r, f.deferrable)?
		# Not in the snapshot text: there the key is the constraint alone.
		index = if (canonical(r)) "" else "${fk_index(r, f.name, f.columns)?}, "
		Ok(cat([t("${index}CONSTRAINT "), r.ident(f.name)?, t(" FOREIGN KEY ("), idents(r, f.columns)?, t(") REFERENCES "), r.qualified(f.schema, f.table)?, t(" ("), idents(r, f.ref_columns)?, t(") ON DELETE ${action_text(r, "DELETE", f.on_delete)?} ON UPDATE ${action_text(r, "UPDATE", f.on_update)?}")]))
	}
}

## The index of a foreign key, with the key's name. MySQL silently
## drops only an index that it made itself, so with this one a foreign key
## never takes an index of the schema, which then can always be dropped.
fk_index : Dialect.Renderer, Str, List(Str) -> Try(Str, Dialect.RenderError)
fk_index = |r, name, columns| {
	quoted = columns.map_try(|c| (r.spec.quote_ident)(c))?
	Ok("INDEX ${(r.spec.quote_ident)(name)?} (${Str.join_with(quoted, ", ")})")
}

## An index key: a column by name, any other expression in parentheses.
index_key : Dialect.Renderer, Ast.Expr -> Try(Dialect.Pieces, Dialect.RenderError)
index_key = |r, e| match e {
	Column(_) => r.expr(e)
	_ => Ok(cat([t("("), r.expr(e)?, t(")")]))
}

## Snapshot text in MySQL's spelling, or the node has no form (an edit line in a plan).
spelled : Dialect.Renderer, Str -> Try(Str, Dialect.RenderError)
spelled = |r, text| match Mysql.respell(text) {
	Ok(s) => Ok(s)
	Err(why) => Err(NoForm({ what: "the snapshot text `${text}` (${why})", dialect: r.dialect() }))
}

## A snapshot column as MySQL runs it: `AUTO_INCREMENT` for identity.
column_text : Dialect.Renderer, Ast.SnapColumn -> Try(Str, Dialect.RenderError)
column_text = |r, c| spelled(r, c.text.replace_first(" GENERATED BY DEFAULT AS IDENTITY", " AUTO_INCREMENT"))

## A snapshot column without its `CHECK` (the plan drops and adds it apart).
unchecked : Ast.SnapColumn -> Ast.SnapColumn
unchecked = |c|
	if c.checks == "" {
		c
	} else {
		base = c.text.drop_suffix(" ${c.checks}")
		text = match base.split_last(" CONSTRAINT ") {
			Ok(parts) if parts.after.starts_with("\"") and !parts.after.contains(" ") => parts.before
			_ => base
		}
		{ ..c, text, checks: "" }
	}

ddl : Dialect.Renderer, Ast.Ddl -> Try(Dialect.Pieces, Dialect.RenderError)
ddl = |r, d| match d {
	CreateTable(x) => {
		identity = x.columns.keep_if(
			|c| match c.generated {
				Identity | IdentityNeverReused => Bool.True
				_ => Bool.False
			},
		).map(|c| c.name)
		keyed = |name| x.constraints.any(
			|k| match k {
				PrimaryKey(cols) => cols.first() == Ok(name)
				Unique(u) => u.columns.first() == Ok(name)
				_ => Bool.False
			},
		)
		# An AUTO_INCREMENT column must lead a key (19 G36).
		match identity.find_first(|name| !keyed(name)) {
			Ok(name) => return Err(NoForm({ what: "the identity column ${name} outside a key", dialect: r.dialect() }))
			Err(_) => {}
		}
		cols = x.columns.map_try(|c| column_def(r, x.name, c))?
		for k in x.constraints {
			match k {
				ForeignKey(f) => session_reference(r, x.schema, f.schema)?
				_ => {}
			}
		}
		cons = x.constraints.map_try(|k| table_constraint(r, k))?
		options = if (canonical(r)) "" else " ${Mysql.table_options}"
		Ok(cat([t(if (x.if_absent) "CREATE TABLE IF NOT EXISTS " else "CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" ("), Dialect.Pieces.join(cols.concat(cons), ", "), t(")${options}")]))
	}
	AddColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD COLUMN "), column_def(r, x.table, x.column)?]))
	# No partial index on MySQL (19 G39, 03 R152).
	CreateIndex(x) if x.filter.is_ok() => Err(NoForm({ what: "a partial index (an index with a filter)", dialect: r.dialect() }))
	CreateIndex(x) => {
		keys = x.keys.map_try(|k| index_key(r, k))?
		Ok(cat([t(if (x.unique) "CREATE UNIQUE INDEX " else "CREATE INDEX "), r.ident(x.name)?, t(" ON "), r.qualified(x.schema, x.table)?, t(" ("), Dialect.Pieces.join(keys, ", "), t(")")]))
	}
	DropIndex(x) => Ok(cat([t("DROP INDEX "), r.ident(x.name)?, t(" ON "), r.qualified(x.schema, x.table)?]))
	CreateSnapTable(x) => {
		keys = x.constraints.map_try(
			|k| match k.kind {
				ForeignKey => {
					session_reference(r, x.schema, k.ref_schema)?
					Ok("${fk_index(r, k.key, k.columns)?}, ${spelled(r, k.text)?}")
				}
				_ => spelled(r, k.text)
			},
		)?
		parts = x.columns.map_try(|c| column_text(r, c))?.concat(keys)
		Ok(cat([t("CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" (${Str.join_with(parts, ", ")}) ${Mysql.table_options}")]))
	}
	CreateSnapIndex(x) => Ok(t(spelled(r, x.text)?))
	AddSnapColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD COLUMN ${column_text(r, x.column)?}")]))
	# One statement per column (03 R141): a default alone is `ALTER COLUMN`,
	# anything else one `MODIFY COLUMN` with the whole new column.
	AlterColumn(x) => {
		changes = match x.change {
			Whole(cs) => cs
			DropDefault => [DropDefault]
			SetDefault => [SetDefault]
			DropIdentity => [DropIdentity]
			AddIdentity => [AddIdentity]
			Type(ty) => [Type(ty)]
			DropNotNull => [DropNotNull]
			SetNotNull => [SetNotNull]
		}
		alter = cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?])
		match changes {
			[DropDefault] => Ok(cat([alter, t(" ALTER COLUMN "), r.ident(x.to.name)?, t(" DROP DEFAULT")]))
			[SetDefault] => Ok(cat([alter, t(" ALTER COLUMN "), r.ident(x.to.name)?, t(" SET ${spelled(r, x.to.default)?}")]))
			[] => Err(Invalid("a column change with no change"))
			_ => Ok(cat([alter, t(" MODIFY COLUMN ${column_text(r, unchecked(x.to))?}")]))
		}
	}
	# A foreign key with its index, in one statement (03 R117, R156).
	AddConstraint(x) => {
		index = match x.constraint.kind {
			ForeignKey => {
				session_reference(r, x.schema, x.constraint.ref_schema)?
				"ADD ${fk_index(r, x.constraint.key, x.constraint.columns)?}, "
			}
			_ => ""
		}
		Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ${index}ADD ${spelled(r, x.constraint.text)?}")]))
	}
	# By kind (03 R156): the primary key is always named PRIMARY; a foreign key goes with its index.
	DropConstraint(x) =>
		match x.kind {
			PrimaryKey => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP PRIMARY KEY")]))
			ForeignKey => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP FOREIGN KEY "), r.ident(x.name)?, t(", DROP INDEX "), r.ident(x.name)?]))
			_ => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP CONSTRAINT "), r.ident(x.name)?]))
		}
	RenameTable(x) => Ok(cat([t("RENAME TABLE "), r.qualified(x.schema, x.from)?, t(" TO "), r.qualified(x.schema, x.to)?]))
	# The primary key keeps its name PRIMARY; MySQL renames no other constraint (19 G49).
	RenameConstraint(x) if x.from.ends_with("_pkey") and x.to.ends_with("_pkey") => Ok(t("DO 0"))
	RenameConstraint(_) => Err(NoForm({ what: "a rename of a constraint (drop it and add it with its new name)", dialect: r.dialect() }))
	RenameIndex(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" RENAME INDEX "), r.ident(x.from)?, t(" TO "), r.ident(x.to)?]))
	CreateSequence(_) | DropSequence(_) => Err(NoForm({ what: "a sequence", dialect: r.dialect() }))
	# A schema is a database, with the package's text (03 R404).
	CreateSchema(x) => Ok(cat([t("CREATE DATABASE IF NOT EXISTS "), r.ident(x.name)?, t(" CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin")]))
	# A move to another database keeps the name; a rename follows (03 R404).
	SetSchema(x) => Ok(cat([t("RENAME TABLE "), r.qualified(x.schema, x.table)?, t(" TO "), r.qualified(x.to, x.table)?]))
	_ => (Dialect.standard.ddl)(r, d)
}

# ------------------------------------------------------------------ catalog

rows_request : Str, List(Str) -> Dialect.Request
rows_request = |text, columns| { sql: text, params: [], columns, returns_rows: Bool.True }

## The databases `verify!` reads: every one but MySQL's own. A
## table of `DATABASE()` is the session's (`current`).
user_databases : Str -> Str
user_databases = |cname| "${cname} NOT IN ('mysql', 'sys', 'information_schema', 'performance_schema')"

catalog_requests : List(Dialect.Request)
catalog_requests = [
	rows_request("SELECT TABLE_SCHEMA AS `schema`, TABLE_NAME AS `table`, TABLE_SCHEMA = DATABASE() AS `current` FROM information_schema.TABLES WHERE ${user_databases("TABLE_SCHEMA")} AND TABLE_TYPE = 'BASE TABLE' ORDER BY 1, 2", ["schema", "table", "current"]),
	rows_request("SELECT TABLE_SCHEMA AS `schema`, TABLE_NAME AS `table`, COLUMN_NAME AS `column`, COLUMN_TYPE AS `type`, IS_NULLABLE = 'NO' AS `not_null`, EXTRA LIKE '%auto_increment%' AS `identity`, COALESCE(COLUMN_DEFAULT, '') AS `default`, EXTRA LIKE '%DEFAULT_GENERATED%' AS `expression` FROM information_schema.COLUMNS WHERE ${user_databases("TABLE_SCHEMA")} ORDER BY TABLE_SCHEMA, TABLE_NAME, ORDINAL_POSITION", ["schema", "table", "column", "type", "not_null", "identity", "default", "expression"]),
	rows_request("SELECT c.TABLE_SCHEMA AS `schema`, c.TABLE_NAME AS `table`, c.CONSTRAINT_TYPE AS `kind`, c.CONSTRAINT_NAME AS `name`, GROUP_CONCAT(k.COLUMN_NAME ORDER BY k.ORDINAL_POSITION SEPARATOR ',') AS `columns`, COALESCE(MAX(k.REFERENCED_TABLE_SCHEMA), '') AS `ref_schema`, COALESCE(MAX(k.REFERENCED_TABLE_NAME), '') AS `ref_table`, COALESCE(GROUP_CONCAT(k.REFERENCED_COLUMN_NAME ORDER BY k.ORDINAL_POSITION SEPARATOR ','), '') AS `ref_columns`, COALESCE(MAX(f.DELETE_RULE), '') AS `on_delete`, COALESCE(MAX(f.UPDATE_RULE), '') AS `on_update` FROM information_schema.TABLE_CONSTRAINTS AS c JOIN information_schema.KEY_COLUMN_USAGE AS k ON k.CONSTRAINT_SCHEMA = c.CONSTRAINT_SCHEMA AND k.TABLE_SCHEMA = c.TABLE_SCHEMA AND k.TABLE_NAME = c.TABLE_NAME AND k.CONSTRAINT_NAME = c.CONSTRAINT_NAME LEFT JOIN information_schema.REFERENTIAL_CONSTRAINTS AS f ON f.CONSTRAINT_SCHEMA = c.CONSTRAINT_SCHEMA AND f.TABLE_NAME = c.TABLE_NAME AND f.CONSTRAINT_NAME = c.CONSTRAINT_NAME WHERE ${user_databases("c.TABLE_SCHEMA")} AND c.CONSTRAINT_TYPE IN ('PRIMARY KEY', 'UNIQUE', 'FOREIGN KEY') GROUP BY c.TABLE_SCHEMA, c.TABLE_NAME, c.CONSTRAINT_TYPE, c.CONSTRAINT_NAME ORDER BY 1, 2, 4", ["schema", "table", "kind", "name", "columns", "ref_schema", "ref_table", "ref_columns", "on_delete", "on_update"]),
	rows_request("SELECT DISTINCT s.TABLE_SCHEMA AS `schema`, s.TABLE_NAME AS `table`, s.INDEX_NAME AS `name` FROM information_schema.STATISTICS AS s WHERE ${user_databases("s.TABLE_SCHEMA")} AND s.INDEX_NAME <> 'PRIMARY' AND NOT EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS AS c WHERE c.TABLE_SCHEMA = s.TABLE_SCHEMA AND c.TABLE_NAME = s.TABLE_NAME AND c.CONSTRAINT_NAME = s.INDEX_NAME) ORDER BY 1, 2, 3", ["schema", "table", "name"]),
	rows_request("SELECT t.TABLE_SCHEMA AS `schema`, t.TABLE_NAME AS `table`, c.CONSTRAINT_NAME AS `name`, c.CHECK_CLAUSE AS `check` FROM information_schema.CHECK_CONSTRAINTS AS c JOIN information_schema.TABLE_CONSTRAINTS AS t ON t.CONSTRAINT_SCHEMA = c.CONSTRAINT_SCHEMA AND t.CONSTRAINT_NAME = c.CONSTRAINT_NAME AND t.CONSTRAINT_TYPE = 'CHECK' WHERE ${user_databases("c.CONSTRAINT_SCHEMA")} ORDER BY 1, 2, 3", ["schema", "table", "name", "check"]),
]

## The live tables of every user database: `schema` is the
## database, `current` that it is `DATABASE()`; `ref_schema` is the
## referenced table's database.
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
			mine = |list| list.keep_if(|x| Dialect.cell_text(x, "schema") == schema and Dialect.cell_text(x, "table") == name)
			{
				schema,
				current: Dialect.cell_bool(tr, "current"),
				name,
				strict: Bool.False,
				columns: mine(columns).map(|x| { name: Dialect.cell_text(x, "column"), ty: Dialect.cell_text(x, "type"), not_null: Dialect.cell_bool(x, "not_null"), identity: Dialect.cell_bool(x, "identity"), default: default_text(Dialect.cell_text(x, "default"), Dialect.cell_bool(x, "expression")) }),
				checks: mine(checks).map(|x| { name: Dialect.cell_text(x, "name"), text: Canon.mysql_text(Dialect.cell_text(x, "check")) }),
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

## A column's default as an expression: `COLUMN_DEFAULT` of an
## expression default (`DEFAULT (..)`, which the package writes) is MySQL's
## escaped text; that of a literal default is the bare value, a number as it
## is and any other value as a string.
default_text : Str, Bool -> Str
default_text = |value, expression|
	if expression or value == "" {
		Canon.mysql_text(value)
	} else if value.to_utf8().all(|b| (b >= '0' and b <= '9') or b == '.' or b == '-') {
		value
	} else {
		"'${value.replace_each("'", "''")}'"
	}

## A snapshot type as `COLUMN_TYPE` writes it: lower case, no collation. An
## enum keeps its labels as they are: `enum('Calm','it''s')`.
catalog_type : Str -> Str
catalog_type = |ty|
	if is_enum(ty) {
		"enum${ty.drop_prefix("ENUM")}"
	} else {
		bare = match ty.split_first(" COLLATE ") {
			Ok(parts) => parts.before
			Err(_) => ty
		}
		bare.replace_each(", ", ",").with_ascii_lowercased()
	}

# ------------------------------------------------------------------ tests

My : Mysql.Db({})

users : Sql.Table(My, { id : I64 })
users = Sql.table("users")

audit_log : Sql.Table(My, { id : I64 })
audit_log = Sql.table_in("audit", "log")

## The finished text of one statement, or the error's message.
sql : Ast.Stmt -> Str
sql = |s| match prepared(s).to_sql() {
	Ok([step]) => step.sql
	Ok(steps) => Str.join_with(steps.map(|x| x.sql), "; ")
	Err(Db(Unsupported(why))) => "ERROR: ${why}"
	Err(_) => "ERROR"
}

prepared : Ast.Stmt -> Sql.Prepared(My, {})
prepared = |s| Sql.from_ast(s, |_| Err(NotFound))

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

read : Ast.Expr -> Ast.Stmt
read = |filter| Select({ ..Ast.select, outputs: [{ alias: "id", value: col("id") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

column : Str, Ast.SqlType -> Ast.ColumnDef
column = |name, ty| { name, ty, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }

## A node of a plan, as the plan writes it (`Migrate.stmt`).
planned : Ast.Ddl -> Str
planned = |d| match Dialect.renderer(Mysql.spec, []).ddl(d) {
	Ok(p) => Dialect.Pieces.finish(p, |_| "").sql
	Err(e) => "ERROR: ${e.message()}"
}

expect Sql.config_of(users).spec().name == "mysql"
expect Sql.config_of(users).capabilities() == ["mysql", "row_locks", "on_duplicate_key", "savepoints", "schemas"]

# Identifiers: backticks, doubled; at most 64 characters (19 G23).
expect Mysql.ident("a`b") == Ok("`a``b`")
expect Mysql.ident(Str.repeat("é", 64)).is_ok() and Mysql.ident(Str.repeat("a", 65)).is_err()
expect sql(Select({ ..Ast.select, outputs: [{ alias: Str.repeat("a", 65), value: Literal(Int(1)) }] })).starts_with("ERROR: the identifier `aaaa")

# Placeholders: `?`, one per use (03 R111); casts for the types a text does not say (19 G22).
expect {
	s = read(And([Compare({ op: Eq, left: col("a"), right: Slot({ at: 0, ty: BigInt }) }), Compare({ op: Eq, left: col("b"), right: Slot({ at: 0, ty: BigInt }) }), Compare({ op: Lt, left: col("c"), right: Slot({ at: 1, ty: Timestamp }) }), Compare({ op: Eq, left: col("d"), right: Slot({ at: 2, ty: Numeric({ precision: 39, scale: 18 }) }) })]))
	steps = prepared(s).to_sql()
	sql(s) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE ((`t1`.`a` = ?) AND (`t1`.`b` = ?) AND (`t1`.`c` < CAST(TRIM(TRAILING 'Z' FROM ?) AS DATETIME(6))) AND (`t1`.`d` = CAST(? AS DECIMAL(39, 18))))"
		and steps.map_ok(|xs| xs.map(|x| x.plan.map(|p| p.from))) == Ok([[Input(0), Input(0), Input(1), Input(2)]])
}

# A list parameter through JSON_TABLE (19 §4, 20 P5).
expect sql(read(InSlot({ value: col("a"), at: 0, item: Text }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (`t1`.`a` IN (SELECT `j`.`v` FROM JSON_TABLE(?, '$[*]' COLUMNS (`v` LONGTEXT PATH '$')) AS `j`))"

# Null-safe forms (19 G18).
expect sql(read(Compare({ op: Same, left: col("a"), right: col("c") }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (`t1`.`a` <=> `t1`.`c`)"
expect sql(read(Compare({ op: NotSame, left: col("a"), right: col("c") }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (NOT (`t1`.`a` <=> `t1`.`c`))"

# FILTER as CASE; casts of SUM and AVG; CONCAT; CHAR_LENGTH (19 G2, G3, G15, G16).
expect {
	out = |e| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: e }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) }))
	f = Ok(Compare({ op: Gt, left: col("a"), right: Literal(Int(1)) }))
	out(Aggregate({ name: "count", args: [], distinct: Bool.False, filter: f })) == "SELECT count(CASE WHEN (`t1`.`a` > 1) THEN 1 END) AS `v` FROM `t` AS `t1`"
		and out(Coalesce([Cast({ value: Aggregate({ name: "sum", args: [col("a")], distinct: Bool.False, filter: f }), to: BigInt }), Literal(Int(0))])) == "SELECT COALESCE(CAST(sum(CASE WHEN (`t1`.`a` > 1) THEN `t1`.`a` END) AS SIGNED), 0) AS `v` FROM `t` AS `t1`"
		and out(Cast({ value: Aggregate({ name: "avg", args: [col("a")], distinct: Bool.False, filter: Err(None) }), to: Double })) == "SELECT CAST(avg(`t1`.`a`) AS DOUBLE) AS `v` FROM `t` AS `t1`"
		and out(Call({ name: "||", args: [col("a"), col("b")], distinct: Bool.False })) == "SELECT CONCAT(`t1`.`a`, `t1`.`b`) AS `v` FROM `t` AS `t1`"
		and out(Call({ name: "length", args: [col("a")], distinct: Bool.False })) == "SELECT CHAR_LENGTH(`t1`.`a`) AS `v` FROM `t` AS `t1`"
		and out(Call({ name: "octet_length", args: [col("a")], distinct: Bool.False })) == "SELECT LENGTH(`t1`.`a`) AS `v` FROM `t` AS `t1`"
		and out(Call({ name: "strpos", args: [col("a"), col("b")], distinct: Bool.False })) == "SELECT INSTR(`t1`.`a`, `t1`.`b`) AS `v` FROM `t` AS `t1`"
		and out(Keyword(CurrentTimestamp)) == "SELECT UTC_TIMESTAMP(6) AS `v` FROM `t` AS `t1`"
}

# NULLS FIRST and LAST as a key; OFFSET alone (19 G4, G13).
expect {
	q = |direction, nulls| sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), order_by: [{ key: col("a"), direction, nulls }], offset: Ok(Literal(Int(2))) }))
	q(Asc, First) == "SELECT `t1`.`a` AS `a` FROM `t` AS `t1` ORDER BY `t1`.`a` ASC LIMIT 9223372036854775807 OFFSET 2"
		and q(Asc, Last) == "SELECT `t1`.`a` AS `a` FROM `t` AS `t1` ORDER BY (`t1`.`a` IS NULL) ASC, `t1`.`a` ASC LIMIT 9223372036854775807 OFFSET 2"
		and q(Desc, First) == "SELECT `t1`.`a` AS `a` FROM `t` AS `t1` ORDER BY (`t1`.`a` IS NULL) DESC, `t1`.`a` DESC LIMIT 9223372036854775807 OFFSET 2"
		and q(Desc, Last) == "SELECT `t1`.`a` AS `a` FROM `t` AS `t1` ORDER BY `t1`.`a` DESC LIMIT 9223372036854775807 OFFSET 2"
}

# LIMIT inside IN is a derived table (19 G10).
expect {
	inner = Select({ ..Ast.select, outputs: [{ alias: "x", value: Column({ source: "v", name: "x" }) }], source: Ok(Table({ schema: "", name: "vals", alias: "v" })), limit: Ok(Literal(Int(2))) })
	sql(read(InQuery({ value: col("a"), body: inner }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (`t1`.`a` IN (SELECT `d`.`x` FROM (SELECT `v`.`x` AS `x` FROM `vals` AS `v` LIMIT 2) AS `d`))"
}

# WITH RECURSIVE gets the depth hint after the main SELECT (19 G7).
expect {
	seed = Select({ ..Ast.select, outputs: [{ alias: "n", value: Literal(Int(0)) }] })
	cte = { name: "c", columns: ["n"], recursive: Bool.True, materialized: Default, body: seed }
	sql(Select({ ..Ast.select, ctes: [cte], outputs: [{ alias: "n", value: Column({ source: "c", name: "n" }) }], source: Ok(Table({ schema: "", name: "c", alias: "c" })) })) == "WITH RECURSIVE `c`(`n`) AS (SELECT CAST(0 AS SIGNED) AS `n`) SELECT /*+ SET_VAR(cte_max_recursion_depth = 4294967295) */ `c`.`n` AS `n` FROM `c` AS `c`"
}

# No FULL JOIN, no GROUPS frame, no FOR NO KEY UPDATE (19 G1, G5, §3.5).
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Join({ kind: Full, left: Table({ schema: "", name: "t", alias: "t1" }), right: Table({ schema: "", name: "u", alias: "t2" }), on: NoCondition })) })) == "ERROR: FULL JOIN has no form on mysql"
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: Window({ call: Call({ name: "sum", args: [col("a")], distinct: Bool.False }), over: { base: Err(None), partition: [], order_by: [], frame: Ok({ units: Groups, start: UnboundedPreceding, end: Current, exclude: NoOthers }) } }) }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })) == "ERROR: a GROUPS window frame has no form on mysql"
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: NoKeyUpdate, of: [], wait: Wait }] })) == "ERROR: FOR NO KEY UPDATE has no form on mysql"
expect sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), locks: [{ strength: Share, of: ["t1"], wait: SkipLocked }] })) == "SELECT `t1`.`a` AS `a` FROM `t` AS `t1` FOR SHARE OF `t1` SKIP LOCKED"

# Literals: a float is a DOUBLE, a text with `\` is hex (19 G26).
expect {
	lit = |l| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Literal(l) }] }))
	lit(Bool(Bool.True)) == "SELECT TRUE AS `v`" and lit(Float(1.5)) == "SELECT 1.5e0 AS `v`" and lit(Text("it's")) == "SELECT 'it''s' AS `v`" and lit(Text("a\\b")) == "SELECT _utf8mb4 X'615c62' COLLATE utf8mb4_0900_bin AS `v`" and lit(Bytes([0, 255])) == "SELECT X'00ff' AS `v`"
}

# Inserts: no alias; ON DUPLICATE KEY UPDATE with the row alias `new` (19 G29, G30); no RETURNING.
expect {
	row = |id, a| [Value(Literal(Int(id))), Value(Literal(Int(a)))]
	sets = Set([{ column: "a", value: Arith({ op: Add, left: Column({ source: "excluded", name: "a" }), right: col("a") }) }])
	ins = |conflict, returning| Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Values([row(1, 100), row(9, 9)]), conflict, returning })
	sql(ins(Err(None), [])) == "INSERT INTO `w` (`id`, `a`) VALUES (1, 100), (9, 9)"
		and sql(ins(Ok({ target: [], action: sets, filter: Err(None) }), [])) == "INSERT INTO `w` (`id`, `a`) VALUES (1, 100), (9, 9) AS `new` ON DUPLICATE KEY UPDATE `a` = (`new`.`a` + `w`.`a`)"
		and sql(ins(Ok({ target: ["id"], action: sets, filter: Err(None) }), [])) == "ERROR: ON CONFLICT with a conflict target (ON DUPLICATE KEY UPDATE fires on any unique key) has no form on mysql"
		and sql(ins(Err(None), [{ alias: "id", value: col("id") }])) == "ERROR: RETURNING needs the capability `returning`, which this mysql database type does not declare"
}

# WITH before INSERT moves into the SELECT (19 G8); UPDATE with another table (19 G32).
expect {
	body = Select({ ..Ast.select, outputs: [{ alias: "id", value: Column({ source: "s", name: "id" }) }], source: Ok(Table({ schema: "", name: "s", alias: "s" })) })
	cte = { name: "s", columns: [], recursive: Bool.False, materialized: Default, body: Select({ ..Ast.select, outputs: [{ alias: "id", value: Literal(Int(5)) }] }) }
	sql(Insert({ ctes: [cte], schema: "", table: "w", alias: "t1", columns: ["id"], rows: Query(body), conflict: Err(None), returning: [] })) == "INSERT INTO `w` (`id`) WITH `s` AS (SELECT CAST(5 AS SIGNED) AS `id`) SELECT `s`.`id` AS `id` FROM `s` AS `s`"
}
expect sql(Update({ ctes: [], schema: "", table: "w", alias: "w", set: [{ column: "a", value: Column({ source: "t2", name: "a" }) }], from: Ok(Table({ schema: "", name: "o", alias: "t2" })), filter: Ok(Compare({ op: Eq, left: Column({ source: "w", name: "id" }), right: Column({ source: "t2", name: "id" }) })), returning: [] })) == "UPDATE `w`, `o` AS `t2` SET `w`.`a` = `t2`.`a` WHERE (`w`.`id` = `t2`.`id`)"

# DDL: types, keyed text, named checks, AUTO_INCREMENT, table options (19 §2.5, G36, G37, G40, G41).
expect {
	id = { ..column("id", BigInt), generated: Identity, keyed: Bool.True }
	cols = [id, { ..column("e", Text), keyed: Bool.True }, column("s", Text), column("b", Boolean), { ..column("u", SmallInt), checks: [Range({ min: 0, max: 255 })] }, { ..column("k", Text), checks: [OneOf(["red", "green"])] }, column("x", Bytes), column("d", Numeric({ precision: 39, scale: 18 })), column("at", Timestamp), column("j", Jsonb), column("q", Uuid)]
	sql(Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: cols, constraints: [PrimaryKey(["id"])] })))
		== "CREATE TABLE `k` (`id` BIGINT AUTO_INCREMENT NOT NULL, `e` VARCHAR(255) COLLATE utf8mb4_0900_bin NOT NULL, `s` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL, `b` TINYINT NOT NULL CONSTRAINT `k_b_check` CHECK (`b` IN (0, 1)), `u` SMALLINT NOT NULL CONSTRAINT `k_u_check` CHECK (`u` BETWEEN 0 AND 255), `k` VARCHAR(5) COLLATE utf8mb4_0900_bin NOT NULL CONSTRAINT `k_k_check` CHECK (`k` IN ('red', 'green')), `x` LONGBLOB NOT NULL, `d` DECIMAL(39, 18) NOT NULL, `at` DATETIME(6) NOT NULL, `j` JSON NOT NULL, `q` CHAR(36) COLLATE ascii_bin NOT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and sql(Ddl(CreateTable({ schema: "", name: "k", if_absent: Bool.False, columns: [id], constraints: [] }))) == "ERROR: the identity column id outside a key has no form on mysql"
}
expect {
	fk = |action| Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: action, on_update: NoAction, deferrable: NotDeferrable })] }))
	sql(fk(Cascade)) == "CREATE TABLE `c` (`p` BIGINT NOT NULL, INDEX `c_p_fkey` (`p`), CONSTRAINT `c_p_fkey` FOREIGN KEY (`p`) REFERENCES `p` (`id`) ON DELETE CASCADE ON UPDATE NO ACTION) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and sql(fk(SetDefault)) == "ERROR: ON DELETE SET DEFAULT has no form on mysql"
}
# A foreign key's options (27 K6): every action on update but SET DEFAULT, and no deferral.
expect {
	fk = |on_update, deferrable| sql(Ddl(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [ForeignKey({ name: "c_link", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: Restrict, on_update, deferrable })] })))
	fk(Cascade, NotDeferrable) == "CREATE TABLE `c` (`p` BIGINT NOT NULL, INDEX `c_link` (`p`), CONSTRAINT `c_link` FOREIGN KEY (`p`) REFERENCES `p` (`id`) ON DELETE RESTRICT ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and fk(SetDefault, NotDeferrable) == "ERROR: ON UPDATE SET DEFAULT has no form on mysql"
		and fk(NoAction, Deferrable) == "ERROR: a deferrable foreign key (MySQL checks a foreign key at each statement) has no form on mysql"
}
expect sql(Ddl(CreateTable({ schema: "", name: "z", if_absent: Bool.False, columns: [column("z", TimestampTz)], constraints: [] }))) == "ERROR: TIMESTAMPTZ (MySQL has no type that keeps an instant) has no form on mysql"
# No partial index (03 R152).
expect sql(Ddl(CreateIndex({ schema: "", name: "i", table: "t", unique: Bool.False, keys: [Column({ source: "", name: "a" })], filter: Ok(Literal(Bool(Bool.True))) }))) == "ERROR: a partial index (an index with a filter) has no form on mysql"
expect sql(Ddl(CreateIndex({ schema: "", name: "i", table: "t", unique: Bool.True, keys: [Column({ source: "", name: "a" })], filter: Err(None) }))) == "CREATE UNIQUE INDEX `i` ON `t` (`a`)"

# The reader of snapshot text (03 R140): identifiers to backticks, string
# literals kept (with `"`, `''` and `\` inside), an identifier with `"` in it.
expect Mysql.respell("\"a\" LONGTEXT DEFAULT ('say \"hi\" it''s') CHECK (\"a\" <> 'x\\'y')") == Ok("`a` LONGTEXT DEFAULT ('say \"hi\" it''s') CHECK (`a` <> 'x\\'y')")
expect Mysql.respell("\"we\"\"ird`\" INT") == Ok("`we\"ird``` INT")
expect Mysql.respell("\"open INT").is_err() and Mysql.respell("'open").is_err() and Mysql.respell("`a` INT").is_err()

# The plan's statements (03 R141): one MODIFY COLUMN per column, a default
# alone as ALTER COLUMN; the snapshot's identity is AUTO_INCREMENT.
expect {
	from = { name: "n", text: "\"n\" INT", ty: "INT", not_null: Bool.False, default: "", checks: "", identity: Bool.False }
	to = { name: "n", text: "\"n\" BIGINT NOT NULL DEFAULT ('a''b') CONSTRAINT \"t_n_check\" CHECK (\"n\" > 0)", ty: "BIGINT", not_null: Bool.True, default: "DEFAULT ('a''b')", checks: "CHECK (\"n\" > 0)", identity: Bool.False }
	planned(AlterColumn({ schema: "", table: "t", from, to, change: Whole([Type({ convert: Bool.False }), SetDefault, SetNotNull]) })) == "ALTER TABLE `t` MODIFY COLUMN `n` BIGINT NOT NULL DEFAULT ('a''b')"
		and planned(AlterColumn({ schema: "", table: "t", from, to, change: Whole([SetDefault]) })) == "ALTER TABLE `t` ALTER COLUMN `n` SET DEFAULT ('a''b')"
		and planned(AlterColumn({ schema: "", table: "t", from, to, change: Whole([DropDefault]) })) == "ALTER TABLE `t` ALTER COLUMN `n` DROP DEFAULT"
		and planned(DropConstraint({ schema: "", table: "t", name: "t_pkey", kind: PrimaryKey })) == "ALTER TABLE `t` DROP PRIMARY KEY"
		and planned(DropConstraint({ schema: "", table: "t", name: "t_n_check", kind: Check })) == "ALTER TABLE `t` DROP CONSTRAINT `t_n_check`"
		and planned(DropIndex({ schema: "", name: "i", table: "t" })) == "DROP INDEX `i` ON `t`"
		and planned(RenameIndex({ schema: "", table: "t", from: "a", to: "b" })) == "ALTER TABLE `t` RENAME INDEX `a` TO `b`"
		and planned(AddConstraint({ schema: "", table: "t", constraint: { key: "t_n_check", kind: Check, text: "CONSTRAINT \"t_n_check\" CHECK (\"n\" > 0)", columns: ["n"], ref_schema: "", ref_table: "", ref_columns: [], refs: "", on_delete: "", on_update: "", deferrable: "" } })) == "ALTER TABLE `t` ADD CONSTRAINT `t_n_check` CHECK (`n` > 0)"
}
expect {
	id = { name: "id", text: "\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.True }
	planned(CreateSnapTable({ schema: "", name: "items", columns: [id], constraints: [{ key: "PRIMARY KEY", kind: PrimaryKey, text: "PRIMARY KEY (\"id\")", columns: ["id"], ref_schema: "", ref_table: "", ref_columns: [], refs: "", on_delete: "", on_update: "", deferrable: "" }], strict: Bool.False })) == "CREATE TABLE `items` (`id` BIGINT AUTO_INCREMENT NOT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and planned(CreateSnapIndex({ schema: "", name: "i", table: "t", text: "CREATE INDEX \"i\" ON \"t\" (\"a\")" })) == "CREATE INDEX `i` ON `t` (`a`)"
		and planned(CreateSnapIndex({ schema: "", name: "i", table: "t", text: "CREATE INDEX \"i\" ON \"t\" (\"a" })).starts_with("ERROR: the snapshot text")
}

# Each foreign key has its own index with the key's name (03 R156): in a new
# table, with an added key in one statement, and dropped with the key.
expect {
	fk = { key: "c_a_b_fkey", kind: ForeignKey, text: "CONSTRAINT \"c_a_b_fkey\" FOREIGN KEY (\"a\", \"b\") REFERENCES \"p\" (\"x\", \"y\") ON DELETE CASCADE ON UPDATE NO ACTION", columns: ["a", "b"], ref_schema: "", ref_table: "p", ref_columns: ["x", "y"], refs: "REFERENCES \"p\" (\"x\", \"y\")", on_delete: "CASCADE", on_update: "NO ACTION", deferrable: "" }
	a = { name: "a", text: "\"a\" BIGINT NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.False }
	b = { ..a, name: "b", text: "\"b\" BIGINT NOT NULL" }
	planned(CreateSnapTable({ schema: "", name: "c", columns: [a, b], constraints: [fk], strict: Bool.False })) == "CREATE TABLE `c` (`a` BIGINT NOT NULL, `b` BIGINT NOT NULL, INDEX `c_a_b_fkey` (`a`, `b`), CONSTRAINT `c_a_b_fkey` FOREIGN KEY (`a`, `b`) REFERENCES `p` (`x`, `y`) ON DELETE CASCADE ON UPDATE NO ACTION) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and planned(AddConstraint({ schema: "", table: "c", constraint: fk })) == "ALTER TABLE `c` ADD INDEX `c_a_b_fkey` (`a`, `b`), ADD CONSTRAINT `c_a_b_fkey` FOREIGN KEY (`a`, `b`) REFERENCES `p` (`x`, `y`) ON DELETE CASCADE ON UPDATE NO ACTION"
		and planned(DropConstraint({ schema: "", table: "c", name: "c_a_b_fkey", kind: ForeignKey })) == "ALTER TABLE `c` DROP FOREIGN KEY `c_a_b_fkey`, DROP INDEX `c_a_b_fkey`"
}

expect Mysql.begin({ isolation: Default, sqlite_mode: Immediate, read_only: Bool.False }) == { begin: "START TRANSACTION", enter: [], leave: [] }
expect Mysql.begin({ isolation: Serializable, sqlite_mode: Immediate, read_only: Bool.True }) == { begin: "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE, READ ONLY", enter: ["START TRANSACTION"], leave: [] }

# Classification by error number (19 §2.8).
expect {
	f : Dialect.ServerFailure
	f = { code: "1213", message: "Deadlock found when trying to get lock; try restarting transaction" }
	Mysql.classify(f) == Deadlock({ info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1205", message: "Lock wait timeout exceeded" }
	Mysql.classify(f) == LockNotAvailable({ info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "3572", message: "Statement aborted because lock(s) could not be acquired immediately and NOWAIT is set." }
	Mysql.classify(f) == LockNotAvailable({ info: Dialect.info_of(f) })
}
# The names of the message fill the info (03 R397, R398), with the texts of
# MySQL 8.4.13 (the plan's probe P2).
expect {
	f : Dialect.ServerFailure
	f = { code: "1062", message: "Duplicate entry 'x@y' for key 'a.a_email_key'" }
	Mysql.classify(f) == Unique({ constraint: "a_email_key", info: { ..Dialect.info_of(f), table: "a", constraint: "a_email_key", detail: "Duplicate entry 'x@y'" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1062", message: "Duplicate entry '1' for key 'a.PRIMARY'" }
	Mysql.classify(f) == Unique({ constraint: "a.PRIMARY", info: { ..Dialect.info_of(f), table: "a", constraint: "PRIMARY", detail: "Duplicate entry '1'" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1452", message: "Cannot add or update a child row: a foreign key constraint fails (`p15probe`.`b`, CONSTRAINT `b_a_fkey` FOREIGN KEY (`a_id`) REFERENCES `a` (`id`))" }
	Mysql.classify(f) == ForeignKey({ constraint: "b_a_fkey", info: { ..Dialect.info_of(f), schema: "p15probe", table: "b", column: "a_id", constraint: "b_a_fkey" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1451", message: "Cannot delete or update a parent row: a foreign key constraint fails (`p15probe`.`b`, CONSTRAINT `b_a_fkey` FOREIGN KEY (`a_id`, `we``ird`) REFERENCES `p15probe2`.`a` (`id`, `n`))" }
	Mysql.classify(f) == ForeignKey({ constraint: "b_a_fkey", info: { ..Dialect.info_of(f), schema: "p15probe", table: "b", column: "a_id, we`ird", constraint: "b_a_fkey" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "3819", message: "Check constraint 'a_age_check' is violated." }
	Mysql.classify(f) == Check({ constraint: "a_age_check", info: { ..Dialect.info_of(f), constraint: "a_age_check" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1048", message: "Column 'n' cannot be null" }
	Mysql.classify(f) == NotNull({ column: "n", info: { ..Dialect.info_of(f), column: "n" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1364", message: "Field 'n' doesn't have a default value" }
	Mysql.classify(f) == NotNull({ column: "n", info: { ..Dialect.info_of(f), column: "n" } })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "1265", message: "Data truncated for column 'm' at row 1" }
	g : Dialect.ServerFailure
	g = { code: "1406", message: "Data too long for column 'n' at row 1" }
	Mysql.classify(f) == Other({ ..Dialect.info_of(f), column: "m" }) and Mysql.classify(g) == Other({ ..Dialect.info_of(g), column: "n" })
}
# A field the driver gave is kept; a message in another language gives no names.
expect {
	f : Dialect.ServerFailure
	f = { code: "1048", message: "Column 'n' cannot be null", column: "given" }
	g : Dialect.ServerFailure
	g = { code: "3819", message: "Die Check-Einschränkung 'k' ist verletzt." }
	Mysql.classify(f) == NotNull({ column: "n", info: Dialect.info_of(f) }) and Mysql.classify(g) == Check({ constraint: "", info: Dialect.info_of(g) })
}
expect catalog_type("LONGTEXT COLLATE utf8mb4_0900_bin") == "longtext" and catalog_type("DECIMAL(39, 18)") == "decimal(39,18)"
# An enum keeps the case of its labels (03 R417).
expect catalog_type(enum_text(["Calm", "it's", "a, b"])) == "enum('Calm','it''s','a, b')"

# Schemas are databases (03 R402, R404): two-part names, `CREATE DATABASE`,
# a move with `RENAME TABLE`, a foreign key to another database.
expect {
	a = Table({ schema: "app", name: "users", alias: "t1" })
	b = Table({ schema: "audit", name: "users", alias: "t2" })
	sql(Select({ ..Ast.select, outputs: [{ alias: "a", value: col("a") }], source: Ok(Join({ kind: Inner, left: a, right: b, on: NoCondition })) })) == "SELECT `t1`.`a` AS `a` FROM `app`.`users` AS `t1` JOIN `audit`.`users` AS `t2`"
		and sql(Insert({ ctes: [], schema: "app", table: "w", alias: "t1", columns: ["id"], rows: Values([[Value(Literal(Int(1)))]]), conflict: Err(None), returning: [] })) == "INSERT INTO `app`.`w` (`id`) VALUES (1)"
		and sql(Update({ ctes: [], schema: "app", table: "w", alias: "t1", set: [{ column: "a", value: Literal(Int(2)) }], from: Err(None), filter: Err(None), returning: [] })) == "UPDATE `app`.`w` AS `t1` SET `a` = 2"
		and sql(Delete({ ctes: [], schema: "app", table: "w", alias: "t1", using: Err(None), filter: Err(None), returning: [] })) == "DELETE FROM `app`.`w` AS `t1`"
}
expect Sql.create([audit_log.define().identity(|x| x.id).done()]).to_sql().map_ok(|steps| steps.map(|x| x.sql)) == Ok(["CREATE DATABASE IF NOT EXISTS `audit` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin", "CREATE TABLE `audit`.`log` (`id` BIGINT AUTO_INCREMENT NOT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"])
expect planned(CreateSchema({ name: "audit" })) == "CREATE DATABASE IF NOT EXISTS `audit` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin"
expect planned(SetSchema({ schema: "app", table: "t", to: "audit" })) == "RENAME TABLE `app`.`t` TO `audit`.`t`" and planned(SetSchema({ schema: "", table: "t", to: "audit" })) == "RENAME TABLE `t` TO `audit`.`t`"
expect planned(RenameTable({ schema: "audit", from: "t", to: "u" })) == "RENAME TABLE `audit`.`t` TO `audit`.`u`"
expect {
	fk = ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "app", table: "p", ref_columns: ["id"], on_delete: Cascade, on_update: NoAction, deferrable: NotDeferrable })
	planned(CreateTable({ schema: "audit", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [fk] })) == "CREATE TABLE `audit`.`c` (`p` BIGINT NOT NULL, INDEX `c_p_fkey` (`p`), CONSTRAINT `c_p_fkey` FOREIGN KEY (`p`) REFERENCES `app`.`p` (`id`) ON DELETE CASCADE ON UPDATE NO ACTION) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
		and planned(CreateIndex({ schema: "app", name: "i", table: "t", unique: Bool.False, keys: [Column({ source: "", name: "a" })], filter: Err(None) })) == "CREATE INDEX `i` ON `app`.`t` (`a`)"
		and planned(DropIndex({ schema: "app", name: "i", table: "t" })) == "DROP INDEX `i` ON `app`.`t`"
}

# A foreign key of a table of a database to a table of `Sql.table` has no
# form (03 R459): MySQL reads the name in the table's own database (1824).
expect {
	fk = ForeignKey({ name: "c_p_fkey", columns: ["p"], schema: "", table: "p", ref_columns: ["id"], on_delete: Cascade, on_update: NoAction, deferrable: NotDeferrable })
	snap_fk = { key: "c_p_fkey", kind: ForeignKey, text: "CONSTRAINT \"c_p_fkey\" FOREIGN KEY (\"p\") REFERENCES \"p\" (\"id\") ON DELETE CASCADE ON UPDATE NO ACTION", columns: ["p"], ref_schema: "", ref_table: "p", ref_columns: ["id"], refs: "REFERENCES \"p\" (\"id\")", on_delete: "CASCADE", on_update: "NO ACTION", deferrable: "" }
	p = { name: "p", text: "\"p\" BIGINT NOT NULL", ty: "BIGINT", not_null: Bool.True, default: "", checks: "", identity: Bool.False }
	why = "ERROR: a foreign key from a table of the database `audit` to a table of `Sql.table` (MySQL looks for that table in `audit`; give it `Sql.table_in`) has no form on mysql"
	planned(CreateTable({ schema: "audit", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [fk] })) == why
		and planned(CreateSnapTable({ schema: "audit", name: "c", columns: [p], constraints: [snap_fk], strict: Bool.False })) == why
		and planned(AddConstraint({ schema: "audit", table: "c", constraint: snap_fk })) == why
		and planned(CreateTable({ schema: "", name: "c", if_absent: Bool.False, columns: [column("p", BigInt)], constraints: [fk] })).starts_with("CREATE TABLE `c`")
}

# The catalog of every user database: `current` from `DATABASE()`, a foreign
# key's referenced database (03 R402).
expect {
	cell = |name, v| { name, cell: v }
	reply : List(Dialect.Row) -> Dialect.Reply
	reply = |rows| { rows, affected: 0, tag: "SELECT" }
	tables = live_tables([
		reply([[cell("schema", Text("app")), cell("table", Text("t")), cell("current", Int(1))], [cell("schema", Text("audit")), cell("table", Text("t")), cell("current", Int(0))]]),
		reply([[cell("schema", Text("audit")), cell("table", Text("t")), cell("column", Text("p")), cell("type", Text("bigint")), cell("not_null", Int(1)), cell("identity", Int(0)), cell("default", Text("")), cell("expression", Int(0))]]),
		reply([[cell("schema", Text("audit")), cell("table", Text("t")), cell("kind", Text("FOREIGN KEY")), cell("name", Text("t_p_fkey")), cell("columns", Text("p")), cell("ref_schema", Text("app")), cell("ref_table", Text("t")), cell("ref_columns", Text("id")), cell("on_delete", Text("CASCADE"))]]),
		reply([]),
		reply([]),
	])
	tables.map(|x| (x.schema, x.name, x.current, x.columns.len(), x.keys.map(|k| (k.ref_schema, k.ref_table)))) == [("app", "t", Bool.True, 0, []), ("audit", "t", Bool.False, 1, [("app", "t")])]
}

# Def.numeric limits: precision 65, scale 30; never a clamp (03 R406). A
# captured Sql.Numeric is DECIMAL(65, 30) (03 R407).
expect {
	n = |p, s| planned(CreateTable({ schema: "", name: "d", if_absent: Bool.False, columns: [column("v", Numeric({ precision: p, scale: s }))], constraints: [] }))
	n(65, 30).contains("`v` DECIMAL(65, 30) NOT NULL")
		and n(66, 2) == "ERROR: `DECIMAL(66, 2)` (MySQL allows a precision of 65 and a scale of 30 at most; `Def.numeric`) has no form on mysql"
		and n(40, 31) == "ERROR: `DECIMAL(40, 31)` (MySQL allows a precision of 65 and a scale of 30 at most; `Def.numeric`) has no form on mysql"
}
expect sql(read(Compare({ op: Gt, left: col("d"), right: Slot({ at: 0, ty: Numeric({ precision: 0, scale: 0 }) }) }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (`t1`.`d` > CAST(? AS DECIMAL(65, 30)))"
expect Mysql.spec.?numeric_any == Ok({ precision: 65, scale: 30 }) and (Mysql.spec.?refused_prims ?? []).map(|x| x.prim) == [Code.prim(Sql.Numeric.times)]

# round_to: literal places only (03 R460).
expect {
	out = |places| sql(Select({ ..Ast.select, outputs: [{ alias: "v", value: Call({ name: "round", args: [col("b"), places], distinct: Bool.False }) }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) }))
	out(Literal(Int(1))) == "SELECT round(`t1`.`b`, 1) AS `v` FROM `t` AS `t1`"
		and out(Cast({ value: Slot({ at: 0, ty: BigInt }), to: Integer })).starts_with("ERROR: `Sql.Numeric.round_to` with places that are not a literal")
}

# An enum column (03 R417): its text, and no CAST to it.
expect enum_text(["happy", "in_progress", "it's"]) == "ENUM('happy','in_progress','it''s')"
expect planned(CreateTable({ schema: "", name: "e", if_absent: Bool.False, columns: [column("m", Named("ENUM('a','b')"))], constraints: [] })) == "CREATE TABLE `e` (`m` ENUM('a','b') NOT NULL) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
expect sql(read(Compare({ op: Eq, left: Cast({ value: col("m"), to: Named("ENUM('a','b')") }), right: Slot({ at: 0, ty: Named("ENUM('a','b')") }) }))) == "SELECT `t1`.`id` AS `id` FROM `t` AS `t1` WHERE (CAST(`t1`.`m` AS CHAR) = ?)"
# No DISTINCT ON (19 G12): no builder writes it, so the refusal is here (as R152 for G39).
expect sql(Select({ ..Ast.select, distinct: DistinctOn([col("a")]), outputs: [{ alias: "a", value: col("a") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })) == "ERROR: DISTINCT ON needs the capability `distinct_on`, which this mysql database type does not declare"

# verify! of a nullable U8 column (F-15j2.1, 03 R483): its snapshot text has
# the name of its CHECK after the type and no NOT NULL before it; MySQL's
# COLUMN_TYPE is `smallint`. The column agrees with the schema.
levels : Sql.Table(My, { id : I64, level : Try(U8, [Null]) })
levels = Sql.table("levels")

levels_text : Str
levels_text = Sql.schema_text([levels.define().primary_key(|x| x.id).done()])

level_drift : List(Migrate.Drift)
level_drift = {
	live = {
		schema: "",
		current: Bool.True,
		name: "levels",
		strict: Bool.False,
		columns: [
			{ name: "id", ty: "bigint", not_null: Bool.True, identity: Bool.False, default: "" },
			{ name: "level", ty: "smallint", not_null: Bool.False, identity: Bool.False, default: "" },
		],
		keys: [],
		indexes: [],
		checks: [],
	}
	catalog = Dialect.Catalog.from({ requests: [], read: |_| Ok([live]), column_type: catalog_type, reports: { identity: Bool.True, strict: Bool.False } })
	match Migrate.read(levels_text) {
		Ok(model) =>
			(Migrate.drift(model, catalog, []) ?? []).keep_if(
				|d| match d {
					Column(_) => Bool.True
					_ => Bool.False
				},
			)
		Err(_) => [MissingTable("the snapshot does not read")]
	}
}

expect levels_text.contains("\"level\" SMALLINT CONSTRAINT \"levels_level_check\" CHECK (")
expect level_drift == []
