## The rendering half of the pipeline (05 §5.1): plugin transforms, null
## lowering by polarity, the split into one step per row shape, rendering with
## the dialect's compiler, and finishing (dense placeholders and the slot plan).
##
## One function, `finished`, runs it. `ready()` calls it at compile time (Phase 2)
## and `Dynamic.rendered` at run time (Phase 6), so both regimes give the same text.
import Ast
import Batch
import Dialect

Render :: {}.{

	## One statement: its finished text for one dialect, its placeholders in
	## order, and the names of its result columns (empty for a statement that
	## returns no rows), and whether it only reads (`Read`: a `SELECT` or a
	## set operation) or may change data (`Write`). The same record as `Sql.Step`.
	Step : { sql : Str, plan : List({ from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }), columns : List(Str), kind : [Read, Write, Script] }

	## The statement as finished steps for the dialect of `spec`, with `plugins`;
	## `tables` are the table shapes the transforms see (05 §7.3).
	finished : Dialect.Spec, List(Dialect.Plugin), List(Dialect.TableShape), Ast.Stmt -> Try(List(Render.Step), Dialect.RenderError)
	finished = |spec, plugins, tables, stmt| {
		context = { dialect: spec.name, tables }
		transformed = plugins.join_map(|p| p.transforms).fold(stmt, |s, f| f(context, s))
		lowered = Render.lower_nulls(transformed)
		r = Dialect.renderer(spec, plugins)
		steps = Render.shapes(spec, lowered)
		# A `DO UPDATE` split into statements would apply a repeated key in turn (03 R176).
		if steps.len() > 1 and Render.is_upsert(lowered) {
			return Err(NoForm({ what: "an upsert whose rows become more than one statement; give the rows as a list", dialect: spec.name }))
		}
		steps.map_try(
			|s| {
				pieces = r.stmt(s)?
				done = if (spec.?positional_placeholders ?? Bool.False) Dialect.Pieces.finish_positional(pieces, spec.placeholder) else Dialect.Pieces.finish(pieces, spec.placeholder)
				if done.plan.len() > spec.adapter.max_params {
					Err(TooManyParams({ count: done.plan.len(), max: spec.adapter.max_params }))
				} else {
					Ok({ sql: done.sql, plan: done.plan, columns: Render.result_columns(s), kind: Render.kind_of(s) })
				}
			},
		)
	}

	## `Read` for a `SELECT` or a set operation (row locks included) whose
	## CTEs are reads too; `Write` for every other statement (03 R287).
	kind_of : Ast.Stmt -> [Read, Write, Script]
	kind_of = |s| if (Render.reads_only(s)) Read else Write

	## Whether a statement only reads: a `SELECT` or a set operation, with no
	## write in a CTE.
	reads_only : Ast.Stmt -> Bool
	reads_only = |s| match s {
		Select(q) => q.ctes.all(|c| Render.reads_only(c.body))
		Compound(c) => Render.reads_only(c.left) and Render.reads_only(c.right)
		_ => Bool.False
	}

	## An insert with `ON CONFLICT .. DO UPDATE`.
	is_upsert : Ast.Stmt -> Bool
	is_upsert = |s| match s {
		Insert({ conflict: Ok({ action: Set(_), .. }), .. }) => Bool.True
		_ => Bool.False
	}

	## The names of a statement's result columns, in order: a `SELECT`'s
	## outputs (a set operation's first arm's), a write's `RETURNING`.
	result_columns : Ast.Stmt -> List(Str)
	result_columns = |s| match s {
		Select(q) => q.outputs.map(|o| o.alias)
		Compound(c) => Render.result_columns(c.left)
		Insert(x) => x.returning.map(|o| o.alias)
		Update(x) => x.returning.map(|o| o.alias)
		Delete(x) => x.returning.map(|o| o.alias)
		Ddl(_) | Ext(_) => []
	}

	## The steps of a statement: `by_shape`, then, on a dialect whose
	## `RETURNING` does not keep the input order (`Adapter.returning_in_order`,
	## 03 R121), one row per step for a multi-row insert that returns rows.
	## Where only an upsert loses the order (`Adapter.upsert_returning_in_order`,
	## 03 R150), a multi-row `DO NOTHING` that returns rows is one row per step;
	## a multi-row `DO UPDATE` is not split, as that would drop the dialect's
	## repeated-key guard (the dialect refuses it with `RETURNING`).
	shapes : Dialect.Spec, Ast.Stmt -> List(Ast.Stmt)
	shapes = |spec, s| {
		steps = Render.by_shape(spec, s)
		if !(spec.adapter.?returning_in_order ?? Bool.True) {
			steps.join_map(Render.row_each)
		} else if !(spec.adapter.?upsert_returning_in_order ?? Bool.True) {
			steps.join_map(Render.ignore_each)
		} else {
			steps
		}
	}

	## A multi-row `ON CONFLICT DO NOTHING` with `RETURNING` as one insert per row.
	ignore_each : Ast.Stmt -> List(Ast.Stmt)
	ignore_each = |s| match s {
		Insert(x) if !x.returning.is_empty() =>
			match x.conflict {
				Ok({ action: Nothing, .. }) => Render.row_each(s)
				_ => [s]
			}
		_ => [s]
	}

	## A multi-row insert with `RETURNING` as one insert per row.
	row_each : Ast.Stmt -> List(Ast.Stmt)
	row_each = |s| match s {
		Insert(x) if !x.returning.is_empty() =>
			match x.rows {
				Values(rows) if rows.len() > 1 => rows.map(|row| Insert({ ..x, rows: Values([row]) }))
				_ => [s]
			}
		_ => [s]
	}

	## On a dialect without `DEFAULT` in `VALUES`, an insert whose rows leave out
	## different fields becomes several inserts, each naming only the columns its
	## rows have (05 §5.5): one per run of consecutive rows of one shape, so the
	## rows stay in input order across the steps and a `RETURNING` reads them in
	## that order (12 F-5.4). A shape with no column left is `DEFAULT VALUES`,
	## one row per step.
	by_shape : Dialect.Spec, Ast.Stmt -> List(Ast.Stmt)
	by_shape = |spec, s| match s {
		Insert(x) if !spec.adapter.default_in_values => match x.rows {
			Values(rows) if rows.any(|row| row.any(is_default)) => {
				var $runs = []
				for row in rows {
					mask = row.map(is_default)
					$runs = match $runs.last() {
						Ok(run) if run.mask == mask => $runs.update($runs.len() - 1, |g| { ..g, rows: g.rows.append(row) }) ?? $runs
						_ => $runs.append({ mask, rows: [row] })
					}
				}
				$runs.join_map(
					|g| {
						keep = |list| list.map_with_index(|item, i| (item, i)).keep_if(|(_, i)| !(g.mask.get(i) ?? Bool.False)).map(|(item, _)| item)
						columns = keep(x.columns)
						if columns.is_empty() {
							g.rows.map(|_| Insert({ ..x, columns: [], rows: DefaultValues }))
						} else {
							[Insert({ ..x, columns, rows: Values(g.rows.map(keep)) })]
						}
					},
				)
			}
			_ => [s]
		}
		_ => [s]
	}

	## The template of an insert whose rows arrive when the program runs
	## (`Batch`): the statement `x` with one row of marks, one per field of
	## the row record, run through the same pipeline as `finished` (the
	## transforms, null lowering, the dialect's renderer), then cut into the
	## text before the columns, each column's cell, and the text after the rows.
	##
	## `fields` are the record's fields: `index` is the field's place in the
	## record value, `ty` the SQL type of its value.
	template : Dialect.Spec, List(Dialect.Plugin), List(Dialect.TableShape), Ast.Insert, { source : [Input(U64), Pre(U64)], many : Bool, fields : List({ name : Str, index : U64, optional : Bool, ty : Ast.SqlType }) } -> Try(Batch.Template, Dialect.RenderError)
	template = |spec, plugins, tables, x, rows| {
		marks = rows.fields.map(|f| Value(Slot({ at: mark_base + f.index, ty: f.ty })))
		stmt = Insert({ ..x, columns: rows.fields.map(|f| f.name), rows: Values([marks]) })
		context = { dialect: spec.name, tables }
		transformed = plugins.join_map(|p| p.transforms).fold(stmt, |s, f| f(context, s))
		ins = match Render.lower_nulls(transformed) {
			Insert(i) => i
			_ => return Err(Invalid("a transform turned an insert into another statement"))
		}
		row = match ins.rows {
			Values([one]) => one
			_ => return Err(Invalid("a transform changed the rows of an insert whose rows arrive when the program runs"))
		}
		r = Dialect.renderer(spec, plugins)
		bare = parts_of(r.stmt(Insert({ ..ins, columns: [], rows: DefaultValues, conflict: Err(None), returning: [] }))?)
		whole = parts_of(r.stmt(Insert({ ..ins, columns: [], rows: DefaultValues }))?)
		# SQL Server (19 G27, G29): `OUTPUT` between the columns and the rows, or
		# the rows as the source of a `MERGE` (the whole statement with its columns).
		(cut, layout) = match split_at_values(bare, whole) {
			Ok(c) => (c, { names: Bool.True, before: " VALUES ", after: "", empty: " DEFAULT VALUES" })
			Err(e) =>
				match output_cut(bare, whole) {
					Ok(c) => {
						# `OUTPUT` is fixed text: a captured value there has no form.
						mid = text_of(c.mid) ? |_| NoForm({ what: "a RETURNING that reads a captured value, in an insert of captured rows", dialect: spec.name })
						({ head: c.head, tail: c.tail }, { names: Bool.True, before: "${mid} VALUES ", after: "", empty: "${mid} DEFAULT VALUES" })
					}
					Err(_) => (source_cut(parts_of(r.stmt(Insert({ ..ins, rows: DefaultValues }))?), e)?, { names: Bool.False, before: " (VALUES ", after: ")", empty: "" })
				}
		}
		var $columns = []
		var $i = 0
		for name in ins.columns {
			cell = row.get($i) ?? Default
			$i = $i + 1
			quoted = text_of(parts_of(r.ident(name)?))?
			column = match cell {
				Default => { name: quoted, cell: Default, parts: [] }
				Value(e) => {
					pieces = r.expr(e)?
					parts = parts_of(pieces)
					match marks_in(pieces) {
						[] => { name: quoted, cell: Fixed, parts }
						[at] => {
							index = at - mark_base
							field = rows.fields.find_first(|f| f.index == index)
							match field {
								Ok(f) => { name: quoted, cell: Field({ index, optional: f.optional, ty: Dialect.slot_type(spec, f.ty), key: Bool.False }), parts }
								Err(_) => return Err(Invalid("a cell of an insert reads no field of the row"))
							}
						}
						_ => return Err(Invalid("a transform wrote a cell of an insert that reads two fields of the row"))
					}
				}
			}
			$columns = $columns.append(column)
		}
		# `MERGE` has no `DEFAULT` in its source rows (20 Q-12.4.1).
		absent = $columns.any(
			|c| match c.cell {
				Field(f) => f.optional
				Default => Bool.True
				Fixed => Bool.False
			},
		)
		if !layout.names and absent {
			return Err(NoForm({ what: "an upsert of captured rows with a `?:` field or a default cell (MERGE has no DEFAULT in its source rows)", dialect: spec.name }))
		}
		check = repeat_check(spec, ins, row, $columns, rows.many)
		# The cells that `Keys` compares are marked in the columns (03 R166).
		columns = match check {
			Keys(places, _) => {
				var $marked = []
				var $j = 0
				for c in $columns {
					marked = match c.cell {
						Field(f) if places.contains($j) => { ..c, cell: Field({ ..f, key: Bool.True }) }
						_ => c
					}
					$marked = $marked.append(marked)
					$j = $j + 1
				}
				$marked
			}
			_ => $columns
		}
		p0 = (spec.placeholder)(0)
		p1 = (spec.placeholder)(1)
		prefix = p0.drop_suffix("1")
		style = if p0 == p1 {
			Same(p0)
		} else if p0 == "${prefix}1" and p1 == "${prefix}2" and (spec.placeholder)(10) == "${prefix}11" {
			Numbered(prefix)
		} else {
			return Err(Invalid("an insert whose rows arrive when the program runs needs placeholders numbered from 1 or all alike; this dialect writes `${p0}`, `${p1}`"))
		}
		Ok({
			source: rows.source,
			many: rows.many,
			head: cut.head,
			columns,
			tail: cut.tail,
			placeholder: style,
			default_in_values: spec.adapter.default_in_values,
			max_params: spec.adapter.max_params,
			# 03 R184: absent is no limit.
			max_rows: spec.adapter.?max_rows ?? 18446744073709551615,
			result_columns: Render.result_columns(Insert(ins)),
			fields: rows.fields.map(|f| f.name),
			repeat_check: match check {
				Off => Off
				AnyTwo(w) => AnyTwo(w)
				Keys(_, w) => Keys({ when: w, check: Batch.key_check })
			},
			# 03 R145, R150: one row per step where RETURNING loses the input order.
			names: layout.names,
			before: layout.before,
			after: layout.after,
			empty: layout.empty,
			one_row_steps: !ins.returning.is_empty() and (!(spec.adapter.?returning_in_order ?? Bool.True) or (ins.conflict.is_ok() and !(spec.adapter.?upsert_returning_in_order ?? Bool.True))),
		})
	}

	## Null lowering (05 §5.4, 03 U7): `MaybeEq` becomes `Eq` where the context
	## keeps a row only when the test is TRUE (Pos), and the null-safe `Same`
	## where NULL would change the answer: under one `NOT` (Neg) and wherever the
	## comparison is a value (Exact). `NOT` swaps Pos and Neg; `AND` and `OR` pass
	## their polarity on; a `CASE WHEN` test, a `FILTER`, an `ON` and every `WHERE`
	## start again at Pos. A `CHECK` passes unless its test is FALSE, so it starts at Neg.
	##
	## Written first-order: no function is passed to `List.map`, `Try.map_ok` or
	## `Ast.map_children`, and no closure captures the polarity. Each such call
	## makes the compiler specialise and inline a copy of the callee per function
	## argument, which made this code about a million LLVM instructions (08).
	lower_nulls : Ast.Stmt -> Ast.Stmt
	lower_nulls = |s| match s {
		Select(q) => Select(Render.lower_select(q))
		Compound(c) => Compound({
			..c,
			left: Render.lower_nulls(c.left),
			right: Render.lower_nulls(c.right),
			order_by: Render.lower_orderings(c.order_by),
			limit: Render.lower_opt(c.limit, Exact),
			offset: Render.lower_opt(c.offset, Exact),
		})
		Insert(x) => Insert({
			..x,
			ctes: Render.lower_ctes(x.ctes),
			rows: match x.rows {
				Values(rows) => Values(Render.lower_rows(rows))
				Query(body) => Query(Render.lower_nulls(body))
				DefaultValues => DefaultValues
			},
			conflict: match x.conflict {
				Ok(c) => Ok({
					..c,
					action: match c.action {
						Set(sets) => Set(Render.lower_sets(sets))
						Nothing => Nothing
					},
					filter: Render.lower_opt(c.filter, Pos),
				})
				Err(_) => Err(None)
			},
			returning: Render.lower_outputs(x.returning),
		})
		Update(x) => Update({
			..x,
			ctes: Render.lower_ctes(x.ctes),
			set: Render.lower_sets(x.set),
			from: Render.lower_opt_source(x.from),
			filter: Render.lower_opt(x.filter, Pos),
			returning: Render.lower_outputs(x.returning),
		})
		Delete(x) => Delete({
			..x,
			ctes: Render.lower_ctes(x.ctes),
			using: Render.lower_opt_source(x.using),
			filter: Render.lower_opt(x.filter, Pos),
			returning: Render.lower_outputs(x.returning),
		})
		Ddl(d) => Ddl(Render.lower_ddl(d))
		Ext(n) => Ext({ ..n, args: Render.lower_list(n.args, Exact) })
	}

	lower_select : Ast.Select -> Ast.Select
	lower_select = |q| {
		..q,
		ctes: Render.lower_ctes(q.ctes),
		distinct: match q.distinct {
			DistinctOn(xs) => DistinctOn(Render.lower_list(xs, Exact))
			All => All
			Distinct => Distinct
		},
		outputs: Render.lower_outputs(q.outputs),
		source: Render.lower_opt_source(q.source),
		filter: Render.lower_opt(q.filter, Pos),
		group_by: Render.lower_list(q.group_by, Exact),
		having: Render.lower_opt(q.having, Pos),
		windows: Render.lower_windows(q.windows),
		order_by: Render.lower_orderings(q.order_by),
		limit: Render.lower_opt(q.limit, Exact),
		offset: Render.lower_opt(q.offset, Exact),
	}

	lower_list : List(Ast.Expr), [Pos, Neg, Exact] -> List(Ast.Expr)
	lower_list = |xs, p| {
		var $out = List.with_capacity(xs.len())
		for x in xs {
			$out = $out.append(Render.lower_expr(x, p))
		}
		$out
	}

	lower_opt : Try(Ast.Expr, [None]), [Pos, Neg, Exact] -> Try(Ast.Expr, [None])
	lower_opt = |o, p| match o {
		Ok(e) => Ok(Render.lower_expr(e, p))
		Err(_) => Err(None)
	}

	lower_rows : List(List(Ast.Cell)) -> List(List(Ast.Cell))
	lower_rows = |rows| {
		var $out = List.with_capacity(rows.len())
		for row in rows {
			var $cells = List.with_capacity(row.len())
			for cell in row {
				$cells = $cells.append(
					match cell {
						Value(e) => Value(Render.exact(e))
						Default => Default
					},
				)
			}
			$out = $out.append($cells)
		}
		$out
	}

	lower_ctes : List(Ast.Cte) -> List(Ast.Cte)
	lower_ctes = |ctes| {
		var $out = List.with_capacity(ctes.len())
		for c in ctes {
			$out = $out.append({ ..c, body: Render.lower_nulls(c.body) })
		}
		$out
	}

	lower_outputs : List({ alias : Str, value : Ast.Expr }) -> List({ alias : Str, value : Ast.Expr })
	lower_outputs = |os| {
		var $out = List.with_capacity(os.len())
		for o in os {
			$out = $out.append({ alias: o.alias, value: Render.exact(o.value) })
		}
		$out
	}

	lower_sets : List({ column : Str, value : Ast.Expr }) -> List({ column : Str, value : Ast.Expr })
	lower_sets = |sets| {
		var $out = List.with_capacity(sets.len())
		for a in sets {
			$out = $out.append({ column: a.column, value: Render.exact(a.value) })
		}
		$out
	}

	lower_orderings : List(Ast.Ordering) -> List(Ast.Ordering)
	lower_orderings = |os| {
		var $out = List.with_capacity(os.len())
		for o in os {
			$out = $out.append({ ..o, key: Render.exact(o.key) })
		}
		$out
	}

	lower_windows : List({ name : Str, spec : Ast.WindowSpec }) -> List({ name : Str, spec : Ast.WindowSpec })
	lower_windows = |ws| {
		var $out = List.with_capacity(ws.len())
		for w in ws {
			$out = $out.append({ name: w.name, spec: Render.lower_window(w.spec) })
		}
		$out
	}

	lower_window : Ast.WindowSpec -> Ast.WindowSpec
	lower_window = |w| {
		..w,
		partition: Render.lower_list(w.partition, Exact),
		order_by: Render.lower_orderings(w.order_by),
		frame: match w.frame {
			Ok(fr) => Ok({ ..fr, start: Render.lower_bound(fr.start), end: Render.lower_bound(fr.end) })
			Err(_) => Err(None)
		},
	}

	lower_bound : Ast.Bound -> Ast.Bound
	lower_bound = |b| match b {
		Preceding(x) => Preceding(Render.exact(x))
		Following(x) => Following(Render.exact(x))
		UnboundedPreceding => UnboundedPreceding
		Current => Current
		UnboundedFollowing => UnboundedFollowing
	}

	lower_opt_source : Try(Ast.Source, [None]) -> Try(Ast.Source, [None])
	lower_opt_source = |o| match o {
		Ok(s) => Ok(Render.lower_source(s))
		Err(_) => Err(None)
	}

	lower_source : Ast.Source -> Ast.Source
	lower_source = |s| match s {
		Table(x) => Table(x)
		Derived(x) => Derived({ ..x, body: Render.lower_nulls(x.body) })
		Join(j) => Join({
			..j,
			left: Render.lower_source(j.left),
			right: Render.lower_source(j.right),
			on: match j.on {
				On(e) => On(Render.pos(e))
				Using(cs) => Using(cs)
				Natural => Natural
				NoCondition => NoCondition
			},
		})
		Ext(x) => Ext({ ..x, node: { ..x.node, args: Render.lower_list(x.node.args, Exact) } })
	}

	lower_column : Ast.ColumnDef -> Ast.ColumnDef
	lower_column = |c| {
		..c,
		default: Render.lower_opt(c.default, Exact),
		generated: match c.generated {
			Stored(e) => Stored(Render.exact(e))
			No => No
			Identity => Identity
		},
	}

	lower_constraints : List(Ast.TableConstraint) -> List(Ast.TableConstraint)
	lower_constraints = |ks| {
		var $out = List.with_capacity(ks.len())
		for k in ks {
			$out = $out.append(
				match k {
					Check(c) => Check({ ..c, test: Render.lower_expr(c.test, Neg) })
					other => other
				},
			)
		}
		$out
	}

	lower_ddl : Ast.Ddl -> Ast.Ddl
	lower_ddl = |d| match d {
		CreateTable(x) => {
			var $columns = List.with_capacity(x.columns.len())
			for c in x.columns {
				$columns = $columns.append(Render.lower_column(c))
			}
			CreateTable({ ..x, columns: $columns, constraints: Render.lower_constraints(x.constraints) })
		}
		AddColumn(x) => AddColumn({ ..x, column: Render.lower_column(x.column) })
		CreateIndex(x) => CreateIndex({ ..x, keys: Render.lower_list(x.keys, Exact), filter: Render.lower_opt(x.filter, Pos) })
		Ext(n) => Ext({ ..n, args: Render.lower_list(n.args, Exact) })
		other => other
	}

	pos : Ast.Expr -> Ast.Expr
	pos = |e| Render.lower_expr(e, Pos)

	exact : Ast.Expr -> Ast.Expr
	exact = |e| Render.lower_expr(e, Exact)

	## One expression at one polarity.
	lower_expr : Ast.Expr, [Pos, Neg, Exact] -> Ast.Expr
	lower_expr = |e, p| match e {
		Not(x) => Not(
			Render.lower_expr(
				x,
				match p {
					Pos => Neg
					Neg => Pos
					Exact => Exact
				},
			),
		)
		And(xs) => And(Render.lower_list(xs, p))
		Or(xs) => Or(Render.lower_list(xs, p))
		Compare(c) => {
			op = match c.op {
				MaybeEq =>
					match p {
						Pos => Eq
						_ => Same
					}
				other => other
			}
			Compare({ op, left: Render.exact(c.left), right: Render.exact(c.right) })
		}
		Case(c) => {
			var $arms = List.with_capacity(c.arms.len())
			for a in c.arms {
				$arms = $arms.append({ test: Render.pos(a.test), value: Render.exact(a.value) })
			}
			Case({ arms: $arms, otherwise: Render.lower_opt(c.otherwise, Exact) })
		}
		Aggregate(a) => Aggregate({ ..a, args: Render.lower_list(a.args, Exact), filter: Render.lower_opt(a.filter, Pos) })
		Arith(c) => Arith({ ..c, left: Render.exact(c.left), right: Render.exact(c.right) })
		IsNull(x) => IsNull(Render.exact(x))
		Coalesce(xs) => Coalesce(Render.lower_list(xs, Exact))
		Call(c) => Call({ ..c, args: Render.lower_list(c.args, Exact) })
		Window(w) => Window({ call: Render.exact(w.call), over: Render.lower_window(w.over) })
		Cast(c) => Cast({ ..c, value: Render.exact(c.value) })
		InList(i) => InList({ value: Render.exact(i.value), items: Render.lower_list(i.items, Exact) })
		InSlot(i) => InSlot({ ..i, value: Render.exact(i.value) })
		InQuery(i) => InQuery({ value: Render.exact(i.value), body: Render.lower_nulls(i.body) })
		Exists(s) => Exists(Render.lower_nulls(s))
		Scalar(s) => Scalar(Render.lower_nulls(s))
		Ext(n) => Ext({ ..n, args: Render.lower_list(n.args, Exact) })
		Column(_) | RowRef(_) | Slot(_) | Extra(_) | Literal(_) | Keyword(_) => e
	}
}

