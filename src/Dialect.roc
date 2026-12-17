## What a dialect, a plugin and a driver provide.
##
## - `Spec`: everything the renderer needs about one SQL dialect, fixed at compile
##   time. `Postgres.spec` and `Sqlite.spec` are built from this module only, as a
##   third-party dialect would be.
## - `Compiler`: the renderer as a record of functions with open recursion
##   (Kysely's QueryCompiler). Each hook receives the finished `Renderer`, so an
##   override handles the nodes it cares about and passes the rest on:
##   `{ ..Dialect.standard, expr: |r, e| match e { .. => mine; _ => (Dialect.standard.expr)(r, e) } }`.
## - `Pieces`: rendered SQL before placeholders are numbered. Only the renderer
##   turns a `Slot` or `Extra` node into a placeholder; finishing numbers them.
## - `Plugin`: the plugin record: functions, types, nodes,
##   transforms, extras, DDL, connection statements and row transforms.
## - The transport types that a driver implements.
##
## A record field that holds a function is called with parentheses:
## `(spec.placeholder)(0)`, `(Dialect.standard.expr)(r, e)`.
import Ast

Dialect :: {}.{

	## A dialect: everything the renderer needs, fixed at compile time.
	## A near relative overrides fields: `{ ..Sqlite.spec, name: "libsql" }`.
	Spec : {
		## Names the dialect in reports and in a plugin node's list of dialects.
		name : Str,

		## An identifier as SQL text, or a refusal (a name the engine would change or reject).
		quote_ident : Str -> Try(Str, Dialect.RenderError),

		## The text of the placeholder at position `k`, counting from 0: `$1` on PostgreSQL, `?1` on SQLite.
		placeholder : U64 -> Str,

		## Whether a placeholder is written with a cast to its SQL type, as `$1::BIGINT`.
		typed_placeholder : Bool,

		## A literal as SQL text, or a refusal (a value the engine cannot hold).
		literal : Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError),

		## The null-safe comparison forms that null lowering produces.
		null_safe_eq : { same : Str, not_same : Str },

		## The renderer: `Dialect.standard`, or a record that overrides some of its hooks.
		compiler : Dialect.Compiler,

		## Facts the pipeline and the runner need.
		adapter : Dialect.Adapter,

		## Facts the migration plan, the migration runner and `verify!` need.
		migrations : Dialect.Migrations,

		## Optional, default false: each placeholder use gets its own
		## entry of the slot plan, so a value read twice is bound twice. For
		## MySQL's `?`, which cannot name a value twice.
		positional_placeholders ?: Bool,

		## The capabilities the dialect itself provides: the field names of its `Caps` record.
		capabilities : List(Str),

		## The dialect's own column types, such as `Postgres.Timestamptz`.
		types : List(Dialect.ColumnType),

		## Optional: the dialect's own functions, lowered as a plugin's are, such
		## as the comparisons of `Postgres.Timestamptz`.
		functions ?: List(Dialect.Function),

		## Optional, absent: none. Functions and operators of the package that
		## have no exact form on this engine, by identity (`Code.prim`), each
		## with the reason: a lambda that calls one stops the build with
		## "`Sql.Numeric.times` has no exact form on mysql: <why>".
		## For an engine whose arithmetic gives another result than Roc's,
		## such as `Sql.Numeric.times` on MySQL (its scale is capped at 30).
		refused_prims ?: List({ prim : Code.PrimId, why : Str }),

		## Optional, absent: none. The form of a captured `Sql.Numeric`: a value of a lambda has no column, so its placeholder has no
		## precision; with this field it is written as `DECIMAL(precision,
		## scale)`, the widest form of the engine (DuckDB `{ precision: 38,
		## scale: 18 }`). A value that does not fit that form (more places, or
		## more integer digits) is a `Bind` error before anything is sent; it is
		## never rounded. Without the field such a placeholder is the
		## renderer's matter (PostgreSQL `$1::NUMERIC`, or a refusal).
		numeric_any ?: { precision : U16, scale : U16 },

		## Statements a connection runs when it opens, before each plugin's:
		## `SET TimeZone = 'UTC'`, `PRAGMA foreign_keys = ON`.
		on_connect : List(Str),

		## A server's failure as one of the kinds the package knows,
		## from SQLSTATE or SQLite's extended result code.
		classify : Dialect.ServerFailure -> Dialect.ServerError,
	}

	## A Roc type with a column form: the package's `Sql.Date`, a dialect's
	## or a plugin's opaque type, or a builtin integer that has no column form
	## of its own (`U64`, `I128`, `U128`). An opaque type is recognised by its
	## identity (`Code.type_id`); `name` is the type's full name, for messages
	## and for a description made inside the type's own module. A builtin type
	## is recognised by its name: `name: "U128"`.
	##
	## `checks` (optional, default none): the column checks written with each
	## column of the type, such as a range that the SQL type does not hold.
	ColumnType : { type : Code.TypeId, name : Str, sql_type : Ast.SqlType, checks ?: List(Ast.ColumnCheck) }

	## Facts about a dialect at run time that are not spelling: transactions
	## and binding. The renderer reads `default_in_values` and
	## `max_params`; the runner reads the rest.
	##
	## `begin_atomic` starts the transaction of an `atomic()` statement (`BEGIN IMMEDIATE` on SQLite, which may write). `begin` gives the
	## statements of `conn.transaction!` for the mode its options ask for, or why the dialect has no form for that mode: the
	## transaction then fails with `Unsupported` before `BEGIN`. `list_param` is
	## how a list bound as one parameter is written: a JSON array (`json_each` on
	## SQLite) or an array literal (`= ANY($1::T[])` on PostgreSQL).
	Adapter : {
		begin_atomic : Str,
		begin : Dialect.TxMode -> Try(Dialect.TxStart, Str),
		list_param : [JsonArray, ArrayLiteral],

		## Whether `VALUES` accepts the keyword `DEFAULT`. Without it, an absent `?:`
		## field omits the column, and an insert renders one step per row shape.
		default_in_values : Bool,

		## The most placeholders one statement may have.
		max_params : U64,

		## Optional, absent: no limit. The most rows one statement of captured
		## rows may have (`insert_many` of a list value, an insert or an upsert):
		## `Batch.expand` ends a statement at `max_rows` rows as well as at
		## `max_params` placeholders (SQL Server: 1,000, error 10738).
		## The statements of one write run in one transaction.
		max_rows ?: U64,

		## Optional, default `Standard`: `SAVEPOINT`, `RELEASE SAVEPOINT`,
		## `ROLLBACK TO SAVEPOINT`. `SaveTransaction`: `SAVE TRANSACTION` and
		## `ROLLBACK TRANSACTION`, with no release (SQL Server). `NoSavepoints`:
		## `atomic()` and a split write inside a transaction run with no savepoint.
		savepoints ?: [Standard, SaveTransaction, NoSavepoints],

		## Optional, default true. False: the order of the rows a multi-row
		## insert returns is not the input order, so such an insert with
		## `returning` is one row per step, all in one transaction.
		returning_in_order ?: Bool,

		## Optional, default false. True: any error aborts the transaction, and
		## the engine's `COMMIT` then succeeds with nothing kept (DuckDB).
		## Before `COMMIT` the runner checks that the transaction still runs a
		## statement; when it does not, it sends `ROLLBACK` and the result is
		## `Err(Db(RolledBack))`.
		error_aborts ?: Bool,

		## Optional, default `Refused`: the engine fails on two source rows of one
		## upsert (`ON CONFLICT DO UPDATE`) with one conflict key (PostgreSQL
		## 21000); captured rows split into several statements are checked.
		## `KeepsFirst` (DuckDB): it keeps the first row with
		## no error; `EachInTurn` (SQLite): it applies the rows in turn
		## with no error. With either, `Batch.expand` refuses captured rows with a
		## repeated key before it sends them, and the dialect guards a rendered
		## upsert of several rows.
		repeated_upsert_key ?: [Refused, KeepsFirst, EachInTurn],

		## Optional, default true. False (DuckDB): an upsert of several
		## rows does not return its rows in input order, so an insert of captured
		## rows with a conflict clause and `returning` is one row per step, all in
		## one transaction.
		upsert_returning_in_order ?: Bool,
	}

	## Facts of the migration plan and runner.
	##
	## - `transactional_ddl`: false when a DDL statement commits the open
	##   transaction (MySQL).
	## - `alter`: how a plan changes an existing table. `InPlace`: the
	##   `ALTER TABLE` forms; `Rebuild`: SQLite's rebuild; `Copy`: in
	##   place where the engine allows it, else a copy of the table in an
	##   ordinary section (DuckDB).
	## - `rebuild_outside`: statements before and after a rebuild section,
	##   outside its transaction (SQLite's pragmas).
	## - `drop_dependents`: the plan drops the indexes, the primary key and the
	##   unique keys of a column whose type changes, and the foreign keys that
	##   read it, first, and makes them again after (SQL Server: error 5074);
	## - `identity`: an identity column written in the column (`Inline`), or as
	##   a sequence with a default (`Sequence`).
	## - `lock`: how two runners are kept apart.
	## - `catalog`: what `verify!` reads.
	Migrations : {
		transactional_ddl : Bool,
		alter : [InPlace, Rebuild, Copy],
		rebuild_outside : { before : List(Str), after : List(Str) },
		drop_dependents : Bool,
		identity : [Inline, Sequence],
		lock : Dialect.MigrationLock,
		catalog : Dialect.Catalog,

		## Optional, default `EachChange`: one `AlterColumn` per change of a
		## column. `WholeColumn` (MySQL): one `AlterColumn` per
		## changed column, with `change: Whole(changes)`.
		alter_column ?: [EachChange, WholeColumn],

		## Optional, default `Bool.False`: the plan drops the foreign keys
		## that read a column whose type changes (the column's own, and those
		## of other tables that reference it), and makes them again after
		## (MySQL: error 3780). `drop_dependents` does so too.
		drop_linked_foreign_keys ?: Bool,

		## Optional, default `Bool.False`: with `identity: Sequence`, the
		## sequence of a table of a schema is in that schema
		## (`<schema>.<table>_<column>_seq`, DuckDB); without it the
		## sequence has no schema (`Dialect.sequence_of`).
		sequence_in_schema ?: Bool,

		## Optional: the `CREATE TABLE IF NOT EXISTS` of the history table
		## `_reify_sql_migration` in the dialect's spelling. Default:
		## PostgreSQL's text. The runner's other history statements quote
		## their names with the dialect's `quote_ident`.
		history_table ?: Str,

		## Optional, default `Many`: a unique key lets many rows hold NULL in
		## its nullable columns. `One` (SQL Server): a unique
		## key lets one row hold NULL, so `unique_index` writes a filtered
		## index, `WHERE c IS NOT NULL` for each nullable column of its key,
		## and lets many rows leave the key absent, as the other engines do.
		unique_nulls ?: [Many, One],

		## Optional, default `Any`: the engine takes any graph of the foreign
		## keys whose action changes the child's rows. `One` (SQL Server): it
		## refuses a cycle, a self-reference included, and a second path from
		## one table to another, of `on_delete` actions and of `on_update`
		## actions apart (error 1785); `Schema.text` checks it.
		cascade_paths ?: [Any, One],
	}

	## The runner's lock. `poll`: a session lock taken before each
	## transaction of the runner and around a `-- reify: no-transaction`
	## section, tried again after a wait (`Err(None)`: none). `in_tx`:
	## statements at the start of each section's transaction.
	MigrationLock : { poll : Try(Dialect.LockPoll, [None]), in_tx : List(Str) }

	## A session lock that the runner polls: `take` tries it once, `granted`
	## reads the reply, `give` releases it. Nominal, because a function of a
	## `Reply` in a record field meets a known issue of the reify fork.
	LockPoll :: { take : Dialect.Request, granted : Dialect.Reply -> Bool, give : Str }.{
		from : { take : Dialect.Request, granted : Dialect.Reply -> Bool, give : Str } -> Dialect.LockPoll
		from = |x| LockPoll.(x)

		take : Dialect.LockPoll -> Dialect.Request
		take = |LockPoll.(x)| x.take

		granted : Dialect.LockPoll, Dialect.Reply -> Bool
		granted = |LockPoll.(x), reply| (x.granted)(reply)

		give : Dialect.LockPoll -> Str
		give = |LockPoll.(x)| x.give
	}

	## The catalog that `verify!` reads: the requests, and a reader
	## of their replies into the live tables. `column_type` gives a snapshot's
	## column type as the catalog writes it (PostgreSQL's `format_type`), and
	## `reports` says what the catalog shows: identity columns, SQLite's
	## `STRICT`, and optionally (default `Bool.False`) the names of foreign
	## keys (`fk_names`) and whether they are deferrable (`fk_deferral`).
	## Nominal, as `LockPoll`. `Postgres.catalog` and
	## `Sqlite.catalog` are the two the package has; a near relative reuses one.
	Catalog :: {
		requests : List(Dialect.Request),
		read : List(Dialect.Reply) -> Try(List(Dialect.LiveTable), Str),
		column_type : Str -> Str,
		reports : Dialect.Reports,
	}.{
		from : { requests : List(Dialect.Request), read : List(Dialect.Reply) -> Try(List(Dialect.LiveTable), Str), column_type : Str -> Str, reports : Dialect.Reports } -> Dialect.Catalog
		from = |x| Catalog.(x)

		requests : Dialect.Catalog -> List(Dialect.Request)
		requests = |Catalog.(x)| x.requests

		read : Dialect.Catalog, List(Dialect.Reply) -> Try(List(Dialect.LiveTable), Str)
		read = |Catalog.(x), replies| (x.read)(replies)

		column_type : Dialect.Catalog, Str -> Str
		column_type = |Catalog.(x), ty| (x.column_type)(ty)

		reports : Dialect.Catalog -> Dialect.Reports
		reports = |Catalog.(x)| x.reports
	}

	## What a catalog shows (`Catalog.reports`).
	Reports : { identity : Bool, strict : Bool, fk_names ?: Bool, fk_deferral ?: Bool }

	## A table as the live catalog shows it. `ty` is the catalog's
	## type text; `identity` and `strict` count only where `Catalog.reports`
	## says the catalog shows them. `default` is the expression of the
	## column's default as the catalog stores it, "" when it has none;
	## `checks` are the table's `CHECK` constraints. `schema` is the
	## table's schema ("" from a reader without schemas); `current` says that
	## it is the session's (`current_schema()`), where a table of `Sql.table`
	## is. A reader without schemas sets "" and `Bool.True`.
	LiveTable : {
		schema : Str,
		current : Bool,
		name : Str,
		strict : Bool,
		columns : List({ name : Str, ty : Str, not_null : Bool, identity : Bool, default : Str }),
		keys : List(Dialect.LiveKey),
		indexes : List(Str),
		checks : List(Dialect.LiveCheck),
	}

	## A `CHECK` constraint of a live table: its name ("" when the catalog
	## has none) and its expression as the catalog stores it, without
	## `CHECK`.
	LiveCheck : { name : Str, text : Str }

	## A primary, unique or foreign key of a live table. A foreign key's
	## `on_delete` and `on_update` are the actions' SQL words (`NO ACTION`,
	## `CASCADE`, ..), and "" for the other keys. `ref_schema` is the
	## referenced table's schema ("" without schemas). A foreign key's `deferrable` (`DEFERRABLE`,
	## `DEFERRABLE INITIALLY DEFERRED` or "") and `name` count only where
	## `Catalog.reports` says the catalog shows them.
	LiveKey : { kind : [PrimaryKey, Unique, ForeignKey], columns : List(Str), ref_schema : Str, ref_table : Str, ref_columns : List(Str), on_delete : Str, on_update : Str, deferrable : Str, name : Str }

	## A live key of a kind and columns, with nothing else (a primary or unique key).
	plain_key : [PrimaryKey, Unique, ForeignKey], List(Str) -> Dialect.LiveKey
	plain_key = |kind, columns| { kind, columns, ref_schema: "", ref_table: "", ref_columns: [], on_delete: "", on_update: "", deferrable: "", name: "" }

	## The text of a cell of a catalog row, or "" (for a catalog reader).
	cell_text : Dialect.Row, Str -> Str
	cell_text = |row, name| match row.find_first(|c| c.name == name) {
		Ok({ cell: Text(s), .. }) => s
		Ok({ cell: Typed(x), .. }) => x.text
		_ => ""
	}

	## An integer cell of a catalog row, or 0.
	cell_int : Dialect.Row, Str -> I64
	cell_int = |row, name| match row.find_first(|c| c.name == name) {
		Ok({ cell: Int(n), .. }) => n
		Ok({ cell: Text(s), .. }) => I64.from_str(s) ?? 0
		_ => 0
	}

	## A boolean cell of a catalog row: a `Bool`, a non-zero `Int`, or `t`, `true`, `1`.
	cell_bool : Dialect.Row, Str -> Bool
	cell_bool = |row, name| match row.find_first(|c| c.name == name) {
		Ok({ cell: Bool(b), .. }) => b
		Ok({ cell: Int(n), .. }) => n != 0
		Ok({ cell: Text(s), .. }) => s == "t" or s == "true" or s == "1"
		_ => Bool.False
	}

	## How a transaction of `conn.transaction!` starts: the isolation
	## level (PostgreSQL; SQLite ignores it), SQLite's locking mode (PostgreSQL
	## ignores it), and whether the transaction may write.
	TxMode : {
		isolation : [Default, ReadCommitted, RepeatableRead, Serializable],
		sqlite_mode : [Deferred, Immediate, Exclusive],
		read_only : Bool,
	}

	## The statements of a transaction's mode: `begin`, the text that
	## `Connection.begin!` receives (the options go on `BEGIN`; `SET
	## TRANSACTION` is never sent); `enter`, statements run on the pinned
	## connection right after it; `leave`, statements run on it before `COMMIT`
	## or `ROLLBACK` (SQLite's `PRAGMA query_only` for a read-only transaction).
	TxStart : { begin : Str, enter : List(Str), leave : List(Str) }

	## The renderer's hooks. Each receives the finished renderer, so a nested node
	## is rendered by the overridden hook, not the default one.
	Compiler : {
		stmt : Dialect.Renderer, Ast.Stmt -> Try(Dialect.Pieces, Dialect.RenderError),
		expr : Dialect.Renderer, Ast.Expr -> Try(Dialect.Pieces, Dialect.RenderError),
		source : Dialect.Renderer, Ast.Source -> Try(Dialect.Pieces, Dialect.RenderError),
		sql_type : Dialect.Renderer, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError),
		ddl : Dialect.Renderer, Ast.Ddl -> Try(Dialect.Pieces, Dialect.RenderError),
	}

	## The finished renderer: the spec, the capabilities of the config (the dialect's
	## and its plugins'), and the plugins' node renderers.
	Renderer := { spec : Dialect.Spec, capabilities : List(Str), nodes : List({ plugin : Str, node : Dialect.Node }) }.{
		stmt : Dialect.Renderer, Ast.Stmt -> Try(Dialect.Pieces, Dialect.RenderError)
		stmt = |r, s| (r.spec.compiler.stmt)(r, s)

		## An expression. A placeholder of a `Sql.Numeric` value reaches the
		## dialect's hook with the type `Dialect.slot_type` gives it.
		expr : Dialect.Renderer, Ast.Expr -> Try(Dialect.Pieces, Dialect.RenderError)
		expr = |r, e| match e {
			Slot(s) => (r.spec.compiler.expr)(r, Slot({ ..s, ty: Dialect.slot_type(r.spec, s.ty) }))
			InSlot(i) => (r.spec.compiler.expr)(r, InSlot({ ..i, item: Dialect.slot_type(r.spec, i.item) }))
			_ => (r.spec.compiler.expr)(r, e)
		}

		source : Dialect.Renderer, Ast.Source -> Try(Dialect.Pieces, Dialect.RenderError)
		source = |r, s| (r.spec.compiler.source)(r, s)

		sql_type : Dialect.Renderer, Ast.SqlType -> Try(Dialect.Pieces, Dialect.RenderError)
		sql_type = |r, typ| (r.spec.compiler.sql_type)(r, typ)

		ddl : Dialect.Renderer, Ast.Ddl -> Try(Dialect.Pieces, Dialect.RenderError)
		ddl = |r, d| (r.spec.compiler.ddl)(r, d)

		## An identifier, quoted by the dialect.
		ident : Dialect.Renderer, Str -> Try(Dialect.Pieces, Dialect.RenderError)
		ident = |r, name| (r.spec.quote_ident)(name).map_ok(Dialect.Pieces.text)

		## A table's name with its schema, `"app"."users"`, or the name alone
		## when `schema` is "". Every renderer writes a table's name
		## with it.
		qualified : Dialect.Renderer, Str, Str -> Try(Dialect.Pieces, Dialect.RenderError)
		qualified = |r, schema, name|
			if schema.is_empty() {
				r.ident(name)
			} else {
				Ok(Dialect.Pieces.concat([r.ident(schema)?, Dialect.Pieces.text("."), r.ident(name)?]))
			}

		literal : Dialect.Renderer, Ast.Literal -> Try(Dialect.Pieces, Dialect.RenderError)
		literal = |r, l| (r.spec.literal)(l)

		## Whether the config has this capability.
		supports : Dialect.Renderer, Str -> Bool
		supports = |r, capability| r.capabilities.contains(capability)

		## The dialect's name.
		dialect : Dialect.Renderer -> Str
		dialect = |r| r.spec.name
	}

	## The renderer for a spec and its plugins.
	renderer : Dialect.Spec, List(Dialect.Plugin) -> Dialect.Renderer
	renderer = |spec, plugins| {
		spec,
		capabilities: spec.capabilities.concat(plugins.map(|p| p.capability)),
		nodes: plugins.join_map(|p| p.nodes.map(|node| { plugin: p.name, node })),
	}

	## Why a statement has no SQL on this dialect. A render error inside a bound
	## chain is a compile error once the translator runs it.
	RenderError := [
		## The dialect has no form for this node.
		NoForm({ what : Str, dialect : Str }),

		## The node needs a capability the config does not have.
		NeedsCapability({ what : Str, capability : Str, dialect : Str }),

		## The statement breaks a rule of the AST, such as a 64-byte alias.
		Invalid(Str),

		## More placeholders than `Adapter.max_params`.
		TooManyParams({ count : U64, max : U64 }),
	].{
		is_eq : _

		## The error as one sentence.
		message : Dialect.RenderError -> Str
		message = |e| match e {
			NoForm(x) => "${x.what} has no form on ${x.dialect}"
			NeedsCapability(x) => "${x.what} needs the capability `${x.capability}`, which this ${x.dialect} database type does not declare"
			Invalid(why) => why
			TooManyParams(x) => "the statement has ${x.count.to_str()} placeholders; this dialect allows ${x.max.to_str()}"
		}
	}

	## Rendered SQL before placeholders are numbered. Opaque: a renderer can add text
	## and combine pieces, but only the renderer of a `Slot` or `Extra` node makes a
	## placeholder. A plugin's node renderer receives its arguments as
	## pieces, so it can neither invent a placeholder nor see a value.
	Pieces :: List([Text(Str), Placeholder({ from : [Input(U64), Extra(Str)], ty : Ast.SqlType })]).{

		## Literal SQL text. The caller is responsible for quoting.
		text : Str -> Dialect.Pieces
		text = |s| Pieces.([Text(s)])

		concat : List(Dialect.Pieces) -> Dialect.Pieces
		concat = |ps| Pieces.(ps.join_map(|Pieces.(xs)| xs))

		## The pieces with `separator` between them.
		join : List(Dialect.Pieces), Str -> Dialect.Pieces
		join = |ps, separator| {
			var $out = []
			for Pieces.(xs) in ps {
				if !$out.is_empty() {
					$out = $out.append(Text(separator))
				}
				$out = $out.concat(xs)
			}
			Pieces.($out)
		}

		## The pieces as a list, to read: text and placeholders in order. Reading
		## cannot make a placeholder, so `Pieces` stays the only way to write one.
		parts : Dialect.Pieces -> List([Text(Str), Placeholder({ from : [Input(U64), Extra(Str)], ty : Ast.SqlType })])
		parts = |Pieces.(xs)| xs

		## Numbers the placeholders densely by first use and builds the slot plan:
		## one input read twice is one placeholder, and an unused input is not sent.
		finish : Dialect.Pieces, (U64 -> Str) -> { sql : Str, plan : List({ from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }) }
		finish = |Pieces.(xs), slot| {
			var $sql = ""
			var $plan = []
			for x in xs {
				match x {
					Text(s) => {
						$sql = Str.concat($sql, s)
					}
					Placeholder(p) => {
						from = match p.from {
							Input(k) => Input(k)
							Extra(n) => Extra(n)
						}
						match $plan.find_first_index(|q| q.from == from) {
							Ok(k) => {
								$sql = Str.concat($sql, slot(k))
							}
							Err(_) => {
								$sql = Str.concat($sql, slot($plan.len()))
								$plan = $plan.append({ from, ty: p.ty })
							}
						}
					}
				}
			}
			{ sql: $sql, plan: $plan }
		}

		## As `finish`, for a dialect with `positional_placeholders`:
		## each placeholder use is its own entry of the slot plan, in text
		## order, so an input read twice is bound twice.
		finish_positional : Dialect.Pieces, (U64 -> Str) -> { sql : Str, plan : List({ from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }) }
		finish_positional = |Pieces.(xs), slot| {
			var $sql = ""
			var $plan = []
			for x in xs {
				match x {
					Text(s) => {
						$sql = Str.concat($sql, s)
					}
					Placeholder(p) => {
						from = match p.from {
							Input(k) => Input(k)
							Extra(n) => Extra(n)
						}
						$sql = Str.concat($sql, slot($plan.len()))
						$plan = $plan.append({ from, ty: p.ty })
					}
				}
			}
			{ sql: $sql, plan: $plan }
		}
	}

	## How a plugin's `Ext` node is spelled, and on which dialects. Rendering the
	## node on a dialect not listed is `NoForm`.
	Node : {
		name : Str,
		dialects : List(Str),
		render : Dialect.Renderer, Ast.ExtNode, List(Dialect.Pieces) -> Try(Dialect.Pieces, Dialect.RenderError),
	}

	## What a transform knows besides the statement: the dialect's
	## name, and the shapes of the tables the config lists (`Sql.shape`). The
	## walkers are `Ast.map_selects` and `Ast.map_stmts`.
	TransformContext : { dialect : Str, tables : List(Dialect.TableShape) }

	## A table as a transform sees it: its name, its columns, and which of
	## them may be absent (a `?:` field or a `Try(a, [Null])`). From the
	## table's handle, by `Sql.shape`.
	TableShape : { name : Str, columns : List(Str), nullable : List(Str) }

	## A plugin function that the translator lowers: a function with
	## no body, declared in the plugin's module, found by its identity
	## (`Code.prim`). `name` names it in a conflict.
	Function : { prim : Code.PrimId, name : Str, lower : Dialect.Lowering -> Try(Ast.Expr, Str) }

	## What a lowering receives: the call's arguments as expressions (a whole
	## row as `RowRef`; the `Sql.Scope` witness is left out), whether each may
	## be absent, and the Roc type of the result. A result of type
	## `Try(a, [Null])` may be absent; any other is present.
	Lowering : { args : List(Ast.Expr), nullable : List(Bool), result : Code.Ty }

	## A plugin. Start from `Dialect.plugin(name, capability)` and set
	## the fields it needs. What runs where:
	##
	## | Field | Static statements | Dynamic statements |
	## | --- | --- | --- |
	## | `functions` | translator, compile time | translator of each clause, compile time |
	## | `transforms`, `nodes` | `ready()`, compile time | `ready()` of the `Dynamic`, run time |
	## | `types` | translator and `define()`, compile time | same |
	## | `ddl` | `define()` (snapshot, plan), `Sql.create`, `Sql.setup`, compile time | same |
	## | `on_connect` | `Sql.connect!`, run time | same |
	## | `transform_row` | `run!`, before decoding, run time | same |
	Plugin : {
		name : Str,

		## The capability field the plugin adds to the database type, such as `pgvector`.
		capability : Str,

		## The dialects the plugin is for, by `Spec.name` (`["postgres"]`), or
		## `[]` for any. A config of another dialect is a plugin conflict.
		dialects : List(Str),

		## The functions the translator lowers to AST nodes, by identity.
		functions : List(Dialect.Function),

		## The run-time values the plugin's transforms may ask for, by name and type.
		extras : List({ name : Str, ty : Ast.SqlType }),

		## How the plugin's own `Ext` nodes are spelled.
		nodes : List(Dialect.Node),

		## Statement transforms, in list order, run before null lowering and rendering.
		transforms : List((Dialect.TransformContext, Ast.Stmt -> Ast.Stmt)),

		## The plugin's opaque column types, read by `define()..done()`
		## and by the translator for a captured value. A value of one binds
		## through its own `encoder_for : Sql.BindFormat -> ..` (`Sql.bind_text`).
		types : List(Dialect.ColumnType),

		## Statements a database needs before the plugin's tables, such as
		## `CREATE EXTENSION IF NOT EXISTS vector` or FTS5's `CREATE VIRTUAL
		## TABLE IF NOT EXISTS` (`Ddl.Ext`). Each must be safe to run twice:
		## the snapshot holds them as `-- setup:` lines, a plan writes the new
		## ones at the top of a migration, `Sql.create` runs them first, and
		## `Sql.setup` renders them alone.
		ddl : List(Ast.Ddl),

		## Statements a connection runs when it opens, after the dialect's,
		## such as `SET hnsw.ef_search = 40`.
		on_connect : List(Str),

		## Rare: rewrites each result row before decoding, at run time.
		transform_row : List(Dialect.RowTransform),
	}

	## A row transform (`Plugin.transform_row`): `Dialect.RowTransform.from(|row| ..)`.
	## Nominal, because a plain function of a `Row` in `Plugin` breaks type
	## inference elsewhere in the package.
	RowTransform :: { apply : Dialect.Row -> Dialect.Row }.{
		from : (Dialect.Row -> Dialect.Row) -> Dialect.RowTransform
		from = |f| RowTransform.({ apply: f })

		apply : Dialect.RowTransform, Dialect.Row -> Dialect.Row
		apply = |RowTransform.(tr), row| (tr.apply)(row)
	}

	## What a dialect without a `NUMERIC` of any precision refuses: a
	## `Sql.Numeric` column or value without `Def.numeric`.
	numeric_refused : Str
	numeric_refused = "a `Sql.Numeric` without `Def.numeric` (an exact decimal of any precision: PostgreSQL's `NUMERIC`; DuckDB, MySQL and SQL Server need `Def.numeric(c, p, s)`)"

	## The SQL type a placeholder of type `ty` takes on the dialect of `spec`:
	## a `Sql.Numeric` value (precision 0), alone or as the item of a list,
	## takes the form `numeric_any` when the spec sets it; any
	## other type is itself.
	slot_type : Dialect.Spec, Ast.SqlType -> Ast.SqlType
	slot_type = |spec, ty| match spec.?numeric_any {
		Ok(form) =>
			match ty {
				Numeric(n) if n.precision == 0 => Numeric(form)
				ArrayOf(Numeric(n)) if n.precision == 0 => ArrayOf(Numeric(form))
				_ => ty
			}
		Err(_) => ty
	}

	## The built-in `U128` plugin of a dialect (27 R544): `U128` columns of
	## `sql_type` with `checks`, and the comparisons `==`, `<`, `<=`, `>`, `>=`
	## in a query. `stored` is `Bytes` for a type that holds 16 bytes
	## big-endian (a number literal in a query is then written as bytes) and
	## `Digits` for a numeric type. Arithmetic on a `U128` is refused: a sum
	## can pass 2^128 - 1, which SQL would take or refuse only on write.
	u128 : { dialect : Str, name : Str, sql_type : Ast.SqlType, checks : List(Ast.ColumnCheck), ddl : List(Ast.Ddl), stored : [Digits, Bytes] } -> Dialect.Plugin
	u128 = |x| {
		..Dialect.plugin(x.name, x.name),
		dialects: [x.dialect],
		functions: u128_functions(x.stored),
		types: [{ type: Code.type_id(u128_proxy), name: "U128", sql_type: x.sql_type, checks: x.checks }],
		ddl: x.ddl,
	}

	## 2^128 - 1 in digits, the largest `U128`.
	u128_max : Str
	u128_max = "340282366920938463463374607431768211455"

	## A plugin that adds only a capability: start from it and set the other fields.
	## `{ ..Dialect.plugin("tenancy", "tenancy"), extras: [..], transforms: [..] }`
	plugin : Str, Str -> Dialect.Plugin
	plugin = |name, capability| { name, capability, dialects: [], functions: [], extras: [], nodes: [], transforms: [], types: [], ddl: [], on_connect: [], transform_row: [] }

	## The default renderer: standard SQL, as PostgreSQL spells it. A dialect
	## overrides the hooks where it differs.
	standard : Dialect.Compiler
	standard = { stmt: std_stmt, expr: std_expr, source: std_source, sql_type: std_sql_type, ddl: std_ddl }

	## `translate(s, from, to)` with two literal texts, as nested
	## `replace(.., 'A', 'a')` calls, for an engine with no `translate`
	## (SQLite, MySQL). Each pair of characters is one call; `replace` is
	## exact (case-sensitive) on both.
	translated : Ast.Expr, Str, Str -> Ast.Expr
	translated = |s, from, to| {
		pairs = List.map2(from.to_utf8(), to.to_utf8(), |a, b| (a, b))
		pairs.fold(
			s,
			|acc, (a, b)| Call({ name: "replace", args: [acc, Literal(Text(Str.from_utf8([a]) ?? "")), Literal(Text(Str.from_utf8([b]) ?? ""))], distinct: Bool.False }),
		)
	}

	## A nested list: `Call({ name: "json_list", args: [Scalar(Select(q))] })`,
	## where `q` selects the element's columns from another table (each named
	## by its path) with the order of `sort_by`. It is one JSON array of
	## objects, one per row of `q` in its order, `[]` (never NULL) when `q`
	## has no row; `form` says how the dialect writes it:
	## - `Standard` (PostgreSQL): `json_agg(json_build_object(..) ORDER BY ..)`;
	## - `Duckdb`: `to_json(list(json_object(..) ORDER BY ..))` as text;
	## - `Sqlite`: `json_group_array(json_object(..))` over the rows in order
	##   (no `ORDER BY` in an aggregate before 3.44). Needs `json1`;
	## - `Mysql`: `JSON_ARRAYAGG(JSON_OBJECT(..))` as a window function over
	##   the order, as text (MySQL drops the `ORDER BY` of a derived table, and
	##   its `JSON_ARRAYAGG` takes none);
	## - `Mssql`: `q` itself, `FOR JSON PATH, INCLUDE_NULL_VALUES`.
	## The order keys are extra columns `__o0`, `__o1`, .. of a derived table
	## `<alias>j` that the aggregate orders by.
	json_list : Dialect.Renderer, Ast.Select, [Standard, Sqlite, Duckdb, Mysql, Mssql] -> Try(Dialect.Pieces, Dialect.RenderError)
	json_list = |r, q, form| {
		alias = match q.source {
			Ok(Table(x)) => "${x.alias}j"
			_ => "j"
		}
		keys = q.outputs.map(|o| o.alias)
		hidden = q.order_by.map_with_index(|o, i| { alias: "__o${i.to_str()}", value: o.key })
		order = q.order_by.map_with_index(|o, i| { ..o, key: Column({ source: alias, name: "__o${i.to_str()}" }) })
		pairs = keys.join_map(|k| [Literal(Text(k)), Column({ source: alias, name: k })])
		object = |name| Call({ name, args: pairs, distinct: Bool.False })
		from = |body| Ok(cat([t(" FROM ("), r.stmt(body)?, t(") AS "), r.ident(alias)?]))
		unordered = Select({ ..q, outputs: q.outputs.concat(hidden), order_by: [] })
		by = if (order.is_empty()) Ok(t("")) else Ok(cat([t(" ORDER BY "), orderings(r, order)?]))
		match form {
			Standard => Ok(cat([t("(SELECT COALESCE(json_agg("), r.expr(object("json_build_object"))?, by?, t("), CAST('[]' AS JSON))"), from(unordered)?, t(")")]))
			Duckdb => Ok(cat([t("(SELECT COALESCE(CAST(to_json(list("), r.expr(object("json_object"))?, by?, t(")) AS VARCHAR), '[]')"), from(unordered)?, t(")")]))
			Sqlite => Ok(cat([t("(SELECT COALESCE(json_group_array("), r.expr(object("json_object"))?, t("), '[]')"), from(Select(q))?, t(")")]))
			Mysql =>
				if order.is_empty() {
					Ok(cat([t("(SELECT CAST(COALESCE(JSON_ARRAYAGG("), r.expr(object("JSON_OBJECT"))?, t("), JSON_ARRAY()) AS CHAR)"), from(unordered)?, t(")")]))
				} else {
					whole = Ok({ units: Rows, start: UnboundedPreceding, end: UnboundedFollowing, exclude: NoOthers })
					w = Window({ call: Call({ name: "JSON_ARRAYAGG", args: [object("JSON_OBJECT")], distinct: Bool.False }), over: { base: Err(None), partition: [], order_by: order, frame: whole } })
					Ok(cat([t("CAST(COALESCE((SELECT "), r.expr(w)?, from(unordered)?, t(" LIMIT 1), JSON_ARRAY()) AS CHAR)")]))
				}
			Mssql => Ok(cat([t("COALESCE(("), r.stmt(Select(q))?, t(" FOR JSON PATH, INCLUDE_NULL_VALUES), "), r.literal(Text("[]"))?, t(")")]))
		}
	}

	## The sequence of an identity column on a dialect with
	## `Migrations.identity: Sequence`: `<table>_<column>_seq`. The
	## schema, the plan and the dialect's compiler name it the same way.
	sequence_name : Str, Str -> Str
	sequence_name = |table, column| "${table}_${column}_seq"

	## As `sequence_name`, for a table of the schema `schema`: the sequence is
	## in that schema, `<schema>.<table>_<column>_seq`, as `nextval` reads it;
	## with `schema` "" it is `sequence_name`. A dialect's
	## `CreateSequence` writes the part before the first `.` as the schema.
	sequence_name_in : Str, Str, Str -> Str
	sequence_name_in = |schema, table, column| if (schema.is_empty()) Dialect.sequence_name(table, column) else "${schema}.${Dialect.sequence_name(table, column)}"

	## The sequence of an identity column as the plan and `Sql.create` name
	## it: `sequence_name_in` on a dialect whose `Migrations` set
	## `sequence_in_schema`, else `sequence_name` (no schema).
	sequence_of : Dialect.Spec, Str, Str, Str -> Str
	sequence_of = |spec, schema, table, column| if (spec.migrations.?sequence_in_schema ?? Bool.False) Dialect.sequence_name_in(schema, table, column) else Dialect.sequence_name(table, column)

	## Whether a default text is the new UUID of `Def.default_uuid`
	## (`Ast.Keyword(NewUuid)`) in a dialect's spelling, as a snapshot writes
	## it or as an engine's catalog gives it back: case, spaces and up to three
	## enclosing parentheses aside. `verify!` compares such defaults as one,
	## and the import tool writes them as `default_uuid`.
	is_new_uuid : Str -> Bool
	is_new_uuid = |text| {
		squashed = Str.from_utf8(text.to_utf8().keep_if(|b| b != ' ').map(|b| if (b >= 'A' and b <= 'Z') b + 32 else b)) ?? ""
		[0, 1, 2, 3].any(|depth| new_uuid_forms.any(|form| squashed == "${"(".repeat(depth)}${form}${")".repeat(depth)}"))
	}

	## `'text'`, with quotes doubled. NUL is refused: neither engine keeps it in text.
	sql_string : Str -> Try(Str, Dialect.RenderError)
	sql_string = |s|
		if s.to_utf8().contains(0) {
			Err(Invalid("a text literal contains the byte 0"))
		} else {
			Ok("'${s.replace_each("'", "''")}'")
		}

	## `"name"`, with quotes doubled. An empty name and NUL are refused.
	sql_ident : Str -> Try(Str, Dialect.RenderError)
	sql_ident = |s|
		if s.is_empty() {
			Err(Invalid("an identifier is empty"))
		} else if s.to_utf8().contains(0) {
			Err(Invalid("the identifier ${s} contains the byte 0"))
		} else {
			Ok("\"${s.replace_each("\"", "\"\"")}\"")
		}

	## Lowercase hexadecimal, two digits per byte.
	hex : List(U8) -> Str
	hex = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		out = bytes.join_map(|b| [digits.get((b // 16).to_u64()) ?? 48, digits.get((b % 16).to_u64()) ?? 48])
		Str.from_utf8(out) ?? ""
	}

	## An integer literal that fits a 64-bit column, or a refusal.
	int_text : I128 -> Try(Str, Dialect.RenderError)
	int_text = |n|
		if n < -9223372036854775808 or n > 9223372036854775807 {
			Err(Invalid("the integer literal ${n.to_str()} does not fit 64 bits"))
		} else {
			Ok(n.to_str())
		}

	## A float literal, or a refusal for NaN and the infinities.
	float_text : F64 -> Try(Str, Dialect.RenderError)
	float_text = |f|
		if f.is_nan() or f.is_infinite() {
			Err(Invalid("the float literal ${f.to_str()} has no SQL form"))
		} else {
			Ok(f.to_str())
		}

	## Every value a statement can bind.
	Param : [Null, Bool(Bool), Int(I64), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]

	## Every value a driver can return. A list column (an array) is `Text`
	## of a JSON array: numbers and booleans as themselves, other elements as
	## JSON strings of the text the column type's parser reads, `NULL` as
	## `null`. `Decode` reads it as a nested list.
	Cell : [Null, Bool(Bool), Int(I64), Real(F64), Text(Str), Bytes(List(U8)), Typed({ type_name : Str, text : Str })]

	Row : List({ name : Str, cell : Dialect.Cell })

	Request : { sql : Str, params : List(Dialect.Param), columns : List(Str), returns_rows : Bool }

	## `tag` is the command tag: PostgreSQL answers the `COMMIT` of an aborted transaction with `ROLLBACK`.
	## `columns` (optional) is the reply's columns in order, also when it has
	## no rows: each one's name and the engine's name of its type (PostgreSQL:
	## `int8`, `text`, `timestamptz`, `int4[]`, `oid:<n>` for a type with no
	## name here). `Sql.Unchecked.query` checks a reply's shape against it;
	## a driver that leaves it out keeps compiling.
	Reply : { rows : List(Dialect.Row), affected : U64, tag : Str, columns ?: List(Dialect.ColumnInfo) }

	## A column of a reply: its name, and the engine's name of its type.
	ColumnInfo : { name : Str, type_name : Str }

	## What the server said, as a driver gives it, before classification.
	## `code` and `message` are required; a driver gives the other fields it
	## has (the PostgreSQL drivers give every one, from the ErrorResponse).
	## `position` is the 1-based character in the statement's text.
	ServerFailure : {
		code : Str,
		message : Str,
		detail ?: Str,
		hint ?: Str,
		position ?: U64,
		context ?: Str,
		schema ?: Str,
		table ?: Str,
		column ?: Str,
		data_type ?: Str,
		constraint ?: Str,
	}

	## Everything the server said about an error, as the app reads it
	## (`Dialect.ServerError.info`, and the `info` of each class): a
	## field that the engine or the driver did not give is "" (`position` 0).
	## `position` is the 1-based character in the statement's text
	## (PostgreSQL's `P`).
	ServerInfo : {
		code : Str,
		message : Str,
		detail : Str,
		hint : Str,
		position : U64,
		context : Str,
		schema : Str,
		table : Str,
		column : Str,
		data_type : Str,
		constraint : Str,
	}

	## The info of a failure, with "" and 0 for what the driver left out.
	info_of : Dialect.ServerFailure -> Dialect.ServerInfo
	info_of = |f| {
		code: f.code,
		message: f.message,
		detail: f.?detail ?? "",
		hint: f.?hint ?? "",
		position: f.?position ?? 0,
		context: f.?context ?? "",
		schema: f.?schema ?? "",
		table: f.?table ?? "",
		column: f.?column ?? "",
		data_type: f.?data_type ?? "",
		constraint: f.?constraint ?? "",
	}

	## A server error, classified from SQLSTATE, SQLite's extended result
	## codes or the engine's error number. Every class carries `info`, all
	## that the server said; a pattern names the fields it reads and ends
	## with `..` (`Unique({ constraint, .. })`), so that a field added later
	## does not break it.
	##
	## `Unique({ constraint, .. })` names the key that a write repeated, as
	## the engine gives it: PostgreSQL, MySQL and SQL Server give the
	## constraint's or the unique index's name (`users_email_unique`), MySQL
	## its primary key as `users.PRIMARY`; SQLite gives its columns
	## (`users.email`); DuckDB names none, so it is `""`.
	## `Sql.unique_columns` maps each to the schema's table and columns.
	## `ForeignKey` and `Check` name the constraint, `NotNull` the column,
	## where the engine says them. PostgreSQL's drivers give every field;
	## on the other engines the classifier fills the empty `info` fields
	## (`schema`, `table`, `column`, `constraint`, `detail`) from the English
	## message: names stay `""` where the message has none
	## (DuckDB never names a constraint, SQLite never names a foreign key).
	##
	## A nominal type, the one payload of `Sql.Error` with a method: `s.info()` gives the `info` of any class. Its tags are written
	## without a qualifier, in patterns and in values.
	ServerError := [
		Unique({ constraint : Str, info : Dialect.ServerInfo }),
		ForeignKey({ constraint : Str, info : Dialect.ServerInfo }),
		Check({ constraint : Str, info : Dialect.ServerInfo }),
		NotNull({ column : Str, info : Dialect.ServerInfo }),
		Serialization({ info : Dialect.ServerInfo }),
		Deadlock({ info : Dialect.ServerInfo }),
		Busy({ info : Dialect.ServerInfo }),
		BusySnapshot({ info : Dialect.ServerInfo }),
		LockNotAvailable({ info : Dialect.ServerInfo }),
		Other(Dialect.ServerInfo),
	].{
		is_eq : _

		## Everything the server said, whatever the class (every field, ""
		## or 0 where the engine gave none): `Err(Db(Server(s))) => s.info().code`.
		info : Dialect.ServerError -> Dialect.ServerInfo
		# The field is bound as `i`: a pattern name `info` would shadow this
		# method (24 F-24.8).
		info = |s| match s {
			Unique({ info: i, .. }) | ForeignKey({ info: i, .. }) | Check({ info: i, .. }) | NotNull({ info: i, .. }) => i
			Serialization({ info: i, .. }) | Deadlock({ info: i, .. }) | Busy({ info: i, .. }) | BusySnapshot({ info: i, .. }) | LockNotAvailable({ info: i, .. }) => i
			Other(i) => i
		}
	}

	## `InTransaction`: the connection is pinned by a transaction that is still
	## open, and the statement did not come through its `Pinned`. A driver that can tell reports it; the runner turns it into
	## `Busy(InTransaction)`.
	DriverError : [Server(Dialect.ServerFailure), Connection(Str), Timeout(Str), Protocol(Str), InTransaction]

	## A failure inside `run_all!`: the index of the request that failed
	## (from 0), and why.
	StepFailure : { step : U64, error : Dialect.DriverError }

	## A connection held inside a transaction that `begin!` started: the
	## runner sends the transaction's statements, then `COMMIT` or
	## `ROLLBACK`, through `execute!`.
	##
	## - `run_all!` (optional): runs the requests inside the open
	##   transaction, in one round trip where the engine can; it stops at the
	##   first failure, after which the transaction is aborted as after any
	##   failed statement.
	## - `script!` (optional): runs a text of several statements as it is,
	##   with no values (`Sql.Unchecked.script`).
	## - `execute_named!` (optional): as `Connection.execute_named!`, inside
	##   the transaction.
	Pinned : {
		execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
		run_all! ?: List(Dialect.Request) => Try(List(Dialect.Reply), Dialect.StepFailure),
		script! ?: Str => Try({}, Dialect.DriverError),
		execute_named! ?: Str, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
	}

	## A connection. `execute!` runs one statement. `begin!` starts a
	## transaction with the given `BEGIN` text and returns the connection
	## that holds it: on a platform with one connection per value (basic-cli)
	## that is the same connection; on a pool (basic-webserver) it is the
	## pooled connection the platform's transaction pins.
	##
	## The optional fields (a driver without them keeps compiling, and the
	## runner falls back):
	##
	## | Field | What it does | Without it |
	## | --- | --- | --- |
	## | `run_all!` | Runs the requests as one unit, in one round trip where the engine can: all of them are kept, or none (PostgreSQL: one implicit transaction, closed by one Sync) | `BEGIN`, each request, `COMMIT` |
	## | `script!` | Runs a text of several statements as it is, with no values | `Sql.Unchecked.script` is `Unsupported` |
	## | `status!` | The session's transaction status, with no statement | `conn.ping!()` sends `SELECT 1` |
	## | `prepare!` | Prepares the text (second argument) on the session under the name (first argument); a name that the session has already is success | `conn.prepare!(p)` changes nothing |
	## | `execute_named!` | Runs the request through the statement prepared under the name: only its values are sent | as without `prepare!` |
	## | `preset` | The statements of the dialect's or a plugin's `on_connect` that the driver's login already did; `Sql.connect!` does not send them | `Sql.connect!` sends every `on_connect` statement |
	Connection : {
		execute! : Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
		begin! : Str => Try(Dialect.Pinned, Dialect.DriverError),
		release! : {} => {},
		run_all! ?: List(Dialect.Request) => Try(List(Dialect.Reply), Dialect.StepFailure),
		script! ?: Str => Try({}, Dialect.DriverError),
		status! ?: {} => Try([Idle, InTransaction, Failed], Dialect.DriverError),
		prepare! ?: Str, Str => Try({}, Dialect.DriverError),
		execute_named! ?: Str, Dialect.Request => Try(Dialect.Reply, Dialect.DriverError),
		preset ?: List(Str),
	}

	## What an application builds from its platform's calls. The core imports no platform.
	## `sleep!` (optional): waits the given milliseconds; `transaction!`
	## calls it between the attempts of a retried transaction.
	Driver : { acquire! : {} => Try(Dialect.Connection, Dialect.DriverError), shutdown! : {} => {}, sleep! ?: U64 => {} }

	## SQLite's classification, from the extended result code that a
	## driver puts in `code` (`2067` is `SQLITE_CONSTRAINT_UNIQUE`), and from
	## the message for the constraint's name: a unique key's columns
	## (`UNIQUE constraint failed: users.email`), a check's name (`CHECK
	## constraint failed: age_positive`), a NOT NULL column (`NOT NULL
	## constraint failed: users.email` gives `email`). A foreign key failure
	## names nothing (`""`). Public, so a driver of another SQLite-like
	## engine can use it.
	##
	## The message also fills the `info` fields that the driver left empty
	## (a field the driver gave stays): a unique key's `table` and
	## `column` (`a, b` for a key of two columns), a NOT NULL column's
	## `table` and `column`, a check's `constraint`. A unique expression
	## index (`UNIQUE constraint failed: index 'k'`) fills none.
	sqlite_classify : Dialect.ServerFailure -> Dialect.ServerError
	sqlite_classify = |f| {
		info = Dialect.info_of(f)
		match f.code {
			"2067" | "1555" => {
				named = f.message.drop_prefix("UNIQUE constraint failed: ")
				Unique({ constraint: named, info: lite_filled(info, lite_place(named), "") })
			}
			"787" => ForeignKey({ constraint: "", info })
			# SQLITE_CONSTRAINT_TRIGGER: a RESTRICT foreign key action refuses with it (15 F-8.7).
			"1811" if f.message.starts_with("FOREIGN KEY") => ForeignKey({ constraint: "", info })
			"275" => {
				name = after_prefix(f.message, "CHECK constraint failed: ")
				Check({ constraint: name, info: lite_filled(info, { table: "", column: "" }, name) })
			}
			"1299" => {
				place = after_prefix(f.message, "NOT NULL constraint failed: ")
				NotNull({ column: after_dot(place), info: lite_filled(info, lite_place(place), "") })
			}
			"5" => Busy({ info: info })
			"517" => BusySnapshot({ info: info })
			_ => Other(info)
		}
	}

	## PostgreSQL's classification, from SQLSTATE. A key's or a
	## check's name is the field `constraint` (the ErrorResponse's `n`); for a
	## driver that leaves it out, a unique key's name is the last
	## double-quoted name of the message (`duplicate key value violates
	## unique constraint "users_email_unique"`), or `""`. `NotNull`'s column
	## is the field `column` (`c`).
	postgres_classify : Dialect.ServerFailure -> Dialect.ServerError
	postgres_classify = |f| {
		info = Dialect.info_of(f)
		named = if (info.constraint.is_empty()) last_quoted(f.message) else info.constraint
		match f.code {
			"23505" => Unique({ constraint: named, info })
			"23503" => ForeignKey({ constraint: info.constraint, info })
			"23514" => Check({ constraint: info.constraint, info })
			"23502" => NotNull({ column: info.column, info })
			"40001" => Serialization({ info: info })
			"40P01" => Deadlock({ info: info })
			"55P03" => LockNotAvailable({ info: info })
			_ => Other(info)
		}
	}
}

## The text after `prefix`, or "" when `text` does not start with it.
after_prefix : Str, Str -> Str
after_prefix = |text, prefix| if (text.starts_with(prefix)) text.drop_prefix(prefix) else ""

## The text after the last `.`, or all of it.
after_dot : Str -> Str
after_dot = |text| text.split_on(".").last() ?? text

## `info` with its empty `table`, `column` and `constraint` taken from what
## SQLite's message named: a field the driver gave stays.
lite_filled : Dialect.ServerInfo, { table : Str, column : Str }, Str -> Dialect.ServerInfo
lite_filled = |info, place, con| {
	..info,
	table: if (info.table.is_empty()) place.table else info.table,
	column: if (info.column.is_empty()) place.column else info.column,
	constraint: if (info.constraint.is_empty()) con else info.constraint,
}

## SQLite's `T.C, T.C2` (a unique key's or a NOT NULL column's place): the
## table `T` and the columns `C, C2`. Each part splits at its last `.`, as
## the class's `column` does. Anything else (`index 'k'`, of a unique
## expression index; an empty text) names nothing.
lite_place : Str -> { table : Str, column : Str }
lite_place = |text| {
	parts = text.split_on(", ").map(
		|part| {
			pieces = part.split_on(".")
			n = pieces.len()
			if n < 2 or part.contains(" ") {
				Err(NotAPlace)
			} else {
				Ok({ table: Str.join_with(pieces.take_first(n - 1), "."), column: pieces.last() ?? "" })
			}
		},
	)
	match parts {
		[Ok(first), ..] if parts.all(|p| p.is_ok()) => { table: first.table, column: Str.join_with(parts.keep_oks(|p| p).map(|p| p.column), ", ") }
		_ => { table: "", column: "" }
	}
}

## The last text between two double quotes, or "".
last_quoted : Str -> Str
last_quoted = |text| {
	parts = text.split_on("\"")
	n = parts.len()
	if n >= 3 and n % 2 == 1 {
		parts.get(n - 2) ?? ""
	} else {
		""
	}
}

expect last_quoted("duplicate key value violates unique constraint \"users_email_unique\"") == "users_email_unique"
expect last_quoted("doppelter Schlüsselwert verletzt Unique-Constraint »k« (constraint \"k\")") == "k"
expect last_quoted("no name") == ""

# The 16 bytes of a `U128`, the most significant first (27 R544).
expect u128_bytes(1) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
expect u128_bytes(18446744073709551616) == [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]
expect u128_bytes(340282366920938463463374607431768211455) == List.repeat(255, 16)
expect
	match u128_operands(Bytes, [Literal(Int(258)), Literal(Int(-1))]) {
		[Literal(Bytes(b)), Literal(Int(-1))] => b == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2]
		_ => Bool.False
	}
expect
	match u128_operands(Digits, [Literal(Int(258))]) {
		[Literal(Int(258))] => Bool.True
		_ => Bool.False
	}
expect last_quoted("an odd \" quote") == ""

# The classifiers fill each class's payload from the failure.
expect {
	f : Dialect.ServerFailure
	f = { code: "23503", message: "insert or update on table \"books\" violates foreign key constraint \"books_author_fkey\"", detail: "Key (author)=(5) is not present in table \"authors\".", constraint: "books_author_fkey", table: "books" }
	Dialect.postgres_classify(f) == ForeignKey({ constraint: "books_author_fkey", info: Dialect.info_of(f) })
}
expect {
	f : Dialect.ServerFailure
	f = { code: "23505", message: "duplicate key value violates unique constraint \"k\"" }
	Dialect.postgres_classify(f) == Unique({ constraint: "k", info: Dialect.info_of(f) })
}
expect Dialect.postgres_classify({ code: "23505", message: "doppelter Schlüsselwert verletzt Unique-Constraint »k«", constraint: "k" }) == Unique({ constraint: "k", info: Dialect.info_of({ code: "23505", message: "doppelter Schlüsselwert verletzt Unique-Constraint »k«", constraint: "k" }) })
expect Dialect.postgres_classify({ code: "23514", message: "m", constraint: "age_positive" }) == Check({ constraint: "age_positive", info: Dialect.info_of({ code: "23514", message: "m", constraint: "age_positive" }) })
expect Dialect.postgres_classify({ code: "23502", message: "m", column: "email" }) == NotNull({ column: "email", info: Dialect.info_of({ code: "23502", message: "m", column: "email" }) })
expect Dialect.postgres_classify({ code: "40P01", message: "deadlock detected", detail: "Process 1 waits" }) == Deadlock({ info: Dialect.info_of({ code: "40P01", message: "deadlock detected", detail: "Process 1 waits" }) })
expect Dialect.postgres_classify({ code: "42601", message: "syntax error", position: 8 }) == Other({ ..Dialect.info_of({ code: "42601", message: "syntax error" }), position: 8 })
expect Dialect.info_of({ code: "1", message: "m" }) == { code: "1", message: "m", detail: "", hint: "", position: 0, context: "", schema: "", table: "", column: "", data_type: "", constraint: "" }
# SQLite's messages fill `info` (03 R397, R398; the texts of SQLite 3.46.1).
expect Dialect.sqlite_classify({ code: "275", message: "CHECK constraint failed: a_age_check" }) == Check({ constraint: "a_age_check", info: { ..Dialect.info_of({ code: "275", message: "CHECK constraint failed: a_age_check" }), constraint: "a_age_check" } })
expect Dialect.sqlite_classify({ code: "1299", message: "NOT NULL constraint failed: a.n" }) == NotNull({ column: "n", info: { ..Dialect.info_of({ code: "1299", message: "NOT NULL constraint failed: a.n" }), table: "a", column: "n" } })
expect Dialect.sqlite_classify({ code: "787", message: "FOREIGN KEY constraint failed" }) == ForeignKey({ constraint: "", info: Dialect.info_of({ code: "787", message: "FOREIGN KEY constraint failed" }) })
expect Dialect.sqlite_classify({ code: "2067", message: "UNIQUE constraint failed: a.email" }) == Unique({ constraint: "a.email", info: { ..Dialect.info_of({ code: "2067", message: "UNIQUE constraint failed: a.email" }), table: "a", column: "email" } })
expect Dialect.sqlite_classify({ code: "1555", message: "UNIQUE constraint failed: a.id" }) == Unique({ constraint: "a.id", info: { ..Dialect.info_of({ code: "1555", message: "UNIQUE constraint failed: a.id" }), table: "a", column: "id" } })
expect Dialect.sqlite_classify({ code: "2067", message: "UNIQUE constraint failed: pairs.a, pairs.b" }) == Unique({ constraint: "pairs.a, pairs.b", info: { ..Dialect.info_of({ code: "2067", message: "UNIQUE constraint failed: pairs.a, pairs.b" }), table: "pairs", column: "a, b" } })
# A unique expression index names no table or column.
expect Dialect.sqlite_classify({ code: "2067", message: "UNIQUE constraint failed: index 'k'" }) == Unique({ constraint: "index 'k'", info: Dialect.info_of({ code: "2067", message: "UNIQUE constraint failed: index 'k'" }) })
# A field the driver gave stays.
expect Dialect.sqlite_classify({ code: "1299", message: "NOT NULL constraint failed: a.n", table: "main.a" }) == NotNull({ column: "n", info: { ..Dialect.info_of({ code: "1299", message: "NOT NULL constraint failed: a.n", table: "main.a" }), column: "n" } })
expect Dialect.sqlite_classify({ code: "275", message: "CHECK constraint failed: k", constraint: "given" }) == Check({ constraint: "k", info: Dialect.info_of({ code: "275", message: "CHECK constraint failed: k", constraint: "given" }) })
expect Dialect.sqlite_classify({ code: "5", message: "database is locked" }) == Busy({ info: Dialect.info_of({ code: "5", message: "database is locked" }) })

# ---------------------------------------------------------------------------
# The standard compiler. Private: dialects reach it through `Dialect.standard`.
#
# No `==` on an AST value here (such as `q.limit != Err(None)`): it derives the
# equality of the whole `Ast.Expr` and `Ast.Stmt`, hundreds of thousands of LLVM
# instructions in every optimised build that renders at run time (08). Match instead.

Out : Try(Dialect.Pieces, Dialect.RenderError)

t : Str -> Dialect.Pieces
t = |s| Dialect.Pieces.text(s)

cat : List(Dialect.Pieces) -> Dialect.Pieces
cat = |ps| Dialect.Pieces.concat(ps)

paren : List(Dialect.Pieces) -> Dialect.Pieces
paren = |ps| cat([t("(")].concat(ps).append(t(")")))

u128_proxy : Code.Proxy(U128)
u128_proxy = Code.proxy()

## The comparisons of `U128` (`a >= b` reaches the translator as `is_lte(b, a)`,
## so `is_gt` and `is_gte` are never seen) and the refusal of its arithmetic.
u128_functions : [Digits, Bytes] -> List(Dialect.Function)
u128_functions = |stored| [
	{ prim: Code.prim(U128.is_eq), name: "U128.is_eq", lower: u128_equal(stored) },
	{ prim: Code.prim(U128.is_lt), name: "U128.is_lt", lower: u128_ordered(stored, Lt) },
	{ prim: Code.prim(U128.is_lte), name: "U128.is_lte", lower: u128_ordered(stored, Le) },
	{ prim: Code.prim(U128.plus), name: "U128.plus", lower: u128_refused("+") },
	{ prim: Code.prim(U128.minus), name: "U128.minus", lower: u128_refused("-") },
	{ prim: Code.prim(U128.times), name: "U128.times", lower: u128_refused("*") },
	{ prim: Code.prim(U128.div_by), name: "U128.div_by", lower: u128_refused("/") },
	{ prim: Code.prim(U128.div_trunc_by), name: "U128.div_trunc_by", lower: u128_refused("//") },
	{ prim: Code.prim(U128.rem_by), name: "U128.rem_by", lower: u128_refused("%") },
]

u128_refused : Str -> (Dialect.Lowering -> Try(Ast.Expr, Str))
u128_refused = |op| |_| Err("`${op}` on a U128 has no SQL form: a result can pass 2^128 - 1, which SQL accepts or refuses only on write; compare the values in the query and calculate after the read")

## `==` of two `U128`, by which sides may be absent (as `==` of the builtins, 03 U7).
u128_equal : [Digits, Bytes] -> (Dialect.Lowering -> Try(Ast.Expr, Str))
u128_equal = |stored| |l| match (u128_operands(stored, l.args), l.nullable) {
	([a, b], [Bool.True, Bool.True]) => Ok(Compare({ op: Same, left: a, right: b }))
	([a, b], [Bool.False, Bool.False]) => Ok(Compare({ op: Eq, left: a, right: b }))
	([a, b], _) => Ok(Compare({ op: MaybeEq, left: a, right: b }))
	_ => Err("`==` takes two values")
}

## `<` or `<=` of two `U128`; an operand that may be absent is refused.
u128_ordered : [Digits, Bytes], [Lt, Le] -> (Dialect.Lowering -> Try(Ast.Expr, Str))
u128_ordered = |stored, op| |l| match (u128_operands(stored, l.args), l.nullable) {
	([left, right], [Bool.False, Bool.False]) =>
		Ok(
			match op {
				Lt => Compare({ op: Lt, left, right })
				Le => Compare({ op: Le, left, right })
			},
		)
	([_, _], _) => Err("this operand may be absent here; unwrap it with `??` or a `match` first")
	_ => Err("a comparison takes two values")
}

## A number literal of a `U128` as its 16 bytes, for a type that stores bytes.
u128_operands : [Digits, Bytes], List(Ast.Expr) -> List(Ast.Expr)
u128_operands = |stored, args| match stored {
	Digits => args
	Bytes =>
		args.map(
			|e| match e {
				Literal(Int(n)) if n >= 0 => Literal(Bytes(u128_bytes(n.to_u128_wrap())))
				_ => e
			},
		)
}

## The 16 bytes of `n`, the most significant first.
u128_bytes : U128 -> List(U8)
u128_bytes = |n| {
	var $out = []
	var $k = 16
	while $k > 0 {
		$k = $k - 1
		$out = $out.append(n.shr_zf_wrap(($k * 8).to_u8_wrap()).to_u8_wrap())
	}
	$out
}

## The placeholder of a slot, with its type on a dialect that types placeholders.
placeholder : Dialect.Renderer, [Input(U64), Extra(Str)], Ast.SqlType -> Out
placeholder = |r, from, ty| {
	mark = Pieces.([Placeholder({ from, ty })])
	if r.spec.typed_placeholder {
		Ok(cat([mark, t("::"), r.sql_type(ty)?]))
	} else {
		Ok(mark)
	}
}

exprs : Dialect.Renderer, List(Ast.Expr), Str -> Out
exprs = |r, xs, separator| Ok(Dialect.Pieces.join(xs.map_try(|x| r.expr(x))?, separator))

idents : Dialect.Renderer, List(Str) -> Out
idents = |r, names| Ok(Dialect.Pieces.join(names.map_try(|n| r.ident(n))?, ", "))

## A function name: letters, digits, `_` and `.`, so that no operator (such as
## PostgreSQL's `?`, which clashes with placeholders) is ever generated.
func_name : Str -> Try(Str, Dialect.RenderError)
func_name = |name| {
	ok = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '.'
	bytes = name.to_utf8()
	if bytes.is_empty() or !bytes.all(ok) {
		Err(Invalid("`${name}` is not a function name; operators are nodes, and `?` is written `jsonb_exists`"))
	} else {
		Ok(name)
	}
}

## `And` and `Or` stay flat: a nested list of the same kind joins its parent.
flatten : List(Ast.Expr), Bool -> List(Ast.Expr)
flatten = |xs, is_and| xs.join_map(
	|x| match x {
		And(ys) if is_and => flatten(ys, is_and)
		Or(ys) if !is_and => flatten(ys, is_and)
		other => [other]
	},
)

logic : Dialect.Renderer, List(Ast.Expr), Bool -> Out
logic = |r, xs, is_and| match flatten(xs, is_and) {
	[] => r.literal(Bool(is_and))
	[one] => r.expr(one)
	many => Ok(paren([exprs(r, many, if (is_and) " AND " else " OR ")?]))
}

## The output name of a statement's first column, for `NOT EXISTS`.
first_output : Ast.Stmt -> Try(Str, Dialect.RenderError)
first_output = |s| match s {
	Select(q) => match q.outputs.first() {
		Ok(o) => Ok(o.alias)
		Err(_) => Err(Invalid("a subquery has no output column"))
	}
	Compound(c) => first_output(c.left)
	_ => Err(Invalid("`IN` needs a query"))
}

## `NOT IN` over a set that may hold NULL is empty, so `NOT (v IN (q))` renders
## as `NOT EXISTS`, comparing with the null-safe form.
not_in : Dialect.Renderer, { value : Ast.Expr, body : Ast.Stmt } -> Out
not_in = |r, i| {
	name = first_output(i.body)?
	Ok(
		paren([
			t("NOT EXISTS (SELECT 1 FROM ("),
			r.stmt(i.body)?,
			t(") AS "),
			r.ident("nin")?,
			t(" WHERE ("),
			r.ident("nin")?,
			t("."),
			r.ident(name)?,
			t(" ${r.spec.null_safe_eq.same} "),
			r.expr(i.value)?,
			t("))"),
		]),
	)
}

aggregate : Dialect.Renderer, { name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) } -> Out
aggregate = |r, a| {
	name = func_name(a.name)?
	args = if (a.args.is_empty()) t("*") else exprs(r, a.args, ", ")?
	filter = match a.filter {
		Ok(f) => cat([t(" FILTER (WHERE "), r.expr(f)?, t(")")])
		Err(_) => t("")
	}
	# The casts of 05 §5.5 (`COALESCE(CAST(SUM(x) AS T), 0)`, `CAST(AVG(x) AS
	# DOUBLE PRECISION)`) are the translator's: it knows the Roc result type, and
	# a float sum must not become BIGINT (09 F-2.3). An aggregate renders as is.
	Ok(cat([t("${name}("), t(if (a.distinct) "DISTINCT " else ""), args, t(")"), filter]))
}

