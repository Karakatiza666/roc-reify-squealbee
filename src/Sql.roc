## The user API.
##
## The database type `Db(dialect, caps)`, the requirement a dialect type meets,
## the `Config` a dialect type returns (with the plugin conflict check), table
## handles, the read builders and their states, `Prepared`, `Conn`
## and the error type; table definitions (`table.define()..done()`, `Def`,
## `Defined`, `schema_text`) and the column types `Date`, `Time`, `Timestamp`,
## `Uuid` and `JsonOf`.
##
## A read is a chain that starts at `Sql.from(table)` and ends in `ready()`.
## Each lambda in it is translated while the compiler runs (`Translate`), and
## `ready()` renders the statement for the one dialect the `db` type names,
## also while the compiler runs: a clause with no SQL form, and a statement the
## dialect cannot render, stop the build. Captured values
## become placeholders. Writes and the runner follow.
import Ast
import Batch
import Bind
import Builtins
import Clock
import Decimal
import Decode
import Dialect as Dialects
import Migrate
import Render
import Schema
import Shift
import Translate

Sql :: {}.{

	## The database type. A phantom: no value of it exists.
	##
	## `dialect` is a nominal type with a static method `sql_config` (see `Dialect`
	## below): `Postgres.Plain`, `Sqlite.Plain`, or an application's own type that
	## adds plugins. `caps` is the open capability record, such as
	## `{ postgres : {}, returning : {}, row_locks : {} }`. A statement, a table and a
	## connection all carry it, so a statement of one database does not run on another.
	Db(dialect, caps) :: {}

	## What a dialect type provides: its compile-time configuration.
	dialect.Dialect : where [dialect.sql_config : {} -> Sql.Config]

	## Everything the translator and the renderer need, fixed at compile time:
	## the dialect's spec and the plugins, merged and checked by `Sql.config`,
	## and the shapes of the tables that plugin transforms see.
	Config :: { spec : Dialects.Spec, plugins : List(Dialects.Plugin), capabilities : List(Str), tables : List(Dialects.TableShape) }.{
		spec : Config -> Dialects.Spec
		spec = |Config.(c)| c.spec

		plugins : Config -> List(Dialects.Plugin)
		plugins = |Config.(c)| c.plugins

		## The capability names the config provides: the dialect's, then each plugin's.
		capabilities : Config -> List(Str)
		capabilities = |Config.(c)| c.capabilities

		## The table shapes a transform sees (`TransformContext.tables`).
		tables : Config -> List(Dialects.TableShape)
		tables = |Config.(c)| c.tables
	}

	## Merges a dialect spec and its plugins. A conflict between them crashes, so
	## calling this in a top-level constant (as `Postgres.config` and `Sqlite.config`
	## are, through a dialect type's `sql_config`) makes a conflict a compile error
	## that names both plugins.
	config : Dialects.Spec, List(Dialects.Plugin) -> Sql.Config
	config = |spec, plugins| Sql.config_with(spec, plugins, [])

	## As `config`, with the shapes of the tables that the plugins' transforms
	## see (`Sql.shape`), so that a transform such as soft delete finds the
	## tables that have its column without a list of its own.
	config_with : Dialects.Spec, List(Dialects.Plugin), List(Dialects.TableShape) -> Sql.Config
	config_with = |spec, plugins, tables| match Sql.conflicts(spec, plugins) {
		[] => Config.({ spec, plugins, capabilities: spec.capabilities.concat(plugins.map(|p| p.capability)), tables })
		[first, ..] => crash "plugin conflict: ${first}"
	}

	## The shape of a table, from its handle: its name, its columns (the
	## fields of its row type) and the ones that may be absent. For
	## `config_with`: `Postgres.config_with([SoftDelete.plugin("deleted_at")], [Sql.shape(users)])`.
	shape : Sql.Table(db, row) -> Dialects.TableShape
	shape = |Table.(t)| Translate.shape_of(t.name, Box.unbox(t.ty))

	## What a table's definition finds wrong with its database type and config,
	## each as a sentence: a capability of the type with no plugin in the
	## config, and a table with no shape while a plugin has
	## transforms. `define()..done()` crashes on one, so a schema list
	## in a top-level constant stops the build.
	config_problems : Sql.Config, Str, List(Str) -> List(Str)
	config_problems = |cfg, table_name, caps| {
		have = cfg.capabilities()
		lies = caps.drop_if(|c| have.contains(c)).map(|c| "the database type names the capability `${c}`, but its config has no plugin `${c}`: add the plugin to the config, or take `${c}` out of the type")
		transforming = cfg.plugins().keep_if(|p| !p.transforms.is_empty()).map(|p| p.name)
		missing =
			if transforming.is_empty() or cfg.tables().any(|t| t.name == table_name) {
				[]
			} else {
				["the config has plugins with transforms (${Str.join_with(transforming, ", ")}) but no shape of this table, so they would not see it: add `Sql.shape(..)` of it to the shapes of `config_with`"]
			}
		lies.concat(missing)
	}

	## The conflicts between a dialect and its plugins, each as a sentence. Empty
	## when the plugins can be used together.
	conflicts : Dialects.Spec, List(Dialects.Plugin) -> List(Str)
	conflicts = |spec, plugins| {
		var $found = []
		var $seen = []
		for p in plugins {
			for q in $seen {
				if q.name == p.name {
					$found = $found.append("the plugin ${p.name} is listed twice")
				} else if q.capability == p.capability {
					$found = $found.append("the plugins ${q.name} and ${p.name} both declare the capability ${p.capability}")
				} else {
					for x in p.extras {
						if q.extras.any(|y| y.name == x.name) {
							$found = $found.append("the plugins ${q.name} and ${p.name} both declare the extra ${x.name}")
						}
					}
					for x in p.types {
						if q.types.any(|y| y.type == x.type) {
							$found = $found.append("the plugins ${q.name} and ${p.name} both map the type ${x.name}")
						}
					}
					for x in p.functions {
						if q.functions.any(|y| y.prim == x.prim) {
							$found = $found.append("the plugins ${q.name} and ${p.name} both lower the function ${x.name}")
						}
					}
				}
			}
			if spec.capabilities.contains(p.capability) {
				$found = $found.append("the plugin ${p.name} declares the capability ${p.capability}, which the dialect ${spec.name} already has")
			}
			if !p.dialects.is_empty() and !p.dialects.contains(spec.name) {
				$found = $found.append("the plugin ${p.name} is for ${Str.join_with(p.dialects, ", ")}; this config is for ${spec.name}")
			}
			# Native enum and domain types: PostgreSQL's, DuckDB's `CREATE TYPE`,
			# MySQL's inline `ENUM` (03 R305, R415).
			if p.name == "native_types" and !["postgres", "duckdb", "mysql"].contains(spec.name) {
				$found = $found.append(
					if spec.name == "mssql" {
						"the plugin native_types is for PostgreSQL, DuckDB and MySQL; SQL Server has no enum types and cannot CAST to an alias type: use a tag union without payloads"
					} else {
						"the plugin native_types (`Postgres.native_types`) is for PostgreSQL, DuckDB and MySQL; ${spec.name} has no native enum or domain types: use a tag union without payloads (a TEXT column with a CHECK)"
					},
				)
			}
			for x in p.types {
				if spec.types.any(|y| y.type == x.type) or Sql.column_types.any(|y| y.type == x.type) {
					$found = $found.append("the plugin ${p.name} maps the type ${x.name}, which the package or the dialect ${spec.name} already maps")
				}
			}
			for x in p.functions {
				if Sql.prims.any(|e| e.prim == x.prim) {
					$found = $found.append("the plugin ${p.name} lowers ${x.name}, which the package already translates; a dialect's `Spec` is the place to change a core form")
				}
			}
			var $nodes = []
			for n in p.nodes {
				for d in n.dialects {
					if $nodes.contains("${n.name} ${d}") {
						$found = $found.append("the plugin ${p.name} renders the node ${n.name} twice on ${d}")
					}
					$nodes = $nodes.append("${n.name} ${d}")
				}
			}
			$seen = $seen.append(p)
		}
		$found
	}

	## The config of the dialect that a table's database type names. Read at
	## compile time by the builders, which start from a table.
	config_of : Sql.Table(Sql.Db(d, c), row) -> Sql.Config where [d.Sql.Dialect]
	config_of = |_table| {
		D : d
		D.sql_config({})
	}

	## A table handle: the table's name, so a clause can read it, the type of
	## its rows, and the start of `dynamic()`, evaluated with the handle (a
	## table constant is evaluated while the compiler runs), so that
	## `dynamic()`, which runs when the program runs, need not build them at
	## each call site.
	## `row` is the record a `SELECT` yields and the record `Sql.insert` takes;
	## `Sql.insert_new` takes it less its key `id`, and `without` and `into`
	## make an insert target with another insert type.
	Table(db, row) :: { schema : Str, name : Str, ty : Box(Code.Ty), dyn : Box(Sql.DynBody) }.{
		code_primitives = Sql.cut

		name : Table(db, row) -> Str
		name = |Table.(t)| t.name

		## The table's schema (`Sql.table_in`), or "" for a table of `Sql.table`,
		## which the session's `search_path` finds.
		schema : Table(db, row) -> Str
		schema = |Table.(t)| t.schema

		## A condition over this table's rows as a value: its
		## own translation, while the compiler runs, holding its own captured
		## values. A `Dynamic` statement of the table takes it with `filter`:
		##
		## in_domain = |domain| users.clause(|u| u.email.ends_with(domain))
		clause : Table(Sql.Db(d, c), row), Code.Binds(Code(row -> Bool), Bind.Format) -> Sql.Clause(Sql.Db(d, c), row) where [d.Sql.Dialect]
		clause = |tbl, code| {
			D : d
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			b = start(D.sql_config({}), tbl.schema(), tbl.name(), ty, [], 1)
			clause_built(b, ty, Translate.lowered(code, env_for(b.cfg), [b.ev]))
		}

		## A condition as a value, with the `Sql.Scope` of the table's
		## database: what a subquery (`rows(s)`) and a plugin function in the
		## lambda need.
		clause_with : Table(Sql.Db(d, c), row), Code.Binds(Code((Sql.Scope(Sql.Db(d, c)), row -> Bool)), Bind.Format) -> Sql.Clause(Sql.Db(d, c), row) where [d.Sql.Dialect]
		clause_with = |tbl, code| {
			D : d
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			b = start(D.sql_config({}), tbl.schema(), tbl.name(), ty, [], 1)
			clause_built(b, ty, Translate.lowered(code, env_for(b.cfg), [Translate.witness, b.ev]))
		}

		## A sort key as a value. Its direction is chosen when the
		## program runs, by `Dynamic.order`; a key that may be absent is placed
		## as `order_by` places it.
		order : Table(Sql.Db(d, c), row), Code(row -> k) -> Sql.Order(Sql.Db(d, c), row) where [d.Sql.Dialect]
		order = |tbl, code| {
			D : d
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			b = start(D.sql_config({}), tbl.schema(), tbl.name(), ty, [], 1)
			order_built(b, ty, Translate.lowered(code, env_for(b.cfg), [b.ev]), ByDirection)
		}

		## A sort key as a value, with its absent rows placed explicitly,
		## whichever the direction.
		order_nulls : Table(Sql.Db(d, c), row), Code(row -> k), [NullsFirst, NullsLast] -> Sql.Order(Sql.Db(d, c), row) where [d.Sql.Dialect]
		order_nulls = |tbl, code, nulls| {
			D : d
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			b = start(D.sql_config({}), tbl.schema(), tbl.name(), ty, [], 1)
			order_built(b, ty, Translate.lowered(code, env_for(b.cfg), [b.ev]), explicit(nulls))
		}

		## A statement of every row of the table, which the program completes
		## when it runs: `filter` with clauses, `order` with sort
		## keys, `limit`, `offset`, then `ready()` or `ready_paged()`.
		dynamic : Table(Sql.Db(d, c), row) -> Sql.Dynamic(Sql.Db(d, c), row) where [d.Sql.Dialect]
		dynamic = |Table.(t)| Dynamic.(Code.Bound.of(t.dyn))

		## The table's rows, read inside a lambda: a subquery. `posts.rows(s).any(|p| ..)`
		## is `EXISTS`, `.len()` is a `COUNT(*)` subquery, `.contains(x)` is `IN`.
		## `s` is the `Sql.Scope` that `filter_with` and `select_with` give their
		## lambda: it ties the table to the outer query's database, so a table
		## of another database is a type error.
		## It exists only in reified code: outside a clause it does not run.
		rows : Table(db, row), Sql.Scope(db) -> List(row)

		## An insert target whose insert type is what `remove` returns: the row
		## less the fields it takes out. For a key with
		## another name than `id`, and for columns the database always fills:
		##
		## shipment_new = shipments.without(|{ shipment_id: _, sent_at: _, ..r }| r)
		##
		## `remove` is never called; only its type is used. Put the target in a
		## top-level constant: at the call, a literal that leaves out a `?:`
		## field fixes the type first and is a type error.
		without : Table(db, row), (row -> new) -> Sql.Into(db, row, new)
		without = |Table.(t), _remove| SqlInto.({ schema: t.schema, name: t.name })

		## An insert target with the insert type of its annotation, for a column
		## with a default that an insert leaves out only sometimes (`?:` there):
		##
		## user_new : Sql.Into(Pg, User, { email : Str, name : Str, active ?: Bool })
		## user_new = users.into()
		##
		## Each field of the insert type must be a column of the row with the
		## same type: checked here, so a top-level target with
		## a wrong field stops the build. `Def.insert_type` checks the rest.
		into : Table(db, row) -> Sql.Into(db, row, new)
		into = |Table.(t)| {
			row_proxy : Code.Proxy(row)
			row_proxy = Code.proxy()
			new_proxy : Code.Proxy(new)
			new_proxy = Code.proxy()
			into_target(t.schema, t.name, Code.ty_of(row_proxy), Code.ty_of(new_proxy))
		}

		## The table's definition: its keys, defaults, checks,
		## foreign keys and indexes, each written as a lambda over the row, then
		## `done()`. The row type gives the columns, `?:` the nullable ones.
		##
		## users.define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).done()
		define : Table(Sql.Db(d, c), row) -> Sql.Def(Sql.Db(d, c), row) where [d.Sql.Dialect]
		define = |tbl| {
			D : d
			row_proxy : Code.Proxy(row)
			row_proxy = Code.proxy()
			caps_proxy : Code.Proxy(c)
			caps_proxy = Code.proxy()
			cfg = D.sql_config({})
			draft = Schema.draft(tbl.schema(), tbl.name(), Code.ty_of(row_proxy))
			SqlDef.({ cfg, draft: { ..draft, problems: Sql.config_problems(cfg, tbl.name(), Translate.shape_of("", Code.ty_of(caps_proxy)).columns) } })
		}
	}

	## A handle for the table called `name`. Its type names the database:
	## `users : Sql.Table(Pg, User)`.
	table : Str -> Sql.Table(db, row)
	table = |name| {
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		ty = Box.box(Code.ty_of(proxy))
		Table.({ schema: "", name: name, ty, dyn: dyn_table("", name, ty) })
	}

	## A handle for the table `name` in the schema `schema`: `"app"."users"`
	## in every statement, its DDL and the migration plans. A table
	## of `Sql.table` has no schema: the session's schema finds it
	## (PostgreSQL's `search_path`). Needs the capability `schemas`:
	## PostgreSQL, DuckDB, MySQL (where a schema is a database) and SQL Server;
	## SQLite has none. An empty schema, or a byte 0 in either
	## name, stops the build (a table handle is a top-level constant).
	##
	## audit_log : Sql.Table(Pg, Entry)
	## audit_log = Sql.table_in("audit", "log")
	table_in : Str, Str -> Sql.Table(Sql.Db(d, { schemas : {}, ..c }), row)
	table_in = |schema, name| {
		if schema.is_empty() {
			crash "Sql.table_in: the schema of the table `${name}` is empty; a table of the session's `search_path` is `Sql.table(\"${name}\")`"
		}
		if schema.to_utf8().contains(0) or name.to_utf8().contains(0) {
			crash "Sql.table_in: the schema or the name of a table contains the byte 0"
		}
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		ty = Box.box(Code.ty_of(proxy))
		Table.({ schema, name, ty, dyn: dyn_table(schema, name, ty) })
	}

	## The result of a write with no `RETURNING`.
	Written : { affected : U64 }

	# -----------------------------------------------------------------------
	# Schema (05 §3.1, §4.2, §8, §9.1).

	## A table definition being built: `table.define()`, then its clauses,
	## then `done()`. The clauses are methods of this type.
	Def(db, row) : SqlDef(db, row)

	## An insert target: a table and the record its inserts take, made by
	## `table.without(remover)` or `table.into()`.
	## Its methods `insert`, `insert_many` and `insert_from` are those of
	## `Sql.insert`, `insert_many` and `insert_from` with `new` in place of the
	## row; the result is the table's `Sql.Insert(db, row)`.
	Into(db, row, new) : SqlInto(db, row, new)

	## A checked table definition of database `db`. A schema is the list of
	## them, `List(Sql.Defined(Pg))`, which `schema_text` writes as DDL.
	Defined(db) :: Schema.Table.{

		## The table's name.
		name : Sql.Defined(db) -> Str
		name = |Defined.(t)| t.name

		## The table's statements for the dialect of `db`: its `CREATE TABLE`,
		## then its `CREATE INDEX`es, each with no `;`.
		statements : Sql.Defined(db) -> List(Str)
		statements = |Defined.(t)| t.pre_texts.append(t.create_text).concat(t.index_texts)
	}

	## The snapshot text of a schema for its one dialect: the
	## `CREATE TABLE` of each table, then each `CREATE INDEX`, one statement per
	## line, each ending in `;`. The tables are in list order, except that a
	## table comes after the tables it references.
	##
	## The checks of the whole list run here: two definitions of one table, a
	## foreign key to a table the list does not define, or to columns that are
	## not that table's primary key or a unique key, references in a cycle, and
	## two indexes with one name. A problem is a crash, so evaluating the text
	## in a top-level constant or an `expect` stops there with the reason.
	schema_text : List(Sql.Defined(db)) -> Str
	schema_text = |defs| match Schema.text(defs.map(|Defined.(t)| t)) {
		Ok(text) => text
		Err(why) => crash "schema refused: ${why}"
	}

	## The statements of a schema, for an empty database: a `CREATE SCHEMA IF
	## NOT EXISTS` for each schema of `Sql.table_in`, then each `CREATE TABLE`
	## and `CREATE INDEX` of `schema_text`, in its order, as the steps of one
	## atomic statement. For tests and throwaway databases: an application
	## creates and changes its tables with reviewed migration files and
	## `conn.migrate!`, which keep a history. A problem of the list,
	## such as references in a cycle, is `Unsupported` with the reason.
	create : List(Sql.Defined(db)) -> Sql.Prepared(db, {})
	create = |defs| {
		payload = match Schema.statements(defs.map(|Defined.(t)| t)) {
			Ok(texts) => Ok({ steps: texts.map(|text| { sql: text, plan: [], columns: [], kind: Write }), pre: [], read: read_unit, nullable: [], atomic: Bool.True, batches: [] })
			Err(why) => Err(Unsupported("schema refused: ${why}"))
		}
		Prepared.(Code.Bound.of(Box.box(payload)))
	}

	## The plugins' setup statements (`Dialect.Plugin.ddl`) for the
	## dialect of `db`, in plugin order, as the steps of one atomic statement:
	## `CREATE EXTENSION`, FTS5's `CREATE VIRTUAL TABLE`. Run it before
	## `create`; an application writes the same statements at the top of its
	## first migration file, since the plan does not compare plugin objects.
	## Write it as a top-level constant, so that it renders while the
	## compiler runs: `pg_setup : Sql.Prepared(Pg, {})` then `pg_setup = Sql.setup({})`.
	setup : {} -> Sql.Prepared(Sql.Db(d, c), {}) where [d.Sql.Dialect]
	setup = |{}| {
		D : d
		cfg = D.sql_config({})
		var $steps = []
		var $problem = Ok({})
		for p in cfg.plugins() {
			for x in p.ddl {
				match Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), Ddl(x)) {
					Ok(steps) => {
						$steps = $steps.concat(steps)
					}
					Err(e) => {
						$problem = Err(Unsupported("the setup of the plugin ${p.name}: ${e.message()}"))
					}
				}
			}
		}
		payload = match $problem {
			Ok(_) => Ok({ steps: $steps, pre: [], read: read_unit, nullable: [], atomic: Bool.True, batches: [] })
			Err(e) => Err(e)
		}
		Prepared.(Code.Bound.of(Box.box(payload)))
	}

	## The format a captured value binds in (`Code.Binds`). A plugin's opaque
	## column type (`Dialect.Plugin.types`) binds through its own
	## `encoder_for : Sql.BindFormat -> (T, List(U8) -> Try(List(U8), []))`,
	## which writes the value's text form with `Sql.bind_text`; the
	## placeholder carries the type's SQL type (`$1::vector`).
	BindFormat : Bind.Format

	## Writes a value's text form, for a plugin type's `encoder_for`.
	bind_text : Str, List(U8) -> Try(List(U8), [])
	bind_text = |text, out| Bind.Format.encode_str(text, out)

	## Writes a value that has no parameter, with the reason: binding it is a
	## `Bind` error that names the reason.
	bind_refused : Str, List(U8) -> Try(List(U8), [])
	bind_refused = |why, out| Ok(Bind.Format.encode_refused(why, out))

	# -----------------------------------------------------------------------
	# Migrations (05 §3.12, §9; 03 U5, Q4, Q8), as roc-reify-surrealdb has them:
	# the Roc schema is the source of truth, a plan writes a reviewed file and
	# the snapshot for each dialect, `check` (an `expect` that CI runs) fails
	# when the schema has a change that no file has, and `conn.migrate!`
	# applies the files at start with a checksummed history.

	## What a person reads before a migration file runs (`Plan.warnings`).
	## Each is a `-- warning:` line of the file.
	Warning : Migrate.Warning

	## A difference between a schema and the live database (`conn.verify!`).
	Drift : Migrate.Drift

	## What `conn.migrate!` did: the files it ran, the squashed files it
	## recorded and did not run, and the history rows that no file of the
	## list has (a newer app applied them).
	Applied : { ran : List(Str), adopted : List(Str), ahead : List(Str) }

	## The plan from the snapshot `previous` (the text of `schema_text` that
	## the migrations so far make, "" for an empty database) to the schema,
	## for the schema's one dialect (an app on two dialects plans each
	## with its own snapshot). Only what changed is in it.
	##
	## | Change | PostgreSQL | SQLite |
	## | --- | --- | --- |
	## | New table | `CREATE TABLE` | `CREATE TABLE .. STRICT` |
	## | New column, nullable or with a default | `ADD COLUMN` | `ADD COLUMN` |
	## | New NOT NULL column with no default | `ADD COLUMN .. DEFAULT (<edit>)`, then `DROP DEFAULT` | rebuild, `<edit>` copied |
	## | Type, nullability, default, column CHECK | `ALTER COLUMN` forms | rebuild |
	## | Primary key, unique key, CHECK, foreign key | `DROP CONSTRAINT`, `ADD ..` | rebuild |
	## | Dropped column (`DropData`) | `DROP COLUMN` | `DROP COLUMN`, or a rebuild when a key, index or constraint reads it |
	## | Kept NOT NULL column with no default (`KeepData`) | `ALTER COLUMN .. DROP NOT NULL` | rebuild |
	## | Renamed table (`renaming_table`) | `RENAME TO`, and its `<t>_..` constraint and index names | `RENAME TO` |
	## | Dropped table (`DropData`) | `DROP TABLE` | `DROP TABLE` |
	## | Index added, changed, dropped | `CREATE INDEX` in the last section; `DROP INDEX` in the first | same |
	##
	## With `KeepData` a dropped table or column stays in the database and in
	## the snapshot; a kept NOT NULL column with no default becomes nullable,
	## so that inserts without it work. A drop and an add of the
	## same type in one table is a `MaybeRenamed` warning:
	## `plan.renaming(table, from, to)` makes it a `RENAME COLUMN`, which
	## keeps the values. A dropped and a new table with the same columns is a
	## `MaybeRenamedTable` warning: `plan.renaming_table(from, to)`.
	plan : Str, List(Sql.Defined(Sql.Db(d, c))) -> Try(Sql.Plan, [Db(Sql.Error)]) where [d.Sql.Dialect]
	plan = |previous, defs| {
		D : d
		spec = D.sql_config({}).spec()
		planned = match Schema.text(defs.map(|Defined.(t)| t)) {
			Err(why) => Err(Unsupported("schema refused: ${why}"))
			Ok(to) => Migrate.plan(previous, to, spec).map_err(|e| Migration(e))
		}
		match planned {
			Ok(p) => Ok(Plan.({ p: p }))
			Err(e) => Err(Db(e))
		}
	}

	## Whether the snapshot is the schema: `Ok` with the tables and
	## columns that a `KeepData` file kept and the schema dropped, else a
	## `Migration` error with `Unplanned` and the statements that a new file
	## needs. For an `expect` next to the schema, which CI runs:
	##
	## ```roc
	## expect Sql.check(pg_snapshot, pg_schema).is_ok()
	## ```
	check : Str, List(Sql.Defined(Sql.Db(d, c))) -> Try({ pending_drops : List(Str) }, [Db(Sql.Error)]) where [d.Sql.Dialect]
	check = |snapshot, defs| {
		Plan.(m) = Sql.plan(snapshot, defs)?
		match Migrate.statements(m.p, KeepData).join() {
			[] => Ok({ pending_drops: Migrate.dropped(m.p) })
			pending => Err(Db(Migration({ name: "", problem: Unplanned(pending) })))
		}
	}

	## The diff from a snapshot to a schema (`Sql.plan`): its statements, its
	## warnings, the file a person reviews, and the snapshot after it.
	Plan :: { p : Migrate.Plan }.{

		## The statements of each section, in order, with no `;`.
		statements : Plan, [KeepData, DropData] -> List(List(Str))
		statements = |Plan.(m), mode| Migrate.statements(m.p, mode)

		## The tables and the columns (`table.column`) that the schema
		## dropped: what `DropData` removes with their data.
		dropped : Plan -> List(Str)
		dropped = |Plan.(m)| Migrate.dropped(m.p)

		## What a person reads before the file runs.
		warnings : Plan, [KeepData, DropData] -> List(Sql.Warning)
		warnings = |Plan.(m), mode| Migrate.diff(m.p, mode).warnings

		## Whether the plan has no statement.
		is_empty : Plan, [KeepData, DropData] -> Bool
		is_empty = |Plan.(m), mode| Migrate.diff(m.p, mode).sections.is_empty()

		## The migration file `name`: the header (`-- reify-sql migration
		## <name> dialect <dialect> from <sha256 of the snapshot>`), the
		## warnings as comments, the sections split by `-- reify: commit`, a
		## `-- reify: sqlite-rebuild` line on each SQLite rebuild, and a
		## `-- reify: edit` line before each statement that needs a value.
		to_file : Plan, Str, [KeepData, DropData] -> Str
		to_file = |Plan.(m), name, mode| Migrate.file(name, m.p, mode)

		## The snapshot after the file. With `KeepData` the dropped tables and
		## columns stay in it.
		snapshot : Plan, [KeepData, DropData] -> Str
		snapshot = |Plan.(m), mode| Migrate.snapshot(m.p, mode)

		## A squashed file: the header names the files it replaces. A
		## database that applied all of them records it and does not run it;
		## an empty database runs it. Plan it from "".
		replacing : Plan, List(Str) -> Plan
		replacing = |Plan.(m), names| Plan.({ p: { ..m.p, replaces: names } })

		## The plan with the column `from` of `table` renamed to `to` (`ALTER
		## TABLE .. RENAME COLUMN`) instead of dropped and added: the values
		## stay. A name that the snapshot or the schema does not have is a
		## `Migration` error.
		renaming : Plan, Str, Str, Str -> Try(Plan, [Db(Sql.Error)])
		renaming = |Plan.(m), on, old_name, new_name| Migrate.renaming(m.p, on, old_name, new_name).map_ok(|p| Plan.({ p: p })).map_err(|e| Db(Migration(e)))

		## The plan with the table `from` renamed to `to` (`ALTER TABLE ..
		## RENAME TO`) instead of dropped and made again: the rows stay, and
		## the foreign keys of other tables follow it. On PostgreSQL
		## the primary key, the column checks, and the constraints and
		## indexes named `<from>_..` are renamed after it. Rename the tables
		## before the columns: `renaming` names a table by its new name. A
		## name that the snapshot or the schema does not have is a
		## `Migration` error.
		renaming_table : Plan, Str, Str -> Try(Plan, [Db(Sql.Error)])
		renaming_table = |Plan.(m), old_name, new_name| Migrate.renaming_table(m.p, old_name, new_name).map_ok(|p| Plan.({ p: p })).map_err(|e| Db(Migration(e)))
	}

	## A migration file, read for `conn.migrate!`: its name, its text
	## (`import "db/postgres/migrations/0002_x.sql" as m0002_x : Str`), its
	## sections and its checksum.
	Migration :: { file : Migrate.File }.{

		name : Migration -> Str
		name = |Migration.(m)| m.file.name

		## The SHA-256 of the text, as the history records it.
		checksum : Migration -> Str
		checksum = |Migration.(m)| m.file.checksum

		## The number of sections: each is one transaction.
		sections : Migration -> U64
		sections = |Migration.(m)| m.file.sections.len()

		## The files that a squashed file replaces.
		replaces : Migration -> List(Str)
		replaces = |Migration.(m)| m.file.replaces

		## The dialect its header names.
		dialect_name : Migration -> Str
		dialect_name = |Migration.(m)| m.file.dialect
	}

	## Reads a migration file. Its header must name `name`. A `-- reify:
	## edit` line is a `Migration` error with `Edit`: the file needs a value
	## that a person writes. A `BEGIN`, `COMMIT`, `ROLLBACK`, `SAVEPOINT` or
	## `RELEASE` is a `Text` error: the runner makes each section one
	## transaction. A statement ends with a `;` at the end of a line.
	migration : Str, Str -> Try(Sql.Migration, [Db(Sql.Error)])
	migration = |name, text| Migrate.parse(name, text).map_ok(|file| Migration.({ file: file })).map_err(|e| Db(Migration(e)))

	## A warning as the text of its `-- warning:` line.
	warning_text : Sql.Warning -> Str
	warning_text = |w| Migrate.warning_text(w)

	## A drift as one line of text.
	drift_text : Sql.Drift -> Str
	drift_text = |d| Migrate.drift_text(d)

	## `verify!`'s drift split by the snapshot: `kept` is each
	## `ExtraTable` or `ExtraColumn` that `Sql.check(..).pending_drops` lists
	## (what a `KeepData` file kept: in the database, not in the schema), and
	## each `ExtraCheck` that reads a kept column; `not_compared` is each
	## `NotCompared` (a default or check text that `verify!` cannot read), which is not drift; `other` is the rest. A deploy step prints
	## the first two and fails on the third.
	##
	## agreed = Sql.check(snapshot, schema)?
	## split = Sql.kept_drift(conn.verify!(schema)?, agreed.pending_drops)
	kept_drift : List(Sql.Drift), List(Str) -> { kept : List(Sql.Drift), not_compared : List(Sql.Drift), other : List(Sql.Drift) }
	kept_drift = |drift, pending| {
		is_kept = |d| match d {
			ExtraTable(t) => pending.contains(t)
			ExtraColumn(c) => pending.contains("${c.table}.${c.column}")
			ExtraCheck(k) => k.columns.any(|c| pending.contains("${k.table}.${c}"))
			_ => Bool.False
		}
		is_note = |d| match d {
			NotCompared(_) => Bool.True
			_ => Bool.False
		}
		{ kept: drift.keep_if(is_kept), not_compared: drift.keep_if(is_note), other: drift.drop_if(|d| is_kept(d) or is_note(d)) }
	}

	## Which key of `schema` a unique violation is about: the table
	## and the columns of the primary key, `unique` or `unique_index` that a
	## `Server(Unique({ constraint, .. }))` names, the same on every dialect.
	## When the error's `info` names the table (every engine but DuckDB; with
	## its schema on PostgreSQL and SQL Server), a key of that table is
	## preferred. It reads the names that the package gives keys in DDL
	## (`<t>_pkey`, `<t>_<columns>_unique`), MySQL's `<t>.PRIMARY` and
	## SQLite's `<t>.<column>` list. DuckDB names no key but its
	## columns: the one key with exactly those columns, else `Unnamed`.
	## A key
	## that the schema does not define, such as an index made by hand, is
	## `NotInSchema` with the engine's name; another error is `NotUnique`.
	## A table of `Sql.table_in` is `table: "<schema>.<name>"`.
	##
	## ```roc
	## match Sql.unique_columns(Shop.schema, e) {
	## 	Ok({ table: "customers", columns: ["email"] }) => (409, "the email is taken")
	## 	_ => (500, "")
	## }
	## ```
	unique_columns : List(Sql.Defined(db)), Sql.Error -> Try({ table : Str, columns : List(Str) }, [NotUnique, Unnamed, NotInSchema(Str)])
	unique_columns = |defs, e| match e {
		Server(Unique({ constraint, info, .. })) => {
			tables = defs.map(|Defined.(t)| t)
			# The table the server names, when it names one of the schema (03 R311):
			# of the schema it names, else one with no schema (the `search_path`'s).
			exact = tables.keep_if(|t| t.name == info.table and t.schema == info.schema and !info.schema.is_empty())
			named = if (exact.is_empty()) tables.keep_if(|t| t.name == info.table and t.schema.is_empty()) else exact
			among = if (named.is_empty()) tables else named
			match Schema.unique_key(among, constraint) {
				Ok(k) => Ok(k)
				# No name, but the key's columns (DuckDB, 03 R401): the one key
				# with exactly those columns.
				Err(Unnamed) if !info.column.is_empty() =>
					match Schema.unique_by_columns(among, info.column.split_on(", ")) {
						Ok(k) => Ok(k)
						Err(Unnamed) => Err(Unnamed)
					}
				Err(Unnamed) => Err(Unnamed)
				Err(NotInSchema(n)) => Err(NotInSchema(n))
			}
		}
		_ => Err(NotUnique)
	}

	## A calendar date: `DATE` on PostgreSQL, `TEXT` (`YYYY-MM-DD`) on SQLite.
	## Years 1 to 9999 of the proleptic Gregorian calendar.
	##
	## A result column of this type decodes from the engine's text. A lambda
	## can compare it (`==`, `<`, `>`, ..), and a captured date binds as a
	## parameter (`Code.Binds`).
	Date :: { days : I64 }.{

		## `==`, also in a lambda.
		is_eq : Sql.Date, Sql.Date -> Bool
		is_eq = |Date.(a), Date.(b)| a.days == b.days

		## The date of a year, month and day, or `Err(InvalidDate)`.
		from_ymd : I64, I64, I64 -> Try(Sql.Date, [InvalidDate])
		from_ymd = |year, month, day| Clock.days_of(year, month, day).map_ok(|n| Date.({ days: n }))

		## The date from `YYYY-MM-DD`.
		from_str : Str -> Try(Sql.Date, [InvalidDate])
		from_str = |text| Clock.parse_date(text).map_ok(|n| Date.({ days: n }))

		## The date that many days after 1970-01-01 (before, when negative).
		from_days : I64 -> Sql.Date
		from_days = |n| Date.({ days: n })

		## Days since 1970-01-01.
		days : Sql.Date -> I64
		days = |Date.(d)| d.days

		to_ymd : Sql.Date -> { year : I64, month : I64, day : I64 }
		to_ymd = |Date.(d)| Clock.civil(d.days)

		## `YYYY-MM-DD`.
		to_str : Sql.Date -> Str
		to_str = |Date.(d)| Clock.date_text(d.days)

		to_inspect : Sql.Date -> Str
		to_inspect = |d| d.to_str()

		## Earlier and later: `<`, `<=`, `>`, `>=`, also in a lambda (the
		## column's order: `DATE` on PostgreSQL, the text on SQLite).
		is_lt : Sql.Date, Sql.Date -> Bool
		is_lt = |Date.(a), Date.(b)| a.days < b.days

		is_lte : Sql.Date, Sql.Date -> Bool
		is_lte = |Date.(a), Date.(b)| a.days <= b.days

		is_gt : Sql.Date, Sql.Date -> Bool
		is_gt = |Date.(a), Date.(b)| a.days > b.days

		is_gte : Sql.Date, Sql.Date -> Bool
		is_gte = |Date.(a), Date.(b)| a.days >= b.days

		## A captured date binds as its text (`Code.Binds`, `Bind.Format`).
		encoder_for : Bind.Format -> (Sql.Date, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |Date.(d), out| Bind.Format.encode_str(Clock.date_text(d.days), out)

		parser_for : encoding -> (state -> Try({ value : Sql.Date, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				match Clock.parse_date(parsed.value) {
					Ok(n) => Ok({ value: Date.({ days: n }), rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## A time of day, to the microsecond: `TIME`, or `TEXT` on SQLite.
	Time :: { micros : I64 }.{

		## `==`, also in a lambda.
		is_eq : Sql.Time, Sql.Time -> Bool
		is_eq = |Time.(a), Time.(b)| a.micros == b.micros

		## The time of an hour, minute, second and microsecond, or `Err(InvalidDate)`.
		from_hms : I64, I64, I64, I64 -> Try(Sql.Time, [InvalidDate])
		from_hms = |h, m, sec, micro|
			if h < 0 or h > 23 or m < 0 or m > 59 or sec < 0 or sec > 59 or micro < 0 or micro > 999_999 {
				Err(InvalidDate)
			} else {
				Ok(Time.({ micros: ((h * 60 + m) * 60 + sec) * 1_000_000 + micro }))
			}

		## The time from `HH:MM:SS` with up to six fraction digits.
		from_str : Str -> Try(Sql.Time, [InvalidDate])
		from_str = |text| Clock.parse_time(text).map_ok(|m| Time.({ micros: m }))

		## The time that many microseconds after midnight, or `Err(InvalidDate)`
		## outside a day.
		from_micros : I64 -> Try(Sql.Time, [InvalidDate])
		from_micros = |m| if (m < 0 or m >= 86_400_000_000) Err(InvalidDate) else Ok(Time.({ micros: m }))

		## Microseconds since midnight.
		micros : Sql.Time -> I64
		micros = |Time.(t)| t.micros

		## `HH:MM:SS.ffffff`.
		to_str : Sql.Time -> Str
		to_str = |Time.(t)| Clock.time_text(t.micros)

		to_inspect : Sql.Time -> Str
		to_inspect = |t| t.to_str()

		is_lt : Sql.Time, Sql.Time -> Bool
		is_lt = |Time.(a), Time.(b)| a.micros < b.micros

		is_lte : Sql.Time, Sql.Time -> Bool
		is_lte = |Time.(a), Time.(b)| a.micros <= b.micros

		is_gt : Sql.Time, Sql.Time -> Bool
		is_gt = |Time.(a), Time.(b)| a.micros > b.micros

		is_gte : Sql.Time, Sql.Time -> Bool
		is_gte = |Time.(a), Time.(b)| a.micros >= b.micros

		## A captured time binds as its text, `HH:MM:SS.ffffff`.
		encoder_for : Bind.Format -> (Sql.Time, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |Time.(t), out| Bind.Format.encode_str(Clock.time_text(t.micros), out)

		parser_for : encoding -> (state -> Try({ value : Sql.Time, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				match Clock.parse_time(parsed.value) {
					Ok(m) => Ok({ value: Time.({ micros: m }), rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## A point in time with no offset, in UTC, to the microsecond: `TIMESTAMP`,
	## or `TEXT` (`YYYY-MM-DDTHH:MM:SS.ffffffZ`) on SQLite.
	Timestamp :: { micros : I64 }.{

		## `==`, also in a lambda.
		is_eq : Sql.Timestamp, Sql.Timestamp -> Bool
		is_eq = |Timestamp.(a), Timestamp.(b)| a.micros == b.micros

		## The timestamp of a date and a time of day, in UTC.
		from_date_time : Sql.Date, Sql.Time -> Sql.Timestamp
		from_date_time = |Date.(d), Time.(t)| Timestamp.({ micros: d.days * 86_400_000_000 + t.micros })

		## The timestamp from a date and a time joined by `T` or a space, with no
		## offset or with `Z`. A text with another offset is refused.
		from_str : Str -> Try(Sql.Timestamp, [InvalidDate])
		from_str = |text| Clock.parse_timestamp(text).map_ok(|m| Timestamp.({ micros: m }))

		## The timestamp that many microseconds after 1970-01-01T00:00:00Z.
		from_micros : I64 -> Sql.Timestamp
		from_micros = |m| Timestamp.({ micros: m })

		## Microseconds since 1970-01-01T00:00:00Z.
		micros : Sql.Timestamp -> I64
		micros = |Timestamp.(t)| t.micros

		## `YYYY-MM-DDTHH:MM:SS.ffffffZ`, the one form SQLite stores.
		to_str : Sql.Timestamp -> Str
		to_str = |Timestamp.(t)| Clock.timestamp_text(t.micros)

		to_inspect : Sql.Timestamp -> Str
		to_inspect = |t| t.to_str()

		is_lt : Sql.Timestamp, Sql.Timestamp -> Bool
		is_lt = |Timestamp.(a), Timestamp.(b)| a.micros < b.micros

		is_lte : Sql.Timestamp, Sql.Timestamp -> Bool
		is_lte = |Timestamp.(a), Timestamp.(b)| a.micros <= b.micros

		is_gt : Sql.Timestamp, Sql.Timestamp -> Bool
		is_gt = |Timestamp.(a), Timestamp.(b)| a.micros > b.micros

		is_gte : Sql.Timestamp, Sql.Timestamp -> Bool
		is_gte = |Timestamp.(a), Timestamp.(b)| a.micros >= b.micros

		## A captured timestamp binds as its text, `YYYY-MM-DDTHH:MM:SS.ffffffZ`.
		encoder_for : Bind.Format -> (Sql.Timestamp, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |Timestamp.(t), out| Bind.Format.encode_str(Clock.timestamp_text(t.micros), out)

		parser_for : encoding -> (state -> Try({ value : Sql.Timestamp, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				match Clock.parse_timestamp(parsed.value) {
					Ok(m) => Ok({ value: Timestamp.({ micros: m }), rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## A UUID: `UUID`, or `TEXT` (lowercase canonical) on SQLite. Only the
	## canonical lowercase form parses, because SQLite compares text exactly.
	Uuid :: { text : Str }.{

		## `==`, also in a lambda.
		is_eq : Sql.Uuid, Sql.Uuid -> Bool
		is_eq = |Uuid.(a), Uuid.(b)| a.text == b.text

		## The UUID from its canonical lowercase form,
		## `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`.
		from_str : Str -> Try(Sql.Uuid, [InvalidUuid])
		from_str = |t| if (is_uuid(t)) Ok(Uuid.({ text: t })) else Err(InvalidUuid)

		to_str : Sql.Uuid -> Str
		to_str = |Uuid.(u)| u.text

		to_inspect : Sql.Uuid -> Str
		to_inspect = |u| u.to_str()

		## A captured UUID binds as its canonical text.
		encoder_for : Bind.Format -> (Sql.Uuid, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |Uuid.(u), out| Bind.Format.encode_str(u.text, out)

		parser_for : encoding -> (state -> Try({ value : Sql.Uuid, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				if is_uuid(parsed.value) {
					Ok({ value: Uuid.({ text: parsed.value }), rest: parsed.rest })
				} else {
					Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## A typed key: a key column of the table whose row is `t`, stored as a
	## `k`, made by `origin`: `Sql.Generated` (the database makes it, an
	## `identity`) or `Sql.Given` (the app gives it). Programs name it by its
	## aliases: `Sql.Key(t)`, the common form, a generated `I64`;
	## `Sql.GeneratedOf(t, k)`, a generated key of another storage type;
	## `Sql.KeyOf(t, k)`, a given key (`Sql.KeyOf(t, Str)`,
	## `Sql.KeyOf(t, Sql.Uuid)`, `Sql.KeyOf(t, I64)`). `Sql.insert_new` takes
	## only a row whose `id` is generated.
	##
	## `t` is the row's nominal type (`Author := { id : Sql.Key(Author), .. }`),
	## or any type that names the table (a marker, `Authors := []`). A key of
	## one table is never another table's key: `p.author == t.id`, with `t` of
	## the wrong table, is a type error, and a `references` to the wrong table
	## stops the build at `done()`.
	##
	## The SQL form is the storage type's: the same column type, the same
	## placeholder, the same text in a lambda. A key is not a
	## number: `Sql.Key.of(1)` makes one from a literal, and `k.value()`
	## gives the stored value back (for an HTTP path, a log, a test).
	Keyed(t, k, origin) := k.{

		## The key of a stored value: `Sql.Key.of(7)`, also in a lambda.
		of : k -> Sql.Keyed(t, k, origin)
		of = |v| Keyed.(v)

		## The stored value.
		value : Sql.Keyed(t, k, origin) -> k
		value = |Keyed.(v)| v

		## `==`, also in a lambda: the stored values compared.
		is_eq : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> Bool where [k.is_eq : k, k -> Bool]
		is_eq = |Keyed.(a), Keyed.(b)| a == b

		## The order of the stored values, also in a lambda (keyset pages:
		## `p.id > after`).
		is_lt : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> Bool where [k.is_lt : k, k -> Bool]
		is_lt = |Keyed.(a), Keyed.(b)| a < b

		is_lte : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> Bool where [k.is_lte : k, k -> Bool]
		is_lte = |Keyed.(a), Keyed.(b)| a <= b

		is_gt : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> Bool where [k.is_gt : k, k -> Bool]
		is_gt = |Keyed.(a), Keyed.(b)| a > b

		is_gte : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> Bool where [k.is_gte : k, k -> Bool]
		is_gte = |Keyed.(a), Keyed.(b)| a >= b

		## The order of the stored values, for `List.sort_by` in Roc and the
		## `sort_by` of a nested list.
		order_relative_to : Sql.Keyed(t, k, origin), Sql.Keyed(t, k, origin) -> [Before, Same, After] where [k.order_relative_to : k, k -> [Before, Same, After]]
		order_relative_to = |Keyed.(a), Keyed.(b)| a.order_relative_to(b)

		## For `Dict` and `Set` keys, and `Sql.group_children`.
		to_hash : Sql.Keyed(t, k, origin), Hasher -> Hasher where [k.to_hash : k, Hasher -> Hasher]
		to_hash = |Keyed.(a), h| a.to_hash(h)

		## The stored value's text.
		to_inspect : Sql.Keyed(t, k, origin) -> Str
		to_inspect = |Keyed.(v)| Str.inspect(v)

		## A captured key binds as its stored value; a result column decodes
		## as one.
		encoder_for : _

		## Written by hand, not derived: with the derived parser, a build of
		## an app that reads a row whose own key names it and that has another
		## key crashes the compiler.
		parser_for : encoding -> (state -> Try({ value : Sql.Keyed(t, k, origin), rest : state }, err))
			where [k.parser_for : encoding -> (state -> Try({ value : k, rest : state }, err))]
		parser_for = |encoding| {
			K : k
			inner = K.parser_for(encoding)
			|state| {
				r = inner(state)?
				Ok({ value: Keyed.(r.value), rest: r.rest })
			}
		}
	}

	## The origin of a key that the database makes (`identity`).
	Generated := []

	## The origin of a key that the app gives (`primary_key`).
	Given := []

	## A key that the database makes, stored as an `I64`: the common form.
	Key(t) : Sql.Keyed(t, I64, Sql.Generated)

	## A key that the database makes, stored as a `k`: an `I32`, an `I16` or a
	## `Sql.Uuid` (`Def.identity`). The `I64` one is `Sql.Key(t)`.
	GeneratedOf(t, k) : Sql.Keyed(t, k, Sql.Generated)

	## A key that the app gives, stored as a `k`.
	KeyOf(t, k) : Sql.Keyed(t, k, Sql.Given)

	## An exact decimal number of any size, with its scale (`1.50` keeps two
	## places), as PostgreSQL's `NUMERIC`. Stored as `NUMERIC` (any precision),
	## or `NUMERIC(p, s)` with `Def.numeric`. For money and other values where
	## `Dec`'s 18 places or 20 integer digits do not fit. In a lambda: `+`, `-`,
	## `*`, unary `-`, the comparisons and `round_to`, with PostgreSQL's scales,
	## so plain Roc gives what the database gives; there is no `/`.
	##
	## On DuckDB, MySQL and SQL Server a column needs `Def.numeric` and is
	## `DECIMAL(p, s)` (precision at most 38; MySQL 65 and scale 30), and a
	## captured value is bound in the engine's widest form (`DECIMAL(38, 18)`;
	## MySQL `DECIMAL(65, 30)`): a value that does not fit is a `Bind` error,
	## never rounded. Some operations have no exact form there
	## and stop the build: `*` on MySQL; `+`, `-`, `*` and `round_to` on SQL
	## Server. SQLite has no exact decimal type: refused.
	Numeric :: { value : Decimal }.{

		## The number from its text, `-12.340`: a sign, digits, a point.
		## An exponent (`1e3`), `NaN` and `Infinity` are refused.
		from_str : Str -> Try(Sql.Numeric, [InvalidNumeric(Str)])
		from_str = |t| Decimal.from_str(t).map_ok(|d| Numeric.({ value: d }))

		## The canonical text, every place of the scale kept: `-12.340`.
		to_str : Sql.Numeric -> Str
		to_str = |Numeric.(x)| x.value.to_str()

		## An integer, scale 0.
		from_i64 : I64 -> Sql.Numeric
		from_i64 = |i| Numeric.({ value: Decimal.from_i64(i) })

		## A `Dec`, with the places `Dec.to_str` writes (`1.5`, not `1.500000000000000000`).
		from_dec : Dec -> Sql.Numeric
		from_dec = |x| Numeric.({ value: Decimal.from_dec(x) })

		## As a `Dec`, rounded to 18 places; `OutOfRange` when it does not fit.
		to_dec : Sql.Numeric -> Try(Dec, [OutOfRange])
		to_dec = |Numeric.(x)| x.value.to_dec()

		## The places after the point: 2 for `1.50`.
		scale : Sql.Numeric -> U64
		scale = |Numeric.(x)| x.value.scale()

		## `+`: the scale is the larger of the two.
		plus : Sql.Numeric, Sql.Numeric -> Sql.Numeric
		plus = |Numeric.(a), Numeric.(b)| Numeric.({ value: a.value.plus(b.value) })

		## `-`: the scale is the larger of the two.
		minus : Sql.Numeric, Sql.Numeric -> Sql.Numeric
		minus = |Numeric.(a), Numeric.(b)| Numeric.({ value: a.value.minus(b.value) })

		## `*`, exact: the scale is the sum of the two.
		times : Sql.Numeric, Sql.Numeric -> Sql.Numeric
		times = |Numeric.(a), Numeric.(b)| Numeric.({ value: a.value.times(b.value) })

		## Unary `-`.
		negate : Sql.Numeric -> Sql.Numeric
		negate = |Numeric.(a)| Numeric.({ value: a.value.negate() })

		## Rounded or padded to `places` places, half away from zero, as
		## PostgreSQL's `round(x, places)`; also in a lambda.
		round_to : Sql.Numeric, U64 -> Sql.Numeric
		round_to = |Numeric.(a), places| Numeric.({ value: a.value.round_to(places) })

		## `==` by value: `1.5 == 1.50`.
		is_eq : Sql.Numeric, Sql.Numeric -> Bool
		is_eq = |Numeric.(a), Numeric.(b)| a.value.compare(b.value) == Eq

		is_lt : Sql.Numeric, Sql.Numeric -> Bool
		is_lt = |Numeric.(a), Numeric.(b)| a.value.compare(b.value) == Lt

		is_lte : Sql.Numeric, Sql.Numeric -> Bool
		is_lte = |Numeric.(a), Numeric.(b)| a.value.compare(b.value) != Gt

		is_gt : Sql.Numeric, Sql.Numeric -> Bool
		is_gt = |Numeric.(a), Numeric.(b)| a.value.compare(b.value) == Gt

		is_gte : Sql.Numeric, Sql.Numeric -> Bool
		is_gte = |Numeric.(a), Numeric.(b)| a.value.compare(b.value) != Lt

		to_inspect : Sql.Numeric -> Str
		to_inspect = |x| x.to_str()

		## A captured number binds as its text, cast to `NUMERIC` (PostgreSQL)
		## or to the dialect's widest `DECIMAL` (`Spec.numeric_any`).
		encoder_for : Bind.Format -> (Sql.Numeric, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |Numeric.(x), out| Bind.Format.encode_str(x.value.to_str(), out)

		## A cell of text (PostgreSQL's `numeric`) or an integer. `NaN` and
		## `Infinity` are `Decode` errors.
		parser_for : encoding -> (state -> Try({ value : Sql.Numeric, rest : state }, err))
			where [encoding.parse_decimal_text : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_decimal_text(encoding, state)?
				match Decimal.from_str(parsed.value) {
					Ok(d) => Ok({ value: Numeric.({ value: d }), rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## A JSON document holding an `a`: `JSONB`, or `TEXT CHECK (json_valid(..))`
	## on SQLite, which needs the capability `json1`. (The name `Sql.Json` is not
	## used: a type named `Json` in `Sql` would shadow the builtin `Json`,
	## a warning that fails every build.) A result column decodes with
	## `Encoding.Json` into the `a`.
	JsonOf(a) :: { value : a }.{

		## The document of a value.
		of : a -> Sql.JsonOf(a)
		of = |v| JsonOf.({ value: v })

		## The value the document holds.
		value : Sql.JsonOf(a) -> a
		value = |JsonOf.(j)| j.value

		## A captured document binds as its JSON text (`Encoding.Json`). A
		## value that JSON cannot write (a NaN or infinite float) is a `Bind`
		## error when the statement runs.
		encoder_for : Bind.Format -> (Sql.JsonOf(a), List(U8) -> Try(List(U8), [])) where [a.Json.Encodable(err)]
		encoder_for = |_| |JsonOf.(j), out| match Json.to_str_try(j.value) {
			Ok(text) => Bind.Format.encode_str(text, out)
			Err(_) => Ok(Bind.Format.encode_refused("a `Sql.JsonOf` value that JSON cannot write (a NaN or an infinite float)", out))
		}

		parser_for : encoding -> (state -> Try({ value : Sql.JsonOf(a), rest : state }, err))
			where [
				encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err),
				encoding.invalid_value : encoding, state -> err,
				a.Json.Parseable([InvalidJson(Str)]),
			]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				parsed = Encoding.parse_str(encoding, state)?
				match Json.parse(parsed.value) {
					Ok(v) => Ok({ value: JsonOf.({ value: v }), rest: parsed.rest })
					Err(_) => Err(Encoding.invalid_value(encoding, state))
				}
			}
		}
	}

	## The column types of the package itself.
	column_types : List(Dialects.ColumnType)
	column_types = [
		{ type: Code.type_id(date_proxy), name: "Sql.Date", sql_type: Date },
		{ type: Code.type_id(time_proxy), name: "Sql.Time", sql_type: Time },
		{ type: Code.type_id(timestamp_proxy), name: "Sql.Timestamp", sql_type: Timestamp },
		{ type: Code.type_id(uuid_proxy), name: "Sql.Uuid", sql_type: Uuid },
		{ type: Code.type_id(json_proxy), name: "Sql.JsonOf", sql_type: Jsonb },
		# Precision 0: `NUMERIC` of any precision; `Def.numeric` sets one (03 R298).
		{ type: Code.type_id(numeric_proxy), name: "Sql.Numeric", sql_type: Numeric({ precision: 0, scale: 0 }) },
	]

	## The column types a config knows: the package's, the dialect's, each plugin's.
	types_of : Sql.Config -> List(Dialects.ColumnType)
	types_of = |cfg| Sql.column_types.concat(cfg.spec().types).concat(cfg.plugins().join_map(|p| p.types))

	## Where one placeholder's value comes from: a captured input of the bound
	## chain, an input that sequencing fixed earlier, or a value a transform asked for.
	Slot : { from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }

	## One statement: its finished text for the one dialect, its placeholders in
	## order, the names of its result columns (empty when it returns no rows),
	## and its kind: `Read` (a `SELECT` or a set operation of the builder),
	## `Write` (every other statement, and `Sql.Unchecked.query` and `execute`,
	## whose text the package cannot see into) or `Script`
	## (`Sql.Unchecked.script`). The runner sends a sequence of reads in one
	## round trip where the driver can.
	Step : { sql : Str, plan : List(Sql.Slot), columns : List(Str), kind : [Read, Write, Script] }

	## What a `Prepared` holds: its steps, the inputs that sequencing fixed
	## (`pre`), the decoder of the replies and the nullable columns it reads
	## (`nullable`, data: a decoder that `ready()` writes is a top-level
	## function with no captures), whether the steps run in one
	## transaction (`atomic()`), and the steps whose text depends on rows that
	## exist only when the program runs (`batches`: an insert of a captured
	## record or list, by step index). Such a step becomes one or more
	## statements when the statement runs, and their replies one reply; its
	## `expand` writes it out, so only a program with such a step holds that
	## code.
	Payload(out) : { steps : List(Sql.Step), pre : List(Code.Value), read : List(Str), List(Dialects.Reply) -> Try(out, Sql.Error), nullable : List(Str), atomic : Bool, batches : List({ step : U64, template : Batch.Template, expand : Batch.Expander }) }

	## What a result type provides so that its rows decode: the derived
	## `parser_for` of the row format, which every record, tuple, `Try(a, [Null])`,
	## union without payloads and column type of this package has. A helper that
	## is generic over the row writes `where [row.Sql.Readable]`.
	row.Readable : where [row.Decode.Readable]

	## A finished statement: text rendered at compile time for the dialect of `db`,
	## its slot plan and its decoder, behind `Box`. The `Box` keeps
	## optimised builds near linear in the number of statements.
	Prepared(db, out) :: Code.Bound(Box(Try(Sql.Payload(out), Sql.Error))).{

		## The statements and their plans, with no connection. An insert of a
		## captured record or list is written out for its rows, as it
		## will run: one statement per run of rows of one shape and per
		## `max_params`, and every placeholder of it reads `Pre(k)`.
		to_sql : Prepared(db, out) -> Try(List(Sql.Step), [Db(Sql.Error)])
		to_sql = |Prepared.(b)| {
			steps = match Box.unbox(b.value()) {
				Ok(p) => expanded(core_of(p), b.inputs()).map_ok(|x| x.payload.steps)
				Err(e) => Err(e)
			}
			steps.map_err(|e| Db(e))
		}

		## The statement itself, or the error that `run!` would return before
		## it sends anything: a refusal on the run-time path (a `Dynamic`
		## statement, whose clauses are joined when the program runs), or
		## captured insert rows that cannot be written out. For a test or a check at
		## start: `expect search(form).checked().is_ok()`.
		checked : Prepared(db, out) -> Try(Prepared(db, out), [Db(Sql.Error)])
		checked = |p| {
			Prepared.(b) = p
			found = match Box.unbox(b.value()) {
				Ok(payload) => expanded(core_of(payload), b.inputs()).map_ok(|_| p)
				Err(e) => Err(e)
			}
			found.map_err(|e| Db(e))
		}

		## The values of each step's placeholders, in order, bound as `run!` binds
		## them, with no connection. A value a transform asks for
		## (`with_extra`) is not here, so a statement that needs one is a `Bind`
		## error; `params_with` takes those values.
		params : Prepared(Sql.Db(d, c), out) -> Try(List(List(Dialects.Param)), [Db(Sql.Error)]) where [d.Sql.Dialect]
		params = |p| p.params_with([])

		## As `params`, with the values that transforms ask for by name, as a
		## connection holds them (`Conn.with_extra`).
		params_with : Prepared(Sql.Db(d, c), out), List({ name : Str, value : Dialects.Param }) -> Try(List(List(Dialects.Param)), [Db(Sql.Error)]) where [d.Sql.Dialect]
		params_with = |Prepared.(b), extras| {
			D : d
			lists = D.sql_config({}).spec().adapter.list_param
			bound = match Box.unbox(b.value()) {
				Ok(p) =>
					match expanded(core_of(p), b.inputs()) {
						Ok(x) => x.payload.steps.map_try(|step| Bind.plan(step.plan, { inputs: x.inputs, pre: x.payload.pre, extras, lists }).map_err(|e| Bind(e)))
						Err(e) => Err(e)
					}
				Err(e) => Err(e)
			}
			bound.map_err(|e| Db(e))
		}

		## The values of the captured inputs, in slot order: what a plan's
		## `Input(k)` reads. A statement that sequencing built (`then`, `all`,
		## `atomic`, `map`) has none: its inputs moved to its plans as `Pre(k)`.
		inputs : Prepared(db, out) -> List(Code.Value)
		inputs = |Prepared.(b)| b.inputs()

		## Two statements: the first's result and the second's. Each keeps its own text. When both only read, they go in one
		## round trip where the driver can (PostgreSQL: one flight, one
		## snapshot). With a write they run one after the other, so the first
		## stays done when the second fails; add `.atomic()` for all or
		## nothing, which is also one round trip on PostgreSQL.
		then : Prepared(db, a), Prepared(db, b) -> Prepared(db, (a, b))
		then = |Prepared.(x), Prepared.(y)| {
			both = match (Box.unbox(x.value()), Box.unbox(y.value())) {
				(Ok(p), Ok(q)) => Ok(sequenced(p, x.inputs(), q, y.inputs(), |a, b| (a, b)))
				(Err(e), _) | (_, Err(e)) => Err(e)
			}
			Prepared.(Code.Bound.of(Box.box(both)))
		}

		## The steps in one transaction: any failure rolls all of them back.
		## A sequence that holds an atomic statement runs in one
		## transaction as a whole. With a driver that has `run_all!`
		## (PostgreSQL) the steps go in one round trip, as one implicit
		## transaction; else the runner sends `BEGIN`, the steps, `COMMIT`.
		atomic : Prepared(db, out) -> Prepared(db, out)
		atomic = |Prepared.(x)| Prepared.(Code.Bound.of(Box.box(Box.unbox(x.value()).map_ok(|p| { ..settled(p, x.inputs()), atomic: Bool.True }))))

		## The result, changed by `f` after decoding.
		map : Prepared(db, a), (a -> b) -> Prepared(db, b)
		map = |Prepared.(x), f| Prepared.(
			Code.Bound.of(
				Box.box(
					Box.unbox(x.value()).map_ok(
						|p| {
							q = settled(p, x.inputs())
							read = q.read
							{ steps: q.steps, pre: q.pre, atomic: q.atomic, batches: q.batches, read: |nullable, replies| read(nullable, replies).map_ok(f), nullable: q.nullable }
						},
					),
				),
			),
		)
	}

	## Several statements of one result type: each one's result, in order.
	## As with `then`, statements that all only read go in one
	## round trip where the driver can; with a write they run one after the
	## other (`.atomic()` for all or nothing).
	all : List(Sql.Prepared(db, a)) -> Sql.Prepared(db, List(a))
	all = |items| {
		empty : Try(Sql.Payload(List(a)), Sql.Error)
		empty = Ok({ steps: [], pre: [], read: read_empty, nullable: [], atomic: Bool.False, batches: [] })
		chain = items.fold(
			empty,
			|acc, Prepared.(x)| match (acc, Box.unbox(x.value())) {
				(Ok(p), Ok(q)) => Ok(sequenced(p, [], q, x.inputs(), |xs, v| xs.append(v)))
				(Err(e), _) | (_, Err(e)) => Err(e)
			},
		)
		Prepared.(Code.Bound.of(Box.box(chain)))
	}

	## A page of rows and the number of rows of the whole query: the result of
	## `ready_paged()`.
	Page(a) : { rows : List(a), total : U64 }

	## The two-query form of a nested list, in plain Roc: each
	## parent with its children, the children whose `child_key` equals the
	## parent's `parent_key`. Parents keep their order, and the children of
	## each keep theirs (sort them in the query). A child whose key matches no
	## parent is left out. Read the parents and the children with two
	## statements, then put them together:
	## `Sql.group_children(posts, |p| p.id, comments, |c| c.post)`.
	## A nested list in the query itself (`t.rows(s)..map(..)` in
	## `select_with`) does it in one statement.
	group_children : List(p), (p -> k), List(c), (c -> k) -> List((p, List(c))) where [k.is_eq : k, k -> Bool, k.to_hash : k, Hasher -> Hasher]
	group_children = |parents, parent_key, children, child_key| {
		var $by_key = Dict.empty()
		for c in children {
			k = child_key(c)
			$by_key = $by_key.insert(k, $by_key.get(k).map_ok(|cs| cs.append(c)) ?? [c])
		}
		by_key = $by_key
		parents.map(|p| (p, by_key.get(parent_key(p)) ?? []))
	}

	# -----------------------------------------------------------------------
	# Dynamic statements (05 §3.8, §4.7, §14.2). A clause, a sort key and the
	# start of a dynamic statement are each a bound chain, translated while the
	# compiler runs and holding their own inputs; the program puts them
	# together when it runs. They hold data only (ASTs and inputs, never
	# functions), every step only appends, and `ready()` runs the rendering
	# half of the pipeline (transforms, null lowering, the dialect's renderer)
	# at run time, the same function `ready()` of a static chain runs while the
	# compiler runs.

	## What a clause holds: its condition, whose slot `k` reads input `k` of
	## `held` followed by the clause's bound inputs; whether it is `HAVING`
	## (a clause over grouped rows or an aggregate); and the shape of the query
	## it was written over, which must be the dynamic statement's. Internal.
	ClauseBody : { expr : Ast.Expr, having : Bool, shape : Str, held : List(Code.Value) }

	## What a sort key holds: its orderings for each direction, with the
	## placement of absent values already chosen, and the shape of its
	## query. Internal.
	OrderBody : { asc : List(Ast.Ordering), desc : List(Ast.Ordering), shape : Str }

	## What a dynamic statement holds: where it starts (`start`, evaluated
	## while the compiler ran: the `SELECT`, the shape of its query and the
	## result's nullable columns, for the decoder), the inputs of that chain
	## (`held`, once the first step has moved them there), and the parts
	## appended since, in order, each with its own inputs. A step copies only
	## this small record. Internal.
	##
	## The start of `table.dynamic()` is only the table's name and row type
	## (`TableRows`): that call has no lambda, so it is not a bound chain and
	## may run when the program runs, where building the `SELECT` at each use
	## would copy the builders into every call site. `ready()`
	## builds it, in the one function every use shares.
	DynBody : {
		start : Box({ base : [Select(Ast.Select), TableRows({ schema : Str, name : Str, ty : Box(Code.Ty) })], shape : Str, nullable : List(Str) }),
		held : List(Code.Value),
		parts : List(Sql.DynPart),
	}

	## One part appended to a dynamic statement. Internal.
	DynPart : [
		Filter({ value : Box(Try(Sql.ClauseBody, Str)), inputs : List(Code.Value) }),
		Sort({ value : Box(Sql.OrderBody), inputs : List(Code.Value), desc : Bool }),
		Limit(U64),
		Offset(U64),
	]

	## A condition as a value: `table.clause(|r| ..)`,
	## `query.clause(|r| ..)` or `selected.clause(|o| ..)`, translated while the
	## compiler runs. A captured value is an input of the clause, bound when
	## the statement runs.
	Clause(db, row) :: Code.Bound(Box(Try(Sql.ClauseBody, Str))).{

		## One condition that holds when any of `clauses` holds: their `OR`
		## (Roc's `List.any`, so `any_of([])` holds for no row). Each keeps its
		## own inputs.
		any_of : List(Sql.Clause(db, row)) -> Sql.Clause(db, row)
		any_of = |clauses| Clause.(Code.Bound.of(Box.box(clauses_joined(clauses, Any))))

		## One condition that holds when every one of `clauses` holds: their
		## `AND` (Roc's `List.all`, so `all_of([])` holds for every row). Each
		## keeps its own inputs.
		all_of : List(Sql.Clause(db, row)) -> Sql.Clause(db, row)
		all_of = |clauses| Clause.(Code.Bound.of(Box.box(clauses_joined(clauses, All))))

		## The condition that holds where `clause` does not: Roc's `!`, so
		## a test of an absent value keeps Roc's meaning:
		## `negated(t.clause(|p| p.team == Ok("red")))` holds for a row with
		## no team.
		negated : Sql.Clause(db, row) -> Sql.Clause(db, row)
		negated = |Clause.(c)| {
			body = match Box.unbox(c.value()) {
				Ok(b) => Ok({ ..b, expr: Not(b.expr), held: b.held.concat(c.inputs()) })
				Err(why) => Err(why)
			}
			Clause.(Code.Bound.of(Box.box(body)))
		}
	}

	## A sort key as a value: `table.order(|r| ..)`. Its direction is
	## an argument of `Dynamic.order`, chosen when the program runs.
	Order(db, row) :: Code.Bound(Box(Sql.OrderBody))

	## A statement that the program completes when it runs:
	## `table.dynamic()`, `query.dynamic()` or `selected.dynamic()`, evaluated
	## while the compiler runs, then `filter`, `order`, `limit` and `offset`,
	## then `ready()` or `ready_paged()`, which render it for the dialect of
	## `db`. A clause or sort key must be written over the same query as the
	## statement (a table's, or the same join written again); another query's
	## is an `Unsupported` error of the finished statement.
	Dynamic(db, row) :: Code.Bound(Box(Sql.DynBody)).{

		## `WHERE` (or `HAVING`, for a clause over groups) this clause too.
		filter : Sql.Dynamic(db, row), Sql.Clause(db, row) -> Sql.Dynamic(db, row)
		filter = |Dynamic.(d), Clause.(c)| Dynamic.(dyn_filtered(Box.box(d), Box.box(c)))

		## `ORDER BY` this key too, after the keys before it.
		order : Sql.Dynamic(db, row), Sql.Order(db, row), [Asc, Desc] -> Sql.Dynamic(db, row)
		order = |Dynamic.(d), Order.(o), direction| Dynamic.(dyn_sorted(Box.box(d), Box.box(o), direction))

		## `LIMIT`, bound as a parameter when the statement runs. It replaces
		## any limit before it.
		limit : Sql.Dynamic(db, row), U64 -> Sql.Dynamic(db, row)
		limit = |Dynamic.(d), n| Dynamic.(dyn_bounded(Box.box(d), Limit(n)))

		## `OFFSET`, bound as a parameter. It replaces any offset before it.
		offset : Sql.Dynamic(db, row), U64 -> Sql.Dynamic(db, row)
		offset = |Dynamic.(d), n| Dynamic.(dyn_bounded(Box.box(d), Offset(n)))

		## The finished statement, rendered now, when the program runs, for the
		## dialect of `db`, with its transforms and null lowering, as a static
		## chain's `ready()` renders it while the compiler runs.
		ready : Sql.Dynamic(Sql.Db(d, c), row) -> Sql.Prepared(Sql.Db(d, c), List(row)) where [d.Sql.Dialect, row.Sql.Readable]
		ready = |dy| Prepared.(dyn_ready(Box.box(dy)))

		## A page and its total: the statement and
		## `SELECT COUNT(*)` over it without its `ORDER BY`, `LIMIT` and
		## `OFFSET`, sharing one input list.
		ready_paged : Sql.Dynamic(Sql.Db(d, c), row) -> Sql.Prepared(Sql.Db(d, c), Sql.Page(row)) where [d.Sql.Dialect, row.Sql.Readable]
		ready_paged = |dy| Prepared.(dyn_ready_paged(Box.box(dy)))

		## The first row, or `NotFound` when there is none, as `Query.ready_one`:
		## `LIMIT 1` (a placeholder) unless the statement has a
		## limit of its own.
		ready_one : Sql.Dynamic(Sql.Db(d, c), row) -> Sql.Prepared(Sql.Db(d, c), Try(row, [NotFound])) where [d.Sql.Dialect, row.Sql.Readable]
		ready_one = |dy| Prepared.(dyn_ready_one(Box.box(dy)))

		## The one row, `NotFound` when there is none, or `MoreThanOne`, as
		## `Query.ready_single`: `LIMIT 2` (a placeholder) unless the
		## statement has a limit of its own.
		ready_single : Sql.Dynamic(Sql.Db(d, c), row) -> Sql.Prepared(Sql.Db(d, c), Try(row, [NotFound, MoreThanOne])) where [d.Sql.Dialect, row.Sql.Readable]
		ready_single = |dy| Prepared.(dyn_ready_single(Box.box(dy)))
	}

	## The decoder of a statement that returns rows of type `row`: the `read`
	## argument of `from_ast` for a hand-built `SELECT` or `RETURNING`.
	read_rows : List(Dialects.Reply) -> Try(List(row), Sql.Error) where [row.Sql.Readable]
	read_rows = |replies| {
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		read_list(Decode.nullable_columns(Code.ty_of(proxy)), replies)
	}

	## The decoder of statements that return no rows: how many rows they
	## changed, summed over the steps.
	read_written : List(Dialects.Reply) -> Try(Sql.Written, Sql.Error)
	read_written = |replies| Ok({ affected: replies.fold(0, |n, r| n + r.affected) })

	## A statement from an AST: the last step of every builder's `ready()`. It runs
	## the plugin transforms, null lowering and the renderer of the dialect that
	## `db` names, and keeps the finished steps, their slot plans and `read`, the
	## decoder. A render error is kept as `Unsupported`, so the value is total;
	## inside a bound chain the translator reports it at compile time.
	##
	## Called directly, it is the escape hatch for a statement the builders cannot
	## express, and the way the package's tests render hand-built ASTs. Its
	## `inputs` are empty: a slot's value is supplied when the statement runs.
	from_ast : Ast.Stmt, (List(Dialects.Reply) -> Try(out, Sql.Error)) -> Sql.Prepared(Sql.Db(d, c), out) where [d.Sql.Dialect]
	from_ast = |stmt, read| {
		D : d
		cfg = D.sql_config({})
		payload = match Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), stmt) {
			Ok(steps) => Ok({ steps, pre: [], read: |_, replies| read(replies), nullable: [], atomic: Bool.False, batches: [] })
			Err(e) => Err(Unsupported(e.message()))
		}
		Prepared.(Code.Bound.of(Box.box(payload)))
	}

	## The escape hatch: SQL text that you write, with its
	## values bound as parameters, and a typed result. The name `Unchecked`
	## shows at each place that uses it, so a reviewer sees where no type
	## checks the text.
	##
	## ```roc
	## adults : Sql.Prepared(Lite, List({ id : I64, name : Str }))
	## adults = Sql.Unchecked.query("SELECT id, name FROM users WHERE age >= ${Int(18)}")
	## ```
	##
	## Each `${..}` is a value (a `Dialect.Param`: `Int`, `Text`, `Real`,
	## `Bool`, `Bytes`, `Null`), never text: it becomes the dialect's own
	## placeholder (`$1`, `?1`, `?`, `@p1`) and is bound when the statement
	## runs. The rows decode into the result type as a builder's rows do: a
	## column of the reply for each field, by name.
	Unchecked :: {}.{

		## One piece of an unchecked statement: SQL text, sent as it is, or a
		## value, bound as a parameter.
		Piece : [Text(Str), Value(Dialects.Param)]

		## The text of an unchecked statement and its values, in order. A string
		## literal is one (`"VACUUM"`), and so is an interpolated one, whose
		## `${..}` are values (`Dialect.Param`), not text. `pieces` makes one
		## from a list, for text that the program builds.
		Raw :: List(Sql.Unchecked.Piece).{

			from_quote : Str -> Try(Sql.Unchecked.Raw, [BadQuotedBytes(Str)])
			from_quote = |text| Ok(Raw.([Text(text)]))

			from_interpolation : List(Str) -> Try((Iter(Dialects.Param) -> Sql.Unchecked.Raw), [InvalidInterpolation(Str)])
			from_interpolation = |segments| Ok(|values| Raw.(interleaved(segments, values.fold([], |acc, v| acc.append(v)))))

			## The pieces, in order.
			to_pieces : Sql.Unchecked.Raw -> List(Sql.Unchecked.Piece)
			to_pieces = |Raw.(ps)| ps
		}

		## An unchecked statement from its pieces: `Text` is written into the
		## statement as it is, so text that comes from outside the program
		## must never be a `Text` piece; give it as a `Value`.
		pieces : List(Sql.Unchecked.Piece) -> Sql.Unchecked.Raw
		pieces = |ps| Raw.(ps)

		## A statement that returns rows, each read as a `row`: a record whose
		## fields name the columns of the reply, as a builder's rows are read.
		## A column that is missing or does not fit its field is a `Decode`
		## error when the statement runs. Before any row is read, two columns
		## of one name are a `Decode` error; when the driver gives the reply's
		## columns (the PostgreSQL drivers; a driver of DuckDB, MySQL or SQL
		## Server can), so are a field with no column and a column
		## whose type the field cannot read, also when there are no rows.
		query : Sql.Unchecked.Raw -> Sql.Prepared(Sql.Db(d, c), List(row)) where [d.Sql.Dialect, row.Sql.Readable]
		query = |raw| {
			D : d
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			x = unchecked_step((D.sql_config({}).spec().placeholder), raw.to_pieces(), result_columns(ty))
			Prepared.(Code.Bound.of(Box.box(Ok({ steps: [x.step], pre: x.pre, read: read_unchecked, nullable: Decode.nullable_columns(ty), atomic: Bool.False, batches: [] }))))
		}

		## Rows read as they come: the column names in order, and
		## each row's cells by name. `columns` is the reply's columns when the
		## driver gives them (PostgreSQL), else the names of the first row
		## (none for a reply with no rows).
		Rows : { columns : List(Str), rows : List(Dialects.Row) }

		## A statement whose rows are read as they come, for an admin page or
		## an export whose columns the program does not know when it is built.
		## Read a cell with `cell`, as text with `cell_text`, or a whole row
		## into a type with `read`.
		##
		## ```roc
		## dump : Sql.Prepared(Pg, Sql.Unchecked.Rows)
		## dump = Sql.Unchecked.rows("SELECT * FROM authors")
		## ```
		rows : Sql.Unchecked.Raw -> Sql.Prepared(Sql.Db(d, c), Sql.Unchecked.Rows) where [d.Sql.Dialect]
		rows = |raw| {
			D : d
			# `*`: the request returns rows, whose columns the statement decides.
			x = unchecked_step((D.sql_config({}).spec().placeholder), raw.to_pieces(), ["*"])
			Prepared.(Code.Bound.of(Box.box(Ok({ steps: [x.step], pre: x.pre, read: read_raw_rows, nullable: [], atomic: Bool.False, batches: [] }))))
		}

		## The cell of the column `name` in a row.
		cell : Dialects.Row, Str -> Try(Dialects.Cell, [NoColumn(Str)])
		cell = |r, name| match r.find_first(|c| c.name == name) {
			Ok(c) => Ok(c.cell)
			Err(_) => Err(NoColumn(name))
		}

		## A cell as text: NULL as "", bytes as `\x` and lowercase hex, numbers
		## and booleans as Roc writes them, a typed value as its text.
		cell_text : Dialects.Cell -> Str
		cell_text = |c| match c {
			Null => ""
			Bool(b) => if (b) "true" else "false"
			Int(n) => n.to_str()
			Real(f) => f.to_str()
			Text(t) => t
			Bytes(bs) => hex_text(bs)
			Typed(x) => x.text
		}

		## One row read into a type, as `query` reads its rows: a column for
		## each field, by name.
		read : Dialects.Row -> Try(row, Sql.Error) where [row.Sql.Readable]
		read = |r| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			Decode.row(r, Decode.nullable_columns(Code.ty_of(proxy))).map_err(decode_error)
		}

		## The text of a script: a string literal, which has no `${..}` (a
		## script has no values), or `Script.from_text(text)` for a text the
		## program reads, such as a fixture file. Never give it text that came
		## from a user.
		Script :: Str.{

			from_quote : Str -> Try(Sql.Unchecked.Script, [BadQuotedBytes(Str)])
			from_quote = |text| Ok(Script.(text))

			## A script from a text the program has, such as a fixture file it read.
			from_text : Str -> Sql.Unchecked.Script
			from_text = |text| Script.(text)

			## The text, as it is sent.
			to_text : Sql.Unchecked.Script -> Str
			to_text = |Script.(text)| text
		}

		## A text of several statements separated by `;`, sent as it is with no
		## values (PostgreSQL's simple protocol: the server splits it, so a `;`
		## in a string or a function body is safe). For seeds, fixtures and
		## dumps. Outside a transaction the statements are one implicit
		## transaction unless the text has its own `BEGIN` and `COMMIT`. A
		## driver whose connection has no `script!` gives `Unsupported`. On
		## the other engines the driver's `script!` sends the text, and the
		## engine's rules apply: SQLite and DuckDB keep the
		## statements before a failure, MySQL commits each DDL statement, and
		## SQL Server runs it as one batch (no `GO`).
		##
		## ```roc
		## seed : Sql.Prepared(Pg, {})
		## seed = Sql.Unchecked.script("INSERT INTO tags VALUES ('a;b'); INSERT INTO tags VALUES ('c')")
		## ```
		script : Sql.Unchecked.Script -> Sql.Prepared(Sql.Db(d, c), {}) where [d.Sql.Dialect]
		script = |text| Prepared.(Code.Bound.of(Box.box(Ok({ steps: [{ sql: text.to_text(), plan: [], columns: [], kind: Script }], pre: [], read: read_unit, nullable: [], atomic: Bool.False, batches: [] }))))

		## A statement that returns no rows, such as DDL or maintenance: the
		## result is how many rows it changed, as the engine counts them.
		execute : Sql.Unchecked.Raw -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
		execute = |raw| {
			D : d
			x = unchecked_step((D.sql_config({}).spec().placeholder), raw.to_pieces(), [])
			Prepared.(Code.Bound.of(Box.box(Ok({ steps: [x.step], pre: x.pre, read: read_written_of, nullable: [], atomic: Bool.False, batches: [] }))))
		}
	}

	# -----------------------------------------------------------------------
	# Reads (05 §3.2 to §3.6, §4.3). Each state is a distinct type, so a clause
	# in the wrong place is a type error (05 §10.2).

	## What every read state holds while its chain runs in the compiler: the
	## config of the dialect, the `SELECT` so far, what the current row means to
	## the translator, the next free table alias, and the presence test of each
	## table an outer join may make absent. Internal: no value of it reaches a
	## program.
	Build : {
		cfg : Sql.Config,
		sel : Ast.Select,
		ev : Translate.Ev,
		next : U64,
		err : List(Str),
		grouped : Bool,
		markers : List({ alias : Str, present : Try(Ast.Expr, Str) }),
	}

	## The start of a read: every column of `table`, under the alias `t1`.
	from : Sql.Table(Sql.Db(d, c), row) -> Sql.Query(Sql.Db(d, c), row) where [d.Sql.Dialect]
	from = |tbl| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		Query.(start(D.sql_config({}), tbl.schema(), tbl.name(), Code.ty_of(proxy), [], 1))
	}

	## A query as a derived table: `SELECT .. FROM (<query>) AS "t1"`. The
	## query's aliases are renumbered so that none is reused.
	from_query : Sql.Selected(db, a) -> Sql.Query(db, a)
	from_query = |inner| {
		proxy : Code.Proxy(a)
		proxy = Code.proxy()
		ty = Code.ty_of(proxy)
		Selected.(b) = inner
		alias = "t1"
		match body_of(b, ty) {
			Ok(stmt) => {
				nested = Translate.renumber(stmt, 2)
				Query.({ ..b, sel: { ..Ast.select, source: Ok(Derived({ body: nested.stmt, alias, lateral: Bool.False })) }, ev: Translate.columns(ty, alias, ""), next: nested.next, err: [], grouped: Bool.False, markers: [] })
			}
			Err(why) => Query.(note(b, why))
		}
	}

	## A common table expression: `WITH "big" AS (<query>)`. The handle names it
	## and gives its row type (02 B3): continue with `.from(handle)`.
	with_cte : Sql.Table(db, a), Sql.Selected(db, a) -> Sql.With(db)
	with_cte = |handle, query| With.({ ctes: [], next: 1, err: [], cfg: Err(None) }).and_cte(handle, query)

	## A recursive CTE: `WITH RECURSIVE "r" AS (<seed> UNION ALL <step>)`, where
	## `step` reads the handle with `Sql.from(handle)`.
	with_recursive : Sql.Table(db, a), Sql.Selected(db, a), Sql.Selected(db, a) -> Sql.With(db)
	with_recursive = |handle, seed, step| {
		proxy : Code.Proxy(a)
		proxy = Code.proxy()
		ty = Code.ty_of(proxy)
		Selected.(s) = seed
		Selected.(t) = step
		match (body_of(s, ty), body_of(t, ty)) {
			(Ok(a), Ok(b)) => {
				first = Translate.renumber(a, 1)
				second = Translate.renumber(b, first.next)
				body = Compound({ op: UnionAll, left: first.stmt, right: second.stmt, order_by: [], limit: Err(None), offset: Err(None) })
				With.({ ctes: [{ name: handle.name(), columns: [], recursive: Bool.True, materialized: Default, body }], next: second.next, err: cte_schema(handle.schema(), handle.name()), cfg: Ok(s.cfg) })
			}
			(Err(why), _) | (_, Err(why)) => With.({ ctes: [], next: 1, err: [why], cfg: Ok(s.cfg) })
		}
	}

	## CTEs being declared. Offers more CTEs (`and_cte`) and the main query
	## (`then_from`). (The natural names `with_cte` and `from` are not used: a method of a
	## type inside `Sql` cannot share a name with an item of `Sql`.)
	With(db) :: { ctes : List(Ast.Cte), next : U64, err : List(Str), cfg : Try(Sql.Config, [None]) }.{
		and_cte : Sql.With(db), Sql.Table(db, a), Sql.Selected(db, a) -> Sql.With(db)
		and_cte = |With.(w), handle, query| {
			proxy : Code.Proxy(a)
			proxy = Code.proxy()
			Selected.(b) = query
			match body_of(b, Code.ty_of(proxy)) {
				Ok(stmt) => {
					nested = Translate.renumber(stmt, w.next)
					With.({ ..w, ctes: w.ctes.append({ name: handle.name(), columns: [], recursive: Bool.False, materialized: Default, body: nested.stmt }), next: nested.next, err: w.err.concat(cte_schema(handle.schema(), handle.name())), cfg: Ok(b.cfg) })
				}
				Err(why) => With.({ ..w, err: w.err.append(why), cfg: Ok(b.cfg) })
			}
		}

		## The main query, reading a CTE (or any table) of this database.
		then_from : Sql.With(db), Sql.Table(db, row) -> Sql.Query(db, row)
		then_from = |With.(w), tbl| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			match w.cfg {
				Ok(cfg) => {
					b = start(cfg, tbl.schema(), tbl.name(), Code.ty_of(proxy), w.ctes, w.next)
					Query.({ ..b, err: w.err })
				}
				Err(_) => crash "Sql.With.from: a WITH with no CTE"
			}
		}
	}

	## A read of rows of type `row`: a table, joined tables (nested pairs), or
	## a derived table. Offers everything.
	Query(db, row) :: Sql.Build.{
		code_primitives = Sql.cut

		## `WHERE`. Several filters are one conjunction.
		filter : Sql.Query(db, row), Code.Binds(Code(row -> Bool), Bind.Format) -> Sql.Query(db, row)
		filter = |Query.(b), code| Query.(add_filter(b, Translate.lowered(code, env_for(b.cfg), [b.ev])))

		## `WHERE`, with the `Sql.Scope` of this query: what a table's `rows(s)`
		## (a subquery) and a plugin function inside the lambda need.
		filter_with : Sql.Query(db, row), Code.Binds(Code((Sql.Scope(db), row -> Bool)), Bind.Format) -> Sql.Query(db, row)
		filter_with = |Query.(b), code| Query.(add_filter(b, Translate.lowered(code, env_for(b.cfg), [Translate.witness, b.ev])))

		## `JOIN .. ON`: the row becomes a pair.
		join : Sql.Query(db, row), Sql.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bind.Format) -> Sql.Query(db, (row, b))
		join = |Query.(q), tbl, code| {
			proxy : Code.Proxy(b)
			proxy = Code.proxy()
			side = side_of(q, tbl.schema(), tbl.name(), Code.ty_of(proxy))
			Query.(joined(q, side, Inner, Translate.lowered(code, env_for(q.cfg), [q.ev, side.ev])))
		}

		## `LEFT JOIN .. ON`: the right side may be absent, `Try(b, [Null])`.
		left_join : Sql.Query(db, row), Sql.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bind.Format) -> Sql.Query(db, (row, Try(b, [Null])))
		left_join = |Query.(q), tbl, code| {
			proxy : Code.Proxy(b)
			proxy = Code.proxy()
			side = side_of(q, tbl.schema(), tbl.name(), Code.ty_of(proxy))
			Query.(joined(q, side, Left, Translate.lowered(code, env_for(q.cfg), [q.ev, side.ev])))
		}

		## `RIGHT JOIN .. ON`: the rows so far may be absent. Needs `right_join`
		## (SQLite 3.39 and newer).
		right_join : Sql.Query(Sql.Db(d, { right_join : {}, ..c }), row), Sql.Table(Sql.Db(d, { right_join : {}, ..c }), b), Code.Binds(Code((row, b -> Bool)), Bind.Format) -> Sql.Query(Sql.Db(d, { right_join : {}, ..c }), (Try(row, [Null]), b))
		right_join = |Query.(q), tbl, code| {
			proxy : Code.Proxy(b)
			proxy = Code.proxy()
			side = side_of(q, tbl.schema(), tbl.name(), Code.ty_of(proxy))
			Query.(joined(q, side, Right, Translate.lowered(code, env_for(q.cfg), [q.ev, side.ev])))
		}

		## `FULL JOIN .. ON`: either side may be absent. Needs `right_join`.
		full_join : Sql.Query(Sql.Db(d, { right_join : {}, ..c }), row), Sql.Table(Sql.Db(d, { right_join : {}, ..c }), b), Code.Binds(Code((row, b -> Bool)), Bind.Format) -> Sql.Query(Sql.Db(d, { right_join : {}, ..c }), (Try(row, [Null]), Try(b, [Null])))
		full_join = |Query.(q), tbl, code| {
			proxy : Code.Proxy(b)
			proxy = Code.proxy()
			side = side_of(q, tbl.schema(), tbl.name(), Code.ty_of(proxy))
			Query.(joined(q, side, Full, Translate.lowered(code, env_for(q.cfg), [q.ev, side.ev])))
		}

		## `CROSS JOIN`.
		cross_join : Sql.Query(db, row), Sql.Table(db, b) -> Sql.Query(db, (row, b))
		cross_join = |Query.(q), tbl| {
			proxy : Code.Proxy(b)
			proxy = Code.proxy()
			side = side_of(q, tbl.schema(), tbl.name(), Code.ty_of(proxy))
			Query.(joined(q, side, Cross, Ok(Translate.witness)))
		}

		## `WHERE key IN (<query>)`: the query yields one column.
		where_in : Sql.Query(db, row), Code.Binds(Code(row -> k), Bind.Format), Sql.Selected(db, k) -> Sql.Query(db, row)
		where_in = |Query.(b), code, sub| {
			proxy : Code.Proxy(k)
			proxy = Code.proxy()
			Selected.(s) = sub
			Query.(in_query(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), body_of(s, Code.ty_of(proxy))))
		}

		## The projection: each field of the result is an output column.
		select : Sql.Query(db, row), Code.Binds(Code(row -> out), Bind.Format) -> Sql.Selected(db, out)
		select = |Query.(b), code| Selected.(adopt(b, Translate.lowered(code, env_for(b.cfg), [b.ev])))

		## The projection, with the `Sql.Scope` of this query, for subqueries
		## (`rows(s)`) in the output.
		select_with : Sql.Query(db, row), Code.Binds(Code((Sql.Scope(db), row -> out)), Bind.Format) -> Sql.Selected(db, out)
		select_with = |Query.(b), code| Selected.(adopt(b, Translate.lowered(code, env_for(b.cfg), [Translate.witness, b.ev])))

		## A projection with window functions: only here is the `Win` witness,
		## so a window function anywhere else is a type error. The
		## lambda also gets the `Sql.Scope` of this query, for subqueries
		## (`rows(s)`) next to the window functions:
		## `select_w(|w, s, p| { r: Sql.rank(w, ..), n: teams.rows(s).len() })`.
		select_w : Sql.Query(db, row), Code((Sql.Win(row), Sql.Scope(db), row -> out)) -> Sql.Selected(db, out)
		select_w = |Query.(b), code| Selected.(adopt(b, Translate.lowered(code, env_for(b.cfg), [Translate.witness, Translate.witness, b.ev])))

		## `GROUP BY`: continue with `aggregate`.
		group_by : Sql.Query(db, row), Code(row -> k) -> Sql.Grouped(db, row, k)
		group_by = |Query.(b), code| match Translate.lowered(code, env_for(b.cfg), [b.ev]) {
			Ok(key) =>
				match Translate.keys(key) {
					Ok(keys) => Grouped.({ b: { ..b, sel: { ..b.sel, group_by: keys } }, key })
					Err(why) => Grouped.({ b: note(b, why), key })
				}
			Err(why) => Grouped.({ b: note(b, why), key: Translate.witness })
		}

		## One row of aggregates over every row: no `GROUP BY`.
		totals : Sql.Query(db, row), Code(List(row) -> out) -> Sql.Selected(db, out)
		totals = |Query.(b), code| Selected.({ ..adopt(b, Translate.lowered(code, env_for(b.cfg), [Translate.group(b.ev)])), grouped: Bool.True })

		## `ORDER BY`. A key that may be absent puts its absent rows first when
		## ascending and last when descending, on every dialect.
		order_by : Sql.Query(db, row), Code(row -> k), [Asc, Desc] -> Sql.Query(db, row)
		order_by = |Query.(b), code, direction| Query.(add_order(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), direction, ByDirection))

		## `ORDER BY .. NULLS FIRST` or `NULLS LAST`: where a key's absent rows go,
		## said explicitly. `order_by(k, Asc)` is
		## `order_by_nulls(k, Asc, NullsFirst)`, and `Desc` is `NullsLast`.
		order_by_nulls : Sql.Query(db, row), Code(row -> k), [Asc, Desc], [NullsFirst, NullsLast] -> Sql.Query(db, row)
		order_by_nulls = |Query.(b), code, direction, nulls| Query.(add_order(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), direction, explicit(nulls)))

		## `LIMIT`: a literal, or a placeholder for a run-time value.
		limit : Sql.Query(db, row), Code(U64) -> Sql.Query(db, row)
		limit = |Query.(b), code| Query.(set_limit(b, Translate.lowered(code, env_for(b.cfg), []), Limit))

		offset : Sql.Query(db, row), Code(U64) -> Sql.Query(db, row)
		offset = |Query.(b), code| Query.(set_limit(b, Translate.lowered(code, env_for(b.cfg), []), Offset))

		union : Sql.Query(db, row), Sql.Query(db, row) -> Sql.Compound(db, row)
		union = |Query.(a), Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			set_op(a, Union, b, Code.ty_of(proxy))
		}

		union_all : Sql.Query(db, row), Sql.Query(db, row) -> Sql.Compound(db, row)
		union_all = |Query.(a), Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			set_op(a, UnionAll, b, Code.ty_of(proxy))
		}

		intersect : Sql.Query(db, row), Sql.Query(db, row) -> Sql.Compound(db, row)
		intersect = |Query.(a), Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			set_op(a, Intersect, b, Code.ty_of(proxy))
		}

		except : Sql.Query(db, row), Sql.Query(db, row) -> Sql.Compound(db, row)
		except = |Query.(a), Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			set_op(a, Except, b, Code.ty_of(proxy))
		}

		## `FOR UPDATE`: needs `row_locks` (PostgreSQL).
		for_update : Sql.Query(Sql.Db(d, { row_locks : {}, ..c }), row) -> Sql.Locked(Sql.Db(d, { row_locks : {}, ..c }), row)
		for_update = |Query.(b)| Locked.({ ..b, sel: { ..b.sel, locks: [{ strength: Update, of: [], wait: Wait }] } })

		## `FOR SHARE`: needs `row_locks`.
		for_share : Sql.Query(Sql.Db(d, { row_locks : {}, ..c }), row) -> Sql.Locked(Sql.Db(d, { row_locks : {}, ..c }), row)
		for_share = |Query.(b)| Locked.({ ..b, sel: { ..b.sel, locks: [{ strength: Share, of: [], wait: Wait }] } })

		## The finished statement, rendered while the compiler runs.
		ready : Sql.Query(db, row) -> Sql.Prepared(db, List(row)) where [row.Sql.Readable]
		ready = |Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(b, ty), Decode.nullable_columns(ty), read_list)
		}

		## The first row, or `NotFound` when there is none: `LIMIT 1`, unless
		## the query has a limit of its own, which it keeps. More rows than one
		## are not an error: the first one in the query's order is the result,
		## so a filter on a unique key gives the row of that key, and
		## `order_by(..).ready_one()` gives the top row.
		ready_one : Sql.Query(db, row) -> Sql.Prepared(db, Try(row, [NotFound])) where [row.Sql.Readable]
		ready_one = |Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(first_only(b), ty), Decode.nullable_columns(ty), read_head)
		}

		## The one row of a read: `Ok(row)`, `Err(NotFound)` when there is none,
		## and `Err(MoreThanOne)` when there are more. It adds `LIMIT 2` unless
		## the chain has a `limit` of its own, so the engine stops at the second
		## row. For a lookup that must find at most one row (a key you believe
		## unique, a join that must not repeat a row); `ready_one` is the first
		## row of any number.
		ready_single : Sql.Query(db, row) -> Sql.Prepared(db, Try(row, [NotFound, MoreThanOne])) where [row.Sql.Readable]
		ready_single = |Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(two_only(b), ty), Decode.nullable_columns(ty), read_single)
		}

		## A page and its total: two statements rendered while
		## the compiler runs, the query and `SELECT COUNT(*)` over the query
		## without its `ORDER BY`, `LIMIT` and `OFFSET`, sharing one input list.
		ready_paged : Sql.Query(db, row) -> Sql.Prepared(db, Sql.Page(row)) where [row.Sql.Readable]
		ready_paged = |Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			paged_of(b.cfg, body_of(b, ty), Decode.nullable_columns(ty), read_paged)
		}

		## A condition over this query's rows as a value: the query
		## (a join, say) is written again in each clause, so the clause's
		## columns are those of the `Dynamic` it filters.
		clause : Sql.Query(db, row), Code.Binds(Code(row -> Bool), Bind.Format) -> Sql.Clause(db, row)
		clause = |Query.(b), code| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			clause_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]))
		}

		## A condition as a value, with the `Sql.Scope` of this query.
		clause_with : Sql.Query(db, row), Code.Binds(Code((Sql.Scope(db), row -> Bool)), Bind.Format) -> Sql.Clause(db, row)
		clause_with = |Query.(b), code| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			clause_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [Translate.witness, b.ev]))
		}

		## A sort key over this query's rows as a value; `Dynamic.order` gives
		## its direction when the program runs.
		order : Sql.Query(db, row), Code(row -> k) -> Sql.Order(db, row)
		order = |Query.(b), code| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			order_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]), ByDirection)
		}

		## A sort key with its absent rows placed explicitly.
		order_nulls : Sql.Query(db, row), Code(row -> k), [NullsFirst, NullsLast] -> Sql.Order(db, row)
		order_nulls = |Query.(b), code, nulls| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			order_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]), explicit(nulls))
		}

		## This query as a statement that the program completes when it runs.
		## The query is evaluated while the compiler runs.
		dynamic : Sql.Query(db, row) -> Sql.Dynamic(db, row)
		dynamic = |Query.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			dynamic_built(b, Code.ty_of(proxy))
		}
	}

	## A query grouped by a key. Offers `aggregate` only.
	Grouped(db, row, k) :: { b : Sql.Build, key : Translate.Ev }.{
		code_primitives = Sql.cut

		## The result of each group, from its key and its rows: `rows.len()` is
		## `COUNT(*)`, `rows.map(..).sum()` is `SUM`, `rows.keep_if(..)` is `FILTER`.
		aggregate : Sql.Grouped(db, row, k), Code((k, List(row) -> out)) -> Sql.Selected(db, out)
		aggregate = |Grouped.(g), code| Selected.({ ..adopt(g.b, Translate.lowered(code, env_for(g.b.cfg), [g.key, Translate.group(g.b.ev)])), grouped: Bool.True })
	}

	## A projected read. Offers `filter` (`HAVING` after an aggregate),
	## `order_by`, `limit`, `offset`, `distinct`, `distinct_on`, set operations
	## and `ready`.
	Selected(db, out) :: Sql.Build.{
		code_primitives = Sql.cut

		## A filter over the result. After `aggregate` or `totals` it is `HAVING`.
		filter : Sql.Selected(db, out), Code.Binds(Code(out -> Bool), Bind.Format) -> Sql.Selected(db, out)
		filter = |Selected.(b), code| Selected.(add_filter(b, Translate.lowered(code, env_for(b.cfg), [b.ev])))

		## A filter over the result, with the `Sql.Scope` of this query.
		filter_with : Sql.Selected(db, out), Code.Binds(Code((Sql.Scope(db), out -> Bool)), Bind.Format) -> Sql.Selected(db, out)
		filter_with = |Selected.(b), code| Selected.(add_filter(b, Translate.lowered(code, env_for(b.cfg), [Translate.witness, b.ev])))

		order_by : Sql.Selected(db, out), Code(out -> k), [Asc, Desc] -> Sql.Selected(db, out)
		order_by = |Selected.(b), code, direction| Selected.(add_order(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), direction, ByDirection))

		order_by_nulls : Sql.Selected(db, out), Code(out -> k), [Asc, Desc], [NullsFirst, NullsLast] -> Sql.Selected(db, out)
		order_by_nulls = |Selected.(b), code, direction, nulls| Selected.(add_order(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), direction, explicit(nulls)))

		limit : Sql.Selected(db, out), Code(U64) -> Sql.Selected(db, out)
		limit = |Selected.(b), code| Selected.(set_limit(b, Translate.lowered(code, env_for(b.cfg), []), Limit))

		offset : Sql.Selected(db, out), Code(U64) -> Sql.Selected(db, out)
		offset = |Selected.(b), code| Selected.(set_limit(b, Translate.lowered(code, env_for(b.cfg), []), Offset))

		## `SELECT DISTINCT`.
		distinct : Sql.Selected(db, out) -> Sql.Selected(db, out)
		distinct = |Selected.(b)| Selected.({ ..b, sel: { ..b.sel, distinct: Distinct } })

		## `SELECT DISTINCT ON (key)`: one row for each value of `key`, a field
		## of the result or a record or tuple of them; absent values are one
		## key. Needs `distinct_on` (PostgreSQL, DuckDB). The `ORDER
		## BY` starts with `key` in `direction`, before every other sort key, as
		## PostgreSQL requires; an `order_by` after it picks the row each key
		## keeps: `.distinct_on(|r| r.author, Asc).order_by(|r| r.at, Desc)`
		## keeps each author's latest row.
		distinct_on : Sql.Selected(Sql.Db(d, { distinct_on : {}, ..c }), out), Code(out -> k), [Asc, Desc] -> Sql.Selected(Sql.Db(d, { distinct_on : {}, ..c }), out)
		distinct_on = |Selected.(b), code, direction| Selected.(set_distinct_on(b, Translate.lowered(code, env_for(b.cfg), [b.ev]), direction))

		union : Sql.Selected(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		union = |Selected.(a), Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			set_op(a, Union, b, Code.ty_of(proxy))
		}

		union_all : Sql.Selected(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		union_all = |Selected.(a), Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			set_op(a, UnionAll, b, Code.ty_of(proxy))
		}

		intersect : Sql.Selected(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		intersect = |Selected.(a), Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			set_op(a, Intersect, b, Code.ty_of(proxy))
		}

		except : Sql.Selected(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		except = |Selected.(a), Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			set_op(a, Except, b, Code.ty_of(proxy))
		}

		ready : Sql.Selected(db, out) -> Sql.Prepared(db, List(out)) where [out.Sql.Readable]
		ready = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(b, ty), Decode.nullable_columns(ty), read_list)
		}

		## The first row, or `NotFound` when there is none, as `Query.ready_one`.
		ready_one : Sql.Selected(db, out) -> Sql.Prepared(db, Try(out, [NotFound])) where [out.Sql.Readable]
		ready_one = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(first_only(b), ty), Decode.nullable_columns(ty), read_head)
		}

		## The one row, `NotFound` when there is none, or `MoreThanOne`, as
		## `Query.ready_single`.
		ready_single : Sql.Selected(db, out) -> Sql.Prepared(db, Try(out, [NotFound, MoreThanOne])) where [out.Sql.Readable]
		ready_single = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(two_only(b), ty), Decode.nullable_columns(ty), read_single)
		}

		## The one row of `totals`, with no list: an aggregate over every row
		## gives exactly one row, also over no rows (`COUNT(*)` is 0, a `SUM`
		## is absent). Only after `totals`: after `aggregate` or `select`, or
		## with a `filter` (`HAVING`), `limit` or `offset` after `totals`, the
		## read can give no row or several, and the build stops; use
		## `ready_one` or `ready` there.
		ready_value : Sql.Selected(db, out) -> Sql.Prepared(db, out) where [out.Sql.Readable]
		ready_value = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(one_total(b), ty), Decode.nullable_columns(ty), read_value)
		}

		## A page and its total.
		ready_paged : Sql.Selected(db, out) -> Sql.Prepared(db, Sql.Page(out)) where [out.Sql.Readable]
		ready_paged = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			paged_of(b.cfg, body_of(b, ty), Decode.nullable_columns(ty), read_paged)
		}

		## A condition over the result as a value. After `aggregate` or
		## `totals` it is a `HAVING` condition, as `filter` is.
		clause : Sql.Selected(db, out), Code.Binds(Code(out -> Bool), Bind.Format) -> Sql.Clause(db, out)
		clause = |Selected.(b), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			clause_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]))
		}

		## A sort key over the result as a value.
		order : Sql.Selected(db, out), Code(out -> k) -> Sql.Order(db, out)
		order = |Selected.(b), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			order_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]), ByDirection)
		}

		## A sort key over the result with its absent rows placed explicitly.
		order_nulls : Sql.Selected(db, out), Code(out -> k), [NullsFirst, NullsLast] -> Sql.Order(db, out)
		order_nulls = |Selected.(b), code, nulls| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			order_built(b, Code.ty_of(proxy), Translate.lowered(code, env_for(b.cfg), [b.ev]), explicit(nulls))
		}

		## This projection as a statement that the program completes when it runs.
		dynamic : Sql.Selected(db, out) -> Sql.Dynamic(db, out)
		dynamic = |Selected.(b)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			dynamic_built(b, Code.ty_of(proxy))
		}
	}

	## A set operation. Both arms have one record type, so the output
	## columns line up by name. Offers more set operations, `order_by` over the
	## output columns, `limit`, `offset` and `ready`.
	Compound(db, out) :: { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }.{
		code_primitives = Sql.cut

		union : Sql.Compound(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		union = |Compound.(c), Selected.(s)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			nest_compound(c, Union, s, Code.ty_of(proxy))
		}

		union_all : Sql.Compound(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		union_all = |Compound.(c), Selected.(s)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			nest_compound(c, UnionAll, s, Code.ty_of(proxy))
		}

		intersect : Sql.Compound(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		intersect = |Compound.(c), Selected.(s)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			nest_compound(c, Intersect, s, Code.ty_of(proxy))
		}

		except : Sql.Compound(db, out), Sql.Selected(db, out) -> Sql.Compound(db, out)
		except = |Compound.(c), Selected.(s)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			nest_compound(c, Except, s, Code.ty_of(proxy))
		}

		## `ORDER BY` an output column (names only).
		order_by : Sql.Compound(db, out), Code(out -> k), [Asc, Desc] -> Sql.Compound(db, out)
		order_by = |Compound.(c), code, direction| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			names = Translate.columns(Code.ty_of(proxy), "", "")
			Compound.(compound_order(c, Translate.lowered(code, env_for(c.cfg), [names]), direction, ByDirection))
		}

		order_by_nulls : Sql.Compound(db, out), Code(out -> k), [Asc, Desc], [NullsFirst, NullsLast] -> Sql.Compound(db, out)
		order_by_nulls = |Compound.(c), code, direction, nulls| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			names = Translate.columns(Code.ty_of(proxy), "", "")
			Compound.(compound_order(c, Translate.lowered(code, env_for(c.cfg), [names]), direction, explicit(nulls)))
		}

		limit : Sql.Compound(db, out), Code(U64) -> Sql.Compound(db, out)
		limit = |Compound.(c), code| Compound.(compound_limit(c, Translate.lowered(code, env_for(c.cfg), []), Limit))

		offset : Sql.Compound(db, out), Code(U64) -> Sql.Compound(db, out)
		offset = |Compound.(c), code| Compound.(compound_limit(c, Translate.lowered(code, env_for(c.cfg), []), Offset))

		ready : Sql.Compound(db, out) -> Sql.Prepared(db, List(out)) where [out.Sql.Readable]
		ready = |Compound.(c)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ready_of(c.cfg, c.body.map_ok(|x| Compound(x)), Decode.nullable_columns(Code.ty_of(proxy)), read_list)
		}

		## The first row, or `NotFound` when there is none, as `Query.ready_one`.
		ready_one : Sql.Compound(db, out) -> Sql.Prepared(db, Try(out, [NotFound])) where [out.Sql.Readable]
		ready_one = |Compound.(c)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ready_of(c.cfg, c.body.map_ok(|x| Compound(first_of_compound(x))), Decode.nullable_columns(Code.ty_of(proxy)), read_head)
		}

		## The one row, `NotFound` when there is none, or `MoreThanOne`, as
		## `Query.ready_single`.
		ready_single : Sql.Compound(db, out) -> Sql.Prepared(db, Try(out, [NotFound, MoreThanOne])) where [out.Sql.Readable]
		ready_single = |Compound.(c)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ready_of(c.cfg, c.body.map_ok(|x| Compound(two_of_compound(x))), Decode.nullable_columns(Code.ty_of(proxy)), read_single)
		}

		## A page and its total.
		ready_paged : Sql.Compound(db, out) -> Sql.Prepared(db, Sql.Page(out)) where [out.Sql.Readable]
		ready_paged = |Compound.(c)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			paged_of(c.cfg, c.body.map_ok(|x| Compound(x)), Decode.nullable_columns(Code.ty_of(proxy)), read_paged)
		}
	}

	## A read with a row lock. Offers the wait policy and `ready`.
	Locked(db, row) :: Sql.Build.{

		## `SKIP LOCKED`.
		skip_locked : Sql.Locked(db, row) -> Sql.Locked(db, row)
		skip_locked = |Locked.(b)| Locked.({ ..b, sel: { ..b.sel, locks: b.sel.locks.map(|l| { ..l, wait: SkipLocked }) } })

		## `NOWAIT`.
		nowait : Sql.Locked(db, row) -> Sql.Locked(db, row)
		nowait = |Locked.(b)| Locked.({ ..b, sel: { ..b.sel, locks: b.sel.locks.map(|l| { ..l, wait: NoWait }) } })

		ready : Sql.Locked(db, row) -> Sql.Prepared(db, List(row)) where [row.Sql.Readable]
		ready = |Locked.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(b, ty), Decode.nullable_columns(ty), read_list)
		}

		## The first row, locked, or `NotFound` when there is none, as
		## `Query.ready_one`.
		ready_one : Sql.Locked(db, row) -> Sql.Prepared(db, Try(row, [NotFound])) where [row.Sql.Readable]
		ready_one = |Locked.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(first_only(b), ty), Decode.nullable_columns(ty), read_head)
		}

		## The one row, locked, `NotFound` when there is none, or
		## `MoreThanOne`, as `Query.ready_single`.
		ready_single : Sql.Locked(db, row) -> Sql.Prepared(db, Try(row, [NotFound, MoreThanOne])) where [row.Sql.Readable]
		ready_single = |Locked.(b)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			ready_of(b.cfg, body_of(two_only(b), ty), Decode.nullable_columns(ty), read_single)
		}
	}

	# -----------------------------------------------------------------------
	# Writes (05 §3.7, §4.3, §5.5). A write starts at `Sql.insert`,
	# `insert_new`, `insert_many`, `insert_from`, a target's (`Sql.Into`)
	# `insert`, `insert_many` or `insert_from`, `update`, `update_from`,
	# `delete` or `delete_using`, and ends in `ready()`, rendered while the compiler runs
	# as a read is. The rows of an insert, when they exist only when the
	# program runs, are written out then (`Batch`).

	## A row into the table: `INSERT .. VALUES`. The row is the table's whole
	## row, its key too: for a table with no generated key, and for a composite
	## key; a row whose key `id` the database makes is
	## `insert_new`. A captured record binds each field; a `?:` field it
	## leaves out gets the column's default (`DEFAULT`, or the column left out
	## on SQLite).
	insert : Sql.Table(Sql.Db(d, c), row), Code.Binds(Code(row), Bind.Format) -> Sql.Insert(Sql.Db(d, c), row) where [d.Sql.Dialect]
	insert = |tbl, code| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		Insert.(inserted(D.sql_config({}), tbl.schema(), tbl.name(), code, Code.ty_of(proxy), Bool.False))
	}

	## A row whose key `id` the database makes: the table's row less `id`.
	## `Sql.insert_new(orders, { customer: c, qty: 2 })`;
	## `.returning_one(|o| o.id)` gives the new key. The key is a generated
	## one (`Sql.Key(t)`, `Sql.GeneratedOf(t, k)`). A key that the app gives
	## (`Sql.KeyOf(t, k)`), a plain `id : I64` and a table with no field `id`
	## are type errors here: use `insert`, or a target of `without`.
	insert_new : Sql.Table(Sql.Db(d, c), { id : Sql.Keyed(t, k, Sql.Generated), ..new }), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(Sql.Db(d, c), { id : Sql.Keyed(t, k, Sql.Generated), ..new }) where [d.Sql.Dialect]
	insert_new = |tbl, code| {
		D : d
		# The columns are the reflected row less `id`, not a proxy of `new`:
		# that one reflects the whole row in this function form (25 F-25.3,
		# 03 R503).
		proxy : Code.Proxy({ id : Sql.Keyed(t, k, Sql.Generated), ..new })
		proxy = Code.proxy()
		w = inserted(D.sql_config({}), tbl.schema(), tbl.name(), code, without_field(Code.ty_of(proxy), "id"), Bool.False)
		# The proxy reflects a record. The table's own reflection keeps the
		# nominal row, so it can tell the row's own key from a key of
		# another row (27 F-27.7).
		Table.(t) = tbl
		Insert.(given_key_refused(w, tbl.name(), Box.unbox(t.ty)))
	}

	## Rows into the table, in one statement where they fit:
	## `INSERT .. VALUES (..), (..)`. Each row is the table's whole row; rows
	## with no key go through a target (`table.without(..).insert_many(..)`).
	## Rows that leave out different `?:` fields,
	## on SQLite, and rows beyond `max_params` placeholders, become several
	## statements of one transaction, in input order. No rows write nothing.
	insert_many : Sql.Table(Sql.Db(d, c), row), Code.Binds(Code(List(row)), Bind.Format) -> Sql.Insert(Sql.Db(d, c), row) where [d.Sql.Dialect]
	insert_many = |tbl, code| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		Insert.(inserted(D.sql_config({}), tbl.schema(), tbl.name(), code, Code.ty_of(proxy), Bool.True))
	}

	## The rows of a query into the table: `INSERT .. SELECT`. The query's
	## result is the row type, so its columns are the insert's; a query with
	## no key goes through a target (`table.without(..).insert_from(..)`).
	insert_from : Sql.Table(db, row), Sql.Selected(db, row) -> Sql.Insert(db, row)
	insert_from = |tbl, query| {
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		inserted_from(tbl.schema(), tbl.name(), query, Code.ty_of(proxy))
	}

	## `UPDATE .. SET .. WHERE`: the rows for which `test` holds become what
	## `patch` returns. A patch is `row -> row`, written as a record update
	## (`|u| { ..u, name: n }`); only the fields it changes are written.
	update : Sql.Table(Sql.Db(d, c), row), Code.Binds(Code(row -> Bool), Bind.Format), Code.Binds(Code(row -> row), Bind.Format) -> Sql.Update(Sql.Db(d, c), row) where [d.Sql.Dialect]
	update = |tbl, test, patch| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		cfg = D.sql_config({})
		ty = Code.ty_of(proxy)
		env = env_for(cfg)
		filter = Translate.lowered(test, env, [Translate.row("t1", tbl.name())])
		sets = patch_of(patch, Translate.lowered(patch, env, [Translate.row_fields(ty, "t1")]), ty, "t1", "")
		Update.(updated(cfg, tbl.schema(), tbl.name(), "t1", Err(None), filter, sets))
	}

	## `update` with the `Sql.Scope` of the statement in both lambdas, for
	## what only the database knows: `Sql.now(s)` and a table's `rows(s)`.
	##
	## touch = |id| Sql.update_with(posts, |_, p| p.id == id, |s, p| { ..p, edited: Sql.now(s) })
	update_with : Sql.Table(Sql.Db(d, c), row), Code.Binds(Code((Sql.Scope(Sql.Db(d, c)), row -> Bool)), Bind.Format), Code.Binds(Code((Sql.Scope(Sql.Db(d, c)), row -> row)), Bind.Format) -> Sql.Update(Sql.Db(d, c), row) where [d.Sql.Dialect]
	update_with = |tbl, test, patch| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		cfg = D.sql_config({})
		ty = Code.ty_of(proxy)
		env = env_for(cfg)
		filter = Translate.lowered(test, env, [Translate.witness, Translate.row("t1", tbl.name())])
		sets = patch_of(patch, Translate.lowered(patch, env, [Translate.witness, Translate.row_fields(ty, "t1")]), ty, "t1", "")
		Update.(updated(cfg, tbl.schema(), tbl.name(), "t1", Err(None), filter, sets))
	}

	## `UPDATE .. FROM`: each row of the table and a row of `other` for which
	## `test` holds; the row becomes what `patch` returns, reading both. When
	## several rows of `other` match one row, the engine uses one of them.
	update_from : Sql.Table(Sql.Db(d, c), row), Sql.Table(Sql.Db(d, c), other), Code.Binds(Code((row, other -> Bool)), Bind.Format), Code.Binds(Code((row, other -> row)), Bind.Format) -> Sql.Update(Sql.Db(d, c), row) where [d.Sql.Dialect]
	update_from = |tbl, other, test, patch| {
		D : d
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		other_proxy : Code.Proxy(other)
		other_proxy = Code.proxy()
		cfg = D.sql_config({})
		ty = Code.ty_of(proxy)
		env = env_for(cfg)
		# The target is unaliased, named by its table (12 F-5.7).
		me = tbl.name()
		filter = Translate.lowered(test, env, [Translate.row(me, me), Translate.row("t2", other.name())])
		sets = patch_of(patch, Translate.lowered(patch, env, [Translate.row_fields(ty, me), Translate.row_fields(Code.ty_of(other_proxy), "t2")]), ty, me, "")
		Update.(updated(cfg, tbl.schema(), me, me, Ok(Table({ schema: other.schema(), name: other.name(), alias: "t2" })), filter, sets))
	}

	## `DELETE .. WHERE`: the rows for which `test` holds.
	delete : Sql.Table(Sql.Db(d, c), row), Code.Binds(Code(row -> Bool), Bind.Format) -> Sql.Delete(Sql.Db(d, c), row) where [d.Sql.Dialect]
	delete = |tbl, test| {
		D : d
		cfg = D.sql_config({})
		filter = Translate.lowered(test, env_for(cfg), [Translate.row("t1", tbl.name())])
		Delete.(deleted(cfg, tbl.schema(), tbl.name(), Err(None), filter))
	}

	## A joined delete: the rows of the table for which some row of `other`
	## makes `test` hold. It renders `DELETE .. WHERE EXISTS (..)` on every
	## dialect.
	delete_using : Sql.Table(Sql.Db(d, c), row), Sql.Table(Sql.Db(d, c), other), Code.Binds(Code((row, other -> Bool)), Bind.Format) -> Sql.Delete(Sql.Db(d, c), row) where [d.Sql.Dialect]
	delete_using = |tbl, other, test| {
		D : d
		cfg = D.sql_config({})
		filter = Translate.lowered(test, env_for(cfg), [Translate.row("t1", tbl.name()), Translate.row("t2", other.name())])
		Delete.(deleted(cfg, tbl.schema(), tbl.name(), Ok(Table({ schema: other.schema(), name: other.name(), alias: "t2" })), filter))
	}

	## What a write holds while its chain runs in the compiler: the config, the
	## statement so far, and where an insert's rows come from (`Captured`: a
	## record or list the program has only when it runs). Internal.
	Write : {
		cfg : Sql.Config,
		stmt : Ast.Stmt,
		rows : [Fixed, Captured({ source : U64, many : Bool, fields : List({ name : Str, index : U64, optional : Bool, ty : Ast.SqlType }) })],
		err : List(Str),
	}

	## An insert. Offers the conflict clauses, `returning` and `ready`.
	Insert(db, row) :: Sql.Write.{
		code_primitives = Sql.cut

		## `ON CONFLICT (key) DO UPDATE`: a row whose `key` (a column, or a record
		## or tuple of columns, with a unique index) is taken becomes what
		## `patch` returns. `patch` reads the row there (`old`) and the row the
		## insert proposed (`new`, SQL's `excluded`); only changed fields are written.
		## Needs `on_conflict` (MySQL has no upsert with a conflict target).
		on_conflict : Sql.Insert(Sql.Db(d, { on_conflict : {}, ..c }), row), Code(row -> k), Code.Binds(Code((row, row -> row)), Bind.Format) -> Sql.Insert(Sql.Db(d, { on_conflict : {}, ..c }), row)
		on_conflict = |Insert.(w), key, patch| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			env = env_for(w.cfg)
			target = conflict_target(key, Translate.lowered(key, env, [Translate.row_fields(ty, "t1")]))
			sets = patch_of(patch, Translate.lowered(patch, env, [Translate.row_fields(ty, "t1"), Translate.row_fields(ty, "excluded")]), ty, "t1", "; to keep the row there, use `on_conflict_ignore`")
			Insert.(with_conflict(w, target, sets.map_ok(|xs| Set(xs))))
		}

		## `ON CONFLICT (key) DO NOTHING`: a row whose `key` is taken is not written.
		## Needs `on_conflict`.
		on_conflict_ignore : Sql.Insert(Sql.Db(d, { on_conflict : {}, ..c }), row), Code(row -> k) -> Sql.Insert(Sql.Db(d, { on_conflict : {}, ..c }), row)
		on_conflict_ignore = |Insert.(w), key| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			target = conflict_target(key, Translate.lowered(key, env_for(w.cfg), [Translate.row_fields(Code.ty_of(proxy), "t1")]))
			Insert.(with_conflict(w, target, Ok(Nothing)))
		}

		## MySQL's `ON DUPLICATE KEY UPDATE`: a row that a unique
		## key of the table (any of them, not one named key) refuses becomes
		## what `patch` returns. `patch` reads the row there (`old`) and the
		## row the insert proposed (`new`); only changed fields are written.
		## Needs `on_duplicate_key`.
		on_duplicate_key : Sql.Insert(Sql.Db(d, { on_duplicate_key : {}, ..c }), row), Code.Binds(Code((row, row -> row)), Bind.Format) -> Sql.Insert(Sql.Db(d, { on_duplicate_key : {}, ..c }), row)
		on_duplicate_key = |Insert.(w), patch| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			ty = Code.ty_of(proxy)
			sets = patch_of(patch, Translate.lowered(patch, env_for(w.cfg), [Translate.row_fields(ty, "t1"), Translate.row_fields(ty, "excluded")]), ty, "t1", "")
			# No conflict target: the clause fires on any unique key.
			Insert.(with_conflict(w, Ok([]), sets.map_ok(|xs| Set(xs))))
		}

		## `RETURNING`: the written rows, each as `out`. Needs `returning`.
		returning : Sql.Insert(Sql.Db(d, { returning : {}, ..c }), row), Code(row -> out) -> Sql.Returning(Sql.Db(d, { returning : {}, ..c }), out)
		returning = |Insert.(w), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			Returning.(with_returning(w, code, Code.ty_of(proxy)))
		}

		## `RETURNING` for an insert of one row: the written row as `out`, with
		## no list (`Sql.insert(t, x).returning_one(|r| r.id).ready()` gives
		## `Prepared(db, I64)`). Needs `returning`. The build stops when the
		## insert can write another number of rows than one: `insert_many`
		## of a list the program has when it runs, `insert_from`, or
		## `on_conflict_ignore`.
		returning_one : Sql.Insert(Sql.Db(d, { returning : {}, ..c }), row), Code(row -> out) -> Sql.ReturningOne(Sql.Db(d, { returning : {}, ..c }), out)
		returning_one = |Insert.(w), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			ReturningOne.(with_returning(one_insert(w, code), code, Code.ty_of(proxy)))
		}

		## The key that the database made for this row: `RETURNING "id"`
		## (`OUTPUT INSERTED."id"` on SQL Server), on every dialect with no
		## capability. On MySQL, which has no `RETURNING`, the insert and then
		## `SELECT LAST_INSERT_ID()` run as two steps of one `Prepared`, on
		## one session. The build stops for an insert of other than one row. On
		## MySQL it also stops for an insert that gives its own `id`, an
		## upsert, and a key not stored as an integer.
		returning_key : Sql.Insert(Sql.Db(d, c), { id : Sql.Keyed(t, k, Sql.Generated), ..r }) -> Sql.ReturningOne(Sql.Db(d, c), Sql.Keyed(t, k, Sql.Generated))
		returning_key = |Insert.(w)| {
			proxy : Code.Proxy({ id : Sql.Keyed(t, k, Sql.Generated), ..r })
			proxy = Code.proxy()
			ReturningOne.(with_returned_key(w, Code.ty_of(proxy)))
		}

		## The finished statement: how many rows it wrote.
		ready : Sql.Insert(db, row) -> Sql.Prepared(db, Sql.Written)
		ready = |Insert.(w)| write_ready(w, [], read_written_of)
	}

	## An update. Offers `returning` and `ready`.
	Update(db, row) :: Sql.Write.{
		code_primitives = Sql.cut

		## `RETURNING`: the updated rows as the patch left them, each as `out`.
		returning : Sql.Update(Sql.Db(d, { returning : {}, ..c }), row), Code(row -> out) -> Sql.Returning(Sql.Db(d, { returning : {}, ..c }), out)
		returning = |Update.(w), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			Returning.(with_returning(w, code, Code.ty_of(proxy)))
		}

		ready : Sql.Update(db, row) -> Sql.Prepared(db, Sql.Written)
		ready = |Update.(w)| write_ready(w, [], read_written_of)
	}

	## A delete. Offers `returning` and `ready`.
	Delete(db, row) :: Sql.Write.{
		code_primitives = Sql.cut

		## `RETURNING`: the deleted rows, each as `out`.
		returning : Sql.Delete(Sql.Db(d, { returning : {}, ..c }), row), Code(row -> out) -> Sql.Returning(Sql.Db(d, { returning : {}, ..c }), out)
		returning = |Delete.(w), code| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			Returning.(with_returning(w, code, Code.ty_of(proxy)))
		}

		ready : Sql.Delete(db, row) -> Sql.Prepared(db, Sql.Written)
		ready = |Delete.(w)| write_ready(w, [], read_written_of)
	}

	## A write with `RETURNING`. Offers `ready`: the rows, in the order the
	## engine returns them (an insert's: input order).
	Returning(db, out) :: Sql.Write.{
		ready : Sql.Returning(db, out) -> Sql.Prepared(db, List(out)) where [out.Sql.Readable]
		ready = |Returning.(w)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			write_ready(w, Decode.nullable_columns(Code.ty_of(proxy)), read_returned)
		}
	}

	## An insert of one row with `RETURNING` (`returning_one`). Offers
	## `ready`: the one written row, with no list.
	ReturningOne(db, out) :: Sql.Write.{
		ready : Sql.ReturningOne(db, out) -> Sql.Prepared(db, out) where [out.Sql.Readable]
		ready = |ReturningOne.(w)| {
			proxy : Code.Proxy(out)
			proxy = Code.proxy()
			nullable = Decode.nullable_columns(Code.ty_of(proxy))
			if (reads_last_insert_id(w.cfg)) last_insert_id_ready(w, nullable) else write_ready(w, nullable, read_returned_one)
		}
	}

	# -----------------------------------------------------------------------
	# Functions a clause can call that have no Roc builtin of the right type.

	## A nullable column read with `.?` as a nullable value: `Sql.null(u.?bio)`.
	## (`u.?bio` alone is `Try(Str, [MissingField])`, which a result cannot hold.)
	null : Try(a, [MissingField]) -> Try(a, [Null])
	null = |t| t.map_err(|_| Null)

	## `MAX`: absent for no rows, as Roc's `List.max` would be.
	max_of : List(a) -> Try(a, [Null]) where [a.is_lt : a, a -> Bool]
	max_of = |xs| match xs {
		[] => Err(Null)
		[first, .. as rest] => Ok(rest.fold(first, |m, x| if (m < x) x else m))
	}

	## `MIN`: absent for no rows.
	min_of : List(a) -> Try(a, [Null]) where [a.is_lt : a, a -> Bool]
	min_of = |xs| match xs {
		[] => Err(Null)
		[first, .. as rest] => Ok(rest.fold(first, |m, x| if (x < m) x else m))
	}

	## `AVG`, as a float: absent for no rows.
	avg_of : List(a) -> Try(F64, [Null]) where [a.to_f64 : a -> F64]
	avg_of = |xs| match xs {
		[] => Err(Null)
		_ => Ok(xs.fold(0.0, |s, x| s + x.to_f64()) / xs.len().to_f64())
	}

	## `COUNT(DISTINCT ..)`.
	count_distinct : List(a) -> U64 where [a.is_eq : a, a -> Bool]
	count_distinct = |xs| xs.fold([], |seen, x| if (seen.contains(x)) seen else seen.append(x)).len()

	## The functions above have Roc bodies, so a clause can be run as plain Roc
	## too; the translator reads them by name instead (the cut, reifying.md).
	cut : List(Code.PrimId)
	cut = [Code.prim(Sql.null), Code.prim(Sql.max_of), Code.prim(Sql.min_of), Code.prim(Sql.avg_of), Code.prim(Sql.count_distinct)]

	## Window functions. Only `select_w` supplies the `Win` witness.
	Win(row) :: {}

	## The witness of a query's database inside a lambda: `filter_with` and
	## `select_with` give it, and `Table.rows` needs it, so a subquery reads a
	## table of the outer query's database only. No value of it exists outside reified code.
	Scope(db) :: {}

	## The database clock, in UTC: `filter_with(|s, e| e.at <= Sql.now(s))`.
	## It is the time the statement started (on PostgreSQL and DuckDB, the
	## time its transaction started), read by the database, never by the
	## program: `CURRENT_TIMESTAMP` in UTC with the precision of
	## `Sql.Timestamp` (microseconds; milliseconds on SQLite). A lambda that
	## gets a `Sql.Scope` can read it: `filter_with`, `select_with`,
	## `clause_with`, `update_with`. A column's default is `Def.default_now`.
	now : Sql.Scope(db) -> Sql.Timestamp

	## A window: `Sql.over(w).partition(p.author).order_desc(p.score)`. A key
	## that may be absent is placed as `order_by` places it;
	## `order_asc_nulls(k, NullsLast)` and `order_desc_nulls(k, NullsFirst)`
	## say where explicitly.
	Over :: {}.{
		partition : Sql.Over, k -> Sql.Over
		order_asc : Sql.Over, k -> Sql.Over
		order_desc : Sql.Over, k -> Sql.Over
		order_asc_nulls : Sql.Over, k, [NullsFirst, NullsLast] -> Sql.Over
		order_desc_nulls : Sql.Over, k, [NullsFirst, NullsLast] -> Sql.Over
		rows_between : Sql.Over, Sql.Bound, Sql.Bound -> Sql.Over
		range_between : Sql.Over, Sql.Bound, Sql.Bound -> Sql.Over
		groups_between : Sql.Over, Sql.Bound, Sql.Bound -> Sql.Over
		exclude_ties : Sql.Over -> Sql.Over
	}

	## A frame bound, written at the call.
	Bound : [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing]

	over : Sql.Win(row) -> Sql.Over
	row_number : Sql.Win(row), Sql.Over -> I64
	rank : Sql.Win(row), Sql.Over -> I64
	dense_rank : Sql.Win(row), Sql.Over -> I64
	count_over : Sql.Win(row), Sql.Over -> I64

	## The value of the previous row of the window; absent on the first.
	lag : Sql.Win(row), Sql.Over, a -> Try(a, [Null])

	## The value of the next row of the window; absent on the last.
	lead : Sql.Win(row), Sql.Over, a -> Try(a, [Null])

	## The sum over the window frame; 0 for an empty frame.
	sum_over : Sql.Win(row), Sql.Over, a -> a

	## The forms of `Sql`'s own functions, next to the builtins'.
	intrinsics : List({ prim : Code.PrimId, form : Builtins.Form })
	intrinsics = [
		{ prim: Code.prim(Sql.table), form: TableName },
		{ prim: Code.prim(Sql.table_in), form: TableName },
		{ prim: Code.prim(Sql.Table.rows), form: Rows },
		{ prim: Code.prim(Sql.null), form: Null },
		{ prim: Code.prim(Sql.max_of), form: Aggregate(Max) },
		{ prim: Code.prim(Sql.min_of), form: Aggregate(Min) },
		{ prim: Code.prim(Sql.avg_of), form: Aggregate(Avg) },
		{ prim: Code.prim(Sql.count_distinct), form: Aggregate(CountDistinct) },
		{ prim: Code.prim(Sql.over), form: Over },
		{ prim: Code.prim(Sql.Over.partition), form: Partition },
		{ prim: Code.prim(Sql.Over.order_asc), form: OrderBy(Asc) },
		{ prim: Code.prim(Sql.Over.order_desc), form: OrderBy(Desc) },
		{ prim: Code.prim(Sql.Over.order_asc_nulls), form: OrderByNulls(Asc) },
		{ prim: Code.prim(Sql.Over.order_desc_nulls), form: OrderByNulls(Desc) },
		{ prim: Code.prim(Sql.Over.rows_between), form: Frame(Rows) },
		{ prim: Code.prim(Sql.Over.range_between), form: Frame(Range) },
		{ prim: Code.prim(Sql.Over.groups_between), form: Frame(Groups) },
		{ prim: Code.prim(Sql.Over.exclude_ties), form: ExcludeTies },
		{ prim: Code.prim(Sql.row_number), form: Window({ name: "row_number", takes_value: Bool.False, nullable: Bool.False }) },
		{ prim: Code.prim(Sql.rank), form: Window({ name: "rank", takes_value: Bool.False, nullable: Bool.False }) },
		{ prim: Code.prim(Sql.dense_rank), form: Window({ name: "dense_rank", takes_value: Bool.False, nullable: Bool.False }) },
		{ prim: Code.prim(Sql.count_over), form: Window({ name: "count", takes_value: Bool.False, nullable: Bool.False }) },
		{ prim: Code.prim(Sql.lag), form: Window({ name: "lag", takes_value: Bool.True, nullable: Bool.True }) },
		{ prim: Code.prim(Sql.lead), form: Window({ name: "lead", takes_value: Bool.True, nullable: Bool.True }) },
		{ prim: Code.prim(Sql.sum_over), form: SumOver },
		{ prim: Code.prim(Sql.now), form: Now },
	]

	## What the translator reads: the builtins' forms and `Sql`'s.
	prims : List({ prim : Code.PrimId, form : Builtins.Form })
	prims = Builtins.table.concat(Sql.intrinsics).concat(Sql.column_type_prims)

	## The comparisons of the package's column types: `==` of each (its
	## `is_eq`), and the order of a date, a time and a timestamp. The engines
	## order them as Roc does: PostgreSQL by value, SQLite by the fixed-width
	## text the package writes (`YYYY-MM-DD`, `HH:MM:SS.ffffff`,
	## `YYYY-MM-DDTHH:MM:SS.ffffffZ`).
	column_type_prims : List({ prim : Code.PrimId, form : Builtins.Form })
	column_type_prims = [
		{ prim: Code.prim(Sql.Date.is_eq), form: Eq },
		{ prim: Code.prim(Sql.Date.is_lt), form: Lt },
		{ prim: Code.prim(Sql.Date.is_lte), form: Le },
		{ prim: Code.prim(Sql.Date.is_gt), form: Gt },
		{ prim: Code.prim(Sql.Date.is_gte), form: Ge },
		{ prim: Code.prim(Sql.Time.is_eq), form: Eq },
		{ prim: Code.prim(Sql.Time.is_lt), form: Lt },
		{ prim: Code.prim(Sql.Time.is_lte), form: Le },
		{ prim: Code.prim(Sql.Time.is_gt), form: Gt },
		{ prim: Code.prim(Sql.Time.is_gte), form: Ge },
		{ prim: Code.prim(Sql.Timestamp.is_eq), form: Eq },
		{ prim: Code.prim(Sql.Timestamp.is_lt), form: Lt },
		{ prim: Code.prim(Sql.Timestamp.is_lte), form: Le },
		{ prim: Code.prim(Sql.Timestamp.is_gt), form: Gt },
		{ prim: Code.prim(Sql.Timestamp.is_gte), form: Ge },
		{ prim: Code.prim(Sql.Uuid.is_eq), form: Eq },
		# `Sql.Numeric`: PostgreSQL's `numeric` arithmetic has the scales of
		# `Decimal`, so these keep Roc's meaning (03 R299). No `/`.
		{ prim: Code.prim(Sql.Numeric.is_eq), form: Eq },
		{ prim: Code.prim(Sql.Numeric.is_lt), form: Lt },
		{ prim: Code.prim(Sql.Numeric.is_lte), form: Le },
		{ prim: Code.prim(Sql.Numeric.is_gt), form: Gt },
		{ prim: Code.prim(Sql.Numeric.is_gte), form: Ge },
		{ prim: Code.prim(Sql.Numeric.plus), form: Add },
		{ prim: Code.prim(Sql.Numeric.minus), form: Sub },
		{ prim: Code.prim(Sql.Numeric.times), form: Mul },
		{ prim: Code.prim(Sql.Numeric.negate), form: Neg },
	]

	## `Sql.Numeric.round_to` in a lambda: `round(x, places)`, the places as an
	## `INTEGER` (PostgreSQL has no `round(numeric, bigint)`).
	numeric_functions : List(Dialects.Function)
	numeric_functions = [
		{
			prim: Code.prim(Sql.Numeric.round_to),
			name: "Sql.Numeric.round_to",
			lower: |l| match l.args {
				[x, Literal(Int(places))] => Ok(Call({ name: "round", args: [x, Literal(Int(places))], distinct: Bool.False }))
				[x, places] => Ok(Call({ name: "round", args: [x, Cast({ value: places, to: Integer })], distinct: Bool.False }))
				_ => Err("`round_to` takes a number and its places")
			},
		},
	]

	## Opens a connection of database type `db` from a driver: it takes
	## a connection from the driver, then runs the dialect's session statements
	## (`PRAGMA foreign_keys = ON` on SQLite, `SET TimeZone = 'UTC'` on
	## PostgreSQL), then each plugin's `on_connect`.
	##
	## conn : Sql.Conn(Lite)
	## conn = Sql.connect!(SqliteCli.driver(db))?
	connect! : Dialects.Driver => Try(Sql.Conn(Sql.Db(d, c)), [Db(Sql.Error)]) where [d.Sql.Dialect]
	connect! = |driver| {
		D : d
		match open_conn!(driver, D.sql_config({})) {
			Ok(state) => Ok(Conn.(state))
			Err(e) => Err(Db(e))
		}
	}

	## A connection to a database of type `db`: a statement of
	## another database is a type error at `run!`. It holds the values that
	## plugins' transforms ask for (`with_extra`).
	## `sleep!` is the driver's wait between the attempts of a transaction;
	## none when the driver has no `sleep!`.
	Conn(db) :: ConnState.{

		## Runs a statement of the same database and decodes its result: binds
		## each step's placeholders, runs the steps in order (in one
		## transaction when the statement is `atomic()`), and reads the replies.
		## Its error is tagged `Db(..)`, as `tx.run!`'s is, so `?`
		## merges it with the other errors of `main!` or a handler:
		## `rows = conn.run!(q)?`; match it as `Err(Db(Server(Unique(u))))`,
		## or `Err(Db(e)) => Sql.error_text(e)`.
		run! : Conn(db), Sql.Prepared(db, out) => Try(out, [Db(Sql.Error)])
		run! = |Conn.(c), Prepared.(b)| {
			ran = match Box.unbox(b.value()) {
				Err(e) => Err(e)
				Ok(p) => run_payload!(c, p, b.inputs())
			}
			match ran {
				Ok(v) => Ok(v)
				Err(e) => Err(Db(e))
			}
		}

		## The connection with the value a transform asks for under `name`.
		## A plugin wraps it in a typed function, so application
		## code does not spell the name: `Tenancy.scoped(conn, tenant_id)`.
		with_extra : Conn(db), Str, Dialects.Param -> Conn(db)
		with_extra = |Conn.(c), name, value| Conn.({ ..c, extras: c.extras.drop_if(|x| x.name == name).append({ name, value }) })

		## Checks that the connection is alive and not inside a transaction:
		## `Ok({})`, `Err(Busy(InTransaction))` when its session is in one, or
		## the error of the connection (`Connection(..)` after it was lost).
		## With the driver's `status!` (PostgreSQL: one Sync) no statement
		## runs; other drivers run `SELECT 1`. For a health check.
		ping! : Conn(db) => Try({}, [Db(Sql.Error)])
		ping! = |Conn.(c)| conn_ping!(c).map_err(|e| Db(e))

		## The connection, with the statements of `p` prepared on the server under
		## a name: from then on `run!` of a statement with the same text sends only
		## its values (PostgreSQL: Bind and Execute, with no Parse). For a worker
		## that runs one statement many times. `p`'s values only fill the text
		## (an insert of rows has one text per row count). The names last until
		## the session ends; a `Tx` of the returned `Conn` uses them too. A driver
		## without named statements (`prepare!` and `execute_named!`) returns the
		## connection unchanged, and the statements run as before. The steps of
		## an `atomic()` payload or of a sequence of reads go in one flight
		## (`run_all!`), unnamed. Only on `Conn`.
		##
		## ```roc
		## conn2 = conn.prepare!(by_id(0))?
		## for id in ids { _ = conn2.run!(by_id(id))? }
		## ```
		prepare! : Conn(db), Sql.Prepared(db, out) => Try(Conn(db), [Db(Sql.Error)])
		prepare! = |Conn.(c), Prepared.(b)| {
			prepared = match Box.unbox(b.value()) {
				Err(e) => Err(e)
				Ok(p) => prepare_payload!(c, p, b.inputs())
			}
			match prepared {
				Ok(x) => Ok(Conn.(x))
				Err(e) => Err(Db(e))
			}
		}

		## Gives the connection back to the driver.
		close! : Conn(db) => {}
		close! = |Conn.(c)| (c.connection.release!)({})

		## Runs `body!` in one transaction, with application logic between its
		## statements: `BEGIN` in the mode `options` asks for,
		## the body, then `COMMIT`. The body receives a `Tx`, a different type
		## from `Conn` (03 U8): it runs statements with `tx.run!`, and can nest
		## `tx.savepoint!`, but cannot start another transaction.
		##
		## - The body's `Err(Db(e))` or `Err(App(x))` sends `ROLLBACK` and is
		##   the result.
		## - A serialisation failure, a deadlock, `SQLITE_BUSY` or
		##   `SQLITE_BUSY_SNAPSHOT` (at `BEGIN`, in the body, or at `COMMIT`)
		##   rolls back, waits (the driver's `sleep!`, 10 ms doubled per attempt,
		##   at most 1 s), and runs the whole body again, at most `retries` more
		##   times; a retryable failure of the last attempt is
		##   `TooManyRetries(last)`. **A retry runs the body again**, so the
		##   body should do database work only.
		## - A `COMMIT` that the server answers with `ROLLBACK` (PostgreSQL,
		##   after a statement of the body failed and the body went on) is
		##   `Err(Db(RolledBack))`, the same tag as for `atomic()`. It
		##   is not retried.
		## - PostgreSQL aborts the transaction when a statement fails; SQLite
		##   does not. Let any error end the body, or recover in a
		##   `tx.savepoint!`, which behaves the same on both.
		## - A `Conn` captured by the body is not part of the transaction. A
		##   driver that can tell returns `Busy(InTransaction)` for it.
		##
		## ```roc
		## conn.transaction!(
		##     { isolation: Serializable },
		##     |tx| {
		##         balance = tx.run!(balance_of(from))?
		##         if (balance < amount) Err(App(Insufficient)) else tx.run!(move(from, to, amount))
		##     },
		## )
		## ```
		# Generic over the body: kept to the loop and the body's call, so that
		# each use copies little (13 F-6.11). Opening, committing and rolling
		# back are the non-generic `tx_open!`, `tx_commit!` and `tx_rollback!`.
		transaction! : Conn(db), Sql.TxOptions, (Sql.Tx(db) => Try(a, [Db(Sql.Error), App(e)])) => Try(a, [Db(Sql.Error), App(e), TooManyRetries(Sql.Error)])
		transaction! = |Conn.(c), options, body!| {
			# A mode the dialect has no form for fails before `BEGIN` (03 R119).
			mode = match tx_start(c.facts, options) {
				Ok(x) => x
				Err(why) => return Err(Db(Unsupported(why)))
			}
			var $left = options.retries
			var $attempt = 1
			# A placeholder: every pass of the loop sets it.
			var $out = Err(Db(RolledBack))
			var $again = Bool.True
			while $again {
				$again = Bool.False
				step = match tx_open!(c, mode, $attempt) {
					Err(e) => Failed(e)
					Ok(t) =>
						match body!(Tx.(t)) {
							Ok(v) =>
								match tx_commit!(t, mode) {
									Ok({}) => Done(v)
									Err(RolledBack) => Lost
									Err(Failed(e)) => Failed(e)
								}
							Err(Db(e)) => {
								tx_rollback!(t, mode)
								Failed(e)
							}
							Err(App(x)) => {
								tx_rollback!(t, mode)
								Refused(x)
							}
						}
				}
				$out = match step {
					Done(v) => Ok(v)
					Lost => Err(Db(RolledBack))
					Refused(x) => Err(App(x))
					Failed(e) =>
						if !retryable(e) {
							Err(Db(e))
						} else if $left == 0 {
							Err(TooManyRetries(e))
						} else {
							$left = $left - 1
							(c.sleep!)(backoff_ms($attempt))
							$attempt = $attempt + 1
							$again = Bool.True
							Err(TooManyRetries(e))
						}
				}
			}
			$out
		}

		## Applies the migration files that the database does not have, in
		## the order of the list. The first transaction makes the
		## history table `_reify_sql_migration` (`IF NOT EXISTS`) and reads
		## it. Each section of a file is one transaction (`conn.transaction!`,
		## so a busy or serialisation failure runs it again) that takes the
		## runners' lock (PostgreSQL's advisory lock; SQLite's `BEGIN
		## IMMEDIATE`), reads the file's history row again, moves it, and runs
		## the section's statements: a crash between sections goes on at the
		## next one, and a second runner skips what the first did.
		##
		## A SQLite rebuild section turns foreign keys off before
		## its transaction and on after it, on every path; inside, it saves
		## the table's indexes and triggers, runs its statements, drops the
		## old table, renames the new one, makes the indexes and triggers
		## again, and runs `PRAGMA foreign_key_check`: a broken key rolls the
		## section back (`ForeignKeyCheck(table)`).
		##
		## An applied file whose text changed (`Changed`), a file before an
		## applied one (`OutOfOrder`), a squashed file over a part of its
		## files, and a file of another dialect are `Migration` errors, and
		## nothing runs. Only on `Conn`: a migration cannot run inside a
		## transaction body (`Tx` has no `migrate!`).
		# Not generic over the files: `transaction!` is called at one place
		# with one body type (`mig_job!`, a call, 13 F-6.11).
		migrate! : Conn(db), List(Sql.Migration) => Try(Sql.Applied, [Db(Sql.Error)])
		migrate! = |conn, migrations| migrate_files!(conn, migrations).map_err(|e| Db(e))

		## Records the migration file as applied, and runs none of its
		## statements: for a database that already has what the file
		## makes, such as the first plan of a schema that `MigrateCli import`
		## read from it. Check first that the database is the schema
		## (`verify!`). It makes the history table when there is none and
		## writes the file's row in the runners' lock, as `migrate!` records a
		## squashed file. A file already in the history, and a file of another
		## dialect, are `Migration` errors.
		adopt! : Conn(db), Sql.Migration => Try({}, [Db(Sql.Error)])
		adopt! = |conn, file| adopt_file!(conn, file).map_err(|e| Db(e))

		## The differences between a schema and the live database:
		## missing and extra tables, columns and indexes, a column whose type
		## or nullability differs, primary, unique and foreign keys, SQLite's
		## `STRICT`, column defaults and `CHECK`s. It reads the catalog
		## (`pg_catalog`; SQLite's `pragma_table_list`, `pragma_table_xinfo`,
		## `pragma_foreign_key_list`, `pragma_index_list` and `sqlite_schema`;
		## `information_schema` or `sys` on the others). Defaults and checks
		## are compared in a canonical form, since each engine stores them
		## rewritten; a text it cannot read is `NotCompared`, which
		## `Sql.kept_drift` keeps apart from the drift. A
		## column or table that a `KeepData` file kept is reported as extra.
		## For CI after the files are applied, and as a start-up check.
		verify! : Conn(db), List(Sql.Defined(db)) => Try(List(Sql.Drift), [Db(Sql.Error)])
		verify! = |Conn.(c), defs| verify_defs!(c, defs).map_err(|e| Db(e))
	}

	## The options of `conn.transaction!`. Every field has a
	## default, so `{}` is a transaction with up to 3 retries, the server's
	## isolation level, `BEGIN IMMEDIATE` on SQLite, and writes allowed.
	##
	## - `retries`: how many more times a retryable failure (serialisation,
	##   deadlock, busy) runs the body again.
	## - `isolation`: PostgreSQL's level, on `BEGIN`. SQLite is serialisable
	##   and ignores it.
	## - `sqlite_mode`: SQLite's `BEGIN DEFERRED`, `IMMEDIATE` or `EXCLUSIVE`.
	##   PostgreSQL ignores it.
	## - `read_only`: `READ ONLY` on PostgreSQL; `BEGIN DEFERRED` with
	##   `PRAGMA query_only` on SQLite. A write in the body fails on both.
	TxOptions := {
		retries : U64 ?? 3,
		isolation : [Default, ReadCommitted, RepeatableRead, Serializable] ?? Default,
		sqlite_mode : [Deferred, Immediate, Exclusive] ?? Immediate,
		read_only : Bool ?? Bool.False,
	}

	## A connection inside a transaction of `conn.transaction!` (03
	## U8): a different type from `Conn`, so a function can say that it must
	## run in a transaction (`Sql.Tx(db)`), and a transaction cannot be
	## started on it (only `savepoint!` nests).
	Tx(db) :: {
		pinned : Dialects.Pinned,
		extras : List({ name : Str, value : Dialects.Param }),
		facts : Facts,
		depth : U64,
		attempt : U64,
		prepared : List(Named),
	}.{

		## Which attempt of the transaction this is: 1, then 2 after the first
		## retry, and so on. For logs, and for a body that must know that it
		## runs again (a retry runs the whole body).
		attempt : Tx(db) -> U64
		attempt = |Tx.(t)| t.attempt

		## Runs a statement of the same database in the transaction and decodes
		## its result, as `Conn.run!` does. Its error is already tagged `Db(..)`,
		## the tag of a database error in a transaction body (03 U8), so `?`
		## passes it on as it is: `rows = tx.run!(q)?`. A statement that is all
		## or nothing by itself (`atomic()`, or an insert split into several
		## statements) runs inside a savepoint, so it stays all or nothing when
		## the body goes on after its failure; no second `BEGIN` is sent.
		run! : Tx(db), Sql.Prepared(db, out) => Try(out, [Db(Sql.Error)])
		run! = |Tx.(t), Prepared.(b)| match Box.unbox(b.value()) {
			Err(e) => Err(Db(e))
			Ok(p) =>
				match tx_payload!(t, p, b.inputs()) {
					Ok(v) => Ok(v)
					Err(e) => Err(Db(e))
				}
		}

		## Runs `body!` inside a savepoint (`SAVEPOINT`, then `RELEASE`). The
		## body's error sends `ROLLBACK TO` the savepoint, which undoes the
		## body's statements and, on PostgreSQL, makes the transaction usable
		## again; the error is the result, and the transaction goes on.
		## Savepoints nest; each level has its own name (`sp_1`, `sp_2`, ..).
		## Needs `savepoints` (DuckDB has none).
		# Generic over the body: the statements are the non-generic `sp_open!`,
		# `sp_release!` and `sp_undo!` (13 F-6.11).
		savepoint! : Tx(Sql.Db(d, { savepoints : {}, ..c })), (Tx(Sql.Db(d, { savepoints : {}, ..c })) => Try(a, [Db(Sql.Error), App(e)])) => Try(a, [Db(Sql.Error), App(e)])
		savepoint! = |Tx.(t), body!| {
			inner = match sp_open!(t) {
				Ok(x) => x
				Err(e) => return Err(Db(e))
			}
			match body!(Tx.(inner)) {
				Ok(v) =>
					match sp_release!(inner) {
						Ok({}) => Ok(v)
						Err(e) => Err(Db(e))
					}
				Err(x) => {
					sp_undo!(inner)
					Err(x)
				}
			}
		}

		## The transaction with the value a transform asks for under `name`,
		## as `Conn.with_extra`. The transaction starts with the
		## connection's values.
		with_extra : Tx(db), Str, Dialects.Param -> Tx(db)
		with_extra = |Tx.(t), name, value| Tx.({ ..t, extras: t.extras.drop_if(|x| x.name == name).append({ name, value }) })
	}

	## One error type for every phase. Every function that can
	## fail with it returns it tagged, `Try(a, [Db(Sql.Error)])`:
	## `connect!`, `run!`, `transaction!`, `migrate!`, `plan`, `to_sql` and
	## the others. So `?` merges it with an app's own errors, and a match
	## reads `Err(Db(Server(Unique(u))))` or `Err(Db(e)) => Sql.error_text(e)`.
	## A plain tag union: it has no methods; its text is
	## `Sql.error_text(e)`, and what the server said is `s.info()` on the
	## `s` of `Server(s)` (`Dialect.ServerError.info`).
	Error : [
		## Translation or rendering, only on the run-time path.
		Unsupported(Str),

		## The database said no, classified.
		Server(Dialects.ServerError),
		Decode({ column : Str, expected : Str, found : Str }),

		## Also a missing extra.
		Bind({ slot : U64, message : Str }),
		Connection(Str),

		## A time limit: the PostgreSQL drivers give it for SQLSTATE 57014 (a
		## statement timeout or a cancel request), after which the session is
		## usable; the migration runner, for a lock that another runner holds.
		Timeout(Str),
		Protocol(Str),
		Busy([InTransaction, Pool]),
		RolledBack,
		Migration({ name : Str, problem : [Changed, OutOfOrder, Text(Str), Edit, ForeignKeyCheck(Str), Unplanned(List(Str))] }),
		NotFound,
	]

	## The error as text for a log or a message to a developer, one fact
	## per line. A server error's first line names its class and
	## its key, then one line per field that the server gave (`detail`,
	## `hint`, `position`, `context`, `table`, `column`, `data_type`,
	## `constraint`; a name that the first line has is not repeated):
	##
	##     server error 23505 (unique key "users_email_unique"): duplicate key value violates unique constraint "users_email_unique"
	##     detail: Key (email)=(a@b.c) already exists.
	##     table: public.users
	##
	## The labels are fixed English; the server's own text is as it sent it.
	## `Sql.Error` is a plain tag union, so this is a function, not a method:
	## `e.to_str()` does not compile.
	error_text : Sql.Error -> Str
	error_text = |e| error_text_of(e)
}