## The check of a template's rows (03 R147, R166, R167): `Off` for a single
## record (one row cannot repeat a key) and unless the insert is `DO UPDATE`
## with a target; `Keys` with the places of the key's bare field cells of one
## bound form per value (`template` marks them `key`); `AnyTwo` when a key
## cell cannot be compared. A `Fixed` cell is the same in every row, so it is
## left out. `when` is `Split` on a dialect whose engine refuses a repeated
## key in one statement, else `Always`.
repeat_check : Dialect.Spec, Ast.Insert, List(Ast.Cell), List(Batch.Column), Bool -> [Off, AnyTwo(Batch.When), Keys(List(U64), Batch.When)]
repeat_check = |spec, ins, row, columns, many| {
	when = match spec.adapter.?repeated_upsert_key ?? Refused {
		Refused => Split
		KeepsFirst | EachInTurn => Always
	}
	target = match ins.conflict {
		Ok({ action: Set(_), target: t, .. }) if many => t
		_ => []
	}
	if target.is_empty() {
		return Off
	}
	var $places = []
	for name in target {
		i = match ins.columns.find_first_index(|c| c == name) {
			Ok(k) => k
			Err(_) => return AnyTwo(when)
		}
		match columns.get(i) {
			Ok({ cell: Fixed, .. }) => {}
			Ok({ cell: Field(f), .. }) => {
				bare = match row.get(i) {
					Ok(Value(Slot(_))) => Bool.True
					_ => Bool.False
				}
				if bare and one_bound_form(f.ty) {
					$places = $places.append(i)
				} else {
					return AnyTwo(when)
				}
			}
			_ => return AnyTwo(when)
		}
	}
	if ($places.is_empty()) AnyTwo(when) else Keys($places, when)
}

