## The structured query AST: plain data with no functions, so it can be compared,
## printed, walked by transforms and stored as a compile-time constant.
##
## The translator and the builders produce it; the plugin transforms
## rewrite it; null lowering and the dialect's renderer read it. A plugin's own
## syntax is an `Ext` node whose children stay in `args`, so a generic walk
## still reaches them.
##
## Conventions the renderer relies on:
## - A `Column` with an empty `source` is an unqualified name: an output name in
##   the `ORDER BY` of a compound, or a column of an index.
## - `Slot.at` counts the captured inputs of the bound chain from 0; finishing
##   numbers the placeholders densely by first use.
## - `Compare.MaybeEq` is the equality of one nullable and one required operand,
##   which null lowering turns into `Eq` or `Same` by polarity.
Ast :: {}.{

	## A statement.
	Stmt := [
		Select(Ast.Select),
		Compound(Ast.Compound),
		Insert(Ast.Insert),
		Update(Ast.Update),
		Delete(Ast.Delete),
		Ddl(Ast.Ddl),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	## `SELECT`. `limit` and `offset` are expressions: a literal or a slot.
	Select : {
		ctes : List(Ast.Cte),
		distinct : [All, Distinct, DistinctOn(List(Ast.Expr))],
		outputs : List({ alias : Str, value : Ast.Expr }),
		source : Try(Ast.Source, [None]),
		filter : Try(Ast.Expr, [None]),
		group_by : List(Ast.Expr),
		having : Try(Ast.Expr, [None]),
		windows : List({ name : Str, spec : Ast.WindowSpec }),
		order_by : List(Ast.Ordering),
		limit : Try(Ast.Expr, [None]),
		offset : Try(Ast.Expr, [None]),
		locks : List(Ast.Lock),
	}

	## A set operation. Its `order_by` keys are output names: `Column` with an empty `source`.
	Compound : {
		op : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll],
		left : Ast.Stmt,
		right : Ast.Stmt,
		order_by : List(Ast.Ordering),
		limit : Try(Ast.Expr, [None]),
		offset : Try(Ast.Expr, [None]),
	}

	## A row lock: `FOR UPDATE OF "t1" SKIP LOCKED`. Needs the capability `row_locks`.
	Lock : { strength : [Update, NoKeyUpdate, Share, KeyShare], of : List(Str), wait : [Wait, NoWait, SkipLocked] }

	## A common table expression. `materialized` other than `Default` needs the capability `cte_hints`.
	Cte : { name : Str, columns : List(Str), recursive : Bool, materialized : [Default, Materialized, NotMaterialized], body : Ast.Stmt }

	Ordering : { key : Ast.Expr, direction : [Asc, Desc], nulls : [Default, First, Last] }

	## Where rows come from.
	Source := [
		## `schema` is "" for a table that the session's `search_path` finds.
		Table({ schema : Str, name : Str, alias : Str }),
		Derived({ body : Ast.Stmt, alias : Str, lateral : Bool }),
		Join({ kind : [Inner, Left, Right, Full, Cross], left : Ast.Source, right : Ast.Source, on : [On(Ast.Expr), Using(List(Str)), Natural, NoCondition] }),

		## A table-valued function of a plugin, such as FTS5's `docs(?)`.
		Ext({ node : Ast.ExtNode, alias : Str }),
	].{
		is_eq : _
	}

	## `INSERT`. `alias` names the target row in `ON CONFLICT .. DO UPDATE`; the row
	## the insert proposed is the source `excluded`. `schema` is the table's, or "".
	Insert : {
		ctes : List(Ast.Cte),
		schema : Str,
		table : Str,
		alias : Str,
		columns : List(Str),
		rows : [Values(List(List(Ast.Cell))), Query(Ast.Stmt), DefaultValues],
		conflict : Try(Ast.Conflict, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	## One value of a written row. `Default` is an absent `?:` field: the keyword
	## `DEFAULT` where the dialect has it in `VALUES`, else an omitted column.
	Cell : [Value(Ast.Expr), Default]

	## `ON CONFLICT`. `DO UPDATE` needs a `target`.
	Conflict : {
		target : List(Str),
		action : [Nothing, Set(List({ column : Str, value : Ast.Expr }))],
		filter : Try(Ast.Expr, [None]),
	}

	## `UPDATE`, with an optional `FROM` source.
	Update : {
		ctes : List(Ast.Cte),
		schema : Str,
		table : Str,
		alias : Str,
		set : List({ column : Str, value : Ast.Expr }),
		from : Try(Ast.Source, [None]),
		filter : Try(Ast.Expr, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	## `DELETE`. A joined delete names its other rows in `using`; it renders as
	## `WHERE EXISTS` on every dialect.
	Delete : {
		ctes : List(Ast.Cte),
		schema : Str,
		table : Str,
		alias : Str,
		using : Try(Ast.Source, [None]),
		filter : Try(Ast.Expr, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	## An expression.
	Expr := [
		Column({ source : Str, name : Str }),

		## A whole row as an argument, as FTS5 needs: `"t1"."docs" MATCH ?`.
		RowRef({ alias : Str, table : Str }),

		## A captured input of the bound chain.
		Slot({ at : U64, ty : Ast.SqlType }),

		## A run-time value a transform asked for by name.
		Extra({ name : Str, ty : Ast.SqlType }),
		Literal(Ast.Literal),

		## A niladic SQL form, which `Call` cannot print. `NewUuid` is a new
		## random UUID as text (`Def.default_uuid`), in each dialect's form.
		Keyword([CurrentTimestamp, CurrentDate, CurrentTime, NewUuid]),
		Not(Ast.Expr),

		## Flat lists: a long conjunction does not nest.
		And(List(Ast.Expr)),
		Or(List(Ast.Expr)),
		Compare({ op : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame, MaybeEq], left : Ast.Expr, right : Ast.Expr }),
		Arith({ op : [Add, Sub, Mul, Div, Rem], left : Ast.Expr, right : Ast.Expr }),
		IsNull(Ast.Expr),
		Coalesce(List(Ast.Expr)),
		Case({ arms : List({ test : Ast.Expr, value : Ast.Expr }), otherwise : Try(Ast.Expr, [None]) }),

		## A scalar function. `name` is a plain SQL name, or `||`.
		Call({ name : Str, args : List(Ast.Expr), distinct : Bool }),

		## An aggregate. `sum` and `avg` render with the casts of each dialect.
		Aggregate({ name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) }),
		Window({ call : Ast.Expr, over : Ast.WindowSpec }),
		Cast({ value : Ast.Expr, to : Ast.SqlType }),
		InList({ value : Ast.Expr, items : List(Ast.Expr) }),

		## Membership in a list bound as one parameter.
		InSlot({ value : Ast.Expr, at : U64, item : Ast.SqlType }),
		InQuery({ value : Ast.Expr, body : Ast.Stmt }),
		Exists(Ast.Stmt),
		Scalar(Ast.Stmt),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	## `base` names a window of the statement's `WINDOW` clause.
	WindowSpec : { base : Try(Str, [None]), partition : List(Ast.Expr), order_by : List(Ast.Ordering), frame : Try(Ast.Frame, [None]) }

	Frame : { units : [Rows, Range, Groups], start : Ast.Bound, end : Ast.Bound, exclude : [NoOthers, CurrentRow, Group, Ties] }

	Bound : [UnboundedPreceding, Preceding(Ast.Expr), Current, Following(Ast.Expr), UnboundedFollowing]

	## A literal value written into the SQL text.
	Literal : [Null, Bool(Bool), Int(I128), Dec(Dec), Float(F64), Text(Str), Bytes(List(U8))]

	## The SQL type of a column, a placeholder or a cast.
	SqlType := [
		Boolean,
		SmallInt,
		Integer,
		BigInt,
		Real,
		Double,
		Numeric({ precision : U16, scale : U16 }),
		Text,
		Varchar(U32),
		Bytes,
		Date,
		Time,
		Timestamp,
		TimestampTz,
		Uuid,
		Json,
		Jsonb,
		ArrayOf(Ast.SqlType),
		Named(Str),
	].{
		is_eq : _
	}

	## A node a plugin owns. It is data, so a transform can walk `args` without
	## knowing the plugin; the plugin's `nodes` say how it is spelled.
	ExtNode : { plugin : Str, name : Str, args : List(Ast.Expr), attrs : List({ key : Str, value : Str }) }

	## Schema statements. `schema` is the schema of the table a node names
	## (an index lives in its table's schema), or "" for the session's.
	Ddl := [
		CreateTable({ schema : Str, name : Str, if_absent : Bool, columns : List(Ast.ColumnDef), constraints : List(Ast.TableConstraint) }),
		DropTable({ schema : Str, name : Str, if_present : Bool }),
		AddColumn({ schema : Str, table : Str, column : Ast.ColumnDef }),
		DropColumn({ schema : Str, table : Str, column : Str }),
		RenameColumn({ schema : Str, table : Str, from : Str, to : Str }),
		CreateIndex({ schema : Str, name : Str, table : Str, unique : Bool, keys : List(Ast.Expr), filter : Try(Ast.Expr, [None]) }),

		## `table` is the index's table: MySQL writes `DROP INDEX .. ON ..`; the others ignore it.
		DropIndex({ schema : Str, name : Str, table : Str }),

		## The statements of a migration plan. The plan reads
		## snapshots as text, so the parts that come from a snapshot are its
		## text in the canonical spelling (`Ast.SnapTable`). `Dialect.standard`
		## writes PostgreSQL's forms; another dialect's compiler spells them its way.
		CreateSnapTable(Ast.SnapTable),
		CreateSnapIndex(Ast.SnapIndex),
		AddSnapColumn({ schema : Str, table : Str, column : Ast.SnapColumn }),

		## One change of a column; `from` and `to` are the whole column before and after.
		AlterColumn({ schema : Str, table : Str, from : Ast.SnapColumn, to : Ast.SnapColumn, change : Ast.ColumnChange }),
		AddConstraint({ schema : Str, table : Str, constraint : Ast.SnapConstraint }),

		## `kind` is the snapshot constraint's: MySQL drops a primary key and a
		## foreign key (with its index) by kind; the others ignore it.
		DropConstraint({ schema : Str, table : Str, name : Str, kind : [PrimaryKey, Unique, ForeignKey, Check] }),
		RenameTable({ schema : Str, from : Str, to : Str }),
		RenameConstraint({ schema : Str, table : Str, from : Str, to : Str }),
		RenameIndex({ schema : Str, table : Str, from : Str, to : Str }),

		## `CREATE SCHEMA IF NOT EXISTS`: before the first table of a schema.
		CreateSchema({ name : Str }),

		## `ALTER TABLE .. SET SCHEMA`: the table `table` of `schema` moves to the schema `to`.
		SetSchema({ schema : Str, table : Str, to : Str }),
		CreateSequence({ name : Str }),
		DropSequence({ name : Str }),

		## A setup statement, written as it is: a plugin's statement given as
		## text, or in a plan, a snapshot's `-- setup:` line.
		Setup({ text : Str }),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	## A table of a snapshot, read: its schema ("" for none), name,
	## columns, constraints, and SQLite's `STRICT`.
	SnapTable : { schema : Str, name : Str, columns : List(Ast.SnapColumn), constraints : List(Ast.SnapConstraint), strict : Bool }

	## A column of a snapshot's `CREATE TABLE`: its whole text, and the parts a
	## plan compares. `ty` is the type text; `default` is `DEFAULT (..)` or "";
	## `checks` is the text from the first ` CHECK (` to the end, or "".
	SnapColumn : { name : Str, text : Str, ty : Str, not_null : Bool, default : Str, checks : Str, identity : Bool }

	## A table constraint of a snapshot: `key` is `PRIMARY KEY` or the
	## constraint's name; `text` its whole text; `refs` the `REFERENCES "t" (..)`
	## text of a foreign key, `ref_schema` the referenced table's schema or "".
	## A foreign key's `on_delete` and `on_update` are the actions' SQL words
	## (`NO ACTION`, `CASCADE`, ..), and `deferrable` is `DEFERRABLE`,
	## `DEFERRABLE INITIALLY DEFERRED` or "" (not deferrable). The other
	## constraints have "" in the three.
	SnapConstraint : { key : Str, kind : [PrimaryKey, Unique, ForeignKey, Check], text : Str, columns : List(Str), ref_schema : Str, ref_table : Str, ref_columns : List(Str), refs : Str, on_delete : Str, on_update : Str, deferrable : Str }

	## An index of a snapshot: its whole `CREATE INDEX` text. `schema` is its table's.
	SnapIndex : { schema : Str, name : Str, table : Str, text : Str }

	## What an `AlterColumn` changes. `Type`: `convert` is true when a value
	## may not convert without loss, so the plan asks a person to check it.
	## `Whole`: every change of one column in one node (`Migrations.alter_column:
	## WholeColumn`), in the order `EachChange` writes them.
	ColumnChange : [DropDefault, SetDefault, DropIdentity, AddIdentity, Type({ convert : Bool }), DropNotNull, SetNotNull, Whole(List(Ast.OneChange))]

	## One change of a column: a `ColumnChange` other than `Whole`.
	OneChange : [DropDefault, SetDefault, DropIdentity, AddIdentity, Type({ convert : Bool }), DropNotNull, SetNotNull]

	## `Identity` is the table's generated key: `GENERATED BY DEFAULT AS IDENTITY` on
	## PostgreSQL, exactly `INTEGER PRIMARY KEY` on SQLite. `IdentityNeverReused`
	## is an identity whose values SQLite never gives twice (`AUTOINCREMENT`),
	## an `Identity` on the other dialects. `checks` are
	## what the Roc type allows beyond the SQL type, which the dialect
	## writes as column `CHECK`s where its column type does not already say it.
	ColumnDef : {
		name : Str,
		ty : Ast.SqlType,
		nullable : Bool,
		default : Try(Ast.Expr, [None]),
		generated : [No, Identity, IdentityNeverReused, Stored(Ast.Expr)],
		checks : List(Ast.ColumnCheck),

		## Whether the column is in a key or an index: MySQL and SQL
		## Server give such a text column a bounded type. The others ignore it.
		keyed : Bool,
	}

	## A rule of the Roc type that the SQL type may not say by itself:
	## - `Range`: the values of a narrow integer (`U8` is `Range({ min: 0, max: 255 })`)
	##   or of a `Bool` stored as an integer (`0` to `1`). The standard renderer
	##   leaves it out where the column type has exactly that range (`I16` in a
	##   `SMALLINT`); SQLite stores every integer in 64 bits, so it always writes it.
	## - `OneOf`: the tags of a union without payloads, stored as their names.
	## - `MaxLength`: the most characters of a `Def.varchar` column. SQLite and
	##   DuckDB write it as a `CHECK` (their text type has no length); the other
	##   dialects leave it out, because the column type holds it.
	## - `Exact`: a range of integers written as digits, for a bound that `I128`
	##   cannot hold (`U128`'s 2^128 - 1 on MySQL).
	## - `Width`: the bytes of a binary column (`U128` stored as 16 bytes).
	ColumnCheck : [Range({ min : I128, max : I128 }), OneOf(List(Str)), MaxLength(U32), Exact({ min : Str, max : Str }), Width(U32)]

	TableConstraint : [
		PrimaryKey(List(Str)),
		Unique({ name : Str, columns : List(Str) }),
		Check({ name : Str, test : Ast.Expr }),

		## `schema` is the schema of the referenced `table`, or "".
		ForeignKey({ name : Str, columns : List(Str), schema : Str, table : Str, ref_columns : List(Str), on_delete : Ast.RefAction, on_update : Ast.RefAction, deferrable : Ast.Deferral }),
	]

	RefAction : [NoAction, Restrict, Cascade, SetNull, SetDefault]

	## When a foreign key is checked: at each statement (`NotDeferrable`), at
	## each statement until a transaction defers it with `SET CONSTRAINTS`
	## (`Deferrable`), or at `COMMIT` (`InitiallyDeferred`).
	Deferral : [NotDeferrable, Deferrable, InitiallyDeferred]

	## What a walk knows at a point of a statement: the names of the CTEs in scope,
	## so that a transform does not treat a CTE named like a table as that table.
	Scope : { ctes : List(Str) }

	## A `SELECT` with no clauses: start from it and set what is needed.
	## `{ ..Ast.select, outputs: [..], source: Ok(..) }`
	select : Ast.Select
	select = {
		ctes: [],
		distinct: All,
		outputs: [],
		source: Err(None),
		filter: Err(None),
		group_by: [],
		having: Err(None),
		windows: [],
		order_by: [],
		limit: Err(None),
		offset: Err(None),
		locks: [],
	}

	## The package-supplied walker: rewrites every `SELECT` of a statement,
	## however deep: CTE bodies, set operation arms, derived tables, subqueries in
	## any expression, `INSERT .. SELECT`, `UPDATE .. FROM` and `DELETE` sources.
	## Inner statements are rewritten first; `f` receives the CTE names in scope.
	map_selects : Ast.Stmt, (Ast.Scope, Ast.Select -> Ast.Select) -> Ast.Stmt
	map_selects = |s, f| walk_stmt(
		s,
		{ ctes: [] },
		|scope, x| match x {
			Select(q) => Select(f(scope, q))
			other => other
		},
	)

	## The package-supplied walker for every statement: as
	## `map_selects`, but `f` receives each statement of any kind (`SELECT`,
	## a set operation, `INSERT`, `UPDATE`, `DELETE`), inner ones first and
	## the whole statement last, so a transform can rewrite writes too
	## (soft delete turns a `DELETE` into an `UPDATE`).
	map_stmts : Ast.Stmt, (Ast.Scope, Ast.Stmt -> Ast.Stmt) -> Ast.Stmt
	map_stmts = |s, f| walk_stmt(s, { ctes: [] }, f)

	## Applies `ex` to each direct child expression of `e` and `st` to each direct
	## child statement, and rebuilds `e`. Not recursive by itself: a walk calls
	## itself through `ex` and `st`.
	map_children : Ast.Expr, (Ast.Expr -> Ast.Expr), (Ast.Stmt -> Ast.Stmt) -> Ast.Expr
	map_children = |e, ex, st| match e {
		Column(c) => Column(c)
		RowRef(r) => RowRef(r)
		Slot(s) => Slot(s)
		Extra(x) => Extra(x)
		Literal(l) => Literal(l)
		Keyword(k) => Keyword(k)
		Not(x) => Not(ex(x))
		And(xs) => And(xs.map(ex))
		Or(xs) => Or(xs.map(ex))
		Compare(c) => Compare({ ..c, left: ex(c.left), right: ex(c.right) })
		Arith(c) => Arith({ ..c, left: ex(c.left), right: ex(c.right) })
		IsNull(x) => IsNull(ex(x))
		Coalesce(xs) => Coalesce(xs.map(ex))
		Case(c) => Case({ arms: c.arms.map(|a| { test: ex(a.test), value: ex(a.value) }), otherwise: c.otherwise.map_ok(ex) })
		Call(c) => Call({ ..c, args: c.args.map(ex) })
		Aggregate(a) => Aggregate({ ..a, args: a.args.map(ex), filter: a.filter.map_ok(ex) })
		Window(w) => Window({ call: ex(w.call), over: Ast.map_window(w.over, ex) })
		Cast(c) => Cast({ ..c, value: ex(c.value) })
		InList(i) => InList({ value: ex(i.value), items: i.items.map(ex) })
		InSlot(i) => InSlot({ ..i, value: ex(i.value) })
		InQuery(i) => InQuery({ value: ex(i.value), body: st(i.body) })
		Exists(s) => Exists(st(s))
		Scalar(s) => Scalar(st(s))
		Ext(n) => Ext({ ..n, args: n.args.map(ex) })
	}

	## Applies `ex` to every expression of a window: partition and order keys, frame bounds.
	map_window : Ast.WindowSpec, (Ast.Expr -> Ast.Expr) -> Ast.WindowSpec
	map_window = |w, ex| {
		bound = |b| match b {
			Preceding(x) => Preceding(ex(x))
			Following(x) => Following(ex(x))
			other => other
		}
		{
			..w,
			partition: w.partition.map(ex),
			order_by: w.order_by.map(|o| { ..o, key: ex(o.key) }),
			frame: w.frame.map_ok(|fr| { ..fr, start: bound(fr.start), end: bound(fr.end) }),
		}
	}
}

# The walker of `Ast.map_selects` and `Ast.map_stmts`. Private: plugins call those.

walk_stmt : Ast.Stmt, Ast.Scope, (Ast.Scope, Ast.Stmt -> Ast.Stmt) -> Ast.Stmt
walk_stmt = |s, scope, f| match s {
	Select(q) => {
		inner = with_ctes(scope, q.ctes)
		ex = |e| walk_expr(e, inner, f)
		walked = {
			..q,
			ctes: walk_ctes(q.ctes, inner, f),
			distinct: match q.distinct {
				DistinctOn(xs) => DistinctOn(xs.map(ex))
				other => other
			},
			outputs: q.outputs.map(|o| { ..o, value: ex(o.value) }),
			source: q.source.map_ok(|x| walk_source(x, inner, f)),
			filter: q.filter.map_ok(ex),
			group_by: q.group_by.map(ex),
			having: q.having.map_ok(ex),
			order_by: q.order_by.map(|o| { ..o, key: ex(o.key) }),
			limit: q.limit.map_ok(ex),
			offset: q.offset.map_ok(ex),
		}
		f(inner, Select(walked))
	}
	Compound(c) => f(scope, Compound({ ..c, left: walk_stmt(c.left, scope, f), right: walk_stmt(c.right, scope, f) }))
	Insert(x) => {
		inner = with_ctes(scope, x.ctes)
		ex = |e| walk_expr(e, inner, f)
		walked = Insert({
			..x,
			ctes: walk_ctes(x.ctes, inner, f),
			rows: match x.rows {
				Values(rows) => Values(
					rows.map(
						|row| row.map(
							|cell| match cell {
								Value(e) => Value(ex(e))
								Default => Default
							},
						),
					),
				)
				Query(body) => Query(walk_stmt(body, inner, f))
				DefaultValues => DefaultValues
			},
			conflict: x.conflict.map_ok(
				|c| {
					..c,
					action: match c.action {
						Set(sets) => Set(sets.map(|a| { ..a, value: ex(a.value) }))
						Nothing => Nothing
					},
					filter: c.filter.map_ok(ex),
				},
			),
			returning: x.returning.map(|o| { ..o, value: ex(o.value) }),
		})
		f(inner, walked)
	}
	Update(x) => {
		inner = with_ctes(scope, x.ctes)
		ex = |e| walk_expr(e, inner, f)
		walked = Update({
			..x,
			ctes: walk_ctes(x.ctes, inner, f),
			set: x.set.map(|a| { ..a, value: ex(a.value) }),
			from: x.from.map_ok(|src| walk_source(src, inner, f)),
			filter: x.filter.map_ok(ex),
			returning: x.returning.map(|o| { ..o, value: ex(o.value) }),
		})
		f(inner, walked)
	}
	Delete(x) => {
		inner = with_ctes(scope, x.ctes)
		ex = |e| walk_expr(e, inner, f)
		walked = Delete({
			..x,
			ctes: walk_ctes(x.ctes, inner, f),
			using: x.using.map_ok(|src| walk_source(src, inner, f)),
			filter: x.filter.map_ok(ex),
			returning: x.returning.map(|o| { ..o, value: ex(o.value) }),
		})
		f(inner, walked)
	}
	Ddl(d) => Ddl(d)
	Ext(n) => Ext({ ..n, args: n.args.map(|e| walk_expr(e, scope, f)) })
}

with_ctes : Ast.Scope, List(Ast.Cte) -> Ast.Scope
with_ctes = |scope, ctes| { ctes: scope.ctes.concat(ctes.map(|c| c.name)) }

## A CTE's body sees the CTEs before it, and itself only when it is recursive;
## `scope` is the statement's whole scope, so the outer names are its prefix.
walk_ctes : List(Ast.Cte), Ast.Scope, (Ast.Scope, Ast.Stmt -> Ast.Stmt) -> List(Ast.Cte)
walk_ctes = |ctes, scope, f| {
	outer = scope.ctes.take_first(scope.ctes.len() - ctes.len())
	ctes.map_with_index(
		|c, i| {
			before = ctes.take_first(i).map(|x| x.name)
			own = if (c.recursive) [c.name] else []
			{ ..c, body: walk_stmt(c.body, { ctes: outer.concat(before).concat(own) }, f) }
		},
	)
}

walk_source : Ast.Source, Ast.Scope, (Ast.Scope, Ast.Stmt -> Ast.Stmt) -> Ast.Source
walk_source = |s, scope, f| match s {
	Table(t) => Table(t)
	Derived(d) => Derived({ ..d, body: walk_stmt(d.body, scope, f) })
	Join(j) => Join({
		..j,
		left: walk_source(j.left, scope, f),
		right: walk_source(j.right, scope, f),
		on: match j.on {
			On(e) => On(walk_expr(e, scope, f))
			other => other
		},
	})
	Ext(x) => Ext({ ..x, node: { ..x.node, args: x.node.args.map(|e| walk_expr(e, scope, f)) } })
}

walk_expr : Ast.Expr, Ast.Scope, (Ast.Scope, Ast.Stmt -> Ast.Stmt) -> Ast.Expr
walk_expr = |e, scope, f| Ast.map_children(e, |x| walk_expr(x, scope, f), |s| walk_stmt(s, scope, f))

# A transform that adds a filter to every read of `users`, and must leave a
# CTE named `users` alone.
tenant_filter : Ast.Scope, Ast.Select -> Ast.Select
tenant_filter = |scope, q| match q.source {
	Ok(Table(t)) if t.name == "users" and !scope.ctes.contains("users") => { ..q, filter: Ok(Compare({ op: Eq, left: Column({ source: t.alias, name: "tenant" }), right: Extra({ name: "tenant", ty: BigInt }) })) }
	_ => q
}

read_users : Str -> Ast.Stmt
read_users = |alias| Select({ ..Ast.select, outputs: [{ alias: "id", value: Column({ source: alias, name: "id" }) }], source: Ok(Table({ schema: "", name: "users", alias })) })

filtered : Str -> Ast.Stmt
filtered = |alias| Select({ ..Ast.select, outputs: [{ alias: "id", value: Column({ source: alias, name: "id" }) }], source: Ok(Table({ schema: "", name: "users", alias })), filter: Ok(Compare({ op: Eq, left: Column({ source: alias, name: "tenant" }), right: Extra({ name: "tenant", ty: BigInt }) })) })

expect Ast.SqlType.BigInt == Ast.SqlType.BigInt
expect Ast.SqlType.ArrayOf(Text) != Ast.SqlType.ArrayOf(BigInt)
expect Ast.map_selects(read_users("t1"), tenant_filter) == filtered("t1")

# A subquery inside a filter is reached.
expect {
	outer = |inner| Select({ ..Ast.select, outputs: [{ alias: "n", value: Literal(Int(1)) }], filter: Ok(Exists(inner)) })
	Ast.map_selects(outer(read_users("s1")), tenant_filter) == outer(filtered("s1"))
}

# A CTE named `users` shadows the table: the walk passes its name in the scope.
expect {
	with_cte = |body| Select({ ..Ast.select, ctes: [{ name: "users", columns: [], recursive: Bool.False, materialized: Default, body }], outputs: [{ alias: "id", value: Column({ source: "t1", name: "id" }) }], source: Ok(Table({ schema: "", name: "users", alias: "t1" })) })
	# The main query reads the CTE, so it is left alone; the CTE's own body reads
	# the table (a non-recursive CTE does not see itself), so it is filtered.
	Ast.map_selects(with_cte(read_users("t2")), tenant_filter) == with_cte(filtered("t2"))
}

# `map_stmts` reaches writes: a delete of `users` becomes an update, and the
# subquery inside its filter is reached first.
expect {
	soft = |_, x| match x {
		Delete(d) if d.table == "users" => Update({ ctes: d.ctes, schema: d.schema, table: d.table, alias: d.alias, set: [{ column: "gone", value: Literal(Bool(Bool.True)) }], from: Err(None), filter: d.filter, returning: d.returning })
		Select(q) => Select(tenant_filter({ ctes: [] }, q))
		other => other
	}
	del = Delete({ ctes: [], schema: "", table: "users", alias: "t1", using: Err(None), filter: Ok(Exists(read_users("s1"))), returning: [] })
	want = Update({ ctes: [], schema: "", table: "users", alias: "t1", set: [{ column: "gone", value: Literal(Bool(Bool.True)) }], from: Err(None), filter: Ok(Exists(filtered("s1"))), returning: [] })
	Ast.map_stmts(del, soft) == want
}