# ---------------------------------------------------------------------------
# An insert target (25 §3.1, 03 R505, R506). The type is `Sql.Into`; it is
# declared here, outside `Sql`, for the reason of `SqlDef` below: its methods
# have the names of `Sql.insert`, `insert_many` and `insert_from`.

SqlInto(db, row, new) :: { schema : Str, name : Str }.{
	code_primitives = Sql.cut

	## A row of the insert type into the table: `INSERT .. VALUES`, as
	## `Sql.insert`.
	insert : Sql.Into(Sql.Db(d, c), row, new), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(Sql.Db(d, c), row) where [d.Sql.Dialect]
	insert = |SqlInto.(t), code| {
		D : d
		proxy : Code.Proxy(new)
		proxy = Code.proxy()
		Insert.(inserted(D.sql_config({}), t.schema, t.name, code, Code.ty_of(proxy), Bool.False))
	}

	## Rows of the insert type into the table, as `Sql.insert_many`.
	insert_many : Sql.Into(Sql.Db(d, c), row, new), Code.Binds(Code(List(new)), Bind.Format) -> Sql.Insert(Sql.Db(d, c), row) where [d.Sql.Dialect]
	insert_many = |SqlInto.(t), code| {
		D : d
		proxy : Code.Proxy(new)
		proxy = Code.proxy()
		Insert.(inserted(D.sql_config({}), t.schema, t.name, code, Code.ty_of(proxy), Bool.True))
	}

	## The rows of a query, whose result is the insert type, into the
	## table: `INSERT .. SELECT`, as `Sql.insert_from`.
	insert_from : Sql.Into(db, row, new), Sql.Selected(db, new) -> Sql.Insert(db, row)
	insert_from = |SqlInto.(t), query| {
		proxy : Code.Proxy(new)
		proxy = Code.proxy()
		inserted_from(t.schema, t.name, query, Code.ty_of(proxy))
	}
}