orderings : Dialect.Renderer, List(Ast.Ordering) -> Out
orderings = |r, os| {
	parts = os.map_try(
		|o| {
			key = match o.key {
				# A bound parameter or a literal sorts by a constant (or, for an
				# integer, by a column position).
				Slot(_) | Extra(_) | Literal(_) => return Err(Invalid("ORDER BY a parameter or a literal sorts by a constant"))
				k => r.expr(k)?
			}
			dir = match o.direction {
				Asc => " ASC"
				Desc => " DESC"
			}
			nulls = match o.nulls {
				Default => ""
				First => " NULLS FIRST"
				Last => " NULLS LAST"
			}
			Ok(cat([key, t(dir), t(nulls)]))
		},
	)?
	Ok(Dialect.Pieces.join(parts, ", "))
}

bound : Dialect.Renderer, Ast.Bound -> Out
bound = |r, b| match b {
	UnboundedPreceding => Ok(t("UNBOUNDED PRECEDING"))
	UnboundedFollowing => Ok(t("UNBOUNDED FOLLOWING"))
	Current => Ok(t("CURRENT ROW"))
	Preceding(e) => Ok(cat([r.expr(e)?, t(" PRECEDING")]))
	Following(e) => Ok(cat([r.expr(e)?, t(" FOLLOWING")]))
}