## Whether two equal SQL values of this type always bind in one form (03 R147
## (5)): the bound text of a date, a time, a timestamp and a UUID has one fixed
## width form (05 §8.3). A float, a `NUMERIC` (two values round to one), a
## `TIMESTAMPTZ` (one instant at two offsets), JSON, a list and a plugin's type
## do not.
one_bound_form : Ast.SqlType -> Bool
one_bound_form = |ty| match ty {
	Boolean | SmallInt | Integer | BigInt | Text | Varchar(_) | Bytes | Date | Time | Timestamp | Uuid => Bool.True
	Real | Double | Numeric(_) | TimestampTz | Json | Jsonb | ArrayOf(_) | Named(_) => Bool.False
}

## The marks of `template`: a slot at or above this is a field of the row, not
## a captured value (a chain has far fewer captures).
mark_base : U64
mark_base = 1_099_511_627_776

## The marks a cell's pieces hold.
marks_in : Dialect.Pieces -> List(U64)
marks_in = |pieces| Dialect.Pieces.parts(pieces).keep_oks(
	|p| match p {
		Placeholder({ from: Input(k), ty: _ }) if k >= mark_base => Ok(k)
		_ => Err(None)
	},
)

## Pieces as a template's parts: texts joined, a mark as `Cell`.
parts_of : Dialect.Pieces -> List(Batch.Part)
parts_of = |pieces| {
	var $out = []
	for p in Dialect.Pieces.parts(pieces) {
		part = match p {
			Text(s) => Text(s)
			Placeholder({ from: Input(k), ty }) => if (k >= mark_base) Cell else Param({ from: Input(k), ty })
			Placeholder({ from: Extra(n), ty }) => Param({ from: Extra(n), ty })
		}
		$out = match (part, $out.last()) {
			(Text(b), Ok(Text(a))) => $out.update($out.len() - 1, |_| Text(Str.concat(a, b))) ?? $out
			_ => $out.append(part)
		}
	}
	$out
}