# ---------------------------------------------------------------------------
# A table definition (05 §3.1, §4.2). The type is `Sql.Def`; it is declared
# here, outside `Sql`, because a type inside `Sql` cannot have a method with the
# name of an item of `Sql` (`check`, 09 F-2.6).

SqlDef(db, row) :: { cfg : Sql.Config, draft : Schema.Draft }.{
	code_primitives = Sql.cut

	## The table's generated key: `GENERATED BY DEFAULT AS IDENTITY` on
	## PostgreSQL, `INTEGER PRIMARY KEY` on SQLite. It is the
	## primary key; `Sql.insert_new` leaves it out. Its column is an `I64`,
	## `I32` or `I16`, a `Sql.Key(t)`, or a `Sql.GeneratedOf(t, k)` whose `k`
	## is one of them or a `Sql.Uuid`. A UUID key is the primary key with a
	## new UUID as its default (`default_uuid`); MySQL refuses it, because
	## it cannot give the UUID back. `done()` refuses another type, and a key
	## that the app gives (`Sql.KeyOf(t, I64)`).
	identity : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	identity = |SqlDef.(d), code| SqlDef.(with_columns(d, code, "the key of `identity`", |dr, cols| { ..dr, identity: dr.identity.concat(cols) }))

	## As `identity`, and SQLite never gives a key twice: `INTEGER PRIMARY
	## KEY AUTOINCREMENT`. Without it, SQLite may give the key of a deleted
	## last row again. The other dialects never give a key twice, so there
	## it is `identity`.
	identity_never_reused : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	identity_never_reused = |SqlDef.(d), code| SqlDef.(with_columns(d, code, "the key of `identity_never_reused`", |dr, cols| { ..dr, identity: dr.identity.concat(cols), never_reused: Bool.True }))

	## The primary key of a table with no identity column: a field, or a
	## record or tuple of fields (`|m| (m.team, m.person)`). `done()` refuses
	## the row's own generated key (`Sql.Key(Badge)` in `Badge`): that key
	## is an `identity`, or a `Sql.KeyOf(Badge, I64)` that the app gives.
	primary_key : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	primary_key = |SqlDef.(d), code| SqlDef.(with_columns(d, code, "the key of `primary_key`", |dr, cols| { ..dr, primary: dr.primary.append(cols) }))

	## A unique key: `CONSTRAINT "<table>_<columns>_unique" UNIQUE (..)`. A
	## record or tuple of fields is one key over all of them.
	unique : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	unique = |SqlDef.(d), code| SqlDef.(with_columns(d, code, "the key of `unique`", |dr, cols| { ..dr, uniques: dr.uniques.append(cols) }))

	## A unique index: `CREATE UNIQUE INDEX "<table>_<columns>_unique"`, a field
	## or a record or tuple of fields. Many rows may leave a nullable
	## column of the key absent, on every engine: on SQL Server, where a unique
	## key holds one NULL, the index is filtered to the rows whose
	## key columns are all present (`WHERE c IS NOT NULL`). A foreign key
	## cannot reference it (SQL Server refuses a filtered index there), so the
	## checks of a schema list refuse one; use `unique` for such a key. An
	## upsert may name it as its conflict target.
	unique_index : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	unique_index = |SqlDef.(d), code| SqlDef.(with_columns(d, code, "the key of `unique_index`", |dr, cols| { ..dr, unique_indexes: dr.unique_indexes.append(cols) }))

	## An index: `CREATE INDEX "<table>_<columns>_index"`. Its key is columns or
	## expressions the translator maps; a tuple keeps its order, a record is in
	## field-name order.
	index : Sql.Def(db, row), Code(row -> k) -> Sql.Def(db, row)
	index = |SqlDef.(d), code| {
		env = stored_env(d.cfg, "the key of an `index`")
		match Translate.lowered(code, env, [Translate.row("", d.draft.table)]) {
			Ok(v) =>
				match Translate.keys(v) {
					Ok(keys) => SqlDef.({ ..d, draft: { ..d.draft, indexes: d.draft.indexes.append(keys) } })
					Err(_) => SqlDef.(def_problem(d, "the key of an `index` must be columns or expressions, or a record or tuple of them"))
				}
			Err(why) => SqlDef.(def_problem(d, why))
		}
	}

	## The column's default: `.default(|u| u.active, Bool.True)`. The value
	## is a constant: a literal, a tag of a union without payloads, or `Ok(x)`
	## for a nullable column.
	default : Sql.Def(db, row), Code(row -> v), Code(v) -> Sql.Def(db, row)
	default = |SqlDef.(d), path, value| {
		env = stored_env(d.cfg, "a `default`")
		column = match Translate.lowered(path, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the column of a `default`")
			Err(why) => Err(why)
		}
		literal = match Translate.lowered(value, env, []) {
			Ok(v) => Translate.expr(v).map_err(|_| "the value of a `default` must be one SQL value: a literal, a tag of a union without payloads, or `Ok(x)`")
			Err(why) => Err(why)
		}
		match (column, literal) {
			(Ok([one]), Ok(e)) => SqlDef.({ ..d, draft: { ..d.draft, defaults: d.draft.defaults.append({ column: one, value: e }) } })
			(Ok(_), Ok(_)) => SqlDef.(def_problem(d, "a `default` is for one column"))
			(Err(why), _) | (_, Err(why)) => SqlDef.(def_problem(d, why))
		}
	}

	## The column's default is the database clock when the row is written:
	## `.default_now(|p| p.created_at)` gives `DEFAULT (CURRENT_TIMESTAMP)` in
	## UTC, written in each dialect's form (`Sql.now`). An insert that leaves
	## the column out (a `?:` field of the insert type, or a field it does not
	## have) gets the time of the insert.
	default_now : Sql.Def(db, row), Code(row -> Sql.Timestamp) -> Sql.Def(db, row)
	default_now = |SqlDef.(d), path| {
		env = stored_env(d.cfg, "a `default_now`")
		column = match Translate.lowered(path, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the column of a `default_now`")
			Err(why) => Err(why)
		}
		match column {
			Ok([one]) => SqlDef.({ ..d, draft: { ..d.draft, defaults: d.draft.defaults.append({ column: one, value: Keyword(CurrentTimestamp) }) } })
			Ok(_) => SqlDef.(def_problem(d, "a `default_now` is for one column"))
			Err(why) => SqlDef.(def_problem(d, why))
		}
	}

	## The column's default is a new random UUID: `gen_random_uuid()` on
	## PostgreSQL and DuckDB, `UUID()` on MySQL (version 1),
	## `LOWER(CONVERT(CHAR(36), NEWID()))` on SQL Server, and a version 4
	## UUID made of `randomblob` on SQLite. For a `Sql.Uuid` column, a key
	## too: `.default_uuid(|t| t.secret)`. For a generated key, use
	## `identity` on a `Sql.GeneratedOf(t, Sql.Uuid)`.
	default_uuid : Sql.Def(db, row), Code(row -> v) -> Sql.Def(db, row)
	default_uuid = |SqlDef.(d), path| {
		env = stored_env(d.cfg, "a `default_uuid`")
		column = match Translate.lowered(path, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the column of a `default_uuid`")
			Err(why) => Err(why)
		}
		match column {
			Ok([one]) => SqlDef.({ ..d, draft: { ..d.draft, defaults: d.draft.defaults.append({ column: one, value: Keyword(NewUuid) }) } })
			Ok(_) => SqlDef.(def_problem(d, "a `default_uuid` is for one column"))
			Err(why) => SqlDef.(def_problem(d, why))
		}
	}

	## The precision and scale of a `Sql.Numeric` column: `NUMERIC(p, s)`
	## (PostgreSQL checks them: a value with more places is rounded to `s`, one
	## with more than `p - s` integer digits is an error). A precision from 1
	## to 1000 and a scale up to the precision; the column may be nullable:
	## `.numeric(|o| o.total, 12, 2)`. DuckDB and SQL Server write
	## `DECIMAL(p, s)` with a precision of at most 38, MySQL with a precision
	## of at most 65 and a scale of at most 30; a larger one stops the build,
	## never clamped, except `(39, 18)`, `Dec`'s form (`DECIMAL(38, 18)` on
	## DuckDB and SQL Server). SQLite refuses every `Sql.Numeric`.
	numeric : Sql.Def(db, row), Code(row -> v), U16, U16 -> Sql.Def(db, row)
	numeric = |SqlDef.(d), path, precision, scale| {
		env = stored_env(d.cfg, "the column of `numeric`")
		column = match Translate.lowered(path, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the column of `numeric`")
			Err(why) => Err(why)
		}
		match column {
			Ok([one]) => SqlDef.({ ..d, draft: { ..d.draft, numerics: d.draft.numerics.append({ column: one, precision, scale }) } })
			Ok(_) => SqlDef.(def_problem(d, "`numeric` is for one column"))
			Err(why) => SqlDef.(def_problem(d, why))
		}
	}

	## A column stored as text (`Str`, a key over `Str`, a nominal type over
	## `Str`) with at most `n` characters: `VARCHAR(n)` on PostgreSQL, MySQL
	## (binary collation) and SQL Server (`NVARCHAR(n)`, which counts UTF-16
	## units). SQLite and DuckDB have no text length, so the column is `TEXT`
	## or `VARCHAR` with `CHECK (length("c") <= n)`. `n` is from 1 to 10485760
	## on PostgreSQL, 16383 on MySQL and 4000 on SQL Server. On MySQL and SQL
	## Server the text of a key or index is also limited by the width of the key
	## (`guide/keys.md`, "Long text keys"); a longer key stops the build. A foreign
	## key column and the column it references need the same `varchar`.
	## `.varchar(|p| p.code, 12)`.
	varchar : Sql.Def(db, row), Code(row -> v), U32 -> Sql.Def(db, row)
	varchar = |SqlDef.(d), path, length| {
		env = stored_env(d.cfg, "the column of `varchar`")
		column = match Translate.lowered(path, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the column of `varchar`")
			Err(why) => Err(why)
		}
		match column {
			Ok([one]) => SqlDef.({ ..d, draft: { ..d.draft, varchars: d.draft.varchars.append({ column: one, length }) } })
			Ok(_) => SqlDef.(def_problem(d, "`varchar` is for one column"))
			Err(why) => SqlDef.(def_problem(d, why))
		}
	}

	## A rule every row keeps: `CONSTRAINT "<name>" CHECK (..)`. The lambda is
	## an ordinary Roc function of the row, so a program can call it too; the
	## database rejects a row for which it is false, with Roc's meaning of `==`
	## on absent values.
	check : Sql.Def(db, row), Str, Code(row -> Bool) -> Sql.Def(db, row)
	check = |SqlDef.(d), name, code| {
		env = stored_env(d.cfg, "a `check`")
		test = match Translate.lowered(code, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Translate.expr(v)
			Err(why) => Err(why)
		}
		match test {
			Ok(e) => SqlDef.({ ..d, draft: { ..d.draft, checks: d.draft.checks.append({ name, test: e }) } })
			Err(why) => SqlDef.(def_problem(d, "the check `${name}`: ${why}"))
		}
	}

	## A foreign key: `.references(|p| p.author, users, |u| u.id, Cascade)`.
	## The referenced columns must be the other table's primary key or a
	## unique key; `schema_text` writes the other table first.
	## The last argument is what deleting the referenced row does. The key
	## is `ON UPDATE NO ACTION`, not deferrable, and named
	## `<table>_<columns>_fkey`: `references_with` sets those.
	references : Sql.Def(db, row), Code(row -> k), Sql.Table(db, other), Code(other -> k2), [NoAction, Restrict, Cascade, SetNull, SetDefault] -> Sql.Def(db, row)
	references = |def, ours, target, theirs, on_delete| def.references_with(ours, target, theirs, { on_delete: on_delete })

	## A foreign key with its options: what deleting and updating the
	## referenced row does, when the key is checked, and its name.
	##
	## lines.define().primary_key(|l| (l.order, l.line)).references_with(|l| l.order, orders, |o| o.id, { on_delete: Cascade, on_update: Cascade, deferrable: InitiallyDeferred, name: "line_order" }).done()
	##
	## - `on_update` (default `NoAction`): DuckDB has `NoAction` and
	##   `Restrict` only, MySQL no `SetDefault`. `SetNull` needs nullable columns.
	## - `deferrable` (default `NotDeferrable`): `Deferrable` is checked at each
	##   statement until a transaction runs `SET CONSTRAINTS .. DEFERRED`
	##   (PostgreSQL only). `InitiallyDeferred` is checked at `COMMIT`
	##   (PostgreSQL and SQLite). The other dialects refuse both.
	## - `name` (default `<table>_<columns>_fkey`): 1 to 63 letters, digits
	##   and `_`, unique among the constraint and index names of the schema.
	references_with : Sql.Def(db, row), Code(row -> k), Sql.Table(db, other), Code(other -> k2), { on_delete : [NoAction, Restrict, Cascade, SetNull, SetDefault], on_update ?: [NoAction, Restrict, Cascade, SetNull, SetDefault], deferrable ?: [NotDeferrable, Deferrable, InitiallyDeferred], name ?: Str } -> Sql.Def(db, row)
	references_with = |SqlDef.(d), ours, target, theirs, options| {
		other_proxy : Code.Proxy(other)
		other_proxy = Code.proxy()
		env = stored_env(d.cfg, "a foreign key")
		mine = match Translate.lowered(ours, env, [Translate.row("", d.draft.table)]) {
			Ok(v) => Schema.columns_of(v, "the columns of a foreign key")
			Err(why) => Err(why)
		}
		referenced = match Translate.lowered(theirs, env, [Translate.row("", target.name())]) {
			Ok(v) => Schema.columns_of(v, "the referenced columns of a foreign key")
			Err(why) => Err(why)
		}
		match (mine, referenced) {
			(Ok(cols), Ok(ref_cols)) => {
				on_update = options.?on_update.map_ok(ref_action) ?? NoAction
				deferrable = options.?deferrable.map_ok(deferral) ?? NotDeferrable
				r = { columns: cols, types: field_types(d.draft.row, cols), schema: target.schema(), table: target.name(), ref_columns: ref_cols, ref_types: field_types(Code.ty_of(other_proxy), ref_cols), on_delete: ref_action(options.on_delete), on_update, deferrable, name: options.?name ?? "" }
				SqlDef.({ ..d, draft: { ..d.draft, refs: d.draft.refs.append(r) } })
			}
			(Err(why), _) | (_, Err(why)) => SqlDef.(def_problem(d, why))
		}
	}

	## An insert target of this table whose insert type `done()` checks
	## against the row: each field a
	## column of the same type, a required field not the identity, and each
	## column it leaves out, or makes `?:`, nullable, the identity or with a
	## default. Optional; may be given for more than one target.
	##
	## users.define().identity(|u| u.id).default_now(|u| u.created_at).insert_type(user_new).done()
	insert_type : Sql.Def(db, row), Sql.Into(db, row, new) -> Sql.Def(db, row)
	insert_type = |SqlDef.(d), _target| {
		proxy : Code.Proxy(new)
		proxy = Code.proxy()
		SqlDef.({ ..d, draft: { ..d.draft, inserts: d.draft.inserts.append(Code.ty_of(proxy)) } })
	}

	## The checked definition. The checks run here: the insert
	## types of `insert_type` against the row type, the keys, and that each
	## column type has a form on this dialect. A problem stops the build where the definition is
	## evaluated, naming the table and the field.
	done : Sql.Def(db, row) -> Sql.Defined(db)
	done = |SqlDef.(d)| match Schema.table(d.draft, Sql.types_of(d.cfg), d.cfg.spec(), d.cfg.plugins()) {
		Ok(t) => Defined.(t)
		Err(why) => crash "schema refused: the table `${d.draft.table}`: ${why}"
	}
}