window_body : Dialect.Renderer, Ast.WindowSpec -> Out
window_body = |r, w| {
	base = match w.base {
		Ok(name) => [r.ident(name)?]
		Err(_) => []
	}
	part = if (w.partition.is_empty()) [] else [cat([t("PARTITION BY "), exprs(r, w.partition, ", ")?])]
	ord = if (w.order_by.is_empty()) [] else [cat([t("ORDER BY "), orderings(r, w.order_by)?])]
	frame = match w.frame {
		Err(_) => []
		Ok(f) => {
			units = match f.units {
				Rows => "ROWS"
				Range => "RANGE"
				Groups => "GROUPS"
			}
			exclude = match f.exclude {
				NoOthers => ""
				CurrentRow => " EXCLUDE CURRENT ROW"
				Group => " EXCLUDE GROUP"
				Ties => " EXCLUDE TIES"
			}
			[cat([t("${units} BETWEEN "), bound(r, f.start)?, t(" AND "), bound(r, f.end)?, t(exclude)])]
		}
	}
	Ok(Dialect.Pieces.join(base.concat(part).concat(ord).concat(frame), " "))
}

ext_node : Dialect.Renderer, Ast.ExtNode -> Out
ext_node = |r, n| {
	found = r.nodes.find_first(|x| x.plugin == n.plugin and x.node.name == n.name)
	match found {
		Ok(x) if x.node.dialects.contains(r.dialect()) => {
			args = n.args.map_try(|a| r.expr(a))?
			(x.node.render)(r, n, args)
		}
		_ => Err(NoForm({ what: "the node ${n.plugin}.${n.name}", dialect: r.dialect() }))
	}
}