text_of : List(Batch.Part) -> Try(Str, Dialect.RenderError)
text_of = |parts| match parts {
	[Text(s)] => Ok(s)
	[] => Ok("")
	_ => Err(Invalid("an identifier rendered with a placeholder"))
}

## The insert without its rows (`.. DEFAULT VALUES`) and with its conflict
## clause and `RETURNING`: the text before ` DEFAULT VALUES` is the head, the
## text after it in the second is the tail.
split_at_values : List(Batch.Part), List(Batch.Part) -> Try({ head : List(Batch.Part), tail : List(Batch.Part) }, Dialect.RenderError)
split_at_values = |bare, whole| {
	n = bare.len()
	before = bare.take_first(n - 1)
	# MySQL has no `DEFAULT VALUES`: its insert with no row is `() VALUES ()`.
	(last, keyword) = match bare.last() {
		Ok(Text(s)) if s.ends_with(" DEFAULT VALUES") => (s, " DEFAULT VALUES")
		Ok(Text(s)) if s.ends_with(" () VALUES ()") => (s, " () VALUES ()")
		_ => return Err(Invalid("this dialect does not render an insert's rows after `INSERT INTO <table> AS <alias>`"))
	}
	same_start = whole.take_first(n - 1) == before
	match whole.get(n - 1) {
		Ok(Text(s)) if same_start and s.starts_with(last) => {
			rest = s.drop_prefix(last)
			tail_head = if (rest == "") [] else [Text(rest)]
			Ok({ head: before.append(Text(last.drop_suffix(keyword))), tail: tail_head.concat(whole.drop_first(n)) })
		}
		_ => Err(Invalid("this dialect does not render an insert's conflict clause and RETURNING after its rows"))
	}
}