## What the translator reads for a lambda kept in the database: no captures.
stored_env : Sql.Config, Str -> Translate.Env
stored_env = |cfg, what| { ..env_for(cfg), stored: Err(what) }

def_problem : { cfg : Sql.Config, draft : Schema.Draft }, Str -> { cfg : Sql.Config, draft : Schema.Draft }
def_problem = |d, why| { ..d, draft: { ..d.draft, problems: d.draft.problems.append(why) } }

## A clause whose lambda names columns.
with_columns : { cfg : Sql.Config, draft : Schema.Draft }, Code(f), Str, (Schema.Draft, List(Str) -> Schema.Draft) -> { cfg : Sql.Config, draft : Schema.Draft }
with_columns = |d, code, what, add| {
	env = stored_env(d.cfg, what)
	cols = match Translate.lowered(code, env, [Translate.row("", d.draft.table)]) {
		Ok(v) => Schema.columns_of(v, what)
		Err(why) => Err(why)
	}
	match cols {
		Ok(names) => { ..d, draft: add(d.draft, names) }
		Err(why) => def_problem(d, why)
	}
}

## The Roc types of some fields of a row type.
field_types : Code.Ty, List(Str) -> List(Code.Ty)
field_types = |ty, cols| match ty {
	Record(fields) => cols.map(|c| fields.find_first(|f| f.name == c).map_ok(|f| f.ty) ?? Bool)
	Named(_, _, backing) => field_types(backing, cols)
	_ => cols.map(|_| Bool)
}