std_expr : Dialect.Renderer, Ast.Expr -> Out
std_expr = |r, e| match e {
	Column(c) =>
		if c.source.is_empty() {
			r.ident(c.name)
		} else {
			Ok(cat([r.ident(c.source)?, t("."), r.ident(c.name)?]))
		}
	RowRef(x) => Ok(cat([r.ident(x.alias)?, t("."), r.ident(x.table)?]))
	Slot(s) => placeholder(r, Input(s.at), s.ty)
	Extra(x) => placeholder(r, Extra(x.name), x.ty)
	Literal(l) => r.literal(l)
	Keyword(k) =>
		Ok(
			t(
				match k {
					CurrentTimestamp => "CURRENT_TIMESTAMP"
					CurrentDate => "CURRENT_DATE"
					CurrentTime => "CURRENT_TIME"
					NewUuid => "gen_random_uuid()"
				},
			),
		)
	Not(InQuery(i)) => not_in(r, i)
	Not(x) => Ok(paren([t("NOT "), r.expr(x)?]))
	And(xs) => logic(r, xs, Bool.True)
	Or(xs) => logic(r, xs, Bool.False)
	Compare(c) => {
		sym = match c.op {
			Eq => "="
			Ne => "<>"
			Lt => "<"
			Le => "<="
			Gt => ">"
			Ge => ">="
			Same => r.spec.null_safe_eq.same
			NotSame => r.spec.null_safe_eq.not_same
			# Null lowering removes MaybeEq; unlowered, the null-safe form is the safe one.
			MaybeEq => r.spec.null_safe_eq.same
		}
		Ok(paren([r.expr(c.left)?, t(" ${sym} "), r.expr(c.right)?]))
	}
	Arith(c) => {
		sym = match c.op {
			Add => "+"
			Sub => "-"
			Mul => "*"
			Div => "/"
			Rem => "%"
		}
		Ok(paren([r.expr(c.left)?, t(" ${sym} "), r.expr(c.right)?]))
	}
	IsNull(x) => Ok(paren([r.expr(x)?, t(" IS NULL")]))
	Coalesce(xs) => Ok(cat([t("COALESCE("), exprs(r, xs, ", ")?, t(")")]))
	Case(c) => {
		arms = c.arms.map_try(|a| Ok(cat([t(" WHEN "), r.expr(a.test)?, t(" THEN "), r.expr(a.value)?])))?
		tail = match c.otherwise {
			Ok(x) => cat([t(" ELSE "), r.expr(x)?])
			Err(_) => t("")
		}
		if arms.is_empty() {
			match c.otherwise {
				Ok(x) => r.expr(x)
				Err(_) => r.literal(Null)
			}
		} else {
			Ok(cat([t("CASE"), cat(arms), tail, t(" END")]))
		}
	}
	Call({ name: "json_list", args: [Scalar(Select(q))], distinct: _ }) => Dialect.json_list(r, q, Standard)
	Call(c) =>
		if c.name == "||" {
			Ok(paren([exprs(r, c.args, " || ")?]))
		} else {
			Ok(cat([t("${func_name(c.name)?}("), t(if (c.distinct) "DISTINCT " else ""), exprs(r, c.args, ", ")?, t(")")]))
		}
	Aggregate(a) => aggregate(r, a)
	Window(w) => {
		over = match w.over {
			{ base: Ok(name), partition: [], order_by: [], frame: Err(_) } => r.ident(name)?
			spec => paren([window_body(r, spec)?])
		}
		Ok(cat([r.expr(w.call)?, t(" OVER "), over]))
	}
	Cast(c) => Ok(cat([t("CAST("), r.expr(c.value)?, t(" AS "), r.sql_type(c.to)?, t(")")]))
	InList(i) =>
		if i.items.is_empty() {
			# Never `IN ()`: membership in nothing is false.
			r.literal(Bool(Bool.False))
		} else {
			Ok(paren([r.expr(i.value)?, t(" IN ("), exprs(r, i.items, ", ")?, t(")")]))
		}
	InSlot(_) => Err(NoForm({ what: "a list parameter", dialect: r.dialect() }))
	InQuery(i) => Ok(paren([r.expr(i.value)?, t(" IN ("), r.stmt(i.body)?, t(")")]))
	Exists(s) => Ok(cat([t("EXISTS ("), r.stmt(s)?, t(")")]))
	Scalar(s) => Ok(paren([r.stmt(s)?]))
	Ext(n) => ext_node(r, n)
}