## The insert with `OUTPUT` before its rows (SQL Server, 19 G27): the text of
## the second between the head and ` DEFAULT VALUES` is `mid`.
output_cut : List(Batch.Part), List(Batch.Part) -> Try({ head : List(Batch.Part), mid : List(Batch.Part), tail : List(Batch.Part) }, [None])
output_cut = |bare, whole| {
	n = bare.len()
	before = bare.take_first(n - 1)
	prefix = match bare.last() {
		Ok(Text(s)) if s.ends_with(" DEFAULT VALUES") => s.drop_suffix(" DEFAULT VALUES")
		_ => return Err(None)
	}
	if whole.take_first(n - 1) != before {
		return Err(None)
	}
	rest = match whole.get(n - 1) {
		Ok(Text(s)) if s.starts_with(prefix) => [Text(s.drop_prefix(prefix))].concat(whole.drop_first(n))
		_ => return Err(None)
	}
	at = rest.find_first_index(
		|p| match p {
			Text(s) => s.contains(" DEFAULT VALUES")
			_ => Bool.False
		},
	).map_err(|_| None)?
	match rest.get(at) {
		Ok(Text(s)) =>
			match s.split_first(" DEFAULT VALUES") {
				Ok(x) => {
					mid = rest.take_first(at).concat(if (x.before == "") [] else [Text(x.before)])
					tail = (if (x.after == "") [] else [Text(x.after)]).concat(rest.drop_first(at + 1))
					Ok({ head: before.append(Text(prefix)), mid, tail })
				}
				Err(_) => Err(None)
			}
		_ => Err(None)
	}
}