ref_action : [NoAction, Restrict, Cascade, SetNull, SetDefault] -> Ast.RefAction
ref_action = |a| match a {
	NoAction => NoAction
	Restrict => Restrict
	Cascade => Cascade
	SetNull => SetNull
	SetDefault => SetDefault
}

deferral : [NotDeferrable, Deferrable, InitiallyDeferred] -> Ast.Deferral
deferral = |x| match x {
	NotDeferrable => NotDeferrable
	Deferrable => Deferrable
	InitiallyDeferred => InitiallyDeferred
}

## The canonical lowercase form of a UUID: 8-4-4-4-12 hexadecimal digits.
is_uuid : Str -> Bool
is_uuid = |text| {
	bytes = text.to_utf8()
	bytes.len() == 36 and bytes.map_with_index(|b, i| (b, i)).all(
		|(b, i)| match i {
			8 | 13 | 18 | 23 => b == '-'
			_ => (b >= '0' and b <= '9') or (b >= 'a' and b <= 'f')
		},
	)
}

date_proxy : Code.Proxy(Sql.Date)
date_proxy = Code.proxy()

time_proxy : Code.Proxy(Sql.Time)
time_proxy = Code.proxy()

timestamp_proxy : Code.Proxy(Sql.Timestamp)
timestamp_proxy = Code.proxy()

uuid_proxy : Code.Proxy(Sql.Uuid)
uuid_proxy = Code.proxy()

numeric_proxy : Code.Proxy(Sql.Numeric)
numeric_proxy = Code.proxy()

json_proxy : Code.Proxy(Sql.JsonOf({}))
json_proxy = Code.proxy()

# ---------------------------------------------------------------------------
# The read builders' steps. They run while the compiler runs, inside a bound
# chain (05 §4.8), so their cost does not reach a program.

## A table under the alias `t<n>`, as the start of a read.
start : Sql.Config, Str, Str, Code.Ty, List(Ast.Cte), U64 -> Sql.Build
start = |cfg, schema, name, ty, ctes, n| {
	alias = "t${n.to_str()}"
	{
		cfg,
		sel: { ..Ast.select, ctes, source: Ok(Table({ schema, name, alias })) },
		ev: Translate.row(alias, name),
		next: n + 1,
		err: [],
		grouped: Bool.False,
		markers: [{ alias, present: marker(ty, alias) }],
	}
}

## A CTE is named with `Sql.table`: a handle of `Sql.table_in` would read the
## schema's table, not the CTE.
cte_schema : Str, Str -> List(Str)
cte_schema = |schema, name| if (schema.is_empty()) [] else ["the CTE `${name}` is named by a handle of `Sql.table_in`; a CTE has no schema: name it with `Sql.table(\"${name}\")`"]

## How a row of type `ty` under `alias` is known to be present after an outer
## join: one of its required columns is not NULL. The row type is the
## schema, so a required field is a `NOT NULL` column.
marker : Code.Ty, Str -> Try(Ast.Expr, Str)
marker = |ty, alias| match ty {
	Record(fields) => {
		required = fields.find_first(
			|f| match (f.presence, f.ty) {
				(Required, Named(name, _, _)) => name != "Builtin.Try"
				(Required, _) => Bool.True
				_ => Bool.False
			},
		)
		match required {
			Ok(f) => Ok(Not(IsNull(Column({ source: alias, name: f.name }))))
			Err(_) => Err("a table whose row has no required column cannot be outer-joined: nothing tells an absent row from a row of NULLs")
		}
	}
	Named(_, _, backing) => marker(backing, alias)
	_ => Err("a table's row must be a record")
}

note : Sql.Build, Str -> Sql.Build
note = |b, why| { ..b, err: b.err.append(why) }

## The result of a lambda as the current row: `select`, `aggregate`, `totals`.
adopt : Sql.Build, Try(Translate.Ev, Str) -> Sql.Build
adopt = |b, t| match t {
	Ok(v) => { ..b, ev: v }
	Err(why) => note(b, why)
}

conj : Try(Ast.Expr, [None]), Ast.Expr -> Try(Ast.Expr, [None])
conj = |base, e| match base {
	Ok(And(xs)) => Ok(And(xs.append(e)))
	Ok(x) => Ok(And([x, e]))
	Err(_) => Ok(e)
}

## `WHERE`, or `HAVING` once the rows are grouped. A window function cannot be
## filtered in the same query: SQL computes it after `WHERE` and `HAVING`.
add_filter : Sql.Build, Try(Translate.Ev, Str) -> Sql.Build
add_filter = |b, t| match t {
	Err(why) => note(b, why)
	Ok(v) =>
		match Translate.expr(v) {
			Err(why) => note(b, why)
			Ok(e) =>
				if Translate.has_window(e) {
					note(b, "a filter over a window function's result has no SQL form in the same query; read the query with `Sql.from_query` and filter that")
				} else if b.grouped or Translate.has_aggregate(e) {
					{ ..b, sel: { ..b.sel, having: conj(b.sel.having, e) } }
				} else {
					{ ..b, sel: { ..b.sel, filter: conj(b.sel.filter, e) } }
				}
		}
}

## What the translator reads for a chain of this config: the forms, and
## whether the dialect has a form for `Dec`. It has one when it can write
## `Dec`'s SQL type; SQLite cannot yet,
## so a `Dec` literal, column read, capture or result is refused.
env_for : Sql.Config -> Translate.Env
env_for = |cfg| {
	dec = match Dialects.renderer(cfg.spec(), cfg.plugins()).sql_type(Numeric({ precision: 39, scale: 18 })) {
		Ok(_) => Ok({})
		Err(e) => Err(e.message())
	}
	{ prims: Sql.prims, dec, stored: Ok({}), types: Sql.types_of(cfg), functions: Sql.numeric_functions.concat(cfg.spec().?functions ?? []).concat(cfg.plugins().join_map(|p| p.functions)), refused: cfg.spec().?refused_prims ?? [], dialect: cfg.spec().name }
}

explicit : [NullsFirst, NullsLast] -> [ByDirection, NullsFirst, NullsLast]
explicit = |nulls| match nulls {
	NullsFirst => NullsFirst
	NullsLast => NullsLast
}

## `ORDER BY`. A key that may be absent sorts its absent rows first when
## ascending and last when descending, on every dialect, unless the placement
## is explicit: the engines' defaults differ (PostgreSQL puts NULL last when
## ascending, SQLite first). Each column of a record key is placed by itself.
add_order : Sql.Build, Try(Translate.Ev, Str), [Asc, Desc], [ByDirection, NullsFirst, NullsLast] -> Sql.Build
add_order = |b, t, direction, placement| match t {
	Err(why) => note(b, why)
	Ok(v) =>
		match Translate.orderings(v, direction, placement) {
			Ok(os) => { ..b, sel: { ..b.sel, order_by: b.sel.order_by.concat(os) } }
			Err(why) => note(b, why)
		}
}

## `DISTINCT ON (key)`, and `key` in `direction` at the front of the `ORDER
## BY`: PostgreSQL requires the `ORDER BY` to start with the `DISTINCT
## ON` expressions, so the builder writes them there. A second `distinct_on`
## replaces the keys and goes in front again, so the rule still holds.
set_distinct_on : Sql.Build, Try(Translate.Ev, Str), [Asc, Desc] -> Sql.Build
set_distinct_on = |b, t, direction| match t {
	Err(why) => note(b, why)
	Ok(v) =>
		match (Translate.keys(v), Translate.orderings(v, direction, ByDirection)) {
			(Ok(keys), Ok(os)) => { ..b, sel: { ..b.sel, distinct: DistinctOn(keys), order_by: os.concat(b.sel.order_by) } }
			_ => note(b, "the key of `distinct_on` must be fields of the result or expressions, or a record or tuple of them")
		}
}

set_limit : Sql.Build, Try(Translate.Ev, Str), [Limit, Offset] -> Sql.Build
set_limit = |b, t, which| match t.map_ok(Translate.expr) {
	Ok(Ok(e)) =>
		match which {
			Limit => { ..b, sel: { ..b.sel, limit: Ok(e) } }
			Offset => { ..b, sel: { ..b.sel, offset: Ok(e) } }
		}
	Ok(Err(why)) | Err(why) => note(b, why)
}

## The first row only (`ready_one`): `LIMIT 1` when the read has no
## limit of its own. A read with a limit keeps it; the decoder takes its first
## row either way.
first_only : Sql.Build -> Sql.Build
first_only = |b| match b.sel.limit {
	Ok(_) => b
	Err(_) => { ..b, sel: { ..b.sel, limit: Ok(Literal(Int(1))) } }
}

## `first_only` for a set operation.
first_of_compound : Ast.Compound -> Ast.Compound
first_of_compound = |c| match c.limit {
	Ok(_) => c
	Err(_) => { ..c, limit: Ok(Literal(Int(1))) }
}

## At most two rows (`ready_single`): `LIMIT 2` when the read has no
## limit of its own, so the engine stops at the row that makes it more than
## one. A read with a limit keeps it.
two_only : Sql.Build -> Sql.Build
two_only = |b| match b.sel.limit {
	Ok(_) => b
	Err(_) => { ..b, sel: { ..b.sel, limit: Ok(Literal(Int(2))) } }
}

## `two_only` for a set operation.
two_of_compound : Ast.Compound -> Ast.Compound
two_of_compound = |c| match c.limit {
	Ok(_) => c
	Err(_) => { ..c, limit: Ok(Literal(Int(2))) }
}

## The read of `ready_value`, or the reason it can give another
## number of rows than one: only `totals` with nothing after it that can drop
## its one row gives exactly one.
one_total : Sql.Build -> Sql.Build
one_total = |b| {
	hint = "; use `ready_one` (the first row, or `NotFound`) or `ready` (every row)"
	if !b.grouped or !b.sel.group_by.is_empty() {
		note(b, "`ready_value` reads the one row of `totals`, and this read can give any number of rows${hint}")
	} else if b.sel.having.is_ok() {
		note(b, "`ready_value` reads the one row of `totals`, and a `filter` after `totals` (`HAVING`) can leave no row${hint}")
	} else if b.sel.limit.is_ok() or b.sel.offset.is_ok() {
		note(b, "`ready_value` reads the one row of `totals`, and a `limit` or `offset` after `totals` can leave no row${hint}")
	} else {
		b
	}
}

## The insert of `returning_one`, or the reason it can write another
## number of rows than one, refused at the `returning_one` lambda.
one_insert : Sql.Write, Code(f) -> Sql.Write
one_insert = |w, code| match not_one_row(w, "returning_one", "; use `returning(..).ready()`, which gives a list") {
	Err(_) => w
	Ok(text) =>
		match Translate.refuse(code, text) {
			Ok(never) => never
			Err(e) => { ..w, err: w.err.append(e) }
		}
}

## Why an insert can write another number of rows than one, said for the
## method `name` that needs one row.
not_one_row : Sql.Write, Str, Str -> Try(Str, [None])
not_one_row = |w, name, hint| match (w.rows, w.stmt) {
	(Captured(x), _) if x.many => Ok("`${name}` needs an insert of one row, and `insert_many` of a list writes any number of rows${hint}")
	(_, Insert(x)) =>
		match (x.rows, x.conflict) {
			(Query(_), _) => Ok("`${name}` needs an insert of one row, and `insert_from` writes any number of rows${hint}")
			(Values(rows), _) if rows.len() != 1 => Ok("`${name}` needs an insert of one row, and this one writes ${rows.len().to_str()}${hint}")
			(_, Ok({ action: Nothing, .. })) => Ok("`${name}` needs an insert of one row, and `on_conflict_ignore` can write none${hint}")
			_ => Err(None)
		}
	_ => Err(None)
}

## The insert of `returning_key`: `RETURNING "id"` where the dialect has it,
## else (MySQL) an insert that `LAST_INSERT_ID()` can answer for (27 §6),
## with the reason it cannot in `err`. `row_ty` is the row the key belongs to.
with_returned_key : Sql.Write, Code.Ty -> Sql.Write
with_returned_key = |w, row_ty| {
	refused = |why| { ..w, err: w.err.append(why) }
	match (not_one_row(w, "returning_key", ""), w.stmt) {
		(Ok(why), _) => refused(why)
		(Err(_), Insert(x)) if reads_last_insert_id(w.cfg) =>
			match last_insert_id_problem(w, x.conflict.is_ok(), row_ty) {
				Ok(why) => refused(why)
				Err(_) => w
			}
		(Err(_), Insert(x)) => { ..w, stmt: Insert({ ..x, returning: [{ alias: "value", value: Column({ source: x.alias, name: "id" }) }] }) }
		_ => refused("`returning_key` belongs to an insert")
	}
}

## Whether the key of an insert is read with `LAST_INSERT_ID()`: on MySQL,
## which has no `RETURNING`.
reads_last_insert_id : Sql.Config -> Bool
reads_last_insert_id = |cfg| cfg.spec().name == "mysql" and !cfg.capabilities().contains("returning")

## Why `LAST_INSERT_ID()` is not the key of this insert. It is the value that
## the session's last insert generated: not a given `id`, not the row that
## an upsert updated, and only an integer column generates one.
last_insert_id_problem : Sql.Write, Bool, Code.Ty -> Try(Str, [None])
last_insert_id_problem = |w, is_upsert, row_ty| {
	gives_id = match (w.rows, w.stmt) {
		(Captured(c), _) => c.fields.any(|f| f.name == "id")
		(_, Insert(x)) => x.columns.contains("id")
		_ => Bool.False
	}
	stored_as_integer = match row_ty {
		Record(fields) =>
			match fields.find_first(|f| f.name == "id") {
				Ok({ ty: Named(_, [_, storage, _], _), .. }) => Translate.sql_type(storage) == Ok(BigInt)
				_ => Bool.False
			}
		_ => Bool.False
	}
	if gives_id {
		Ok("`returning_key` on mysql reads `LAST_INSERT_ID()`, which a given `id` does not set: use `Sql.insert_new`, which leaves `id` to the database")
	} else if is_upsert {
		Ok("`returning_key` on mysql reads `LAST_INSERT_ID()`, which an upsert does not set for a row it updates")
	} else if !stored_as_integer {
		Ok("`returning_key` on mysql reads `LAST_INSERT_ID()`, which only an integer key sets")
	} else {
		Err(None)
	}
}

## The finished insert of `returning_key` on MySQL: the insert, then
## `SELECT LAST_INSERT_ID()`, as two steps of one `Prepared`. They run on one
## session, so no other client's insert comes between them.
last_insert_id_ready : Sql.Write, List(Str) -> Sql.Prepared(db, out) where [out.Sql.Readable]
last_insert_id_ready = |w, nullable| match w.err {
	[first, ..] => crash "translation refused: ${first}"
	[] => {
		Prepared.(b) = write_ready(w, nullable, read_inserted_key)
		key_step = { sql: "SELECT CAST(LAST_INSERT_ID() AS SIGNED) AS `value`", plan: [], columns: ["value"], kind: Read }
		Prepared.(Code.Bound.of(Box.box(Box.unbox(b.value()).map_ok(|p| { ..p, steps: p.steps.append(key_step) }))))
	}
}

## The decoder of `returning_key` on MySQL: the one row of the second reply.
read_inserted_key : List(Str), List(Dialects.Reply) -> Try(row, Sql.Error) where [row.Sql.Readable]
read_inserted_key = |nullable, replies| match replies {
	[_, key] => read_returned_one(nullable, [key])
	_ => Err(Protocol("`returning_key` reads the reply of the insert and of `LAST_INSERT_ID()`, and the driver gave ${replies.len().to_str()}"))
}

## The statement of a read, with every output column named by its path.
body_of : Sql.Build, Code.Ty -> Try(Ast.Stmt, Str)
body_of = |b, ty| match b.err {
	[first, ..] => Err(first)
	[] =>
		match env_for(b.cfg).dec {
			Err(why) if Translate.has_dec(ty) => Err("a result with a Dec column: ${why}")
			_ => Translate.outputs(b.ev, ty).map_ok(|outs| Select({ ..b.sel, outputs: outs }))
		}
}