std_source : Dialect.Renderer, Ast.Source -> Out
std_source = |r, s| match s {
	Table(x) => Ok(cat([r.qualified(x.schema, x.name)?, t(" AS "), r.ident(x.alias)?]))
	Derived(x) => Ok(cat([t(if (x.lateral) "LATERAL (" else "("), r.stmt(x.body)?, t(") AS "), r.ident(x.alias)?]))
	Join(j) => {
		kind = match j.kind {
			Inner => "JOIN"
			Left => "LEFT JOIN"
			Right => "RIGHT JOIN"
			Full => "FULL JOIN"
			Cross => "CROSS JOIN"
		}
		natural = match j.on {
			Natural => "NATURAL "
			_ => ""
		}
		on = match j.on {
			On(e) => cat([t(" ON "), r.expr(e)?])
			Using(cs) => cat([t(" USING ("), idents(r, cs)?, t(")")])
			Natural | NoCondition => t("")
		}
		Ok(cat([r.source(j.left)?, t(" ${natural}${kind} "), r.source(j.right)?, on]))
	}
	Ext(x) => Ok(cat([ext_node(r, x.node)?, t(" AS "), r.ident(x.alias)?]))
}

ctes_text : Dialect.Renderer, List(Ast.Cte) -> Out
ctes_text = |r, ctes|
	if ctes.is_empty() {
		Ok(t(""))
	} else {
		parts = ctes.map_try(
			|c| {
				cols = if (c.columns.is_empty()) t("") else paren([idents(r, c.columns)?])
				hint = match c.materialized {
					Default => ""
					Materialized => "MATERIALIZED "
					NotMaterialized => "NOT MATERIALIZED "
				}
				if hint != "" and !r.supports("cte_hints") {
					Err(NeedsCapability({ what: "a CTE materialization hint", capability: "cte_hints", dialect: r.dialect() }))
				} else {
					Ok(cat([r.ident(c.name)?, cols, t(" AS ${hint}("), r.stmt(c.body)?, t(")")]))
				}
			},
		)?
		recursive = if (ctes.any(|c| c.recursive)) "RECURSIVE " else ""
		Ok(cat([t("WITH ${recursive}"), Dialect.Pieces.join(parts, ", "), t(" ")]))
	}