## The upsert whose rows are the source of a `MERGE` (SQL Server, 19 G29):
## the dialect writes ` USING DEFAULT VALUES` where the rows go; the text after
## it names them.
source_cut : List(Batch.Part), Dialect.RenderError -> Try({ head : List(Batch.Part), tail : List(Batch.Part) }, Dialect.RenderError)
source_cut = |whole, e| {
	at = whole.find_first_index(
		|p| match p {
			Text(s) => s.contains(" USING DEFAULT VALUES")
			_ => Bool.False
		},
	)
	match at {
		Ok(k) =>
			match whole.get(k) {
				Ok(Text(s)) =>
					match s.split_first(" USING DEFAULT VALUES") {
						Ok(x) => Ok({ head: whole.take_first(k).append(Text("${x.before} USING")), tail: (if (x.after == "") [] else [Text(x.after)]).concat(whole.drop_first(k + 1)) })
						Err(_) => Err(e)
					}
				_ => Err(e)
			}
		Err(_) => Err(e)
	}
}

## Whether a written cell is `DEFAULT`. A match, not `cell == Default`: `==` on
## a cell derives the equality of the whole `Ast.Expr`, a large function (08).
is_default : Ast.Cell -> Bool
is_default = |cell| match cell {
	Default => Bool.True
	Value(_) => Bool.False
}