## The next table of a join: its alias and row.
side_of : Sql.Build, Str, Str, Code.Ty -> { alias : Str, schema : Str, name : Str, ev : Translate.Ev, present : Try(Ast.Expr, Str) }
side_of = |b, schema, name, ty| {
	alias = "t${b.next.to_str()}"
	{ alias, schema, name, ev: Translate.row(alias, name), present: marker(ty, alias) }
}

## A join. An outer join wraps the side that may be absent in its presence test.
joined : Sql.Build, { alias : Str, schema : Str, name : Str, ev : Translate.Ev, present : Try(Ast.Expr, Str) }, [Inner, Left, Right, Full, Cross], Try(Translate.Ev, Str) -> Sql.Build
joined = |b, side, kind, on| {
	source = match b.sel.source {
		Ok(s) => s
		Err(_) => Table({ schema: side.schema, name: side.name, alias: side.alias })
	}
	right : Ast.Source
	right = Table({ schema: side.schema, name: side.name, alias: side.alias })
	cond = match kind {
		Cross => Ok(NoCondition)
		_ =>
			match on.map_ok(Translate.expr) {
				Ok(Ok(e)) => Ok(On(e))
				Ok(Err(why)) | Err(why) => Err(why)
			}
	}
	# The left side's presence: its first table's. When it is absent, all of it is.
	left_present = match b.markers.first() {
		Ok(m) => m.present
		Err(_) => Err("a join with no table on its left")
	}
	# The row always becomes the pair, so the next lambda sees the shape its type
	# says; a missing presence test is recorded and refused at `ready()`.
	wrap = |present, v| Translate.optional(present ?? Literal(Bool(Bool.True)), v)
	ev = match kind {
		Inner | Cross => Translate.pair(b.ev, side.ev)
		Left => Translate.pair(b.ev, wrap(side.present, side.ev))
		Right => Translate.pair(wrap(left_present, b.ev), side.ev)
		Full => Translate.pair(wrap(left_present, b.ev), wrap(side.present, side.ev))
	}
	# The presence tests this join needs, and the first that is missing.
	needed = match kind {
		Left => [side.present]
		Right => [left_present]
		Full => [left_present, side.present]
		Inner | Cross => []
	}
	presence_ok = needed.fold(
		Ok({}),
		|acc, p| match (acc, p) {
			(Ok(_), Err(why)) => Err(why)
			_ => acc
		},
	)
	# The type gates `right_join` and `full_join`; the config must agree, so a
	# database type that claims the capability without its plugin is refused.
	gated = match kind {
		Right | Full if !b.cfg.capabilities().contains("right_join") => Err("RIGHT and FULL JOIN need the capability `right_join` (SQLite 3.39 and newer), which this ${b.cfg.spec().name} config does not have")
		_ => Ok({})
	}
	source_now = match cond {
		Ok(c) => Ok(Join({ kind, left: source, right, on: c }))
		Err(_) => b.sel.source
	}
	grown = { ..b, next: b.next + 1, markers: b.markers.append({ alias: side.alias, present: side.present }), sel: { ..b.sel, source: source_now }, ev }
	match (cond, presence_ok, gated) {
		(Ok(_), Ok(_), Ok(_)) => grown
		(Err(why), _, _) | (_, Err(why), _) | (_, _, Err(why)) => note(grown, why)
	}
}

## `WHERE key IN (<query>)`. When the key or the query's column may be absent,
## Roc's `==` decides membership, so it is `EXISTS` with the null-safe form,
## which is never NULL.
in_query : Sql.Build, Try(Translate.Ev, Str), Try(Ast.Stmt, Str) -> Sql.Build
in_query = |b, key, body| match (key, body) {
	(Ok(k), Ok(stmt)) => {
		nested = Translate.renumber(stmt, b.next)
		outputs = match nested.stmt {
			Select(q) => q.outputs
			_ => []
		}
		value = match outputs {
			[one] => Ok(one)
			_ => Err("the query of `where_in` must yield one column")
		}
		nullable_column = match value {
			Ok({ value: Column(_), .. }) => Bool.False
			_ => Bool.True
		}
		match (Translate.expr(k), value) {
			(Ok(e), Ok(_)) => {
				filter = match k {
					N(_) =>
						Exists(Select({ ..Ast.select, outputs: [{ alias: "value", value: Literal(Int(1)) }], source: Ok(Derived({ body: nested.stmt, alias: "t${nested.next.to_str()}", lateral: Bool.False })), filter: Ok(Compare({ op: Same, left: Column({ source: "t${nested.next.to_str()}", name: "value" }), right: e })) }))
					_ if nullable_column =>
						Exists(Select({ ..Ast.select, outputs: [{ alias: "value", value: Literal(Int(1)) }], source: Ok(Derived({ body: nested.stmt, alias: "t${nested.next.to_str()}", lateral: Bool.False })), filter: Ok(Compare({ op: Same, left: Column({ source: "t${nested.next.to_str()}", name: "value" }), right: e })) }))
					_ => InQuery({ value: e, body: nested.stmt })
				}
				{ ..b, next: nested.next + 1, sel: { ..b.sel, filter: conj(b.sel.filter, filter) } }
			}
			(Err(why), _) | (_, Err(why)) => note(b, why)
		}
	}
	(Err(why), _) | (_, Err(why)) => note(b, why)
}

## A set operation of two reads with one result type.
set_op : Sql.Build, [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], Sql.Build, Code.Ty -> Sql.Compound(db, out)
set_op = |a, op, b, ty| match (body_of(a, ty), body_of(b, ty)) {
	(Ok(x), Ok(y)) => {
		left = Translate.renumber(x, 1)
		right = Translate.renumber(y, left.next)
		Compound.({ cfg: a.cfg, body: Ok({ op, left: left.stmt, right: right.stmt, order_by: [], limit: Err(None), offset: Err(None) }), next: right.next })
	}
	(Err(why), _) | (_, Err(why)) => Compound.({ cfg: a.cfg, body: Err(why), next: 1 })
}

## A set operation of a set operation and another read. The renderer wraps
## the nested one in a derived table.
nest_compound : { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }, [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], Sql.Build, Code.Ty -> Sql.Compound(db, out)
nest_compound = |c, op, b, ty| match (c.body, body_of(b, ty)) {
	(Ok(x), Ok(y)) => {
		right = Translate.renumber(y, c.next)
		Compound.({ cfg: c.cfg, body: Ok({ op, left: Compound(x), right: right.stmt, order_by: [], limit: Err(None), offset: Err(None) }), next: right.next })
	}
	(Err(why), _) | (_, Err(why)) => Compound.({ ..c, body: Err(why) })
}

compound_order : { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }, Try(Translate.Ev, Str), [Asc, Desc], [ByDirection, NullsFirst, NullsLast] -> { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }
compound_order = |c, key, direction, placement| match (c.body, key.map_ok(|v| Translate.orderings(v, direction, placement))) {
	(Ok(x), Ok(Ok(os))) => { ..c, body: Ok({ ..x, order_by: x.order_by.concat(os) }) }
	(Err(why), _) | (_, Ok(Err(why))) | (_, Err(why)) => { ..c, body: Err(why) }
}

compound_limit : { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }, Try(Translate.Ev, Str), [Limit, Offset] -> { cfg : Sql.Config, body : Try(Ast.Compound, Str), next : U64 }
compound_limit = |c, n, which| match (c.body, n.map_ok(Translate.expr)) {
	(Ok(x), Ok(Ok(e))) =>
		match which {
			Limit => { ..c, body: Ok({ ..x, limit: Ok(e) }) }
			Offset => { ..c, body: Ok({ ..x, offset: Ok(e) }) }
		}
	(Err(why), _) | (_, Ok(Err(why))) | (_, Err(why)) => { ..c, body: Err(why) }
}

## The finished statement of a read: transforms, null lowering, the dialect's
## renderer and the slot plan, run while the compiler runs. A
## statement with no SQL form, and one the dialect cannot render (such as a
## list parameter without `json1`), stops the build with the reason. It is a crash, not `Code.refuse_or`: `ready_of` has no `Code` of
## the chain to refuse at. A clause refusal comes here as an `Err` at run time.
ready_of : Sql.Config, Try(Ast.Stmt, Str), List(Str), (List(Str), List(Dialects.Reply) -> Try(out, Sql.Error)) -> Sql.Prepared(db, out)
ready_of = |cfg, body, nullable, read| {
	stmt = match body {
		Ok(s) => s
		Err(why) => crash "translation refused: ${why}"
	}
	match Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), stmt) {
		Ok(steps) => Prepared.(Code.Bound.of(Box.box(Ok({ steps, pre: [], read, nullable, atomic: Bool.False, batches: [] }))))
		Err(e) => crash "translation refused: ${e.message()}"
	}
}

## A page and its total, rendered while the compiler runs:
## the read, then `counted(read)`, as two steps of one `Prepared` sharing its
## inputs. A refusal stops the build, as in `ready_of`.
paged_of : Sql.Config, Try(Ast.Stmt, Str), List(Str), (List(Str), List(Dialects.Reply) -> Try(out, Sql.Error)) -> Sql.Prepared(db, out)
paged_of = |cfg, body, nullable, read| {
	stmt = match body {
		Ok(s) => s
		Err(why) => crash "translation refused: ${why}"
	}
	match (Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), stmt), Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), counted(stmt))) {
		(Ok(page), Ok(count)) => Prepared.(Code.Bound.of(Box.box(Ok({ steps: page.concat(count), pre: [], read, nullable, atomic: Bool.False, batches: [] }))))
		(Err(e), _) | (_, Err(e)) => crash "translation refused: ${e.message()}"
	}
}

## `SELECT COUNT(*)` over a read without its `ORDER BY`, `LIMIT` and `OFFSET`:
## the number of rows of all its pages. The read is a derived
## table, so its own aliases stay in their own scope.
counted : Ast.Stmt -> Ast.Stmt
counted = |stmt| {
	whole = match stmt {
		Select(q) => Select({ ..q, order_by: [], limit: Err(None), offset: Err(None) })
		Compound(c) => Compound({ ..c, order_by: [], limit: Err(None), offset: Err(None) })
		Insert(_) | Update(_) | Delete(_) | Ddl(_) | Ext(_) => stmt
	}
	total = Aggregate({ name: "count", args: [], distinct: Bool.False, filter: Err(None) })
	Select({ ..Ast.select, outputs: [{ alias: "total", value: total }], source: Ok(Derived({ body: whole, alias: "t1", lateral: Bool.False })) })
}

## The decoder of a page and its total: the rows of the first reply, and the
## one row of `COUNT(*)` of the second. A top-level function with no captures,
## as every decoder that `ready()` writes into its bound value.
read_paged : List(Str), List(Dialects.Reply) -> Try(Sql.Page(row), Sql.Error) where [row.Sql.Readable]
read_paged = |nullable, replies| match replies {
	[page, count] => {
		rows = Decode.rows(page, nullable).map_err(decode_error)?
		totals : List({ total : U64 })
		totals = Decode.rows(count, []).map_err(decode_error)?
		match totals {
			[t] => Ok({ rows, total: t.total })
			_ => Err(Protocol("the total of a page is one row, and the driver gave ${totals.len().to_str()}"))
		}
	}
	_ => Err(Protocol("a page and its total expect two replies, and the driver gave ${replies.len().to_str()}"))
}

# ---------------------------------------------------------------------------
# Dynamic statements (05 §3.8, §4.7). `clause_built`, `order_built` and
# `dynamic_built` run while the compiler runs, inside the bound chains of
# `clause`, `order` and `dynamic`; the `dyn_*` workers and `dyn_rendered` run when the
# program runs (08 §7: no `==` on AST values, no function arguments in a walk).

## What a dynamic statement's parts must agree on: the query's tables, their
## aliases and kinds of join, and its output columns (each output's name, and
## the column it reads when it reads one). A clause written over another query
## would name other tables' columns under the same aliases. Two projections of
## the same tables whose outputs have the same names but compute them
## differently are not told apart. A table's `dynamic()` may be evaluated when
## the program runs (a chain with no lambda is not bound), so this is cheap
## and first-order.
shape_of : Sql.Build, Code.Ty -> Str
shape_of = |b, ty| {
	var $parts = [
		match b.sel.source {
			Ok(s) => source_shape(s)
			Err(_) => ""
		},
	]
	for o in Translate.outputs(b.ev, ty) ?? [] {
		read = match o.value {
			Column(c) => "${c.source}.${c.name}"
			_ => "_"
		}
		$parts = $parts.append("${o.alias}=${read}")
	}
	Str.join_with($parts, " ")
}

source_shape : Ast.Source -> Str
source_shape = |s| match s {
	Table(t) => if (t.schema.is_empty()) "${t.name} ${t.alias}" else "${t.schema}.${t.name} ${t.alias}"
	Derived(d) => "(derived) ${d.alias}"
	Join(j) => {
		kind = match j.kind {
			Inner => "join"
			Left => "left join"
			Right => "right join"
			Full => "full join"
			Cross => "cross join"
		}
		"${source_shape(j.left)} ${kind} ${source_shape(j.right)}"
	}
	Ext(x) => "${x.node.plugin}.${x.node.name} ${x.alias}"
}

## Stops the build when the read `b`, with what a clause or sort key added,
## would be refused by `ready()`: the query's own problems (an outer join
## without a presence test), a filter over a window function, and what the
## dialect cannot render (a list parameter without `json1`, `ORDER BY` a
## constant). So a dynamic statement's parts are refused where they are
## written, while the compiler runs, and not when the program runs.
build_checked : Sql.Build, Code.Ty -> {}
build_checked = |b, ty| {
	stmt = match body_of(b, ty) {
		Ok(s) => s
		Err(why) => crash "translation refused: ${why}"
	}
	match Render.finished(b.cfg.spec(), b.cfg.plugins(), b.cfg.tables(), stmt) {
		Ok(_) => {}
		Err(e) => crash "translation refused: ${e.message()}"
	}
}

clause_built : Sql.Build, Code.Ty, Try(Translate.Ev, Str) -> Sql.Clause(db, row)
clause_built = |b, ty, t| {
	e = match t.map_ok(Translate.expr) {
		Ok(Ok(x)) => x
		Ok(Err(why)) | Err(why) => crash "translation refused: ${why}"
	}
	build_checked(add_filter(b, t), ty)
	having = b.grouped or Translate.has_aggregate(e)
	Clause.(Code.Bound.of(Box.box(Ok({ expr: e, having, shape: shape_of(b, ty), held: [] }))))
}

order_built : Sql.Build, Code.Ty, Try(Translate.Ev, Str), [ByDirection, NullsFirst, NullsLast] -> Sql.Order(db, row)
order_built = |b, ty, t, placement| {
	v = match t {
		Ok(x) => x
		Err(why) => crash "translation refused: ${why}"
	}
	asc = match Translate.orderings(v, Asc, placement) {
		Ok(os) => os
		Err(why) => crash "translation refused: ${why}"
	}
	desc = match Translate.orderings(v, Desc, placement) {
		Ok(os) => os
		Err(why) => crash "translation refused: ${why}"
	}
	build_checked(add_order(b, t, Asc, placement), ty)
	Order.(Code.Bound.of(Box.box({ asc, desc, shape: shape_of(b, ty) })))
}

dynamic_built : Sql.Build, Code.Ty -> Sql.Dynamic(db, row)
dynamic_built = |b, ty| {
	sel = match body_of(b, ty) {
		Ok(Select(q)) => q
		Ok(_) => crash "translation refused: a dynamic statement starts from a read"
		Err(why) => crash "translation refused: ${why}"
	}
	build_checked(b, ty)
	Dynamic.(Code.Bound.of(Box.box({ start: Box.box({ base: Select(sel), shape: shape_of(b, ty), nullable: Decode.nullable_columns(ty) }), held: [], parts: [] })))
}

## The start of `table.dynamic()`, built by `Sql.table` with the handle.
dyn_table : Str, Str, Box(Code.Ty) -> Box(Sql.DynBody)
dyn_table = |schema, name, ty| Box.box({ start: Box.box({ base: TableRows({ schema, name, ty }), shape: "", nullable: [] }), held: [], parts: [] })

## Every change of a dynamic statement goes through these functions, which
## only append. The call site boxes the `Code.Bound` records and makes one
## call; the function does all the work. They are not
## generic, so every call site shares one copy of each. Three
## things keep them out of line, and each one is necessary:
## - the boxes: an unboxed record lets Roc's SpecConstr copy the worker into
##   each call site;
## - more than 32 LIR statements: a smaller body is a wrapper, which LLVM
##   inlines everywhere;
## - the call to `moved`, which calls itself: a body that calls nothing is a
##   leaf, which LLVM also inlines everywhere.
dyn_filtered : Box(Code.Bound(Box(Sql.DynBody))), Box(Code.Bound(Box(Try(Sql.ClauseBody, Str)))) -> Code.Bound(Box(Sql.DynBody))
dyn_filtered = |boxed, clause| {
	d = Box.unbox(boxed)
	c = Box.unbox(clause)
	body = Box.unbox(d.value())
	held = moved(body.held, d.inputs())
	Code.Bound.of(Box.box({ start: body.start, held, parts: body.parts.append(Filter({ value: c.value(), inputs: c.inputs() })) }))
}

dyn_sorted : Box(Code.Bound(Box(Sql.DynBody))), Box(Code.Bound(Box(Sql.OrderBody))), [Asc, Desc] -> Code.Bound(Box(Sql.DynBody))
dyn_sorted = |boxed, key, direction| {
	d = Box.unbox(boxed)
	o = Box.unbox(key)
	desc = match direction {
		Asc => Bool.False
		Desc => Bool.True
	}
	body = Box.unbox(d.value())
	held = moved(body.held, d.inputs())
	Code.Bound.of(Box.box({ start: body.start, held, parts: body.parts.append(Sort({ value: o.value(), inputs: o.inputs(), desc })) }))
}

## `held`, then `more`. It calls itself, so it is never inlined, and its
## callers are not leaves (see above).
moved : List(Code.Value), List(Code.Value) -> List(Code.Value)
moved = |held, more| match more {
	[] => held
	[.. as front, v] => moved(held, front).append(v)
}

## `Limit(n)` or `Offset(n)`.
dyn_bounded : Box(Code.Bound(Box(Sql.DynBody))), Sql.DynPart -> Code.Bound(Box(Sql.DynBody))
dyn_bounded = |boxed, part| {
	d = Box.unbox(boxed)
	body = Box.unbox(d.value())
	held = moved(body.held, d.inputs())
	Code.Bound.of(Box.box({ start: body.start, held, parts: body.parts.append(part) }))
}

## The statement a dynamic value describes, and its inputs in slot order: the
## base's, then each clause's and each sort key's in the order they were
## appended, each part's slots moved past the inputs before it; then the
## `LIMIT` and `OFFSET` values. Clauses join the base's filter as one
## conjunction, as a static chain's `filter`s do, so the text is the text of
## the equivalent static chain.
dyn_stmt : Sql.Config, Sql.DynBody, List(Code.Value) -> Try({ stmt : Ast.Stmt, inputs : List(Code.Value), nullable : List(Str) }, Sql.Error)
dyn_stmt = |cfg, d, bound| {
	first = Box.unbox(d.start)
	started = match first.base {
		Select(q) => { base: q, shape: first.shape, nullable: first.nullable }
		TableRows(t) => {
			ty = Box.unbox(t.ty)
			b = start(cfg, t.schema, t.name, ty, [], 1)
			match body_of(b, ty) {
				Ok(Select(q)) => { base: q, shape: shape_of(b, ty), nullable: Decode.nullable_columns(ty) }
				Ok(_) => return Err(Unsupported("a dynamic statement starts from a read"))
				Err(why) => return Err(Unsupported(why))
			}
		}
	}
	base = started.base
	var $inputs = d.held.concat(bound)
	var $filter = base.filter
	var $having = base.having
	var $order = base.order_by
	var $limit = Err(None)
	var $offset = Err(None)
	for part in d.parts {
		match part {
			Filter(f) => {
				c = Box.unbox(f.value) ? |why| Unsupported(why)
				if c.shape != "" and c.shape != started.shape {
					return Err(Unsupported("a clause written over another query than this dynamic statement's"))
				}
				e = Shift.expr(c.expr, $inputs.len())
				if c.having {
					$having = conj($having, e)
				} else {
					$filter = conj($filter, e)
				}
				$inputs = $inputs.concat(c.held).concat(f.inputs)
			}
			Sort(o) => {
				k = Box.unbox(o.value)
				if k.shape != started.shape {
					return Err(Unsupported("a sort key written over another query than this dynamic statement's"))
				}
				$order = $order.concat(Shift.orderings(if (o.desc) k.desc else k.asc, $inputs.len()))
				$inputs = $inputs.concat(o.inputs)
			}
			Limit(n) => {
				$limit = Ok(n)
			}
			Offset(n) => {
				$offset = Ok(n)
			}
		}
	}
	# The last `limit` and `offset` win; each is one placeholder, after the
	# parts' inputs.
	limit = match $limit {
		Ok(n) => {
			slot = $inputs.len()
			_ = Bind.limit(n) ? |why| Bind({ slot, message: why })
			$inputs = $inputs.append(Int(n.to_i128()))
			Ok(Slot({ at: slot, ty: BigInt }))
		}
		Err(_) => base.limit
	}
	offset = match $offset {
		Ok(n) => {
			slot = $inputs.len()
			_ = Bind.limit(n) ? |why| Bind({ slot, message: why })
			$inputs = $inputs.append(Int(n.to_i128()))
			Ok(Slot({ at: slot, ty: BigInt }))
		}
		Err(_) => base.offset
	}
	Ok({ stmt: Select({ ..base, filter: $filter, having: $having, order_by: $order, limit, offset }), inputs: $inputs, nullable: started.nullable })
}

## A dynamic statement finished when the program runs: the rendering half of
## the pipeline for the dialect of `db`, with its steps' inputs in
## `pre` (a `Prepared` built at run time has no bound inputs). A refusal is an
## `Unsupported` error of the statement, not a crash.
##
## `dyn_ready` and `dyn_ready_paged` add only the decoder. Neither reads
## `Code.ty_of` (which would make each use of `ready()` its own copy): the
## value carries the decoder's nullable columns. `dyn_rendered` takes no
## function and is not generic, so every use shares it.
##
## Each use of `ready()` keeps one call to them: the
## argument is boxed (SpecConstr), the early `return` stops Roc from
## inlining the one call of each specialisation in `ready()` (which is then
## copied into each use), the loop stops LLVM from treating it as a wrapper,
## and the call to `dyn_rendered` stops it from being a leaf.
dyn_ready : Box(Sql.Dynamic(Sql.Db(d, c), row)) -> Code.Bound(Box(Try(Sql.Payload(List(row)), Sql.Error))) where [d.Sql.Dialect, row.Sql.Readable]
dyn_ready = |boxed| {
	Dynamic.(b) = Box.unbox(boxed)
	D : d
	x = match dyn_rendered(D.sql_config({}), b, Bool.False) {
		Ok(r) => r
		Err(e) => return Code.Bound.of(Box.box(Err(e)))
	}
	var $steps = []
	for step in x.steps {
		$steps = $steps.append(rebased(step, 0, 0))
	}
	Code.Bound.of(Box.box(Ok({ steps: $steps, pre: x.pre, read: read_list, nullable: x.nullable, atomic: Bool.False, batches: [] })))
}

dyn_ready_paged : Box(Sql.Dynamic(Sql.Db(d, c), row)) -> Code.Bound(Box(Try(Sql.Payload(Sql.Page(row)), Sql.Error))) where [d.Sql.Dialect, row.Sql.Readable]
dyn_ready_paged = |boxed| {
	Dynamic.(b) = Box.unbox(boxed)
	D : d
	x = match dyn_rendered(D.sql_config({}), b, Bool.True) {
		Ok(r) => r
		Err(e) => return Code.Bound.of(Box.box(Err(e)))
	}
	var $steps = []
	for step in x.steps {
		$steps = $steps.append(rebased(step, 0, 0))
	}
	Code.Bound.of(Box.box(Ok({ steps: $steps, pre: x.pre, read: read_paged, nullable: x.nullable, atomic: Bool.False, batches: [] })))
}

## `Dynamic.ready_one`: `LIMIT 1` as a part, unless the statement
## has a limit, then the decoder of the first row. Built as `dyn_ready` is.
dyn_ready_one : Box(Sql.Dynamic(Sql.Db(d, c), row)) -> Code.Bound(Box(Try(Sql.Payload(Try(row, [NotFound])), Sql.Error))) where [d.Sql.Dialect, row.Sql.Readable]
dyn_ready_one = |boxed| {
	Dynamic.(b0) = Box.unbox(boxed)
	b = if (dyn_has_limit(Box.unbox(b0.value()))) b0 else dyn_bounded(Box.box(b0), Limit(1))
	D : d
	x = match dyn_rendered(D.sql_config({}), b, Bool.False) {
		Ok(r) => r
		Err(e) => return Code.Bound.of(Box.box(Err(e)))
	}
	var $steps = []
	for step in x.steps {
		$steps = $steps.append(rebased(step, 0, 0))
	}
	Code.Bound.of(Box.box(Ok({ steps: $steps, pre: x.pre, read: read_head, nullable: x.nullable, atomic: Bool.False, batches: [] })))
}

## `Dynamic.ready_single`: `LIMIT 2` as a part, unless the
## statement has a limit, then the decoder of the one row. Built as
## `dyn_ready_one` is.
dyn_ready_single : Box(Sql.Dynamic(Sql.Db(d, c), row)) -> Code.Bound(Box(Try(Sql.Payload(Try(row, [NotFound, MoreThanOne])), Sql.Error))) where [d.Sql.Dialect, row.Sql.Readable]
dyn_ready_single = |boxed| {
	Dynamic.(b0) = Box.unbox(boxed)
	b = if (dyn_has_limit(Box.unbox(b0.value()))) b0 else dyn_bounded(Box.box(b0), Limit(2))
	D : d
	x = match dyn_rendered(D.sql_config({}), b, Bool.False) {
		Ok(r) => r
		Err(e) => return Code.Bound.of(Box.box(Err(e)))
	}
	var $steps = []
	for step in x.steps {
		$steps = $steps.append(rebased(step, 0, 0))
	}
	Code.Bound.of(Box.box(Ok({ steps: $steps, pre: x.pre, read: read_single, nullable: x.nullable, atomic: Bool.False, batches: [] })))
}

## Whether a dynamic statement has a limit: one of its parts, or its base's.
dyn_has_limit : Sql.DynBody -> Bool
dyn_has_limit = |d| {
	in_base = match Box.unbox(d.start).base {
		Select(q) => q.limit.is_ok()
		TableRows(_) => Bool.False
	}
	in_parts = d.parts.any(
		|p| match p {
			Limit(_) => Bool.True
			_ => Bool.False
		},
	)
	in_base or in_parts
}

## The steps of a dynamic statement, with their slots not yet moved to `pre`.
dyn_rendered : Sql.Config, Code.Bound(Box(Sql.DynBody)), Bool -> Try({ steps : List(Sql.Step), pre : List(Code.Value), nullable : List(Str) }, Sql.Error)
dyn_rendered = |cfg, b, paged| {
	x = dyn_stmt(cfg, Box.unbox(b.value()), b.inputs())?
	page = Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), x.stmt)
	steps = match page {
		Ok(p) if paged =>
			match Render.finished(cfg.spec(), cfg.plugins(), cfg.tables(), counted(x.stmt)) {
				Ok(c) => Ok(p.concat(c))
				Err(e) => Err(e)
			}
		_ => page
	}
	match steps {
		Ok(ss) => Ok({ steps: ss, pre: x.inputs, nullable: x.nullable })
		Err(e) => Err(Unsupported(e.message()))
	}
}

## An insert's rows, from the value place of `insert` or `insert_many`. A value
## the program has only when it runs (a captured record or list, as `form` in
## `Sql.insert(users, form)`) arrives as one input: its fields become the
## columns, bound row by row when the statement runs (`Batch`). A value the
## compiler knows (literals) is translated into `VALUES` here.
inserted : Sql.Config, Str, Str, Code(v), Code.Ty, Bool -> Sql.Write
inserted = |cfg, schema, table, code, new_ty, many| {
	base = { ctes: [], schema, table, alias: "t1", columns: [], rows: DefaultValues, conflict: Err(None), returning: [] }
	g = code.graph()
	env = env_for(cfg)
	match g.to_tree(g.root_row().id) {
		Block({ defs: [], end: Value([Input(k)]) }) => {
			ty = g.slots().get(k.to_u64()) ?? new_ty
			fields = row_fields_of(if (many) list_item(ty) else ty, env)
			match fields {
				Ok(fs) => { cfg, stmt: Insert(base), rows: Captured({ source: code.first_slot() + k.to_u64(), many, fields: fs }), err: [] }
				Err(why) =>
					match Translate.refuse(code, why) {
						Ok(never) => never
						Err(e) => { cfg, stmt: Insert(base), rows: Fixed, err: [e] }
					}
			}
		}
		_ =>
			match Translate.lowered(code, env, []) {
				Ok(v) =>
					match fixed_rows(v, new_ty, many) {
						Ok(r) => { cfg, stmt: Insert({ ..base, columns: r.columns, rows: Values(r.rows) }), rows: Fixed, err: [] }
						Err(why) => { cfg, stmt: Insert(base), rows: Fixed, err: [why] }
					}
				Err(why) => { cfg, stmt: Insert(base), rows: Fixed, err: [why] }
			}
	}
}

## The rows of a query into a table (`insert_from`, `Into.insert_from`):
## `INSERT .. SELECT`, with the query's result of the type `ty`.
inserted_from : Str, Str, Sql.Selected(db, a), Code.Ty -> Sql.Insert(db, row)
inserted_from = |schema, table, query, ty| {
	Selected.(b) = query
	base = { ctes: [], schema, table, alias: "t1", columns: [], rows: DefaultValues, conflict: Err(None), returning: [] }
	match body_of(b, ty) {
		Ok(stmt) => {
			nested = Translate.renumber(stmt, 2)
			columns = match nested.stmt {
				Select(q) => q.outputs.map(|o| o.alias)
				_ => []
			}
			Insert.({ cfg: b.cfg, stmt: Insert({ ..base, columns, rows: Query(nested.stmt) }), rows: Fixed, err: [] })
		}
		Err(why) => Insert.({ cfg: b.cfg, stmt: Insert(base), rows: Fixed, err: [why] })
	}
}

## The target of `Table.into`, when its insert type passes the insert type check.
into_target : Str, Str, Code.Ty, Code.Ty -> Sql.Into(db, row, new)
into_target = |schema, name, row_ty, new_ty| match Schema.insert_fields(row_ty, new_ty) {
	Ok(_) => SqlInto.({ schema, name })
	Err(why) => crash "Sql.Table.into: the table `${name}`: ${why}"
}

## The insert of `insert_new`, refused when the row's key `id` is a key of
## another row (27 R535): the database generates that key in the other
## table, and an insert into this table must give it.
given_key_refused : Sql.Write, Str, Code.Ty -> Sql.Write
given_key_refused = |w, table_name, row_ty| match key_of_another_row(row_ty) {
	Ok(other) => { ..w, err: w.err.append("insert_new: the key `id` of `${table_name}` is a key of `${other}`, which the app gives here: use `Sql.insert`") }
	Err(_) => w
}

## The row that the key `id` of a nominal row names, when it is another
## nominal row (`Profile := { id : Sql.Key(User), .. }` gives `User`). The
## row's own key names it through the cut cycle (`Recursive`). An alias row
## (`Record`), or a key that names a marker (`Users := []`), gives `Err`.
key_of_another_row : Code.Ty -> Try(Str, [None])
key_of_another_row = |row_ty| match row_ty {
	Named(row_name, _, Record(fields)) =>
		match fields.find_first(|f| f.name == "id") {
			Ok(f) =>
				match f.ty {
					Named(_, [Named(t, _, Record(_)), _, _], _) if t != row_name => Ok(t)
					_ => Err(None)
				}
			Err(_) => Err(None)
		}
	_ => Err(None)
}

## A record type less one field (`insert_new`: the row less `id`).
without_field : Code.Ty, Str -> Code.Ty
without_field = |ty, name| match ty {
	Record(fields) => Record(fields.drop_if(|f| f.name == name))
	Named(n, _, backing) if n != "Builtin.Try" => without_field(backing, name)
	other => other
}

list_item : Code.Ty -> Code.Ty
list_item = |ty| match ty {
	ListOf(item) => item
	Named(_, _, backing) => list_item(backing)
	other => other
}

## The columns of a captured row: each field of its record type, in the order
## the run-time value holds them, with the SQL type of its value.
row_fields_of : Code.Ty, Translate.Env -> Try(List({ name : Str, index : U64, optional : Bool, ty : Ast.SqlType }), Str)
row_fields_of = |ty, env| match ty {
	Named(_, _, backing) => row_fields_of(backing, env)
	Record(fields) => {
		var $out = []
		var $i = 0
		for f in fields {
			value_ty = match f.ty {
				Named(n, [inner, ..], _) if n == "Builtin.Try" => inner
				other => other
			}
			if Translate.has_dec(value_ty) {
				match env.dec {
					Err(why) => return Err("the field `${f.name}` cannot be written: ${why}")
					Ok(_) => {}
				}
			}
			match Translate.sql_type_in(value_ty, env.types) {
				Ok(t) => {
					optional = match f.presence {
						Optional => Bool.True
						_ => Bool.False
					}
					$out = $out.append({ name: f.name, index: $i, optional, ty: t })
				}
				Err(why) => return Err("the field `${f.name}` cannot be written: ${why}")
			}
			$i = $i + 1
		}
		Ok($out)
	}
	_ => Err("the rows of an insert must be records")
}

## The `VALUES` of rows the compiler knows: one cell per field of the insert
## type, `DEFAULT` for a `?:` field a row leaves out.
fixed_rows : Translate.Ev, Code.Ty, Bool -> Try({ columns : List(Str), rows : List(List(Ast.Cell)) }, Str)
fixed_rows = |v, new_ty, many| {
	fields = match new_ty {
		Record(fs) => fs
		Named(_, _, Record(fs)) => fs
		_ => return Err("the rows of an insert must be records")
	}
	items = match (many, v) {
		(Bool.True, ListLit(xs)) => xs
		(Bool.False, _) => [v]
		_ => return Err("the rows of `insert_many` must be a list")
	}
	var $rows = []
	for item in items {
		vals = match item {
			Rec(xs) => xs
			_ => return Err("a row of an insert must be a record")
		}
		var $cells = []
		for f in fields {
			cell = match vals.find_first(|x| x.name == f.name) {
				Ok(x) =>
					match Translate.expr(x.v) {
						Ok(e) => Value(e)
						Err(_) => return Err("the value of `${f.name}` is not one SQL value")
					}
				Err(_) => Default
			}
			$cells = $cells.append(cell)
		}
		$rows = $rows.append($cells)
	}
	Ok({ columns: fields.map(|f| f.name), rows: $rows })
}

## The columns of a conflict target: columns of the table, or a record or
## tuple of them.
conflict_target : Code(f), Try(Translate.Ev, Str) -> Try(List(Str), Str)
conflict_target = |code, t| {
	why = "a conflict target must be columns of the table, such as `|u| u.email` or `|u| (u.team, u.name)`"
	match t {
		Ok(v) =>
			match Translate.keys(v) {
				Ok(keys) =>
					match keys.map_try(
						|k| match k {
							Column(c) if c.source == "t1" => Ok(c.name)
							_ => Err(why)
						},
					) {
						Ok(names) => Ok(names)
						Err(_) => Translate.refuse(code, why)
					}
				Err(_) => Translate.refuse(code, why)
			}
		Err(e) => Err(e)
	}
}

## The clauses of `any_of` (`OR`) or `all_of` (`AND`) as one clause body:
## each one's inputs follow the ones before it, and its slots are shifted
## past them. The clauses must be over the same query, and all over rows or
## all over groups.
clauses_joined : List(Sql.Clause(db, row)), [Any, All] -> Try(Sql.ClauseBody, Str)
clauses_joined = |clauses, how| {
	(name, word) = match how {
		Any => ("any_of", "OR")
		All => ("all_of", "AND")
	}
	var $held = []
	var $exprs = []
	var $shape = ""
	var $having = Bool.False
	var $problem = Ok({})
	for item in clauses {
		Clause.(c) = item
		match Box.unbox(c.value()) {
			Ok(body) => {
				if $exprs.is_empty() {
					$shape = body.shape
					$having = body.having
				} else if body.shape != $shape {
					$problem = Err("Sql.Clause.${name}: the clauses were written over different queries")
				} else if body.having != $having {
					$problem = Err("Sql.Clause.${name}: a condition over groups and a condition over rows cannot be one ${word}")
				}
				$exprs = $exprs.append(Shift.expr(body.expr, $held.len()))
				$held = $held.concat(body.held).concat(c.inputs())
			}
			Err(why) => {
				$problem = Err(why)
			}
		}
	}
	expr = match how {
		Any =>
			match $exprs {
				[] => Literal(Bool(Bool.False))
				[one] => one
				_ => Or($exprs)
			}
		All =>
			match $exprs {
				[] => Literal(Bool(Bool.True))
				[one] => one
				_ => And($exprs)
			}
	}
	match $problem {
		Ok(_) => Ok({ expr, having: $having, shape: $shape, held: $held })
		Err(why) => Err(why)
	}
}

## What a patch writes, or the build stops at the patch: its result
## must be the row as a record, and it must change a field.
patch_of : Code(f), Try(Translate.Ev, Str), Code.Ty, Str, Str -> Try(List({ column : Str, value : Ast.Expr }), Str)
patch_of = |code, result, ty, alias, hint| match result {
	Ok(v) =>
		match Translate.changes(v, ty, alias) {
			Ok(sets) => Ok(sets)
			Err(why) => Translate.refuse(code, "${why}${hint}")
		}
	Err(why) => Err(why)
}