limit_text : Dialect.Renderer, Try(Ast.Expr, [None]), Try(Ast.Expr, [None]) -> Out
limit_text = |r, limit, offset| {
	l = match limit {
		Ok(e) => cat([t(" LIMIT "), r.expr(e)?])
		Err(_) => t("")
	}
	o = match offset {
		Ok(e) => cat([t(" OFFSET "), r.expr(e)?])
		Err(_) => t("")
	}
	Ok(cat([l, o]))
}

## An output value. An integer literal is typed, because a recursive CTE fixes
## its column type from the seed.
output : Dialect.Renderer, Ast.Expr -> Out
output = |r, e| match e {
	Literal(Int(_)) => r.expr(Cast({ value: e, to: BigInt }))
	other => r.expr(other)
}

outputs : Dialect.Renderer, List({ alias : Str, value : Ast.Expr }) -> Out
outputs = |r, os|
	if os.is_empty() {
		Err(Invalid("a SELECT has no output column"))
	} else {
		parts = os.map_try(|o| Ok(cat([output(r, o.value)?, t(" AS "), r.ident(o.alias)?])))?
		Ok(Dialect.Pieces.join(parts, ", "))
	}

select_text : Dialect.Renderer, Ast.Select -> Out
select_text = |r, q| {
	distinct = match q.distinct {
		All => t("")
		Distinct => t("DISTINCT ")
		DistinctOn(xs) =>
			if r.supports("distinct_on") {
				cat([t("DISTINCT ON ("), exprs(r, xs, ", ")?, t(") ")])
			} else {
				return Err(NeedsCapability({ what: "DISTINCT ON", capability: "distinct_on", dialect: r.dialect() }))
			}
	}
	from = match q.source {
		Ok(s) => cat([t(" FROM "), r.source(s)?])
		Err(_) => t("")
	}
	filter = match q.filter {
		Ok(e) => cat([t(" WHERE "), r.expr(e)?])
		Err(_) => t("")
	}
	group = if (q.group_by.is_empty()) t("") else cat([t(" GROUP BY "), exprs(r, q.group_by, ", ")?])
	having = match q.having {
		Ok(e) => cat([t(" HAVING "), r.expr(e)?])
		Err(_) => t("")
	}
	windows =
		if q.windows.is_empty() {
			t("")
		} else {
			parts = q.windows.map_try(|w| Ok(cat([r.ident(w.name)?, t(" AS ("), window_body(r, w.spec)?, t(")")])))?
			cat([t(" WINDOW "), Dialect.Pieces.join(parts, ", ")])
		}
	order = if (q.order_by.is_empty()) t("") else cat([t(" ORDER BY "), orderings(r, q.order_by)?])
	locks =
		if q.locks.is_empty() {
			t("")
		} else if !r.supports("row_locks") {
			return Err(NeedsCapability({ what: "a row lock", capability: "row_locks", dialect: r.dialect() }))
		} else {
			parts = q.locks.map_try(
				|l| {
					strength = match l.strength {
						Update => " FOR UPDATE"
						NoKeyUpdate => " FOR NO KEY UPDATE"
						Share => " FOR SHARE"
						KeyShare => " FOR KEY SHARE"
					}
					of = if (l.of.is_empty()) t("") else cat([t(" OF "), idents(r, l.of)?])
					wait = match l.wait {
						Wait => ""
						NoWait => " NOWAIT"
						SkipLocked => " SKIP LOCKED"
					}
					Ok(cat([t(strength), of, t(wait)]))
				},
			)?
			cat(parts)
		}
	Ok(cat([ctes_text(r, q.ctes)?, t("SELECT "), distinct, outputs(r, q.outputs)?, from, filter, group, having, windows, order, limit_text(r, q.limit, q.offset)?, locks]))
}