# ---------------------------------------------------------------------------
# Tests: the polarity table of 05 §5.4 on hand-built ASTs.

col : Str -> Ast.Expr
col = |name| Column({ source: "t1", name })

maybe_eq : Str, Str -> Ast.Expr
maybe_eq = |a, b| Compare({ op: MaybeEq, left: col(a), right: col(b) })

cmp : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame, MaybeEq], Str, Str -> Ast.Expr
cmp = |op, a, b| Compare({ op, left: col(a), right: col(b) })

where_of : Ast.Expr -> Ast.Stmt
where_of = |filter| Select({ ..Ast.select, outputs: [{ alias: "id", value: col("id") }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(filter) })

out_of : Ast.Expr -> Ast.Stmt
out_of = |value| Select({ ..Ast.select, outputs: [{ alias: "v", value }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })) })

# c01: positive, one side required: plain `=`.
expect Render.lower_nulls(where_of(maybe_eq("a", "c"))) == where_of(cmp(Eq, "a", "c"))
# c02: under NOT: null-safe.
expect Render.lower_nulls(where_of(Not(maybe_eq("a", "c")))) == where_of(Not(cmp(Same, "a", "c")))
# c07: two NOTs: positive again.
expect Render.lower_nulls(where_of(Not(Not(maybe_eq("a", "c"))))) == where_of(Not(Not(cmp(Eq, "a", "c"))))
# c08: OR passes polarity on.
expect Render.lower_nulls(where_of(Or([maybe_eq("a", "c"), Not(maybe_eq("b", "c"))]))) == where_of(Or([cmp(Eq, "a", "c"), Not(cmp(Same, "b", "c"))]))
# c10: OR under NOT.
expect Render.lower_nulls(where_of(Not(Or([maybe_eq("a", "c"), cmp(Eq, "c", "c")])))) == where_of(Not(Or([cmp(Same, "a", "c"), cmp(Eq, "c", "c")])))
# A CASE test is positive even under NOT; its result is a value.
expect {
	case_of = |test, value| Case({ arms: [{ test, value }], otherwise: Ok(Literal(Bool(Bool.True))) })
	lowered = Render.lower_nulls(where_of(Not(case_of(maybe_eq("a", "c"), maybe_eq("b", "c")))))
	lowered == where_of(Not(case_of(cmp(Eq, "a", "c"), cmp(Same, "b", "c"))))
}
# v1: an output column is exact.
expect Render.lower_nulls(out_of(maybe_eq("a", "c"))) == out_of(cmp(Same, "a", "c"))
# The WHERE of a subquery inside an output starts again at Pos.
expect Render.lower_nulls(out_of(Exists(where_of(maybe_eq("a", "c"))))) == out_of(Exists(where_of(cmp(Eq, "a", "c"))))
# A function argument is exact, even in a filter.
expect Render.lower_nulls(where_of(Call({ name: "f", args: [maybe_eq("a", "c")], distinct: Bool.False }))) == where_of(Call({ name: "f", args: [cmp(Same, "a", "c")], distinct: Bool.False }))
# Same and Eq that the translator chose stay as they are.
expect Render.lower_nulls(where_of(Not(cmp(Eq, "c", "c")))) == where_of(Not(cmp(Eq, "c", "c")))