with_conflict : Sql.Write, Try(List(Str), Str), Try([Nothing, Set(List({ column : Str, value : Ast.Expr }))], Str) -> Sql.Write
with_conflict = |w, target, action| match (w.stmt, target, action) {
	(Insert(x), Ok(cols), Ok(a)) => { ..w, stmt: Insert({ ..x, conflict: Ok({ target: cols, action: a, filter: Err(None) }) }) }
	(_, Err(why), _) | (_, _, Err(why)) => { ..w, err: w.err.append(why) }
	_ => { ..w, err: w.err.append("a conflict clause belongs to an insert") }
}

## `RETURNING`: the written table's row (`t1`) read as `out`.
with_returning : Sql.Write, Code(f), Code.Ty -> Sql.Write
with_returning = |w, code, out_ty| {
	target = match w.stmt {
		Insert(x) => { alias: x.alias, name: x.table }
		Update(x) => { alias: x.alias, name: x.table }
		Delete(x) => { alias: x.alias, name: x.table }
		_ => { alias: "t1", name: "" }
	}
	outs = match Translate.lowered(code, env_for(w.cfg), [Translate.row(target.alias, target.name)]) {
		Ok(v) =>
			match env_for(w.cfg).dec {
				Err(why) if Translate.has_dec(out_ty) => Err("a result with a Dec column: ${why}")
				_ => Translate.outputs(v, out_ty)
			}
		Err(why) => Err(why)
	}
	match outs {
		Ok(os) =>
			match w.stmt {
				Insert(x) => { ..w, stmt: Insert({ ..x, returning: os }) }
				Update(x) => { ..w, stmt: Update({ ..x, returning: os }) }
				Delete(x) => { ..w, stmt: Delete({ ..x, returning: os }) }
				_ => w
			}
		Err(why) => { ..w, err: w.err.append(why) }
	}
}

updated : Sql.Config, Str, Str, Str, Try(Ast.Source, [None]), Try(Translate.Ev, Str), Try(List({ column : Str, value : Ast.Expr }), Str) -> Sql.Write
updated = |cfg, schema, table, alias, from, test, sets| {
	filter = match test {
		Ok(v) => Translate.expr(v)
		Err(why) => Err(why)
	}
	base = { ctes: [], schema, table, alias, set: [], from, filter: Err(None), returning: [] }
	match (filter, sets) {
		(Ok(e), Ok(xs)) => { cfg, stmt: Update({ ..base, set: xs, filter: Ok(e) }), rows: Fixed, err: [] }
		(Err(why), _) | (_, Err(why)) => { cfg, stmt: Update(base), rows: Fixed, err: [why] }
	}
}

deleted : Sql.Config, Str, Str, Try(Ast.Source, [None]), Try(Translate.Ev, Str) -> Sql.Write
deleted = |cfg, schema, table, using, test| {
	base = { ctes: [], schema, table, alias: "t1", using, filter: Err(None), returning: [] }
	filter = match test {
		Ok(v) => Translate.expr(v)
		Err(why) => Err(why)
	}
	match filter {
		Ok(e) => { cfg, stmt: Delete({ ..base, filter: Ok(e) }), rows: Fixed, err: [] }
		Err(why) => { cfg, stmt: Delete(base), rows: Fixed, err: [why] }
	}
}

## The finished write, rendered while the compiler runs, as `ready_of` does
## for a read. An insert of captured rows keeps a template instead of text:
## one step that `run!` writes out for its rows (`Batch`).
write_ready : Sql.Write, List(Str), (List(Str), List(Dialects.Reply) -> Try(out, Sql.Error)) -> Sql.Prepared(db, out)
write_ready = |w, nullable, read| match w.err {
	[first, ..] => crash "translation refused: ${first}"
	[] =>
		match (w.rows, w.stmt) {
			(Captured(c), Insert(x)) =>
				match Render.template(w.cfg.spec(), w.cfg.plugins(), w.cfg.tables(), x, { source: Input(c.source), many: c.many, fields: c.fields }) {
					Ok(t) => {
						step = { sql: "", plan: [], columns: t.result_columns, kind: Write }
						Prepared.(Code.Bound.of(Box.box(Ok({ steps: [step], pre: [], read, nullable, atomic: Bool.False, batches: [{ step: 0, template: t, expand: Batch.expander }] }))))
					}
					Err(e) => crash "translation refused: ${e.message()}"
				}
			_ => ready_of(w.cfg, Ok(w.stmt), nullable, read)
		}
}

## The decoder of a write's `RETURNING`: the rows of every reply, in order
## (an insert of several shapes on SQLite has a reply per shape).
read_returned : List(Str), List(Dialects.Reply) -> Try(List(row), Sql.Error) where [row.Sql.Readable]
read_returned = |nullable, replies| replies.map_try(|reply| Decode.rows(reply, nullable).map_err(decode_error)).map_ok(|xs| xs.join_map(|x| x))

## The decoder of a read: one reply, each row as a `row`, with the
## nullable columns of the result type (`nullable`, data that `ready()` keeps
## in the payload while the compiler runs).
##
## Every decoder that a bound value holds is a top-level function with no
## captures, and its data is a field of the payload. A closure that a
## generic function returns (`|nullable| |replies| ..`) would be a different
## function at every call site of a chain whose lambda captures a run-time
## value, and the compiler (since roc-lang/roc#13116) then specialises every
## user function that takes the `Prepared` once per site.
read_list : List(Str), List(Dialects.Reply) -> Try(List(row), Sql.Error) where [row.Sql.Readable]
read_list = |nullable, replies| match replies {
	[reply] => Decode.rows(reply, nullable).map_err(decode_error)
	_ => Err(Protocol("a read expects one reply, and the driver gave ${replies.len().to_str()}"))
}

## The decoder of `Sql.Unchecked.query`: the reply's shape against
## the row type (`Decode.shape`), then its rows. A top-level function with no
## captures.
read_unchecked : List(Str), List(Dialects.Reply) -> Try(List(row), Sql.Error) where [row.Sql.Readable]
read_unchecked = |nullable, replies| match replies {
	[reply] => {
		proxy : Code.Proxy(row)
		proxy = Code.proxy()
		match Decode.shape(reply, Code.ty_of(proxy)) {
			Ok({}) => Decode.rows(reply, nullable).map_err(decode_error)
			Err(p) => Err(decode_error(p))
		}
	}
	_ => Err(Protocol("a read expects one reply, and the driver gave ${replies.len().to_str()}"))
}

## The decoder of `Sql.Unchecked.rows`: the rows as they came, and
## the column names from the reply's columns or its first row.
read_raw_rows : List(Str), List(Dialects.Reply) -> Try(Sql.Unchecked.Rows, Sql.Error)
read_raw_rows = |_, replies| match replies {
	[reply] => {
		columns = match reply.?columns {
			Ok(cs) => cs.map(|c| c.name)
			Err(_) => (reply.rows.first() ?? []).map(|c| c.name)
		}
		Ok({ columns, rows: reply.rows })
	}
	_ => Err(Protocol("a read expects one reply, and the driver gave ${replies.len().to_str()}"))
}