## A set operation's arm. A nested set operation, and an arm with its own
## `ORDER BY`, `LIMIT`, `OFFSET` or `WITH`, is wrapped in a derived table: the
## engines group `A UNION B INTERSECT C` differently, and SQLite rejects a
## parenthesised arm.
arm : Dialect.Renderer, Ast.Stmt -> Out
arm = |r, s| {
	wrap = match s {
		Compound(_) => Bool.True
		Select(q) => !q.order_by.is_empty() or q.limit.is_ok() or q.offset.is_ok() or !q.ctes.is_empty()
		_ => Bool.False
	}
	if wrap {
		Ok(cat([t("SELECT * FROM ("), r.stmt(s)?, t(") AS "), r.ident("arm")?]))
	} else {
		r.stmt(s)
	}
}

compound_text : Dialect.Renderer, Ast.Compound -> Out
compound_text = |r, c| {
	op = match c.op {
		Union => "UNION"
		UnionAll => "UNION ALL"
		Intersect => "INTERSECT"
		IntersectAll => "INTERSECT ALL"
		Except => "EXCEPT"
		ExceptAll => "EXCEPT ALL"
	}
	# `ORDER BY` on a set operation names output columns only.
	names_only = c.order_by.all(
		|o| match o.key {
			Column(col) => col.source.is_empty()
			_ => Bool.False
		},
	)
	if !names_only {
		Err(Invalid("ORDER BY on a set operation names output columns only"))
	} else {
		order = if (c.order_by.is_empty()) t("") else cat([t(" ORDER BY "), orderings(r, c.order_by)?])
		Ok(cat([arm(r, c.left)?, t(" ${op} "), arm(r, c.right)?, order, limit_text(r, c.limit, c.offset)?]))
	}
}

## A column of the written table, in `RETURNING`: unqualified, because SQLite
## rejects the alias there.
unqualified : Ast.Expr, List(Str) -> Ast.Expr
unqualified = |e, names| match e {
	Column(c) if names.contains(c.source) => Column({ ..c, source: "" })
	other => Ast.map_children(other, |x| unqualified(x, names), |s| s)
}

returning_text : Dialect.Renderer, List({ alias : Str, value : Ast.Expr }), List(Str) -> Out
returning_text = |r, rs, names|
	if rs.is_empty() {
		Ok(t(""))
	} else if !r.supports("returning") {
		Err(NeedsCapability({ what: "RETURNING", capability: "returning", dialect: r.dialect() }))
	} else {
		parts = rs.map_try(|o| Ok(cat([r.expr(unqualified(o.value, names))?, t(" AS "), r.ident(o.alias)?])))?
		Ok(cat([t(" RETURNING "), Dialect.Pieces.join(parts, ", ")]))
	}

sets_text : Dialect.Renderer, List({ column : Str, value : Ast.Expr }) -> Out
sets_text = |r, sets| {
	parts = sets.map_try(|a| Ok(cat([r.ident(a.column)?, t(" = "), r.expr(a.value)?])))?
	Ok(Dialect.Pieces.join(parts, ", "))
}

filter_text : Dialect.Renderer, Try(Ast.Expr, [None]) -> Out
filter_text = |r, filter| match filter {
	Ok(e) => Ok(cat([t(" WHERE "), r.expr(e)?]))
	Err(_) => Ok(t(""))
}