## Bytes as `\x` and two lowercase hex digits each (`Sql.Unchecked.cell_text`).
hex_text : List(U8) -> Str
hex_text = |bs| {
	digits = "0123456789abcdef".to_utf8()
	var $out = ['\\', 'x']
	for b in bs {
		$out = $out.append(digits.get((b // 16).to_u64()) ?? '0').append(digits.get((b % 16).to_u64()) ?? '0')
	}
	Str.from_utf8($out) ?? ""
}

## The decoder of `ready_one`: the first row of the one reply, or
## `NotFound` when it has none. A top-level function with no captures.
# Written with `rows.first()`, not a match on `read_list`'s result with the
# pattern `Ok([first, ..])`: that form makes `roc build` (088b758) crash
# with SIGSEGV in `boxy_lowering` for a PostgreSQL chain whose lambda captures
# a value (Phase 14, agent F).
read_head : List(Str), List(Dialects.Reply) -> Try(Try(row, [NotFound]), Sql.Error) where [row.Sql.Readable]
read_head = |nullable, replies| match replies {
	[reply] =>
		match Decode.rows(reply, nullable) {
			Ok(rows) =>
				match rows.first() {
					Ok(x) => Ok(Ok(x))
					Err(_) => Ok(Err(NotFound))
				}
			Err(p) => Err(decode_error(p))
		}
	_ => Err(Protocol("a read expects one reply, and the driver gave ${replies.len().to_str()}"))
}

## The decoder of `ready_single`: the one row of the one reply,
## `NotFound` when it has none, `MoreThanOne` when it has more (counted
## before any row is decoded). A top-level function with no captures.
read_single : List(Str), List(Dialects.Reply) -> Try(Try(row, [NotFound, MoreThanOne]), Sql.Error) where [row.Sql.Readable]
read_single = |nullable, replies| match replies {
	[reply] =>
		if reply.rows.len() > 1 {
			Ok(Err(MoreThanOne))
		} else {
			match Decode.rows(reply, nullable) {
				Ok(rows) =>
					match rows.first() {
						Ok(x) => Ok(Ok(x))
						Err(_) => Ok(Err(NotFound))
					}
				Err(p) => Err(decode_error(p))
			}
		}
	_ => Err(Protocol("a read expects one reply, and the driver gave ${replies.len().to_str()}"))
}

## The decoder of `ready_value`: the one row of the one reply. Any
## other number of rows is a `Protocol` error: an aggregate over every row
## gives one row.
read_value : List(Str), List(Dialects.Reply) -> Try(row, Sql.Error) where [row.Sql.Readable]
read_value = |nullable, replies| match read_list(nullable, replies) {
	Ok([one]) => Ok(one)
	Ok(rows) => Err(Protocol("`ready_value` reads one row, and the driver gave ${rows.len().to_str()}"))
	Err(e) => Err(e)
}

## The decoder of `returning_one`: the one row that the insert
## returned. Any other number of rows is a `Protocol` error.
read_returned_one : List(Str), List(Dialects.Reply) -> Try(row, Sql.Error) where [row.Sql.Readable]
read_returned_one = |nullable, replies| match read_returned(nullable, replies) {
	Ok([one]) => Ok(one)
	Ok(rows) => Err(Protocol("`returning_one` reads one row, and the driver gave ${rows.len().to_str()}"))
	Err(e) => Err(e)
}

decode_error : Decode.Problem -> Sql.Error
decode_error = |p| match p {
	Decode(x) => Decode(x)
}

## The decoder of statements that return no rows (`create`, `setup`).
read_unit : List(Str), List(Dialects.Reply) -> Try({}, Sql.Error)
read_unit = |_, _| Ok({})

## The decoder of `all([])`: no statements, no results.
read_empty : List(Str), List(Dialects.Reply) -> Try(List(a), Sql.Error)
read_empty = |_, _| Ok([])

## `Sql.read_written` as a payload's decoder.
read_written_of : List(Str), List(Dialects.Reply) -> Try(Sql.Written, Sql.Error)
read_written_of = |_, replies| Sql.read_written(replies)

# ---------------------------------------------------------------------------
# `Sql.Unchecked` (05 §3.13). Run-time code, not generic over the dialect: the
# statement is the pieces' text with the dialect's placeholder for each value.

## The pieces of an interpolated literal: each segment's text, then the value
## that follows it.
interleaved : List(Str), List(Dialects.Param) -> List(Sql.Unchecked.Piece)
interleaved = |segments, values| {
	var $out = []
	var $i = 0
	for s in segments {
		if !s.is_empty() {
			$out = $out.append(Text(s))
		}
		match values.get($i) {
			Ok(v) => {
				$out = $out.append(Value(v))
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	$out
}

## One step from the pieces: their text, a placeholder for each value
## (numbered from 1 in order, or the dialect's one positional form), and the
## values as `Pre` inputs, so that `then`, `all` and `atomic` rebase them as
## they rebase any other statement's.
unchecked_step : (U64 -> Str), List(Sql.Unchecked.Piece), List(Str) -> { step : Sql.Step, pre : List(Code.Value) }
unchecked_step = |placeholder, pieces, columns| {
	var $sql = ""
	var $plan = []
	var $pre = []
	for p in pieces {
		match p {
			Text(text) => {
				$sql = Str.concat($sql, text)
			}
			Value(v) => {
				k = $pre.len()
				$sql = Str.concat($sql, placeholder(k))
				ty = match v {
					Bytes(_) => Bytes
					_ => Text
				}
				$plan = $plan.append({ from: Pre(k), ty })
				$pre = $pre.append(param_value(v))
			}
		}
	}
	{ step: { sql: $sql, plan: $plan, columns, kind: Write }, pre: $pre }
}

## A parameter as the input value that `Bind.param` turns back into it. A
## `Typed` value is bound as its text.
param_value : Dialects.Param -> Code.Value
param_value = |p| match p {
	Null => Absent
	Bool(b) => Bool(b)
	Int(n) => Int(n.to_i128())
	Real(f) => Frac(f)
	Text(s) => Str(s)
	Bytes(bs) => List(bs.map(|b| Int(b.to_i128())))
	Typed(x) => Str(x.text)
}

## The names of a result's columns, for the request: a record's fields, a
## tuple's places, or `value` for one value. A request with none returns no rows.
result_columns : Code.Ty -> List(Str)
result_columns = |ty| match ty {
	Record(fields) => fields.map(|f| f.name)
	Tuple(items) => items.map_with_index(|_, i| i.to_str())
	_ => ["value"]
}

## A payload with its own inputs moved to `pre` (`Input(k)` becomes
## `Pre(k)` after the earlier ones), so it can be rebuilt at run time.
settled : Sql.Payload(a), List(Code.Value) -> Sql.Payload(a)
settled = |p, inputs| {
	at = p.pre.len()
	{ ..p, steps: p.steps.map(|step| rebased(step, 0, at)), pre: p.pre.concat(inputs), batches: p.batches.map(|b| { ..b, template: Batch.rebased(b.template, 0, at) }) }
}

## A step whose `Pre(k)` is now `Pre(offset + k)`, and whose `Input(k)` is
## `Pre(offset + inputs_at + k)`.
rebased : Sql.Step, U64, U64 -> Sql.Step
rebased = |step, offset, inputs_at| {
	..step,
	plan: step.plan.map(
		|slot| {
			from = match slot.from {
				Input(k) => Pre(offset + inputs_at + k)
				Pre(k) => Pre(offset + k)
				Extra(name) => Extra(name)
			}
			{ ..slot, from }
		},
	),
}

## Two payloads as one: the first's steps, then the second's, with every
## input in `pre`, and a decoder that splits the replies.
sequenced : Sql.Payload(a), List(Code.Value), Sql.Payload(b), List(Code.Value), (a, b -> c) -> Sql.Payload(c)
sequenced = |p, p_inputs, q, q_inputs, combine| {
	first = settled(p, p_inputs)
	second = settled(q, q_inputs)
	offset = first.pre.len()
	n = first.steps.len()
	read_first = first.read
	read_second = second.read
	{
		steps: first.steps.concat(second.steps.map(|step| rebased(step, offset, 0))),
		pre: first.pre.concat(second.pre),
		atomic: first.atomic or second.atomic,
		batches: first.batches.concat(second.batches.map(|b| { ..b, step: n + b.step, template: Batch.rebased(b.template, offset, 0) })),
		read: |_, replies| {
			a = read_first(first.nullable, replies.take_first(n))?
			b = read_second(second.nullable, replies.drop_first(n))?
			Ok(combine(a, b))
		},
		nullable: [],
	}
}

# ---------------------------------------------------------------------------
# The runner (05 §11): binding, the requests, transactions, errors. Run-time
# code (08 §7).

## What a connection knows about its dialect at run time: the `BEGIN` of an
## `atomic()` statement, the statements of a transaction for its options,
## how a list binds, how savepoints are written, whether an error aborts the
## transaction, how a server failure is classified, and what the migration
## runner and `verify!` need: the dialect's name (a file's header
## names it), the runners' lock, the statements around a rebuild's
## transaction, how a plan alters a table, and the catalog.
Facts : {
	begin : Str,
	tx_begin : Dialects.TxMode -> Try(Dialects.TxStart, Str),
	lists : [JsonArray, ArrayLiteral],
	savepoints : [Standard, SaveTransaction, NoSavepoints],
	error_aborts : Bool,
	classify : Dialects.ServerFailure -> Dialects.ServerError,
	dialect : Str,
	lock : Dialects.MigrationLock,
	rebuild_outside : { before : List(Str), after : List(Str) },
	alter : [InPlace, Rebuild, Copy],

	## False: DDL commits the open transaction (MySQL), so every section runs
	## on the no-transaction path.
	transactional_ddl : Bool,

	## The history table's `CREATE TABLE IF NOT EXISTS`, and how the runner
	## quotes the history's names.
	history_table : Str,
	quote : Str -> Str,
	catalog : Dialects.Catalog,

	## The plugins' `transform_row`, in plugin order.
	rows : List(Dialects.RowTransform),
}

## The replies with each row rewritten by the plugins' `transform_row`.
rows_transformed : List(Dialects.Reply), List(Dialects.RowTransform) -> List(Dialects.Reply)
rows_transformed = |replies, fs|
	if fs.is_empty() {
		replies
	} else {
		var $out = []
		for reply in replies {
			var $rows = []
			for row in reply.rows {
				var $r = row
				for f in fs {
					$r = f.apply($r)
				}
				$rows = $rows.append($r)
			}
			$out = $out.append({ ..reply, rows: $rows })
		}
		$out
	}

# The body of `connect!`, with the error untagged (03 R488).
open_conn! : Dialects.Driver, Sql.Config => Try(ConnState, Sql.Error)
open_conn! = |driver, cfg| {
	spec = cfg.spec()
	a = spec.adapter
	m = spec.migrations
	facts = {
		begin: a.begin_atomic,
		tx_begin: a.begin,
		lists: a.list_param,
		savepoints: a.?savepoints ?? Standard,
		error_aborts: a.?error_aborts ?? Bool.False,
		classify: spec.classify,
		dialect: spec.name,
		lock: m.lock,
		rebuild_outside: m.rebuild_outside,
		alter: m.alter,
		transactional_ddl: m.transactional_ddl,
		history_table: m.?history_table ?? Migrate.bootstrap,
		quote: |name| (spec.quote_ident)(name) ?? name,
		catalog: m.catalog,
		rows: cfg.plugins().join_map(|p| p.transform_row),
	}
	connection = match (driver.acquire!)({}) {
		Ok(x) => x
		Err(e) => return Err(driver_error(e, facts.classify))
	}
	# A statement that the driver's login already did is not sent (03 R376).
	preset = connection.?preset ?? []
	for text in spec.on_connect.concat(cfg.plugins().join_map(|p| p.on_connect)).drop_if(|t| preset.contains(t)) {
		match (connection.execute!)(plain(text)) {
			Ok(_) => {}
			Err(e) => {
				(connection.release!)({})
				return Err(driver_error(e, facts.classify))
			}
		}
	}
	sleep! = match driver.?sleep! {
		Ok(f) => f
		Err(MissingField) => |_| {}
	}
	Ok({ connection, extras: [], facts, sleep!, prepared: [] })
}

ConnState : {
	connection : Dialects.Connection,
	extras : List({ name : Str, value : Dialects.Param }),
	facts : Facts,
	sleep! : U64 => {},
	prepared : List(Named),
}

## A text that `Conn.prepare!` prepared on the session, and its name.
Named : { sql : Str, name : Str }

## A transaction's pinned connection, and how many savepoints are open.
TxState : {
	pinned : Dialects.Pinned,
	extras : List({ name : Str, value : Dialects.Param }),
	facts : Facts,
	depth : U64,
	attempt : U64,
	prepared : List(Named),
}

## A statement with no parameters and no result rows.
plain : Str -> Dialects.Request
plain = |text| { sql: text, params: [], columns: [], returns_rows: Bool.False }

driver_error : Dialects.DriverError, (Dialects.ServerFailure -> Dialects.ServerError) -> Sql.Error
driver_error = |e, classify| match e {
	Server(f) => Server(classify(f))
	Connection(why) => Connection(why)
	Timeout(why) => Timeout(why)
	Protocol(why) => Protocol(why)
	InTransaction => Busy(InTransaction)
}

## The class of a server error as the first line of `Sql.error_text` names it,
## and the fields that line already shows.
server_class : Dialects.ServerError -> { label : Str, shows : [Constraint, Column, Neither] }
server_class = |s| {
	named = |what, name| if (name.is_empty()) " (${what})" else " (${what} \"${name}\")"
	match s {
		Unique({ constraint, .. }) => { label: named("unique key", constraint), shows: if (constraint.is_empty()) Neither else Constraint }
		ForeignKey({ constraint, .. }) => { label: named("foreign key", constraint), shows: if (constraint.is_empty()) Neither else Constraint }
		Check({ constraint, .. }) => { label: named("check", constraint), shows: if (constraint.is_empty()) Neither else Constraint }
		NotNull({ column, .. }) => { label: named("not null column", column), shows: if (column.is_empty()) Neither else Column }
		Serialization(_) => { label: " (serialization failure)", shows: Neither }
		Deadlock(_) => { label: " (deadlock)", shows: Neither }
		Busy(_) => { label: " (busy)", shows: Neither }
		BusySnapshot(_) => { label: " (busy snapshot)", shows: Neither }
		LockNotAvailable(_) => { label: " (lock not available)", shows: Neither }
		Other(_) => { label: "", shows: Neither }
	}
}

## `Sql.error_text`.
error_text_of : Sql.Error -> Str
error_text_of = |e| match e {
	Unsupported(why) => "unsupported: ${why}"
	Server(s) => {
		i = s.info()
		c = server_class(s)
		line = |label, value| if (value.is_empty()) [] else ["${label}: ${value}"]
		table = if (i.schema.is_empty()) i.table else if (i.table.is_empty()) "" else "${i.schema}.${i.table}"
		shows_column = match c.shows {
			Column => Bool.True
			_ => Bool.False
		}
		shows_constraint = match c.shows {
			Constraint => Bool.True
			_ => Bool.False
		}
		lines = ["server error ${i.code}${c.label}: ${i.message}"]
			.concat(line("detail", i.detail))
			.concat(line("hint", i.hint))
			.concat(if (i.position == 0) [] else ["position: ${i.position.to_str()}"])
			.concat(line("context", i.context))
			.concat(line("table", table))
			.concat(if (shows_column) [] else line("column", i.column))
			.concat(line("data_type", i.data_type))
			.concat(if (shows_constraint) [] else line("constraint", i.constraint))
		Str.join_with(lines, "\n")
	}
	Decode({ column, expected, found }) => "decode error in column \"${column}\": expected ${expected}, found ${found}"
	Bind({ slot, message }) => "bind error in parameter ${slot.to_str()}: ${message}"
	Connection(why) => "connection error: ${why}"
	Timeout(why) => "timeout: ${why}"
	Protocol(why) => "protocol error: ${why}"
	Busy(InTransaction) => "busy: the connection's session is in a transaction (use `tx.run!` in the body of `transaction!`)"
	Busy(Pool) => "busy: the driver's pool is full"
	RolledBack => "rolled back: the server answered COMMIT with ROLLBACK (a statement of the transaction failed)"
	Migration({ name, problem }) => {
		what = match problem {
			Changed => "an applied file changed"
			OutOfOrder => "the file comes before an applied one"
			Text(why) => why
			Edit => "a `-- reify: edit` line is left in the file"
			ForeignKeyCheck(table) => "the foreign key check failed on the table ${table}"
			Unplanned(statements) => "the schema has changes that no file plans:\n${Str.join_with(statements, "\n")}"
		}
		if (name.is_empty()) "migration: ${what}" else "migration ${name}: ${what}"
	}
	NotFound => "not found"
}

## The requests of a payload: each step with its parameters bound.
requests_of : List({ name : Str, value : Dialects.Param }), Facts, Sql.Payload({}), List(Code.Value) -> Try(List(Dialects.Request), Sql.Error)
requests_of = |extras, facts, p, inputs| {
	var $out = []
	for step in p.steps {
		# A NUL ends a C string: the server would see a shorter statement (03 R291).
		if step.sql.contains("\u(0)") {
			return Err(Unsupported("the statement text contains the byte 0"))
		}
		match Bind.plan(step.plan, { inputs, pre: p.pre, extras, lists: facts.lists }) {
			Ok(params) => {
				$out = $out.append({ sql: step.sql, params, columns: step.columns, returns_rows: !step.columns.is_empty() })
			}
			Err(b) => return Err(Bind(b))
		}
	}
	Ok($out)
}

run_payload! : ConnState, Sql.Payload(out), List(Code.Value) => Try(out, Sql.Error)
run_payload! = |c, p, inputs| {
	replies = run_core!(c, core_of(p), inputs)?
	(p.read)(p.nullable, replies)
}

## The payload without its decoder. The code that expands, binds and sends a
## statement takes this, so a program holds one copy of it for all its result
## types, not one per type.
core_of : Sql.Payload(out) -> Sql.Payload({})
core_of = |p| { steps: p.steps, pre: p.pre, read: |_, _| Ok({}), nullable: p.nullable, atomic: p.atomic, batches: p.batches }

## `run_payload!` up to the replies, one reply per step of the payload.
run_core! : ConnState, Sql.Payload({}), List(Code.Value) => Try(List(Dialects.Reply), Sql.Error)
run_core! = |c, p, inputs| {
	x = expanded(p, inputs)?
	requests = requests_of(c.extras, c.facts, x.payload, x.inputs)?
	# A step that became several statements (an insert split by row shape or by
	# `max_params`) is all or nothing: the whole request runs in one
	# transaction (12 F-5.5).
	split = x.counts.any(|n| n > 1)
	kinds = x.payload.steps.map(|step| step.kind)
	replies = if (x.payload.atomic or split) run_atomic!(c, requests, kinds)? else run_sequence!(c, requests, kinds)?
	Ok(regrouped(rows_transformed(replies, c.facts.rows), x.counts))
}

## `Conn.ping!`: the driver's `status!`, else `SELECT 1`.
conn_ping! : ConnState => Try({}, Sql.Error)
conn_ping! = |c| match c.connection.?status! {
	Ok(status!) =>
		match status!({}) {
			Ok(Idle) => Ok({})
			Ok(_) => Err(Busy(InTransaction))
			Err(e) => Err(driver_error(e, c.facts.classify))
		}
	Err(_) => {
		_ = run_each!(c.connection.execute!, c.facts.classify, [{ sql: "SELECT 1", params: [], columns: [], returns_rows: Bool.True }])?
		Ok({})
	}
}

## `Conn.prepare!`: the texts of the payload's statements, as `run!` would
## send them, prepared by the driver. A script step is not prepared.
prepare_payload! : ConnState, Sql.Payload(out), List(Code.Value) => Try(ConnState, Sql.Error)
prepare_payload! = |c, p, inputs| {
	x = expanded(core_of(p), inputs)?
	requests = requests_of(c.extras, c.facts, x.payload, x.inputs)?
	conn_prepare!(c, prepared_texts(requests, x.payload.steps.map(|step| step.kind)))
}

## The texts of the requests that are not scripts, each once.
prepared_texts : List(Dialects.Request), List(StepKind) -> List(Str)
prepared_texts = |requests, kinds| {
	var $out = []
	var $i = 0
	for r in requests {
		if !is_script(kinds.get($i) ?? Write) and !$out.contains(r.sql) {
			$out = $out.append(r.sql)
		}
		$i = $i + 1
	}
	$out
}

expect prepared_texts([plain("A"), plain("B"), plain("A"), plain("C")], [Read, Script, Write, Write]) == ["A", "C"]

## Prepares each text that the connection does not have yet, with the
## driver's `prepare!`. A driver without `prepare!` and `execute_named!`
## leaves the connection as it is.
conn_prepare! : ConnState, List(Str) => Try(ConnState, Sql.Error)
conn_prepare! = |c, texts| match (c.connection.?prepare!, c.connection.?execute_named!) {
	(Ok(prepare!), Ok(_)) => {
		var $prepared = c.prepared
		for text in texts {
			if !$prepared.any(|x| x.sql == text) {
				name = statement_name(text)
				match prepare!(name, text) {
					Ok({}) => {
						$prepared = $prepared.append({ sql: text, name })
					}
					Err(e) => return Err(driver_error(e, c.facts.classify))
				}
			}
		}
		Ok({ ..c, prepared: $prepared })
	}
	_ => Ok(c)
}

## The name of a prepared text: `r` and the first 24 hex digits of the
## text's SHA-256, so one text has one name on every `Conn` of a session.
statement_name : Str -> Str
statement_name = |text| "r${Str.from_utf8_lossy(Crypto.SHA256.hash(text.to_utf8()).to_hex().to_utf8().take_first(24))}"

expect statement_name("abc") == "rba7816bf8f01cfea414140de"

## `execute!`, with a request whose text is prepared sent by its name through
## `execute_named!`. A driver without `execute_named!`, or a connection with
## nothing prepared, is `execute!` itself.
named_execute : (Dialects.Request => Try(Dialects.Reply, Dialects.DriverError)), Try((Str, Dialects.Request => Try(Dialects.Reply, Dialects.DriverError)), [MissingField]), List(Named) -> (Dialects.Request => Try(Dialects.Reply, Dialects.DriverError))
named_execute = |execute!, named, prepared| match named {
	Ok(execute_named!) if !prepared.is_empty() =>
		|r| match prepared.find_first(|x| x.sql == r.sql) {
			Ok(x) => execute_named!(x.name, r)
			Err(_) => execute!(r)
		}
	_ => execute!
}

## A payload inside a transaction (`tx.run!`): the same requests on the
## pinned connection. A payload that is all or nothing by itself runs inside
## a savepoint instead of a second `BEGIN`.
tx_payload! : TxState, Sql.Payload(out), List(Code.Value) => Try(out, Sql.Error)
tx_payload! = |t, p, inputs| {
	replies = tx_core!(t, core_of(p), inputs)?
	(p.read)(p.nullable, replies)
}

## `tx_payload!` up to the replies (`run_core!`).
tx_core! : TxState, Sql.Payload({}), List(Code.Value) => Try(List(Dialects.Reply), Sql.Error)
tx_core! = |t, p, inputs| {
	x = expanded(p, inputs)?
	requests = requests_of(t.extras, t.facts, x.payload, x.inputs)?
	split = x.counts.any(|n| n > 1)
	kinds = x.payload.steps.map(|step| step.kind)
	replies = if (x.payload.atomic or split) sp_run!(t, requests, kinds)? else tx_sequence!(t, requests, kinds)?
	Ok(regrouped(rows_transformed(replies, t.facts.rows), x.counts))
}

## The replies of the statements a payload became, as one reply per step of
## the payload: a step written out as several statements gets their rows in
## order, and the sum of what they changed.
regrouped : List(Dialects.Reply), List(U64) -> List(Dialects.Reply)
regrouped = |replies, counts|
	if counts.all(|n| n == 1) {
		replies
	} else {
		var $out = []
		var $at = 0
		for n in counts {
			part = replies.sublist({ start: $at, len: n })
			$at = $at + n
			$out = $out.append(
				match part {
					[one] => one
					_ => { rows: part.join_map(|r| r.rows), affected: part.fold(0, |sum, r| sum + r.affected), tag: part.last().map_ok(|r| r.tag) ?? "" }
				},
			)
		}
		$out
	}

## A payload ready to bind: each batch step written out for its rows (`Batch`),
## with the row values appended to `pre`, and how many statements each step of
## `p` became. A payload with no batch step is unchanged.
expanded : Sql.Payload({}), List(Code.Value) -> Try({ payload : Sql.Payload({}), inputs : List(Code.Value), counts : List(U64) }, Sql.Error)
expanded = |p, inputs| match p.batches {
	[] => Ok({ payload: p, inputs, counts: p.steps.map(|_| 1) })
	_ => {
		s = settled(p, inputs)
		var $steps = []
		var $pre = s.pre
		var $counts = []
		var $i = 0
		for step in s.steps {
			index = $i
			match s.batches.find_first(|b| b.step == index) {
				Ok(b) => {
					given = match b.template.source {
						Pre(k) => s.pre.get(k) ?? Absent
						Input(k) => inputs.get(k) ?? Absent
					}
					# A row with a column type of the package arrives as the
					# bytes `Bind.Format` wrote (`Code.Binds`).
					value = match given {
						Encoded(bytes) =>
							match Bind.decoded(bytes, b.template.fields) {
								Ok(v) => v
								Err(why) => return Err(Bind({ slot: 0, message: why }))
							}
						_ => given
					}
					match b.expand.run(b.template, value, $pre.len()) {
						Ok(x) => {
							$steps = $steps.concat(x.steps)
							$pre = $pre.concat(x.cells)
							$counts = $counts.append(x.steps.len())
						}
						Err(why) => return Err(Unsupported(why))
					}
				}
				Err(_) => {
					$steps = $steps.append(step)
					$counts = $counts.append(1)
				}
			}
			$i = $i + 1
		}
		Ok({ payload: { ..s, steps: $steps, pre: $pre, batches: [] }, inputs: [], counts: $counts })
	}
}

## Each request in turn; the first failure ends the run.
run_each! : (Dialects.Request => Try(Dialects.Reply, Dialects.DriverError)), (Dialects.ServerFailure -> Dialects.ServerError), List(Dialects.Request) => Try(List(Dialects.Reply), Sql.Error)
run_each! = |execute!, classify, requests| {
	var $replies = []
	for r in requests {
		match execute!(r) {
			Ok(reply) => {
				$replies = $replies.append(reply)
			}
			Err(e) => return Err(driver_error(e, classify))
		}
	}
	Ok($replies)
}

## What a step is: a read, a write, or a script (`Sql.Step.kind`).
StepKind : [Read, Write, Script]

## A driver's optional `script!`.
ScriptFn : Try((Str => Try({}, Dialects.DriverError)), [MissingField])

is_script : StepKind -> Bool
is_script = |k| match k {
	Script => Bool.True
	_ => Bool.False
}

is_read : StepKind -> Bool
is_read = |k| match k {
	Read => Bool.True
	_ => Bool.False
}

## The reply of a script: no rows, nothing counted.
script_reply : Dialects.Reply
script_reply = { rows: [], affected: 0, tag: "" }

## A script on a driver whose connection has no `script!`.
no_script : Sql.Error
no_script = Unsupported("this driver cannot run a script: its connection has no `script!`")

## One request: a script through the driver's `script!`, any other through `execute!`.
run_one! : (Dialects.Request => Try(Dialects.Reply, Dialects.DriverError)), ScriptFn, StepKind, Dialects.Request => Try(Dialects.Reply, [Driver(Dialects.DriverError), NoScript])
run_one! = |execute!, script, kind, r| match kind {
	Script =>
		match script {
			Ok(script!) => script!(r.sql).map_ok(|_| script_reply).map_err(|e| Driver(e))
			Err(_) => Err(NoScript)
		}
	_ => execute!(r).map_err(|e| Driver(e))
}

## Each request in turn, a script through `script!`; the first failure ends the run.
run_steps! : (Dialects.Request => Try(Dialects.Reply, Dialects.DriverError)), ScriptFn, (Dialects.ServerFailure -> Dialects.ServerError), List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
run_steps! = |execute!, script, classify, requests, kinds| {
	var $replies = []
	var $i = 0
	for r in requests {
		match run_one!(execute!, script, kinds.get($i) ?? Write, r) {
			Ok(reply) => {
				$replies = $replies.append(reply)
			}
			Err(Driver(e)) => return Err(driver_error(e, classify))
			Err(NoScript) => return Err(no_script)
		}
		$i = $i + 1
	}
	Ok($replies)
}

## A flight's failure as the error of its step alone (the index is dropped).
flight_error : Dialects.StepFailure, (Dialects.ServerFailure -> Dialects.ServerError) -> Sql.Error
flight_error = |f, classify| driver_error(f.error, classify)

## Whether a sequence that is not `atomic()` goes in one flight: two or more
## steps, all of them reads. A sequence with a write runs step by
## step, so an earlier write stays when a later step fails.
flies : List(StepKind) -> Bool
flies = |kinds| kinds.len() >= 2 and kinds.all(is_read)

## A sequence that is not `atomic()`, on an unpinned connection: reads in one
## `run_all!` where the driver has it, else each request in turn.
run_sequence! : ConnState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
run_sequence! = |c, requests, kinds| match c.connection.?run_all! {
	Ok(all!) if flies(kinds) => all!(requests).map_err(|f| flight_error(f, c.facts.classify))
	_ => run_steps!(named_execute(c.connection.execute!, c.connection.?execute_named!, c.prepared), c.connection.?script!, c.facts.classify, requests, kinds)
}

## The same in a transaction, on its pinned connection.
tx_sequence! : TxState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
tx_sequence! = |t, requests, kinds| match t.pinned.?run_all! {
	Ok(all!) if flies(kinds) => all!(requests).map_err(|f| flight_error(f, t.facts.classify))
	_ => run_steps!(named_execute(t.pinned.execute!, t.pinned.?execute_named!, t.prepared), t.pinned.?script!, t.facts.classify, requests, kinds)
}

## The requests in one transaction. With the driver's `run_all!`,
## one call: the driver's unit is the transaction (PostgreSQL: one implicit
## transaction, one round trip). Else, or when a step is a script: `BEGIN`
## (the dialect's text), each request, `COMMIT`. A failure sends `ROLLBACK`
## and is the result; a `COMMIT` that the server answers with the tag
## `ROLLBACK` is `RolledBack`.
run_atomic! : ConnState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
run_atomic! = |c, requests, kinds| match c.connection.?run_all! {
	Ok(all!) if !kinds.any(is_script) and !requests.is_empty() => all!(requests).map_err(|f| flight_error(f, c.facts.classify))
	_ => run_begun!(c, requests, kinds)
}

## `BEGIN`, each request, `COMMIT`.
run_begun! : ConnState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
run_begun! = |c, requests, kinds| {
	pinned = match (c.connection.begin!)(c.facts.begin) {
		Ok(x) => x
		Err(e) => return Err(driver_error(e, c.facts.classify))
	}
	exec! = named_execute(pinned.execute!, pinned.?execute_named!, c.prepared)
	var $replies = []
	var $i = 0
	for r in requests {
		match run_one!(exec!, pinned.?script!, kinds.get($i) ?? Write, r) {
			Ok(reply) => {
				$replies = $replies.append(reply)
				$i = $i + 1
			}
			Err(NoScript) => {
				_ = (pinned.execute!)(plain("ROLLBACK"))
				return Err(no_script)
			}
			Err(Driver(e)) => {
				_ = (pinned.execute!)(plain("ROLLBACK"))
				return Err(driver_error(e, c.facts.classify))
			}
		}
	}
	match (pinned.execute!)(plain("COMMIT")) {
		Ok(reply) if reply.tag == "ROLLBACK" => Err(RolledBack)
		Ok(_) => Ok($replies)
		Err(e) => {
			_ = (pinned.execute!)(plain("ROLLBACK"))
			Err(driver_error(e, c.facts.classify))
		}
	}
}

# ---------------------------------------------------------------------------
# Transactions (05 §6.3, 14). Non-generic, so that the generic
# `transaction!` and `savepoint!` copy only their loop into each use.

## The statements that start and end a transaction with these options, or
## why the dialect has none.
tx_start : Facts, Sql.TxOptions -> Try(Dialects.TxStart, Str)
tx_start = |facts, o| (facts.tx_begin)({ isolation: o.isolation, sqlite_mode: o.sqlite_mode, read_only: o.read_only })

## The wait after failed attempt `n` of a transaction, when the driver can
## wait: 10 ms, doubled per attempt, at most 1 s.
backoff_ms : U64 -> U64
backoff_ms = |n| if (n >= 8) 1000 else (10 * (2.U64).pow(n - 1)).min(1000)

expect backoff_ms(1) == 10
expect backoff_ms(2) == 20
expect backoff_ms(7) == 640
expect backoff_ms(8) == 1000

## A failure that a new attempt of the whole transaction may not meet again:
## a serialisation failure (`40001`), a deadlock (`40P01`),
## `SQLITE_BUSY` and `SQLITE_BUSY_SNAPSHOT`.
retryable : Sql.Error -> Bool
retryable = |e| match e {
	Server(Serialization(_)) | Server(Deadlock(_)) | Server(Busy(_)) | Server(BusySnapshot(_)) => Bool.True
	_ => Bool.False
}

## `BEGIN` (through `Connection.begin!`, which pins the connection), then the
## mode's `enter` statements.
tx_open! : ConnState, Dialects.TxStart, U64 => Try(TxState, Sql.Error)
tx_open! = |c, mode, attempt| {
	pinned = match (c.connection.begin!)(mode.begin) {
		Ok(x) => x
		Err(e) => return Err(driver_error(e, c.facts.classify))
	}
	t = { pinned, extras: c.extras, facts: c.facts, depth: 0, attempt, prepared: c.prepared }
	for text in mode.enter {
		match (pinned.execute!)(plain(text)) {
			Ok(_) => {}
			Err(e) => {
				tx_rollback!(t, mode)
				return Err(driver_error(e, c.facts.classify))
			}
		}
	}
	Ok(t)
}

## The mode's `leave` statements, then `COMMIT`. A `COMMIT` answered with the
## tag `ROLLBACK` did not commit (PostgreSQL reports no error for it). A
## failed `COMMIT` is followed by `ROLLBACK`: SQLite keeps the transaction
## open after a busy `COMMIT`, and on PostgreSQL the `ROLLBACK` only warns.
## A failed `leave` statement is followed by `ROLLBACK`, then every `leave`
## statement once more: `PRAGMA query_only = OFF` must run on every exit
## path, so that the connection does not stay read-only.
tx_commit! : TxState, Dialects.TxStart => Try({}, [Failed(Sql.Error), RolledBack])
tx_commit! = |t, mode| {
	if t.facts.error_aborts {
		match tx_probe!(t) {
			Ok(_) => {}
			Err(Aborted) => {
				tx_rollback!(t, mode)
				return Err(RolledBack)
			}
			# Never COMMIT after a failed probe (03 R142 rule 2).
			Err(Lost(e)) => {
				tx_rollback!(t, mode)
				return Err(Failed(driver_error(e, t.facts.classify)))
			}
		}
	}
	for text in mode.leave {
		match (t.pinned.execute!)(plain(text)) {
			Ok(_) => {}
			Err(e) => {
				_ = (t.pinned.execute!)(plain("ROLLBACK"))
				for again in mode.leave {
					_ = (t.pinned.execute!)(plain(again))
				}
				return Err(Failed(driver_error(e, t.facts.classify)))
			}
		}
	}
	match (t.pinned.execute!)(plain("COMMIT")) {
		Ok(reply) if reply.tag == "ROLLBACK" => Err(RolledBack)
		Ok(_) => Ok({})
		Err(e) => {
			_ = (t.pinned.execute!)(plain("ROLLBACK"))
			Err(Failed(driver_error(e, t.facts.classify)))
		}
	}
}

## On a dialect whose errors abort the transaction (`Adapter.error_aborts`): whether the transaction still runs a statement. The engine then
## answers its `COMMIT` with success and keeps nothing, so a body that went
## on after a failed statement must end in `ROLLBACK`. Roc keeps no state
## between the body's statements, so the runner asks the engine once, before
## `COMMIT`: a server error means the transaction was aborted;
## any other driver error means its state is not known.
tx_probe! : TxState => Try({}, [Aborted, Lost(Dialects.DriverError)])
tx_probe! = |t| match (t.pinned.execute!)({ sql: "SELECT 1 AS \"alive\"", params: [], columns: ["alive"], returns_rows: Bool.True }) {
	Ok(_) => Ok({})
	Err(Server(_)) => Err(Aborted)
	Err(e) => Err(Lost(e))
}

## The mode's `leave` statements, then `ROLLBACK`. Their failures are
## ignored: the transaction ends either way (a lost connection ends it on the
## server). `tx_open!` calls it when an `enter` statement fails too, so the
## `leave` statements run on every exit path.
tx_rollback! : TxState, Dialects.TxStart => {}
tx_rollback! = |t, mode| {
	for text in mode.leave {
		_ = (t.pinned.execute!)(plain(text))
	}
	_ = (t.pinned.execute!)(plain("ROLLBACK"))
	{}
}

## The name of the savepoint one level below `t`.
sp_name : TxState -> Str
sp_name = |t| "sp_${(t.depth + 1).to_str()}"

## `SAVEPOINT sp_N` (`SAVE TRANSACTION sp_N`): the transaction one level
## down. With `NoSavepoints` no statement: the level runs inline.
sp_open! : TxState => Try(TxState, Sql.Error)
sp_open! = |t| {
	_ = run_each!(t.pinned.execute!, t.facts.classify, sp_open_text(t).map(plain))?
	Ok({ ..t, depth: t.depth + 1 })
}

## The statement of `sp_open!`, if the dialect has one.
sp_open_text : TxState -> List(Str)
sp_open_text = |t| match t.facts.savepoints {
	Standard => ["SAVEPOINT ${sp_name(t)}"]
	SaveTransaction => ["SAVE TRANSACTION ${sp_name(t)}"]
	NoSavepoints => []
}

## `RELEASE SAVEPOINT sp_N` of the level `t` is at. SQL Server releases
## nothing: its savepoint ends with the transaction.
sp_release! : TxState => Try({}, Sql.Error)
sp_release! = |t| {
	_ = run_each!(t.pinned.execute!, t.facts.classify, sp_release_text(t).map(plain))?
	Ok({})
}

## The statement of `sp_release!`, if the dialect has one.
sp_release_text : TxState -> List(Str)
sp_release_text = |t| match t.facts.savepoints {
	Standard => ["RELEASE SAVEPOINT sp_${t.depth.to_str()}"]
	SaveTransaction | NoSavepoints => []
}

## `ROLLBACK TO SAVEPOINT sp_N`, then `RELEASE SAVEPOINT sp_N`: the level's
## statements are undone and the savepoint is gone (`ROLLBACK TRANSACTION
## sp_N` on SQL Server). Failures are ignored (the body's error is the
## result; a transaction that cannot recover fails at `COMMIT`).
sp_undo! : TxState => {}
sp_undo! = |t| {
	level = "sp_${t.depth.to_str()}"
	text = match t.facts.savepoints {
		Standard => ["ROLLBACK TO SAVEPOINT ${level}", "RELEASE SAVEPOINT ${level}"]
		SaveTransaction => ["ROLLBACK TRANSACTION ${level}"]
		NoSavepoints => []
	}
	for x in text {
		_ = (t.pinned.execute!)(plain(x))
	}
	{}
}

## The requests of an all-or-nothing payload inside a transaction: in a
## savepoint, undone when one fails. With the pinned connection's
## `run_all!` (and no script among them), the savepoint, the requests and its
## release are one flight; a failed request is undone as below (one more
## round trip, on failure only).
sp_run! : TxState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
sp_run! = |t, requests, kinds| match t.pinned.?run_all! {
	Ok(all!) if !kinds.any(is_script) and !requests.is_empty() => {
		inner = { ..t, depth: t.depth + 1 }
		opening = sp_open_text(t)
		flight = opening.map(plain).concat(requests).concat(sp_release_text(inner).map(plain))
		match all!(flight) {
			Ok(replies) => Ok(replies.sublist({ start: opening.len(), len: requests.len() }))
			Err(f) => {
				# A failed `SAVEPOINT` or release leaves nothing to undo, as on the step-by-step path.
				if f.step >= opening.len() and f.step < opening.len() + requests.len() {
					sp_undo!(inner)
				}
				Err(flight_error(f, t.facts.classify))
			}
		}
	}
	_ => sp_steps!(t, requests, kinds)
}

## `sp_run!` one request at a time.
sp_steps! : TxState, List(Dialects.Request), List(StepKind) => Try(List(Dialects.Reply), Sql.Error)
sp_steps! = |t, requests, kinds| {
	inner = sp_open!(t)?
	match run_steps!(named_execute(inner.pinned.execute!, inner.pinned.?execute_named!, inner.prepared), inner.pinned.?script!, inner.facts.classify, requests, kinds) {
		Ok(replies) => {
			sp_release!(inner)?
			Ok(replies)
		}
		Err(e) => {
			sp_undo!(inner)
			Err(e)
		}
	}
}

# ---------------------------------------------------------------------------
# The migration runner (05 §9.4, §9.5). Non-generic: `migrate!` calls
# `transaction!` with `mig_job!` as its only body.

## What one transaction of the runner does: read the history, run a section,
## or record a squashed file.
## `Record` writes the history row of a `-- reify: no-transaction` section
## whose statements ran outside.
MigJob : [History, Section({ file : Migrate.File, k : U64 }), Record({ file : Migrate.File, k : U64 }), Adopt(Migrate.File)]

## What it found: the history, or whether this runner did the work.
MigOut : [Rows(List(Migrate.Row)), Mine, Skipped]

## The table a job rebuilds, or "".
mig_rebuilt : MigJob -> Str
mig_rebuilt = |job| match job {
	Section(s) => s.file.sections.get(s.k - 1).map_ok(|p| p.rebuild) ?? ""
	_ => ""
}

# The body of `Conn.migrate!`, with the error untagged (03 R488).
migrate_files! : Sql.Conn(db), List(Sql.Migration) => Try(Sql.Applied, Sql.Error)
migrate_files! = |conn, migrations| {
	Conn.(c) = conn
	files = migrations.map(|Migration.(m)| m.file)
	run_job! = |job| {
		mig_lock!(c)?
		rebuilt = mig_rebuilt(job)
		outside = rebuilt != ""
		before = if (outside) mig_pragmas!(c, c.facts.rebuild_outside.before) else Ok({})
		result = if (before.is_ok()) mig_result(conn.transaction!({}, |Tx.(t)| mig_job!(t, job))) else Err(Unsupported("not run"))
		# On every path, also after an error (05 §9.5).
		after = if (outside) mig_pragmas!(c, c.facts.rebuild_outside.after) else Ok({})
		released = mig_unlock!(c)
		before?
		out = result?
		after?
		released?
		Ok(out)
	}
	rows = match run_job!(History)? {
		Rows(r) => r
		_ => []
	}
	rebuilds = match c.facts.alter {
		Rebuild => Bool.True
		InPlace | Copy => Bool.False
	}
	decided = Migrate.decide(rows, files, c.facts.dialect, rebuilds).map_err(|e| Migration(e))?
	var $ran = []
	var $adopted = []
	for action in decided.actions {
		match action {
			Run(r) =>
				match files.find_first(|f| f.name == r.name) {
					Ok(file) => {
						var $mine = Bool.False
						for k in r.from..=file.sections.len() {
							outside = !c.facts.transactional_ddl or (file.sections.get(k - 1).map_ok(|p| p.outside) ?? Bool.False)
							job_out = if (outside) mig_outside!(c, run_job!, file, k)? else run_job!(Section({ file, k }))?
							match job_out {
								Mine => {
									$mine = Bool.True
								}
								_ => {}
							}
						}
						if $mine {
							$ran = $ran.append(r.name)
						}
					}
					Err(_) => {}
				}
			Adopt(name) =>
				match files.find_first(|f| f.name == name) {
					Ok(file) =>
						match run_job!(Adopt(file))? {
							Mine => {
								$adopted = $adopted.append(name)
							}
							_ => {}
						}
					Err(_) => {}
				}
		}
	}
	Ok({ ran: $ran, adopted: $adopted, ahead: decided.ahead })
}

# The body of `Conn.adopt!`, with the error untagged (03 R488).
adopt_file! : Sql.Conn(db), Sql.Migration => Try({}, Sql.Error)
adopt_file! = |conn, Migration.(m)| {
	Conn.(c) = conn
	file = m.file
	if file.dialect != c.facts.dialect {
		return Err(Migration({ name: file.name, problem: Text("the file is for ${file.dialect}, and the connection is ${c.facts.dialect}") }))
	}
	run_job! = |job| {
		mig_lock!(c)?
		result = mig_result(conn.transaction!({}, |Tx.(t)| mig_job!(t, job)))
		released = mig_unlock!(c)
		out = result?
		released?
		Ok(out)
	}
	_ = run_job!(History)?
	match run_job!(Adopt(file))? {
		Mine => Ok({})
		_ => Err(Migration({ name: file.name, problem: Text("the file is in the history already; `adopt!` records a file that no runner has recorded") }))
	}
}

# The body of `Conn.verify!`, with the error untagged (03 R488).
verify_defs! : ConnState, List(Sql.Defined(db)) => Try(List(Sql.Drift), Sql.Error)
verify_defs! = |c, defs| {
	text = Schema.text(defs.map(|Defined.(t)| t)).map_err(|why| Unsupported("schema refused: ${why}"))?
	model = Migrate.read(text).map_err(|e| Migration(e))?
	replies = run_each!(c.connection.execute!, c.facts.classify, c.facts.catalog.requests())?
	Migrate.drift(model, c.facts.catalog, replies).map_err(|why| Migration({ name: "", problem: Text("the catalog of ${c.facts.dialect}: ${why}") }))
}

## Connection statements outside a transaction (SQLite's pragmas around a rebuild).
mig_pragmas! : ConnState, List(Str) => Try({}, Sql.Error)
mig_pragmas! = |c, texts| {
	_ = run_each!(c.connection.execute!, c.facts.classify, texts.map(plain))?
	Ok({})
}

mig_result : Try(MigOut, [Db(Sql.Error), App(Migrate.Problem), TooManyRetries(Sql.Error)]) -> Try(MigOut, Sql.Error)
mig_result = |r| match r {
	Ok(x) => Ok(x)
	Err(Db(e)) => Err(e)
	Err(App(p)) => Err(Migration(p))
	Err(TooManyRetries(e)) => Err(e)
}

## A `-- reify: no-transaction` section: under the session lock
## (PostgreSQL), the history row is read; when the section is not done,
## its statements run one by one with no transaction, then a transaction
## records it (`Record`, which reads the row again). The lock is released
## on every path.
mig_outside! : ConnState, (MigJob => Try(MigOut, Sql.Error)), Migrate.File, U64 => Try(MigOut, Sql.Error)
mig_outside! = |c, run_job!, file, k| {
	mig_lock!(c)?
	result = mig_outside_locked!(c, run_job!, file, k)
	released = mig_unlock!(c)
	out = result?
	released?
	Ok(out)
}

mig_outside_locked! : ConnState, (MigJob => Try(MigOut, Sql.Error)), Migrate.File, U64 => Try(MigOut, Sql.Error)
mig_outside_locked! = |c, run_job!, file, k| {
	reply = (c.connection.execute!)(Migrate.done_request_in(c.facts.quote, file.name)).map_err(|e| driver_error(e, c.facts.classify))?
	match Migrate.mark_in(c.facts.quote, file, k, Migrate.done_of(reply.rows)) {
		Skip => Ok(Skipped)
		Fail(why) => Err(Migration({ name: file.name, problem: Text(why) }))
		Write(_) => {
			part = file.sections.get(k - 1) ?? { rebuild: "", statements: [], outside: Bool.True }
			match mig_pragmas!(c, part.statements) {
				Ok(_) => {}
				# One DDL statement per section (03 R117, R130): it may be applied.
				Err(e) if !c.facts.transactional_ddl => return Err(Migration({ name: file.name, problem: Text("${c.facts.dialect} DDL is not transactional: section ${k.to_str()} of `${file.name}` may be applied in part; check the table, edit the database, then run again: ${Str.inspect(e)}") }))
				Err(e) => return Err(e)
			}
			run_job!(Record({ file, k }))
		}
	}
}

## PostgreSQL: takes the runners' session lock before a transaction of the
## runner, never inside one. It tries, and waits with the driver's `sleep!`
## (50 ms) between tries, at most 12,000 tries (10 minutes with a driver
## that waits). A waiting statement would hold a snapshot, and another
## runner's `CREATE INDEX CONCURRENTLY` waits for every snapshot, so a
## blocking lock deadlocks with it. SQLite: nothing.
mig_lock! : ConnState => Try({}, Sql.Error)
mig_lock! = |c| match c.facts.lock.poll {
	Err(None) => Ok({})
	Ok(l) => {
		var $tries = 0
		while $tries < 12_000 {
			reply = (c.connection.execute!)(l.take()).map_err(|e| driver_error(e, c.facts.classify))?
			if l.granted(reply) {
				return Ok({})
			}
			(c.sleep!)(50)
			$tries = $tries + 1
		}
		Err(Timeout("another migration runner held the lock for 12,000 tries"))
	}
}

mig_unlock! : ConnState => Try({}, Sql.Error)
mig_unlock! = |c| match c.facts.lock.poll {
	Err(None) => Ok({})
	Ok(l) => mig_pragmas!(c, [l.give()])
}

## The body of one transaction of the runner: the lock, then the job.
mig_job! : TxState, MigJob => Try(MigOut, [Db(Sql.Error), App(Migrate.Problem)])
mig_job! = |t, job| {
	exec! = |req| (t.pinned.execute!)(req).map_err(|e| Db(driver_error(e, t.facts.classify)))
	for text in t.facts.lock.in_tx {
		_ = exec!(plain(text))?
	}
	match job {
		History => {
			_ = exec!(plain(t.facts.history_table))?
			reply = exec!(Migrate.history_in(t.facts.quote))?
			Ok(Rows(Migrate.history_of(reply.rows).map_err(|p| App(p))?))
		}
		Record(s) => {
			reply = exec!(Migrate.done_request_in(t.facts.quote, s.file.name))?
			match Migrate.mark_in(t.facts.quote, s.file, s.k, Migrate.done_of(reply.rows)) {
				Skip => Ok(Skipped)
				Fail(why) => Err(App({ name: s.file.name, problem: Text(why) }))
				Write(sql) => {
					_ = exec!(plain(sql))?
					Ok(Mine)
				}
			}
		}
		Adopt(f) => {
			reply = exec!(Migrate.done_request_in(t.facts.quote, f.name))?
			match Migrate.done_of(reply.rows) {
				Ok(_) => Ok(Skipped)
				Err(_) => {
					_ = exec!(plain(Migrate.adopt_in(t.facts.quote, f)))?
					Ok(Mine)
				}
			}
		}
		Section(s) => {
			reply = exec!(Migrate.done_request_in(t.facts.quote, s.file.name))?
			match Migrate.mark_in(t.facts.quote, s.file, s.k, Migrate.done_of(reply.rows)) {
				Skip => Ok(Skipped)
				Fail(why) => Err(App({ name: s.file.name, problem: Text(why) }))
				Write(sql) => {
					_ = exec!(plain(sql))?
					part = s.file.sections.get(s.k - 1) ?? { rebuild: "", statements: [], outside: Bool.False }
					if part.rebuild == "" {
						for text in part.statements {
							_ = exec!(plain(text))?
						}
					} else {
						mig_rebuild!(t, s.file.name, part)?
					}
					Ok(Mine)
				}
			}
		}
	}
}

## The statements of a SQLite rebuild section inside its transaction. Foreign keys are off (the runner turned them off outside); with
## them on, `DROP TABLE` would delete or refuse the rows that reference the
## table, so a connection where they are still on (a pool that ran the
## pragma on another connection) is refused before anything changes.
mig_rebuild! : TxState, Str, Migrate.Part => Try({}, [Db(Sql.Error), App(Migrate.Problem)])
mig_rebuild! = |t, name, part| {
	exec! = |req| (t.pinned.execute!)(req).map_err(|e| Db(driver_error(e, t.facts.classify)))
	if Migrate.fk_on(exec!(Migrate.fk_state)?.rows) {
		return Err(App({ name, problem: Text("foreign keys are on in the transaction that rebuilds `${part.rebuild}`: run migrations on a connection that the driver keeps for the whole run (a pool may run `PRAGMA foreign_keys = OFF` on another connection)") }))
	}
	saved = Migrate.saved_of(exec!(Migrate.saved_request(part.rebuild))?.rows)
	for text in part.statements.concat(Migrate.swap(part.rebuild)).concat(saved) {
		_ = exec!(plain(text))?
	}
	match Migrate.fk_tables(exec!(Migrate.fk_check)?.rows) {
		[] => Ok({})
		[first, ..] => Err(App({ name, problem: ForeignKeyCheck(first) }))
	}
}

plugin = |name, capability, extras| { ..Dialects.plugin(name, capability), extras }

test_spec : Dialects.Spec
test_spec = {
	name: "test",
	quote_ident: Dialects.sql_ident,
	placeholder: |k| "$${(k + 1).to_str()}",
	typed_placeholder: Bool.False,
	literal: |_| Ok(Dialects.Pieces.text("NULL")),
	null_safe_eq: { same: "IS", not_same: "IS NOT" },
	compiler: Dialects.standard,
	adapter: { begin_atomic: "BEGIN", begin: |_| Ok({ begin: "BEGIN", enter: [], leave: [] }), list_param: JsonArray, default_in_values: Bool.True, max_params: 2 },
	migrations: { transactional_ddl: Bool.True, alter: InPlace, rebuild_outside: { before: [], after: [] }, drop_dependents: Bool.False, identity: Inline, lock: { poll: Err(None), in_tx: [] }, catalog: Dialects.Catalog.from({ requests: [], read: |_| Ok([]), column_type: |ty| ty, reports: { identity: Bool.False, strict: Bool.False } }) },
	capabilities: ["test", "returning"],
	types: [],
	on_connect: [],
	classify: |f| Other(Dialects.info_of(f)),
}

# `Sql.error_text`: the class and key, then one line per field the server gave (03 R283, R311).
expect {
	f : Dialects.ServerFailure
	f = { code: "23505", message: "duplicate key value violates unique constraint \"users_email_unique\"", detail: "Key (email)=(a@b.c) already exists.", schema: "public", table: "users", constraint: "users_email_unique" }
	e : Sql.Error
	e = Server(Dialects.postgres_classify(f))
	Sql.error_text(e) == "server error 23505 (unique key \"users_email_unique\"): duplicate key value violates unique constraint \"users_email_unique\"\ndetail: Key (email)=(a@b.c) already exists.\ntable: public.users"
}
expect {
	e : Sql.Error
	e = Server(Dialects.postgres_classify({ code: "23502", message: "null value in column \"email\"", column: "email", table: "users", hint: "h", position: 3, context: "c", data_type: "text" }))
	Sql.error_text(e) == "server error 23502 (not null column \"email\"): null value in column \"email\"\nhint: h\nposition: 3\ncontext: c\ntable: users\ndata_type: text"
}
expect {
	e : Sql.Error
	e = Server(Dialects.sqlite_classify({ code: "787", message: "FOREIGN KEY constraint failed" }))
	Sql.error_text(e) == "server error 787 (foreign key): FOREIGN KEY constraint failed"
}
expect {
	e : Sql.Error
	e = Server(Dialects.postgres_classify({ code: "42P01", message: "relation \"x\" does not exist", position: 15, constraint: "k" }))
	Sql.error_text(e) == "server error 42P01: relation \"x\" does not exist\nposition: 15\nconstraint: k"
}
expect {
	e : Sql.Error
	e = Server(Dialects.postgres_classify({ code: "40P01", message: "deadlock detected" }))
	(Sql.error_text(e), retryable(e)) == ("server error 40P01 (deadlock): deadlock detected", Bool.True)
}
expect {
	e : Sql.Error
	e = Decode({ column: "age", expected: "an integer (I64)", found: "the text \"x\"" })
	Sql.error_text(e) == "decode error in column \"age\": expected an integer (I64), found the text \"x\""
}
expect {
	e : Sql.Error
	e = Migration({ name: "", problem: Unplanned(["DROP TABLE a", "DROP TABLE b"]) })
	Sql.error_text(e) == "migration: the schema has changes that no file plans:\nDROP TABLE a\nDROP TABLE b"
}
# What the server said is `s.info()` on the `s` of `Server(s)` (03 R497).
code_of : Sql.Error -> Str
code_of = |e| match e {
	Server(s) => s.info().code
	_ => "-"
}
expect {
	e : Sql.Error
	e = Busy(InTransaction)
	code_of(e) == "-"
}
expect {
	e : Sql.Error
	e = Server(Dialects.postgres_classify({ code: "23503", message: "m", detail: "d", constraint: "k" }))
	got = match e {
		Server(s) => {
			i = s.info()
			Ok((i.code, i.detail, i.constraint, i.position))
		}
		_ => Err(NotServer)
	}
	got == Ok(("23503", "d", "k", 0))
}

expect Sql.conflicts(test_spec, []) == []
expect Sql.conflicts(test_spec, [plugin("a", "a", []), plugin("b", "b", [])]) == []
expect Sql.conflicts(test_spec, [plugin("a", "a", []), plugin("a", "a", [])]) == ["the plugin a is listed twice"]
expect Sql.conflicts(test_spec, [plugin("a", "vec", []), plugin("b", "vec", [])]) == ["the plugins a and b both declare the capability vec"]
expect Sql.conflicts(test_spec, [plugin("a", "a", [{ name: "tenant", ty: BigInt }]), plugin("b", "b", [{ name: "tenant", ty: Text }])]) == ["the plugins a and b both declare the extra tenant"]
expect Sql.conflicts(test_spec, [plugin("a", "returning", [])]) == ["the plugin a declares the capability returning, which the dialect test already has"]
expect Sql.config(test_spec, [plugin("a", "a", [])]).capabilities() == ["test", "returning", "a"]
# `native_types` on PostgreSQL, DuckDB and MySQL only (03 R415).
# A plugin's dialects (27 R543): `[]` is any; a config of another dialect is a conflict.
expect Sql.conflicts({ ..test_spec, name: "postgres" }, [{ ..Dialects.plugin("u128", "u128"), dialects: ["sqlite"] }]) == ["the plugin u128 is for sqlite; this config is for postgres"]
expect Sql.conflicts({ ..test_spec, name: "mysql" }, [{ ..Dialects.plugin("u128", "u128"), dialects: ["postgres", "duckdb"] }]) == ["the plugin u128 is for postgres, duckdb; this config is for mysql"]
expect Sql.conflicts({ ..test_spec, name: "duckdb" }, [{ ..Dialects.plugin("u128", "u128"), dialects: ["postgres", "duckdb"] }]) == []
expect Sql.conflicts({ ..test_spec, name: "mssql" }, [Dialects.plugin("u128", "u128")]) == []

expect ["postgres", "duckdb", "mysql"].all(|name| Sql.conflicts({ ..test_spec, name }, [plugin("native_types", "native_types", [])]) == [])
expect Sql.conflicts({ ..test_spec, name: "mssql" }, [plugin("native_types", "native_types", [])]) == ["the plugin native_types is for PostgreSQL, DuckDB and MySQL; SQL Server has no enum types and cannot CAST to an alias type: use a tag union without payloads"]
expect Sql.conflicts({ ..test_spec, name: "sqlite" }, [plugin("native_types", "native_types", [])]) == ["the plugin native_types (`Postgres.native_types`) is for PostgreSQL, DuckDB and MySQL; sqlite has no native enum or domain types: use a tag union without payloads (a TEXT column with a CHECK)"]

# Functions, types and nodes (05 §7.6).
fn_plugin : Str, Str, Code.PrimId -> Dialects.Plugin
fn_plugin = |name, fn_name, prim| { ..Dialects.plugin(name, name), functions: [{ prim, name: fn_name, lower: |_| Ok(Literal(Null)) }] }

node : Str, List(Str) -> Dialects.Node
node = |name, dialects| { name, dialects, render: |_, _, _| Ok(Dialects.Pieces.text("")) }

expect Sql.conflicts(test_spec, [fn_plugin("a", "to_str", Code.prim(I64.to_str)), fn_plugin("b", "to_str", Code.prim(I64.to_str))]) == ["the plugins a and b both lower the function to_str"]
expect Sql.conflicts(test_spec, [fn_plugin("a", "to_str", Code.prim(I64.to_str)), fn_plugin("b", "to_str", Code.prim(U8.to_str))]) == []
expect Sql.conflicts(test_spec, [fn_plugin("a", "not", Code.prim(Bool.not))]) == ["the plugin a lowers not, which the package already translates; a dialect's `Spec` is the place to change a core form"]
expect Sql.conflicts(test_spec, [{ ..Dialects.plugin("a", "a"), nodes: [node("x", ["test", "other"]), node("x", ["other"])] }]) == ["the plugin a renders the node x twice on other"]
expect Sql.conflicts(test_spec, [{ ..Dialects.plugin("a", "a"), types: [{ type: Code.type_id(date_proxy), name: "Sql.Date", sql_type: Text }] }]) == ["the plugin a maps the type Sql.Date, which the package or the dialect test already maps"]

# A table's shape for transforms.
expect {
	t : Sql.Table(_, { id : I64, bio ?: Str, gone : Try(I64, [Null]) })
	t = Sql.table("people")
	Sql.shape(t) == { name: "people", columns: ["bio", "gone", "id"], nullable: ["bio", "gone"] }
}
expect {
	users : Sql.Table(_, { id : I64 })
	users = Sql.table("users")
	users.name() == "users"
}

# Decoding the column types (R10): each reads its text form, NULL only through
# `Try(_, [Null])`, and any other text is refused with the column's name.
col_cell : Str, Dialects.Cell -> { name : Str, cell : Dialects.Cell }
col_cell = |name, c| { name, cell: c }

Stamped : { day : Sql.Date, at : Sql.Timestamp, clock : Sql.Time, key : Sql.Uuid, doc : Sql.JsonOf({ a : I64, b : List(Str) }) }

stamped : Dialects.Row -> Try(Stamped, Decode.Problem)
stamped = |r| Decode.row(r, [])

stamped_row : Str, Str, Str, Str -> Dialects.Row
stamped_row = |day, at, clock, key| [col_cell("day", Text(day)), col_cell("at", Text(at)), col_cell("clock", Text(clock)), col_cell("key", Text(key)), col_cell("doc", Text("{\"a\":1,\"b\":[\"x\"]}"))]

expect {
	r = stamped(stamped_row("2024-02-29", "1969-12-31 23:59:59.5", "23:59:59.999999", "0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f"))
	match r {
		Ok(s) => s.day.to_ymd() == { year: 2024, month: 2, day: 29 } and s.at.micros() == -500_000 and s.clock.to_str() == "23:59:59.999999" and s.key.to_str() == "0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f" and s.doc.value() == { a: 1, b: ["x"] }
		Err(_) => Bool.False
	}
}

expect stamped(stamped_row("2023-02-29", "2020-01-01T00:00:00Z", "00:00:00", "0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f")).map_ok(|_| {}) == Err(Decode({ column: "day", expected: "a valid value", found: "the text \"2023-02-29\"" }))
expect stamped(stamped_row("2023-02-28", "2020-01-01T00:00:00+02:00", "00:00:00", "0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f")).map_ok(|_| {}) == Err(Decode({ column: "at", expected: "a valid value", found: "the text \"2020-01-01T00:00:00+02:00\"" }))
expect stamped(stamped_row("2023-02-28", "2020-01-01T00:00:00Z", "24:00:00", "0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f")).map_ok(|_| {}) == Err(Decode({ column: "clock", expected: "a valid value", found: "the text \"24:00:00\"" }))
expect stamped(stamped_row("2023-02-28", "2020-01-01T00:00:00Z", "00:00:00", "0F6C1B4E-2D3A-4B5C-8D9E-0A1B2C3D4E5F")).map_ok(|_| {}) == Err(Decode({ column: "key", expected: "a valid value", found: "the text \"0F6C1B4E-2D3A-4B5C-8D9E-0A1B2C3D4E5F\"" }))

# A date stored as a number is refused, not converted.
expect {
	r : Try({ day : Sql.Date }, Decode.Problem)
	r = Decode.row([col_cell("day", Int(19000))], [])
	r == Err(Decode({ column: "day", expected: "text", found: "the integer 19000" }))
}

# JSON that is not the declared shape.
expect {
	r : Try({ doc : Sql.JsonOf({ a : I64 }) }, Decode.Problem)
	r = Decode.row([col_cell("doc", Text("{\"a\":\"one\"}"))], [])
	r.is_err()
}

# Nullable and optional column types: NULL is `Err(Null)`, or an absent field.
expect {
	r : Try({ day : Try(Sql.Date, [Null]), key ?: Sql.Uuid }, Decode.Problem)
	r = Decode.row([col_cell("day", Null), col_cell("key", Null)], ["day"])
	match r {
		Ok(x) => x.day == Err(Null) and x.?key.is_err()
		Err(_) => Bool.False
	}
}

expect {
	r : Try({ id : I64, key ?: Sql.Uuid }, Decode.Problem)
	r = Decode.row([col_cell("id", Int(3)), col_cell("key", Text("11111111-2222-4333-8444-555555555555"))], [])
	match r {
		Ok(x) => x.id == 3 and x.?key.map_ok(|k| k.to_str()) == Ok("11111111-2222-4333-8444-555555555555")
		Err(_) => Bool.False
	}
}

# `group_children`: parents in their order, each with its children in theirs;
# a parent with none has `[]`, a child of no parent is left out (03 R254).
expect {
	parents = [{ id: 2, title: "b" }, { id: 1, title: "a" }, { id: 3, title: "c" }]
	children = [{ post: 1, body: "x" }, { post: 2, body: "y" }, { post: 1, body: "z" }, { post: 9, body: "lost" }]
	Sql.group_children(parents, |p| p.id, children, |c| c.post) == [({ id: 2, title: "b" }, [{ post: 2, body: "y" }]), ({ id: 1, title: "a" }, [{ post: 1, body: "x" }, { post: 1, body: "z" }]), ({ id: 3, title: "c" }, [])]
}

# `Sql.Numeric` (03 R298): text with its scale, an integer; `NaN` and a real are refused.
expect {
	r : Try({ n : Sql.Numeric, i : Sql.Numeric, o : Try(Sql.Numeric, [Null]) }, Decode.Problem)
	r = Decode.row([col_cell("n", Text("-1.50")), col_cell("i", Int(-7)), col_cell("o", Null)], ["o"])
	r.map_ok(|x| (x.n.to_str(), x.i.to_str(), x.o.is_err())) == Ok(("-1.50", "-7", Bool.True))
}

expect {
	r : Try({ n : Sql.Numeric }, Decode.Problem)
	r = Decode.row([col_cell("n", Text("NaN"))], [])
	r.map_ok(|x| x.n.to_str()) == Err(Decode({ column: "n", expected: "a valid value", found: "the text \"NaN\"" }))
}

expect {
	r : Try({ n : Sql.Numeric }, Decode.Problem)
	r = Decode.row([col_cell("n", Real(1.5))], [])
	r.map_ok(|x| x.n.to_str()) == Err(Decode({ column: "n", expected: "an exact number (a Sql.Numeric)", found: "the real 1.5" }))
}

# A captured number binds as its text; `+` and `round_to` keep PostgreSQL's scales.
expect Sql.Numeric.from_str("1.50").map_ok(|x| (x + Sql.Numeric.from_i64(2)).round_to(3).to_str()) == Ok("3.500")
expect Sql.Numeric.from_dec(-2.25).to_str() == "-2.25"

# Raw rows and the reply check of `Sql.Unchecked` (03 R301, R302).
expect Sql.Unchecked.cell_text(Null) == "" and Sql.Unchecked.cell_text(Bytes([0, 171, 255])) == "\\x00abff" and Sql.Unchecked.cell_text(Bool(Bool.True)) == "true" and Sql.Unchecked.cell_text(Int(-3)) == "-3" and Sql.Unchecked.cell_text(Typed({ type_name: "uuid", text: "u" })) == "u"
expect Sql.Unchecked.cell([col_cell("a", Int(1))], "a") == Ok(Int(1)) and Sql.Unchecked.cell([col_cell("a", Int(1))], "b") == Err(NoColumn("b"))
expect {
	r : Try({ a : I64, b : Try(Str, [Null]) }, Sql.Error)
	r = Sql.Unchecked.read([col_cell("b", Null), col_cell("a", Int(4))])
	r == Ok({ a: 4, b: Err(Null) })
}
expect read_raw_rows([], [{ rows: [[col_cell("x", Int(1)), col_cell("y", Text("t"))]], affected: 0, tag: "" }]) == Ok({ columns: ["x", "y"], rows: [[col_cell("x", Int(1)), col_cell("y", Text("t"))]] })
expect read_raw_rows([], [{ rows: [], affected: 0, tag: "", columns: [{ name: "x", type_name: "int8" }] }]) == Ok({ columns: ["x"], rows: [] })
expect {
	r : Try(List({ a : I64 }), Sql.Error)
	r = read_unchecked([], [{ rows: [], affected: 0, tag: "SELECT 0", columns: [{ name: "a", type_name: "text" }] }])
	r == Err(Decode({ column: "a", expected: "an integer", found: "a column of type text" }))
}
expect {
	r : Try(List({ a : I64 }), Sql.Error)
	r = read_unchecked([], [{ rows: [[col_cell("a", Int(1)), col_cell("a", Int(2))]], affected: 0, tag: "SELECT 1" }])
	r == Err(Decode({ column: "a", expected: "one column of this name", found: "2 columns" }))
}