insert_text : Dialect.Renderer, Ast.Insert -> Out
insert_text = |r, x| {
	cols = if (x.columns.is_empty()) t("") else cat([t(" "), paren([idents(r, x.columns)?])])
	body_text = match x.rows {
		DefaultValues => t(" DEFAULT VALUES")
		Values(rows) => {
			parts = rows.map_try(
				|row| {
					cells = row.map_try(
						|cell| match cell {
							Value(e) => r.expr(e)
							Default if r.spec.adapter.default_in_values => Ok(t("DEFAULT"))
							Default => Err(Invalid("an absent field reached the renderer of a dialect without DEFAULT in VALUES"))
						},
					)?
					Ok(paren([Dialect.Pieces.join(cells, ", ")]))
				},
			)?
			cat([t(" VALUES "), Dialect.Pieces.join(parts, ", ")])
		}
		Query(body) => {
			# With ON CONFLICT, SQLite reads `ON` after a FROM as a join
			# condition unless the query has a WHERE (05 §5.5).
			fixed = match (x.conflict, body) {
				(Ok(_), Select(q)) if q.filter.is_err() => Select({ ..q, filter: Ok(Literal(Bool(Bool.True))) })
				(Ok(_), Compound(_)) => Select({ ..Ast.select, outputs: [], source: Ok(Derived({ body, alias: "src", lateral: Bool.False })), filter: Ok(Literal(Bool(Bool.True))) })
				_ => body
			}
			match fixed {
				Select({ outputs: [], source: Ok(src), filter, .. }) => cat([t(" SELECT * FROM "), r.source(src)?, filter_text(r, filter)?])
				_ => cat([t(" "), r.stmt(fixed)?])
			}
		}
	}
	conflict = match x.conflict {
		Err(_) => t("")
		Ok(c) => {
			target = if (c.target.is_empty()) t("") else cat([t(" "), paren([idents(r, c.target)?])])
			action = match c.action {
				Nothing => t(" DO NOTHING")
				Set(sets) =>
					if c.target.is_empty() {
						return Err(Invalid("ON CONFLICT DO UPDATE needs a conflict target"))
					} else {
						cat([t(" DO UPDATE SET "), sets_text(r, sets)?, filter_text(r, c.filter)?])
					}
			}
			cat([t(" ON CONFLICT"), target, action])
		}
	}
	Ok(cat([ctes_text(r, x.ctes)?, t("INSERT INTO "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?, cols, body_text, conflict, returning_text(r, x.returning, [x.alias, x.table])?]))
}

std_stmt : Dialect.Renderer, Ast.Stmt -> Out
std_stmt = |r, s| match s {
	Select(q) => select_text(r, q)
	Compound(c) => compound_text(r, c)
	Insert(x) => insert_text(r, x)
	Update(x) => {
		from = match x.from {
			Ok(src) => cat([t(" FROM "), r.source(src)?])
			Err(_) => t("")
		}
		# With `FROM`, an unqualified `RETURNING` column can be ambiguous on
		# PostgreSQL, and SQLite rejects the target's alias there: the target is
		# then written unaliased and `RETURNING` qualifies by its name, which both
		# accept (02 Feature 6; 12 F-5.7). The builder names the target by its
		# table for this (`update_from`).
		target = if (x.alias == x.table) r.qualified(x.schema, x.table)? else cat([r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?])
		plain = match x.from {
			Ok(_) => []
			Err(_) => [x.alias, x.table]
		}
		Ok(cat([ctes_text(r, x.ctes)?, t("UPDATE "), target, t(" SET "), sets_text(r, x.set)?, from, filter_text(r, x.filter)?, returning_text(r, x.returning, plain)?]))
	}
	Delete(x) => {
		# A joined delete is `WHERE EXISTS` on every dialect: `DELETE .. USING` is
		# PostgreSQL only (05 §5.5).
		filter = match x.using {
			Ok(src) => cat([t(" WHERE EXISTS (SELECT 1 FROM "), r.source(src)?, filter_text(r, x.filter)?, t(")")])
			Err(_) => filter_text(r, x.filter)?
		}
		Ok(cat([ctes_text(r, x.ctes)?, t("DELETE FROM "), r.qualified(x.schema, x.table)?, t(" AS "), r.ident(x.alias)?, filter, returning_text(r, x.returning, [x.alias, x.table])?]))
	}
	Ddl(d) => r.ddl(d)
	Ext(n) => ext_node(r, n)
}

std_sql_type : Dialect.Renderer, Ast.SqlType -> Out
std_sql_type = |r, ty| match ty {
	Boolean => Ok(t("BOOLEAN"))
	SmallInt => Ok(t("SMALLINT"))
	Integer => Ok(t("INTEGER"))
	BigInt => Ok(t("BIGINT"))
	Real => Ok(t("REAL"))
	Double => Ok(t("DOUBLE PRECISION"))
	# Precision 0 is `Sql.Numeric` without `Def.numeric`: any precision (03 R298).
	Numeric(n) if n.precision == 0 => Ok(t("NUMERIC"))
	Numeric(n) => Ok(t("NUMERIC(${n.precision.to_str()}, ${n.scale.to_str()})"))
	Text => Ok(t("TEXT"))
	Varchar(n) => Ok(t("VARCHAR(${n.to_str()})"))
	Bytes => Ok(t("BYTEA"))
	Date => Ok(t("DATE"))
	Time => Ok(t("TIME"))
	Timestamp => Ok(t("TIMESTAMP"))
	TimestampTz => Ok(t("TIMESTAMPTZ"))
	Uuid => Ok(t("UUID"))
	Json => Ok(t("JSON"))
	Jsonb => Ok(t("JSONB"))
	ArrayOf(item) => Ok(cat([r.sql_type(item)?, t("[]")]))
	Named(name) => Ok(t(name))
}

action_text : Ast.RefAction -> Str
action_text = |a| match a {
	NoAction => "NO ACTION"
	Restrict => "RESTRICT"
	Cascade => "CASCADE"
	SetNull => "SET NULL"
	SetDefault => "SET DEFAULT"
}

column_def : Dialect.Renderer, Ast.ColumnDef -> Out
column_def = |r, c| {
	generated = match c.generated {
		No => t("")
		Identity | IdentityNeverReused => t(" GENERATED BY DEFAULT AS IDENTITY")
		Stored(e) => cat([t(" GENERATED ALWAYS AS ("), r.expr(e)?, t(") STORED")])
	}
	not_null = if (c.nullable) t("") else t(" NOT NULL")
	default = match c.default {
		Ok(e) => cat([t(" DEFAULT ("), r.expr(e)?, t(")")])
		Err(_) => t("")
	}
	checks = c.checks.map_try(|k| column_check(r, c, k))?
	Ok(cat([r.ident(c.name)?, t(" "), r.sql_type(c.ty)?, generated, not_null, default].concat(checks)))
}

## Each dialect's new UUID (`Ast.Keyword(NewUuid)`), squashed as
## `Dialect.is_new_uuid` squashes it: PostgreSQL and DuckDB; MySQL (`uuid()`
## also as its catalog gives it back); SQL Server as it writes it and as its
## catalog gives it back; SQLite.
new_uuid_forms : List(Str)
new_uuid_forms = [
	"gen_random_uuid()",
	"uuid()",
	"lower(convert(char(36),newid()))",
	"lower(convert([char](36),newid()))",
	"lower(hex(randomblob(4)))||'-'||lower(hex(randomblob(2)))||'-4'||substr(lower(hex(randomblob(2))),2)||'-'||substr('89ab',1+(random()&3),1)||substr(lower(hex(randomblob(2))),2)||'-'||lower(hex(randomblob(6)))",
]

expect Dialect.is_new_uuid("gen_random_uuid()") and Dialect.is_new_uuid("(UUID())") and Dialect.is_new_uuid("((lower(CONVERT([char](36),newid()))))")
expect Dialect.is_new_uuid("(LOWER(CONVERT(CHAR(36), NEWID())))")
expect Dialect.is_new_uuid("((lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) || '-' || lower(hex(randomblob(6)))))")
expect !Dialect.is_new_uuid("lower(hex(randomblob(16)))") and !Dialect.is_new_uuid("'gen_random_uuid()'") and !Dialect.is_new_uuid("")

## A column `CHECK` for what the Roc type allows beyond the SQL type.
## A range that the column type has exactly is left out: `I16` in a `SMALLINT`
## needs none. A dialect that stores narrower types wider (SQLite) rewrites the
## type before this runs, so its ranges are written.
column_check : Dialect.Renderer, Ast.ColumnDef, Ast.ColumnCheck -> Out
column_check = |r, c, k| match k {
	Range(range) =>
		if natural_range(c.ty, range) {
			Ok(t(""))
		} else if range.min == 0 and range.max == 1 {
			Ok(cat([t(" CHECK ("), r.ident(c.name)?, t(" IN (0, 1))")]))
		} else {
			Ok(cat([t(" CHECK ("), r.ident(c.name)?, t(" BETWEEN ${range.min.to_str()} AND ${range.max.to_str()})")]))
		}
	OneOf(names) => {
		items = names.map_try(|n| r.literal(Text(n)))?
		Ok(cat([t(" CHECK ("), r.ident(c.name)?, t(" IN ("), Dialect.Pieces.join(items, ", "), t("))")]))
	}
	MaxLength(n) =>
		if r.dialect() == "sqlite" or r.dialect() == "duckdb" {
			Ok(cat([t(" CHECK (length("), r.ident(c.name)?, t(") <= ${n.to_str()})")]))
		} else {
			Ok(t(""))
		}
	Exact(range) => Ok(cat([t(" CHECK ("), r.ident(c.name)?, t(" BETWEEN ${range.min} AND ${range.max})")]))
	Width(n) => Ok(cat([t(" CHECK (length("), r.ident(c.name)?, t(") = ${n.to_str()})")]))
}

## Whether a column type holds exactly this range, so the range needs no `CHECK`.
natural_range : Ast.SqlType, { min : I128, max : I128 } -> Bool
natural_range = |ty, range| match ty {
	Boolean => range.min == 0 and range.max == 1
	SmallInt => range.min == -32768 and range.max == 32767
	Integer => range.min == -2147483648 and range.max == 2147483647
	BigInt => range.min == -9223372036854775808 and range.max == 9223372036854775807
	_ => Bool.False
}

constraint : Dialect.Renderer, Ast.TableConstraint -> Out
constraint = |r, c| match c {
	PrimaryKey(cols) => Ok(cat([t("PRIMARY KEY ("), idents(r, cols)?, t(")")]))
	Unique(u) => Ok(cat([t("CONSTRAINT "), r.ident(u.name)?, t(" UNIQUE ("), idents(r, u.columns)?, t(")")]))
	Check(k) => Ok(cat([t("CONSTRAINT "), r.ident(k.name)?, t(" CHECK ("), r.expr(k.test)?, t(")")]))
	ForeignKey(f) => Ok(cat([t("CONSTRAINT "), r.ident(f.name)?, t(" FOREIGN KEY ("), idents(r, f.columns)?, t(") REFERENCES "), r.qualified(f.schema, f.table)?, t(" ("), idents(r, f.ref_columns)?, t(") ON DELETE ${action_text(f.on_delete)} ON UPDATE ${action_text(f.on_update)}${deferral_text(f.deferrable)}")]))
}

## The end of a foreign key's text: "", ` DEFERRABLE` or
## ` DEFERRABLE INITIALLY DEFERRED`.
deferral_text : Ast.Deferral -> Str
deferral_text = |x| match x {
	NotDeferrable => ""
	Deferrable => " DEFERRABLE"
	InitiallyDeferred => " DEFERRABLE INITIALLY DEFERRED"
}

std_ddl : Dialect.Renderer, Ast.Ddl -> Out
std_ddl = |r, d| match d {
	CreateTable(x) => {
		cols = x.columns.map_try(|c| column_def(r, c))?
		cons = x.constraints.map_try(|c| constraint(r, c))?
		Ok(cat([t(if (x.if_absent) "CREATE TABLE IF NOT EXISTS " else "CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" ("), Dialect.Pieces.join(cols.concat(cons), ", "), t(")")]))
	}
	DropTable(x) => Ok(cat([t(if (x.if_present) "DROP TABLE IF EXISTS " else "DROP TABLE "), r.qualified(x.schema, x.name)?]))
	AddColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD COLUMN "), column_def(r, x.column)?]))
	DropColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP COLUMN "), r.ident(x.column)?]))
	RenameColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" RENAME COLUMN "), r.ident(x.from)?, t(" TO "), r.ident(x.to)?]))
	CreateIndex(x) => Ok(cat([t(if (x.unique) "CREATE UNIQUE INDEX " else "CREATE INDEX "), r.ident(x.name)?, t(" ON "), r.qualified(x.schema, x.table)?, t(" ("), exprs(r, x.keys, ", ")?, t(")"), filter_text(r, x.filter)?]))
	DropIndex(x) => Ok(cat([t("DROP INDEX "), r.qualified(x.schema, x.name)?]))
	CreateSnapTable(x) => Ok(cat([t("CREATE TABLE "), r.qualified(x.schema, x.name)?, t(" (${Str.join_with(x.columns.map(|c| c.text).concat(x.constraints.map(|k| k.text)), ", ")})${if (x.strict) " STRICT" else ""}")]))
	CreateSnapIndex(x) => Ok(t(x.text))
	Setup(x) => Ok(t(x.text))
	AddSnapColumn(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD COLUMN ${x.column.text}")]))
	AlterColumn(x) => {
		change = match x.change {
			DropDefault => t(" DROP DEFAULT")
			SetDefault => t(" SET ${x.to.default}")
			DropIdentity => t(" DROP IDENTITY")
			AddIdentity => t(" ADD GENERATED BY DEFAULT AS IDENTITY")
			Type(ty) if ty.convert => cat([t(" TYPE ${x.to.ty} USING "), r.ident(x.to.name)?, t("::${x.to.ty}")])
			Type(_) => t(" TYPE ${x.to.ty}")
			DropNotNull => t(" DROP NOT NULL")
			SetNotNull => t(" SET NOT NULL")
			Whole(_) => return Err(NoForm({ what: "a change of a whole column (one statement for several changes)", dialect: r.dialect() }))
		}
		Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ALTER COLUMN "), r.ident(x.to.name)?, change]))
	}
	AddConstraint(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" ADD ${x.constraint.text}")]))
	DropConstraint(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" DROP CONSTRAINT "), r.ident(x.name)?]))
	RenameTable(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.from)?, t(" RENAME TO "), r.ident(x.to)?]))
	RenameConstraint(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" RENAME CONSTRAINT "), r.ident(x.from)?, t(" TO "), r.ident(x.to)?]))
	RenameIndex(x) => Ok(cat([t("ALTER INDEX "), r.qualified(x.schema, x.from)?, t(" RENAME TO "), r.ident(x.to)?]))
	CreateSchema(x) => Ok(cat([t("CREATE SCHEMA IF NOT EXISTS "), r.ident(x.name)?]))
	SetSchema(x) => Ok(cat([t("ALTER TABLE "), r.qualified(x.schema, x.table)?, t(" SET SCHEMA "), r.ident(x.to)?]))
	CreateSequence(x) => Ok(cat([t("CREATE SEQUENCE "), r.ident(x.name)?]))
	DropSequence(x) => Ok(cat([t("DROP SEQUENCE "), r.ident(x.name)?]))
	Ext(n) => ext_node(r, n)
}
