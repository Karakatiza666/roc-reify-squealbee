## Detail-pass prototype: a realistic translator over the structured AST. Not package source.
import Ast
import Bf
import Rd2

Sb :: {}.{
	Ast : Ast.Stmt

	## One plugin function: identity and lowering.
	Ext : { prim : Code.PrimId, lower : List(Ast.Expr) -> Try(Ast.Expr, Str) }

	## How one opaque Roc type is stored and bound.
	PluginType : { type : Code.TypeId, sql : Ast.SqlType, to_param : Bf.V -> Try(Str, Str) }

	## How one plugin-owned AST node is spelled.
	PluginNode : { plugin : Str, name : Str, render : List(Str), List({ key : Str, value : Str }) -> Try(Str, Str) }

	## Everything a third party can register.
	Plugin : {
		name : Str,
		capability : Str,
		functions : List(Sb.Ext),
		types : List(Sb.PluginType),
		nodes : List(Sb.PluginNode),
		transforms : List(Ast.Stmt -> Ast.Stmt),
	}

	## Witnesses. They never exist at run time.
	Scope(db) :: {}
	Win(row) :: {}
	Over :: {}.{
		partition : Over, k -> Over
		order_asc : Over, k -> Over
		order_desc : Over, k -> Over
		rows_between : Over, [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing], [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing] -> Over
		range_between : Over, [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing], [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing] -> Over
		groups_between : Over, [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing], [UnboundedPreceding, Preceding(I64), Current, Following(I64), UnboundedFollowing] -> Over
		exclude_ties : Over -> Over
	}

	## Window functions: a call needs the `Win` witness, which only `select_w` supplies.
	over : Win(row) -> Sb.Over
	row_number : Win(row), Sb.Over -> I64
	rank : Win(row), Sb.Over -> I64
	dense_rank : Win(row), Sb.Over -> I64
	lag : Win(row), Sb.Over, a -> Try(a, [Null])
	lead : Win(row), Sb.Over, a -> Try(a, [Null])
	sum_over : Win(row), Sb.Over, a -> a
	count_over : Win(row), Sb.Over -> I64

	## Aggregates with no Roc builtin of the right result type.
	max_of : List(a) -> Try(a, [Null])
	min_of : List(a) -> Try(a, [Null])
	avg_of : List(a) -> Try(F64, [Null])
	count_distinct : List(a) -> I64
	null : Try(a, [MissingField]) -> Try(a, [Null])

	Table(db, row) :: { name : Str }.{
		make : Str -> Table(db, row)
		make = |name| Table.({ name, })

		name_of : Table(db, row) -> Str
		name_of = |Table.(t)| t.name

		## A table read inside a clause: a subquery.
		rows : Table(db, row) -> List(row)
	}

	## Everything the translator and the renderer need: plugin functions, plugins, and the dialect.
	Cfg : { exts : List(Sb.Ext), plugins : List(Sb.Plugin), dial : Sb.Dialect }

	cfg_of : Sb.Dialect, List(Sb.Plugin) -> Sb.Cfg
	cfg_of = |dial, ps| { exts: ps.join_map(|p| p.functions), plugins: ps, dial }

	## A dialect-generic phantom: `d` names the dialect (a nominal type with `config`), `c` the capabilities.
	On(d, c) :: {}

	## Type-directed start: everything comes from the type, so a generic function works.
	from_t : Sb.Table(Sb.On(d, c), row) -> Sb.Q(Sb.On(d, c), row) where [d.config : {} -> Sb.Cfg]
	from_t = |t| {
		D : d
		Sb.Q.start(D.config({}), t.name_of(), [])
	}

	Db(db) :: Sb.Cfg.{
		of : List(Sb.Ext) -> Db(db)
		of = |exts| Db.({ exts, plugins: [], dial: Sb.pg })

		make : Sb.Dialect, List(Sb.Plugin) -> Db(db)
		make = |dial, ps| Db.(Sb.cfg_of(dial, ps))

		with_plugins : List(Sb.Plugin) -> Db(db)
		with_plugins = |ps| Db.(Sb.cfg_of(Sb.pg, ps))

		## DELETE, with a condition translated like any clause.
		delete_where : Db(db), Sb.Table(db, row), Code.Binds(Code(row -> Bool), Bf) -> Code.Bound(Try(Ast.Stmt, Str))
		delete_where = |Db.(d), t, code| {
			alias = "t1"
			base = Row({ alias, table: t.name_of() })
			stmt = Sb.ex_of(Sb.lowered(code, d.exts, [base])).map_ok(|e| Delete({ ctes: [], table: t.name_of(), alias, filter: Ok(e), returning: [] }))
			Code.Bound.of(stmt)
		}

		exts_of : Db(db) -> List(Sb.Ext)
		exts_of = |Db.(d)| d.exts

		from : Db(db), Sb.Table(db, row) -> Sb.Q(db, row)
		from = |Db.(d), t| Sb.Q.start(d, t.name_of(), [])

		## Start from a CTE that this chain defined.
		with_cte : Db(db), Sb.Table(db, a), Sb.Q(db, a) -> Sb.W(db)
		with_cte = |Db.(d), t, q| Sb.W.make(d, [{ name: t.name_of(), recursive: Bool.False, stmt: q.body() }])

		with_recursive : Db(db), Sb.Table(db, a), Sb.Q(db, a), Sb.Q(db, a) -> Sb.W(db)
		with_recursive = |Db.(d), t, seed, step| Sb.W.make(d, [{ name: t.name_of(), recursive: Bool.True, stmt: Sb.compound(UnionAll, seed.body(), step.body()) }])

		from_query : Db(db), Sb.Q(db, a) -> Sb.Q(db, a)
		from_query = |Db.(d), inner| Sb.Q.of_derived(d, inner)

		## A dynamic condition over a table: its own chain root.
		clause : Db(db), Sb.Table(db, row), Code.Binds(Code(row -> Bool), Bf) -> Sb.Clause(db, row)
		clause = |Db.(d), t, code| {
			base = Sb.Q.start(d, t.name_of(), [])
			Sb.Clause.wrap(Code.Bound.of(Box.box(Sb.lowered(code, d.exts, [base.ev()]) |> Sb.ex_of())))
		}

		dynamic : Db(db), Sb.Table(db, row) -> Sb.Dyn(db, row)
		dynamic = |Db.(d), t| Sb.Dyn.make(Sb.Q.start(d, t.name_of(), []))
	}

	W(db) :: { cfg : Sb.Cfg, ctes : List({ name : Str, recursive : Bool, stmt : Try(Ast.Stmt, Str) }) }.{
		make : Sb.Cfg, List({ name : Str, recursive : Bool, stmt : Try(Ast.Stmt, Str) }) -> W(db)
		make = |cfg, ctes| W.({ cfg, ctes })

		with_cte : W(db), Sb.Table(db, a), Sb.Q(db, a) -> W(db)
		with_cte = |W.(w), t, q| W.({ ..w, ctes: w.ctes.append({ name: t.name_of(), recursive: Bool.False, stmt: q.body() }) })

		from : W(db), Sb.Table(db, row) -> Sb.Q(db, row)
		from = |W.(w), t| Sb.Q.start(w.cfg, t.name_of(), w.ctes)
	}

	## A dynamic condition: translated once, carrying its own inputs.
	Clause(db, row) :: Code.Bound(Box(Try(Ast.Expr, Str))).{
		wrap : Code.Bound(Box(Try(Ast.Expr, Str))) -> Clause(db, row)
		wrap = |b| Clause.(b)
		raw : Clause(db, row) -> { value : Box(Try(Ast.Expr, Str)), inputs : List(Code.Value) }
		raw = |Clause.(b)| { value: b.value(), inputs: b.inputs() }
	}

	Order(db, row) :: Code.Bound(Box(Try({ key : Ast.Expr, desc : Bool }, Str))).{
		wrap : Code.Bound(Box(Try({ key : Ast.Expr, desc : Bool }, Str))) -> Order(db, row)
		wrap = |b| Order.(b)
		raw : Order(db, row) -> { value : Box(Try({ key : Ast.Expr, desc : Bool }, Str)), inputs : List(Code.Value) }
		raw = |Order.(b)| { value: b.value(), inputs: b.inputs() }
	}

	## A dynamic statement. Its start is a bound value, so `t.dynamic()` is computed at compile time.
	## Every step only appends; all composition happens in `rendered`, one large function.
	DynBody : { base : Box({ body : Try(Ast.Stmt, Str) }), filters : List({ value : Box(Try(Ast.Expr, Str)), inputs : List(Code.Value) }), orders : List({ value : Box(Try({ key : Ast.Expr, desc : Bool }, Str)), inputs : List(Code.Value), desc : Bool }) }

	Dyn(db, row) :: Code.Bound(Box(Sb.DynBody)).{
		make : Sb.Q(db, row) -> Dyn(db, row)
		make = |q| Dyn.(Code.Bound.of(Box.box({ base: Box.box({ body: q.body() }), filters: [], orders: [] })))

		body_of : Dyn(db, row) -> Sb.DynBody
		body_of = |Dyn.(b)| Box.unbox(b.value())

		filter : Dyn(db, row), Sb.Clause(db, row) -> Dyn(db, row)
		filter = |d0, c| {
			r = c.raw()
			Dyn.step(d0, Filter(r.value, r.inputs))
		}

		## The direction is a run-time choice of the dynamic statement, not an argument of the bound `order`.
		order : Dyn(db, row), Sb.Order(db, row), [Asc, Desc] -> Dyn(db, row)
		order = |d0, o, dir| {
			r = o.raw()
			Dyn.step(d0, Sort(r.value, r.inputs, dir))
		}

		## Every change of a dynamic statement goes through this one function. It is deliberately
		## more than 32 statements and recursive, so the LLVM backend keeps a call at each site (04 §11.2).
		step : Dyn(db, row), [Filter(Box(Try(Ast.Expr, Str)), List(Code.Value)), Sort(Box(Try({ key : Ast.Expr, desc : Bool }, Str)), List(Code.Value), [Asc, Desc]), Many(List([Filter(Box(Try(Ast.Expr, Str)), List(Code.Value)), Sort(Box(Try({ key : Ast.Expr, desc : Bool }, Str)), List(Code.Value), [Asc, Desc])]))] -> Dyn(db, row)
		step = |d0, change| {
			d = d0.body_of()
			fs = d.filters
			os = d.orders
			n_f = fs.len()
			n_o = os.len()
			_ = n_f + n_o
			next = match change {
				Filter(v, ins) => {
					item = { value: v, inputs: ins }
					grown = fs.append(item)
					{ ..d, filters: grown }
				}
				Sort(v, ins, dir) => {
					desc = match dir {
						Desc => Bool.True
						Asc => Bool.False
					}
					item = { value: v, inputs: ins, desc }
					grown = os.append(item)
					{ ..d, orders: grown }
				}
				Many(changes) => {
					var $acc = d0
					for ch in changes {
						$acc = match ch {
							Filter(v, ins) => Dyn.step($acc, Filter(v, ins))
							Sort(v, ins, dir) => Dyn.step($acc, Sort(v, ins, dir))
						}
					}
					$acc.body_of()
				}
			}
			Dyn.(Code.Bound.of(Box.box(next)))
		}

		## Run-time rendering of a dynamic statement, through the same pipeline as `ready`.
		rendered : Dyn(db, row) -> { sql : Try(Str, Str), plan : List(Sb.Src), inputs : List(Code.Value) }
		rendered = |d0| {
			d = d0.body_of()
			base = Box.unbox(d.base)
			start : { fs : List(Try(Ast.Expr, Str)), os : List(Try(Ast.Ordering, Str)), inputs : List(Code.Value) }
			start = { fs: [], os: [], inputs: [] }
			with_filters = d.filters.fold(
				start,
				|acc, f| {
					shifted = Box.unbox(f.value).map_ok(|e| Sb.shift(e, acc.inputs.len()))
					{ ..acc, fs: acc.fs.append(shifted), inputs: acc.inputs.concat(f.inputs) }
				},
			)
			all = d.orders.fold(
				with_filters,
				|acc, o| {
					shifted = Box.unbox(o.value).map_ok(|x| { key: Sb.shift(x.key, acc.inputs.len()), direction: if o.desc Desc else Asc, nulls: Default })
					{ ..acc, os: acc.os.append(shifted), inputs: acc.inputs.concat(o.inputs) }
				},
			)
			## Probe v6: the config is not stored in the value. The package reads it from the dialect type.
			done = Sb.finished(Sb.cfg_of(Sb.pg, []), Sb.dyn_stmt(base.body, all.fs, all.os))
			{ sql: done.sql, plan: done.plan, inputs: all.inputs }
		}
	}

	dyn_stmt : Try(Ast.Stmt, Str), List(Try(Ast.Expr, Str)), List(Try(Ast.Ordering, Str)) -> Try(Ast.Stmt, Str)
	dyn_stmt = |body, filters, orders| {
		fs = filters.map_try(|f| f)?
		os = orders.map_try(|o| o)?
		match body? {
			Select(s) => Ok(Select({ ..s, filter: Sb.conj(s.filter, fs), order_by: s.order_by.concat(os) }))
			other => Ok(other)
		}
	}

	conj : Try(Ast.Expr, [None]), List(Ast.Expr) -> Try(Ast.Expr, [None])
	conj = |base, more| {
		all = match base {
			Ok(And(xs)) => xs.concat(more)
			Ok(e) => [e].concat(more)
			Err(_) => more
		}
		match all {
			[] => Err(None)
			[one] => Ok(one)
			many => Ok(And(many))
		}
	}

	## The evaluated meaning of a value in a clause.
	Ev := [
		S(Ast.Expr),
		N(Ast.Expr),
		K(Ast.Expr),
		Row({ alias : Str, table : Str }),
		Tup(List(Sb.Ev)),
		Rec(List({ name : Str, v : Sb.Ev })),
		Opt({ present : Ast.Expr, v : Sb.Ev }),
		L({ kind : [Group, Sub(Str)], alias : Str, item : Sb.Ev, filters : List(Ast.Expr) }),
		Fn({ row : U32, caps : List(Sb.Ev) }),
		Witness,
		TableName(Str),
		OverV(Ast.WindowSpec),
		TagV(Str, List(Sb.Ev)),
	]

	Q(db, row) :: {
		cfg : Sb.Cfg,
		exts : List(Sb.Ext),
		sel : Ast.Select,
		ev : Sb.Ev,
		next : U64,
		err : List(Str),
		ctes : List({ name : Str, recursive : Bool, stmt : Try(Ast.Stmt, Str) }),
		grouped : Bool,
		compound : Try({ op : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], left : Try(Ast.Stmt, Str), right : Try(Ast.Stmt, Str) }, [None]),
	}.{
		start : Sb.Cfg, Str, List({ name : Str, recursive : Bool, stmt : Try(Ast.Stmt, Str) }) -> Q(db, row)
		start = |cfg, name, ctes| Q.({
			cfg,
			exts: cfg.exts,
			sel: { ctes: [], distinct: All, outputs: [], source: Ok(Table({ name, alias: "t1" })), filter: Err(None), group_by: [], having: Err(None), order_by: [], limit: Err(None), offset: Err(None), windows: [], locks: [] },
			ev: Row({ alias: "t1", table: name }),
			next: 2,
			err: [],
			ctes,
			grouped: Bool.False,
			compound: Err(None),
		})

		of_derived : Sb.Cfg, Q(db, a) -> Q(db, a)
		of_derived = |cfg, inner| {
			inner_body = inner.body()
			Q.({
				cfg,
				exts: cfg.exts,
				sel: { ctes: [], distinct: All, outputs: [], source: Ok(Derived({ body: Sb.must(inner_body), alias: "t1", lateral: Bool.False })), filter: Err(None), group_by: [], having: Err(None), order_by: [], limit: Err(None), offset: Err(None), windows: [], locks: [] },
				ev: Row({ alias: "t1", table: "" }),
				next: 2,
				err: match inner_body {
					Err(e) => [e]
					Ok(_) => []
				},
				ctes: [],
				grouped: Bool.False,
				compound: Err(None),
			})
		}

		ev : Q(db, row) -> Sb.Ev
		ev = |Q.(q)| q.ev

		exts_of : Q(db, row) -> List(Sb.Ext)
		exts_of = |Q.(q)| q.exts

		cfg_of_q : Q(db, row) -> Sb.Cfg
		cfg_of_q = |Q.(q)| q.cfg

		alias_next : Q(db, row) -> Str
		alias_next = |Q.(q)| "t${q.next.to_str()}"

		note : Q(db, row), Try(a, Str), (a -> Q(db, b)) -> Q(db, b)
		note = |Q.(q), t, k| match t {
			Ok(v) => k(v)
			Err(e) => Q.({ ..q, err: q.err.append(e) })
		}

		filter : Q(db, row), Code.Binds(Code(row -> Bool), Bf) -> Q(db, row)
		filter = |Q.(q), code| match Sb.lowered(code, q.exts, [q.ev]) |> Sb.ex_of() {
			Ok(e) if q.grouped => Q.({ ..q, sel: { ..q.sel, having: Sb.conj(q.sel.having, [e]) } })
			Ok(e) => Q.({ ..q, sel: { ..q.sel, filter: Sb.conj(q.sel.filter, [e]) } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		filter_with : Q(db, row), Code.Binds(Code((Sb.Scope(db), row -> Bool)), Bf) -> Q(db, row)
		filter_with = |Q.(q), code| match Sb.lowered(code, q.exts, [Witness, q.ev]) |> Sb.ex_of() {
			Ok(e) => Q.({ ..q, sel: { ..q.sel, filter: Sb.conj(q.sel.filter, [e]) } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		joined : Q(db, row), Str, [Inner, Left, Right, Full, Cross], Try(Ast.Expr, Str), Sb.Ev -> Q(db, c)
		joined = |Q.(q), name, kind, on, new_ev| {
			alias = "t${q.next.to_str()}"
			source = match q.sel.source {
				Ok(s) => s
				Err(_) => Table({ name, alias })
			}
			right : Ast.Source
			right = Table({ name, alias })
			cond = match on {
				Ok(e) => On(e)
				Err(_) => NoCondition
			}
			errs = match on {
				Err(e) if e != "cross" => q.err.append(e)
				_ => q.err
			}
			Q.({ ..q, sel: { ..q.sel, source: Ok(Join({ kind, left: source, right, on: cond })) }, ev: new_ev, next: q.next + 1, err: errs })
		}

		join : Q(db, row), Sb.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bf) -> Q(db, (row, b))
		join = |Q.(q), t, code| {
			r = Row({ alias: "t${q.next.to_str()}", table: t.name_of() })
			Q.joined(Q.(q), t.name_of(), Inner, Sb.lowered(code, q.exts, [q.ev, r]) |> Sb.ex_of(), Tup([q.ev, r]))
		}

		left_join : Q(db, row), Sb.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bf) -> Q(db, (row, Try(b, [Null])))
		left_join = |Q.(q), t, code| {
			alias = "t${q.next.to_str()}"
			r = Row({ alias, table: t.name_of() })
			Q.joined(Q.(q), t.name_of(), Left, Sb.lowered(code, q.exts, [q.ev, r]) |> Sb.ex_of(), Tup([q.ev, Opt({ present: Sb.marker(alias), v: r })]))
		}

		right_join : Q(db, row), Sb.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bf) -> Q(db, (Try(row, [Null]), b))
		right_join = |Q.(q), t, code| {
			alias = "t${q.next.to_str()}"
			r = Row({ alias, table: t.name_of() })
			Q.joined(Q.(q), t.name_of(), Right, Sb.lowered(code, q.exts, [q.ev, r]) |> Sb.ex_of(), Tup([Sb.optional_side(q.ev), r]))
		}

		full_join : Q(db, row), Sb.Table(db, b), Code.Binds(Code((row, b -> Bool)), Bf) -> Q(db, (Try(row, [Null]), Try(b, [Null])))
		full_join = |Q.(q), t, code| {
			alias = "t${q.next.to_str()}"
			r = Row({ alias, table: t.name_of() })
			Q.joined(Q.(q), t.name_of(), Full, Sb.lowered(code, q.exts, [q.ev, r]) |> Sb.ex_of(), Tup([Sb.optional_side(q.ev), Opt({ present: Sb.marker(alias), v: r })]))
		}

		cross_join : Q(db, row), Sb.Table(db, b) -> Q(db, (row, b))
		cross_join = |Q.(q), t| Q.joined(Q.(q), t.name_of(), Cross, Err("cross"), Tup([q.ev, Row({ alias: "t${q.next.to_str()}", table: t.name_of() })]))

		select : Q(db, row), Code.Binds(Code(row -> out), Bf) -> Q(db, out)
		select = |Q.(q), code| match Sb.lowered(code, q.exts, [q.ev]) {
			Ok(v) => Q.({ ..q, ev: v })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		select_with : Q(db, row), Code.Binds(Code((Sb.Scope(db), row -> out)), Bf) -> Q(db, out)
		select_with = |Q.(q), code| match Sb.lowered(code, q.exts, [Witness, q.ev]) {
			Ok(v) => Q.({ ..q, ev: v })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		## The only place a window call can be written.
		select_w : Q(db, row), Code.Binds(Code((Sb.Win(row), row -> out)), Bf) -> Q(db, out)
		select_w = |Q.(q), code| match Sb.lowered(code, q.exts, [Witness, q.ev]) {
			Ok(v) => Q.({ ..q, ev: v })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		group_by : Q(db, row), Code.Binds(Code(row -> k), Bf) -> Sb.G(db, row, k)
		group_by = |Q.(q), code| Sb.G.make(Q.(q), Sb.lowered(code, q.exts, [q.ev]))

		totals : Q(db, row), Code.Binds(Code(List(row) -> out), Bf) -> Q(db, out)
		totals = |Q.(q), code| match Sb.lowered(code, q.exts, [L({ kind: Group, alias: "", item: q.ev, filters: [] })]) {
			Ok(v) => Q.({ ..q, ev: v, grouped: Bool.True })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		adopt_group : Q(db, row), List(Ast.Expr), Try(Sb.Ev, Str) -> Q(db, out)
		adopt_group = |Q.(q), keys, out| match out {
			Ok(v) => Q.({ ..q, ev: v, grouped: Bool.True, sel: { ..q.sel, group_by: keys } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		note_err : Q(db, row), Str -> Q(db, out)
		note_err = |Q.(q), why| Q.({ ..q, err: q.err.append(why) })

		distinct : Q(db, row) -> Q(db, row)
		distinct = |Q.(q)| Q.({ ..q, sel: { ..q.sel, distinct: Distinct } })

		order_by : Q(db, row), Code.Binds(Code(row -> k), Bf), [Asc, Desc] -> Q(db, row)
		order_by = |Q.(q), code, dir| match Sb.lowered(code, q.exts, [q.ev]) |> Sb.ex_of() {
			Ok(e) => Q.({ ..q, sel: { ..q.sel, order_by: q.sel.order_by.append({ key: e, direction: dir, nulls: Default }) } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		limit : Q(db, row), Code.Binds(Code(U64), Bf) -> Q(db, row)
		limit = |Q.(q), code| match Sb.lowered(code, q.exts, []) |> Sb.ex_of() {
			Ok(e) => Q.({ ..q, sel: { ..q.sel, limit: Ok(e) } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		offset : Q(db, row), Code.Binds(Code(U64), Bf) -> Q(db, row)
		offset = |Q.(q), code| match Sb.lowered(code, q.exts, []) |> Sb.ex_of() {
			Ok(e) => Q.({ ..q, sel: { ..q.sel, offset: Ok(e) } })
			Err(why) => Q.({ ..q, err: q.err.append(why) })
		}

		where_in : Q(db, row), Code.Binds(Code(row -> k), Bf), Q(db, k) -> Q(db, row)
		where_in = |Q.(q), code, sub| match (Sb.lowered(code, q.exts, [q.ev]) |> Sb.ex_of(), sub.body()) {
			(Ok(v), Ok(sub_body)) => Q.({ ..q, sel: { ..q.sel, filter: Sb.conj(q.sel.filter, [InQuery({ value: v, body: sub_body })]) } })
			(Err(why), _) | (_, Err(why)) => Q.({ ..q, err: q.err.append(why) })
		}

		union_all : Q(db, row), Q(db, row) -> Q(db, row)
		union_all = |a, b| Q.compounded(a, UnionAll, b)

		union : Q(db, row), Q(db, row) -> Q(db, row)
		union = |a, b| Q.compounded(a, Union, b)

		intersect : Q(db, row), Q(db, row) -> Q(db, row)
		intersect = |a, b| Q.compounded(a, Intersect, b)

		except : Q(db, row), Q(db, row) -> Q(db, row)
		except = |a, b| Q.compounded(a, Except, b)

		compounded : Q(db, row), [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], Q(db, row) -> Q(db, row)
		compounded = |q0, set_op, b| {
			Q.(a) = q0
			Q.({ ..a, compound: Ok({ op: set_op, left: q0.body(), right: b.body() }), sel: { ..a.sel, order_by: [], limit: Err(None), offset: Err(None) } })
		}

		## The statement, with every output column named by its result path.
		body : Q(db, row) -> Try(Ast.Stmt, Str)
		body = |Q.(q)| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			match q.err {
				[first, ..] => Err(first)
				[] => match q.compound {
					Ok(c) => Ok(Compound({ op: c.op, left: c.left?, right: c.right?, order_by: q.sel.order_by, limit: q.sel.limit, offset: q.sel.offset }))
					Err(_) => {
						outs = Sb.outputs(q.ev, Code.ty_of(proxy), "")?
						ctes = q.ctes.map_try(|c| c.stmt.map_ok(|s| { name: c.name, columns: [], recursive: c.recursive, body: s }))?
						Ok(Select({ ..q.sel, outputs: outs.sort_with(|a, b| Sb.by_alias(a.alias, b.alias)), ctes }))
					}
				}
			}
		}

		ready : Q(db, row) -> Sb.Prepared(db, List(row)) where [row.Rd2.Readable]
		ready = |q| {
			proxy : Code.Proxy(row)
			proxy = Code.proxy()
			keep = Rd2.keep_null(Code.ty_of(proxy), "")
			done = Sb.finished(q.cfg_of_q(), q.body())
			Sb.Prepared.wrap(Code.Bound.of(Box.box({ sql: done.sql, plan: done.plan, read: |rows| rows.map_try(|cols| Rd2.read_row(keep, cols)) })))
		}

		## A joined or plain query's own dynamic condition (V10).
		clause : Q(db, row), Code.Binds(Code(row -> Bool), Bf) -> Sb.Clause(db, row)
		clause = |Q.(q), code| Sb.Clause.wrap(Code.Bound.of(Box.box(Sb.lowered(code, q.exts, [q.ev]) |> Sb.ex_of())))

		## A sort key as a value. No plain run-time argument: that would make the chain run at run time.
		order : Q(db, row), Code.Binds(Code(row -> k), Bf) -> Sb.Order(db, row)
		order = |Q.(q), code| Sb.Order.wrap(Code.Bound.of(Box.box(Sb.ex_of(Sb.lowered(code, q.exts, [q.ev])).map_ok(|e| { key: e, desc: Bool.False }))))

		dynamic : Q(db, row) -> Sb.Dyn(db, row)
		dynamic = |q| Sb.Dyn.make(q)
	}

	by_alias : Str, Str -> [Before, Same, After]
	by_alias = |a, b| {
		x = a.to_utf8()
		y = b.to_utf8()
		Sb.bytes_cmp(x, y, 0)
	}

	bytes_cmp : List(U8), List(U8), U64 -> [Before, Same, After]
	bytes_cmp = |x, y, i| match (x.get(i), y.get(i)) {
		(Err(_), Err(_)) => Same
		(Err(_), Ok(_)) => Before
		(Ok(_), Err(_)) => After
		(Ok(p), Ok(q)) => if p < q Before else if q < p After else Sb.bytes_cmp(x, y, i + 1)
	}

	must : Try(Ast.Stmt, Str) -> Ast.Stmt
	must = |t| match t {
		Ok(s) => s
		Err(_) => Select({ ctes: [], distinct: All, outputs: [], source: Err(None), filter: Err(None), group_by: [], having: Err(None), order_by: [], limit: Err(None), offset: Err(None), windows: [], locks: [] })
	}

	compound : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], Try(Ast.Stmt, Str), Try(Ast.Stmt, Str) -> Try(Ast.Stmt, Str)
	compound = |set_op, a, b| Ok(Compound({ op: set_op, left: a?, right: b?, order_by: [], limit: Err(None), offset: Err(None) }))

	## The presence test of an outer-joined table. A real builder reads a NOT NULL column from the schema.
	marker : Str -> Ast.Expr
	marker = |alias| Not(IsNull(Column({ source: alias, name: "id" })))

	## Everything joined so far becomes nullable, including rows that already were.
	optional_side : Sb.Ev -> Sb.Ev
	optional_side = |ev| match ev {
		Row(r) => Opt({ present: Sb.marker(r.alias), v: ev })
		Tup(items) => Tup(items.map(Sb.optional_side))
		Opt(_) => ev
		other => other
	}

	G(db, row, k) :: { q : Sb.Q(db, row), key : Try(Sb.Ev, Str) }.{
		make : Sb.Q(db, row), Try(Sb.Ev, Str) -> G(db, row, k)
		make = |q, key| G.({ q, key })

		aggregate : G(db, row, k), Code.Binds(Code((k, List(row) -> out)), Bf) -> Sb.Q(db, out)
		aggregate = |G.(g), code| match g.key {
			Err(why) => g.q.note_err(why)
			Ok(key) => match Sb.keys_of(key) {
				Err(why) => g.q.note_err(why)
				Ok(keys) => g.q.adopt_group(keys, Sb.lowered(code, g.q.exts_of(), [key, L({ kind: Group, alias: "", item: g.q.ev(), filters: [] })]))
			}
		}
	}

	keys_of : Sb.Ev -> Try(List(Ast.Expr), Str)
	keys_of = |ev| match ev {
		S(e) | N(e) | K(e) => Ok([e])
		Rec(fs) => fs.map_try(|f| Sb.keys_of(f.v)).map_ok(|xs| xs.join_map(|x| x))
		Tup(items) => items.map_try(Sb.keys_of).map_ok(|xs| xs.join_map(|x| x))
		_ => Err("a group key must be columns")
	}

	## Where one placeholder's value comes from: a captured input, or a value a transform asked for.
	Src : [Input(U64), Extra(Str)]

	Prepared(db, out) :: Code.Bound(Box({ sql : Try(Str, Str), plan : List(Sb.Src), read : List(List(Rd2.Col)) -> Try(out, [Bad(Str)]) })).{
		wrap : Code.Bound(Box({ sql : Try(Str, Str), plan : List(Sb.Src), read : List(List(Rd2.Col)) -> Try(out, [Bad(Str)]) })) -> Prepared(db, out)
		wrap = |b| Prepared.(b)

		sql : Prepared(db, out) -> Try(Str, Str)
		sql = |Prepared.(b)| Box.unbox(b.value()).sql

		plan : Prepared(db, out) -> List(Sb.Src)
		plan = |Prepared.(b)| Box.unbox(b.value()).plan

		## The parameters, in placeholder order: captured inputs, then the values transforms asked for.
		params : Prepared(db, out), List({ name : Str, value : Code.Value }) -> Try(List(Code.Value), Str)
		params = |Prepared.(b), extras| Sb.bind_plan(Box.unbox(b.value()).plan, b.inputs(), extras)

		inputs : Prepared(db, out) -> List(Code.Value)
		inputs = |Prepared.(b)| b.inputs()

		decode : Prepared(db, out), List(List(Rd2.Col)) -> Try(out, [Bad(Str)])
		decode = |Prepared.(b), rows| (Box.unbox(b.value()).read)(rows)
	}

	## The output columns of a result type, each named by its path.
	outputs : Sb.Ev, Code.Ty, Str -> Try(List({ alias : Str, value : Ast.Expr }), Str)
	outputs = |ev, ty, prefix| match (ev, ty) {
		(_, Named(name, [inner, ..], _)) if name == "Builtin.Try" => match ev {
			Opt(o) => {
				rest = Sb.outputs(o.v, inner, prefix)?
				Ok(rest.append({ alias: "${prefix}__present", value: Case({ arms: [{ test: o.present, value: Literal(Int(1)) }], otherwise: Err(None) }) }))
			}
			S(e) | N(e) | K(e) => Ok([{ alias: prefix.drop_suffix("."), value: e }])
			_ => Err("this nullable output has no column form")
		}
		(_, Named(_, _, backing)) => Sb.outputs(ev, backing, prefix)
		(Row(r), Record(fields)) => Ok(fields.map(|f| { alias: "${prefix}${f.name}", value: Column({ source: r.alias, name: f.name }) }))
		(Rec(fs), Record(fields)) => fields.map_try(
			|f| match fs.find_first(|x| x.name == f.name) {
				Ok(x) => Sb.outputs(x.v, f.ty, "${prefix}${f.name}.")
				Err(_) => Err("no value for ${f.name}")
			},
		).map_ok(|xs| xs.join_map(|x| x))
		(Tup(items), Tuple(tys)) => {
			pairs = items.map_with_index(|it, i| (it, i))
			pairs.map_try(
				|(it, i)| match tys.get(i) {
					Ok(t) => Sb.outputs(it, t, "${prefix}${i.to_str()}.")
					Err(_) => Err("tuple arity")
				},
			).map_ok(|xs| xs.join_map(|x| x))
		}
		(S(e), _) | (N(e), _) | (K(e), _) => Ok([{ alias: if prefix == "" "value" else prefix.drop_suffix("."), value: e }])
		_ => Err("this result has no column form")
	}

	ex_of : Try(Sb.Ev, Str) -> Try(Ast.Expr, Str)
	ex_of = |t| match t {
		Ok(v) => Sb.expr_of(v)
		Err(e) => Err(e)
	}

	is_witness : Sb.Ev -> Bool
	is_witness = |v| match v {
		Witness => Bool.True
		_ => Bool.False
	}

	expr_of : Sb.Ev -> Try(Ast.Expr, Str)
	expr_of = |ev| match ev {
		S(e) | N(e) | K(e) => Ok(e)
		Row(r) => Ok(RowRef(r))
		TagV(name, []) => Ok(Literal(Text(name)))
		_ => Err("this value is not one SQL expression")
	}

	## Run a clause through the translator, stopping the build at the clause when it has no SQL form.
	lowered : Code(f), List(Sb.Ext), List(Sb.Ev) -> Try(Sb.Ev, Str)
	lowered = |code, exts, params| {
		g = code.graph()
		cx = { g, exts, first: code.first_slot(), params, defs: [], depth: 1 }
		root = g.root_row()
		match Sb.tr(cx, g.to_tree(root.id)) {
			Ok(v) => Ok(v)
			Err(why) => if root.nodes.is_empty() Err(why) else code.refuse_or({ row: root.id, node: 0 }, why, |_| Err(why))
		}
	}

	Cx : { g : Code.Graph, exts : List(Sb.Ext), first : U64, params : List(Sb.Ev), defs : List({ id : U32, v : Sb.Ev }), depth : U64 }

	sql_type : Code.Ty -> Ast.SqlType
	sql_type = |t| match t {
		I64 | U64 | I32 | U32 | I16 | U16 | I8 | U8 => BigInt
		F64 | F32 => Double
		Bool => Boolean
		Dec => Numeric({ precision: 39, scale: 18 })
		_ => Text
	}

	## An opaque type names its own column type: a plugin value is cast to it.
	slot_type : Code.Ty -> Ast.SqlType
	slot_type = |t| match t {
		Abstract(name, _, _) => Named((name.split_on(".").last() ?? name).with_ascii_lowercased())
		other => Sb.sql_type(other)
	}

	tr : Sb.Cx, Code.Tree -> Try(Sb.Ev, Str)
	tr = |cx, t| match t {
		Param(k) => cx.params.get(k.to_u64()).map_err(|_| "unknown parameter")
		Input(k) => {
			ty = cx.g.slots().get(k.to_u64()).map_ok(Sb.slot_type) ?? Text
			Ok(S(Slot({ at: cx.first + k.to_u64(), ty })))
		}
		Def(k) => match cx.defs.find_first(|d| d.id == k) {
			Ok(d) => Ok(d.v)
			Err(_) => Err("unknown local value")
		}
		Block(b) => {
			inner = b.defs.fold_until(
				Ok(cx),
				|acc, d| match acc {
					Err(e) => Break(Err(e))
					Ok(c) => match Sb.tr(c, d.value) {
						Ok(v) => Continue(Ok({ ..c, defs: c.defs.append({ id: d.id, v }) }))
						Err(e) => Break(Err(e))
					}
				},
			)?
			match b.end {
				Value([v]) => Sb.tr(inner, v)
				_ => Err("this block has no SQL form")
			}
		}
		Op(o) => Sb.op(cx, o.op, o.args, o.ty)
		_ => Err("this value has no SQL form")
	}

	apply : Sb.Cx, Sb.Ev, List(Sb.Ev) -> Try(Sb.Ev, Str)
	apply = |cx, f, args| match f {
		Fn(c) => Sb.tr({ ..cx, params: c.caps.concat(args), defs: [] }, cx.g.to_tree(c.row))
		_ => Err("only a lambda can be applied here")
	}

	evs : Sb.Cx, List(Code.Tree) -> Try(List(Sb.Ev), Str)
	evs = |cx, ts| ts.map_try(|t| Sb.tr(cx, t))

	op : Sb.Cx, Code.Op, List(Code.Tree), Code.Ty -> Try(Sb.Ev, Str)
	op = |cx, o, args, ty| match o {
		Lit(Int(n, _)) => Ok(S(Literal(Int(n))))
		Lit(Str(s)) => Ok(S(Literal(Text(s))))
		Lit(Bool(b)) => Ok(S(Literal(Bool(b))))
		Lit(Frac(f, _)) => Ok(S(Literal(Float(f))))
		Lit(Fixed(d)) => Ok(S(Literal(Dec(d))))
		Lit(Numeral(_)) => Err("this numeral has no SQL form")
		Lit(_) => Err("this literal has no SQL form")
		Field(name) => match args {
			[a] => Sb.field(Sb.tr(cx, a)?, name, Bool.False)
			_ => Err("bad field")
		}
		OptField(name) => match args {
			[a] => Sb.field(Sb.tr(cx, a)?, name, Bool.True)
			_ => Err("bad field")
		}
		Index(i) => match args {
			[a] => match Sb.tr(cx, a)? {
				Tup(items) => items.get(i).map_err(|_| "bad index")
				_ => Err("only a joined row has positions")
			}
			_ => Err("bad index")
		}
		Unwrap => match args {
			[a] => Sb.tr(cx, a)
			_ => Err("bad unwrap")
		}
		Wrap(_) => match args {
			[a] => Sb.tr(cx, a)
			_ => Err("bad wrap")
		}
		Payload("Ok", 0) => match args {
			[a] => match Sb.tr(cx, a)? {
				N(e) | K(e) => Ok(S(e))
				Opt(x) => Ok(x.v)
				other => Ok(other)
			}
			_ => Err("bad payload")
		}
		Payload(_, _) => Err("only the `Ok` of a nullable value has a SQL form")
		Tag(name) => {
			vals = Sb.evs(cx, args)?
			match (name, vals) {
				("Ok", [v]) => match v {
					S(e) => Ok(K(e))
					other => Ok(other)
				}
				("Err", _) => Ok(N(Literal(Null)))
				_ => Ok(TagV(name, vals))
			}
		}
		Record(names) => {
			vals = Sb.evs(cx, args)?
			Ok(Rec(names.map_with_index(|n, i| { name: n, v: vals.get(i) ?? Witness })))
		}
		Tuple => Ok(Tup(Sb.evs(cx, args)?))
		Closure(r) => Ok(Fn({ row: r, caps: Sb.evs(cx, args)? }))
		Call(r) => Sb.tr({ ..cx, params: Sb.evs(cx, args)?, defs: [] }, cx.g.to_tree(r))
		And(_) => Sb.logic(cx, args, Bool.True)
		Or(_) => Sb.logic(cx, args, Bool.False)
		Switch(sw) => Sb.switch(cx, sw.arms.map(|a| a.key), args)
		Prim(p) => Sb.prim(cx, p, args, ty)
		_ => Err("this operation has no SQL form")
	}

	logic : Sb.Cx, List(Code.Tree), Bool -> Try(Sb.Ev, Str)
	logic = |cx, args, is_and| {
		es = args.map_try(|a| Sb.tr(cx, a) |> Sb.ex_of())?
		Ok(S(if is_and And(es) else Or(es)))
	}

	field : Sb.Ev, Str, Bool -> Try(Sb.Ev, Str)
	field = |ev, name, optional| match ev {
		Row(r) => {
			c = Column({ source: r.alias, name })
			Ok(if optional N(c) else S(c))
		}
		Rec(fs) => fs.find_first(|f| f.name == name).map_ok(|f| f.v).map_err(|_| "no field ${name}")
		Opt(_) => Err("read the row of an outer join through its `Ok`")
		_ => Err("this value has no field ${name}")
	}

	switch : Sb.Cx, List(Code.Key), List(Code.Tree) -> Try(Sb.Ev, Str)
	switch = |cx, keys, args| match (keys, args) {
		([Tag("Err"), Tag("Ok")], [scrut, on_err, on_ok]) => {
			v = Sb.tr(cx, scrut)?
			test = match v {
				N(e) => Not(IsNull(e))
				K(_) => Literal(Bool(Bool.True))
				Opt(o) => o.present
				S(_) => Literal(Bool(Bool.True))
				_ => Literal(Bool(Bool.False))
			}
			a = Sb.tr(cx, on_ok) |> Sb.ex_of()?
			b = Sb.tr(cx, on_err) |> Sb.ex_of()?
			match v {
				N(e) if e == a => Ok(S(Coalesce([e, b])))
				_ => Ok(S(Case({ arms: [{ test, value: a }], otherwise: Ok(b) })))
			}
		}
		([Lit(Bool(_)), Lit(Bool(_))], [scrut, on_false, on_true]) => {
			test = Sb.tr(cx, scrut) |> Sb.ex_of()?
			a = Sb.tr(cx, on_true) |> Sb.ex_of()?
			b = Sb.tr(cx, on_false) |> Sb.ex_of()?
			Ok(S(Case({ arms: [{ test, value: a }], otherwise: Ok(b) })))
		}
		_ => Err("this `match` has no SQL form")
	}

	nullish : Sb.Ev -> Bool
	nullish = |e| match e {
		N(_) => Bool.True
		_ => Bool.False
	}

	compare : [Eq, Lt, Le], Sb.Ev, Sb.Ev -> Try(Sb.Ev, Str)
	compare = |kind, a, b| {
		x = Sb.expr_of(a)?
		y = Sb.expr_of(b)?
		o = match kind {
			Eq => if Sb.nullish(a) and Sb.nullish(b) Same else if Sb.nullish(a) or Sb.nullish(b) MaybeEq else Eq
			Lt => Lt
			Le => Le
		}
		Ok(S(Compare({ op: o, left: x, right: y })))
	}

	arith : [Add, Sub, Mul, Div, Rem], Sb.Ev, Sb.Ev -> Try(Sb.Ev, Str)
	arith = |kind, a, b| Ok(S(Arith({ op: kind, left: Sb.expr_of(a)?, right: Sb.expr_of(b)? })))

	aggregate_of : Str, List(Ast.Expr), Bool, List(Ast.Expr) -> Ast.Expr
	aggregate_of = |name, args, distinct, filters| Aggregate({ name, args, distinct, filter: Sb.conj(Err(None), filters) })

	sub_select : Str, Str, List({ alias : Str, value : Ast.Expr }), List(Ast.Expr) -> Ast.Stmt
	sub_select = |name, alias, outs, filters| Select({ ctes: [], distinct: All, outputs: outs, source: Ok(Table({ name, alias })), filter: Sb.conj(Err(None), filters), group_by: [], having: Err(None), order_by: [], limit: Err(None), offset: Err(None), windows: [], locks: [] })

	is_int : Code.Ty -> Bool
	is_int = |t| match t {
		I64 | U64 | I32 | U32 | I16 | U16 | I8 | U8 => Bool.True
		_ => Bool.False
	}

	## An aggregate over a list: a group's rows, or a subquery of another table.
	list_agg : Str, Bool, Sb.Ev, Code.Ty -> Try(Sb.Ev, Str)
	list_agg = |name, nullable, list, ty| match list {
		L(l) => {
			x = Sb.expr_of(l.item)?
			agg = |fs| Sb.aggregate_of(name, [x], Bool.False, fs)
			wrap : Ast.Expr -> Sb.Ev
			wrap = |e| if nullable N(e) else S(Coalesce([if Sb.is_int(ty) Cast({ value: e, to: BigInt }) else e, Literal(Int(0))]))
			match l.kind {
				Group => Ok(wrap(agg(l.filters)))
				Sub(table) => Ok(wrap(Scalar(Sb.sub_select(table, l.alias, [{ alias: "value", value: agg([]) }], l.filters))))
			}
		}
		_ => Err("`${name}` needs the rows of a group or of a table")
	}

	prim : Sb.Cx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, List(Code.Tree), Code.Ty -> Try(Sb.Ev, Str)
	prim = |cx, p, args, ty| {
		vals = Sb.evs(cx, args)?
		match cx.exts.find_first(|x| x.prim == p.id) {
			Ok(ext) => {
				plain = vals.drop_if(Sb.is_witness).map_try(Sb.expr_of)?
				(ext.lower)(plain).map_ok(|e| S(e))
			}
			Err(_) => Sb.builtin(cx, p, vals, ty)
		}
	}

	builtin : Sb.Cx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, List(Sb.Ev), Code.Ty -> Try(Sb.Ev, Str)
	builtin = |cx, p, vals, ty| match (p.method, vals) {
		("is_lt", [a, b]) => Sb.compare(Lt, a, b)
		("is_lte", [a, b]) => Sb.compare(Le, a, b)
		("is_eq", [a, b]) => Sb.compare(Eq, a, b)
		("not", [a]) => Ok(S(Not(Sb.expr_of(a)?)))
		("plus", [a, b]) => Sb.arith(Add, a, b)
		("minus", [a, b]) => Sb.arith(Sub, a, b)
		("times", [a, b]) => Sb.arith(Mul, a, b)
		("div_trunc_by", [a, b]) => Sb.arith(Div, a, b)
		("rem_by", [a, b]) => Sb.arith(Rem, a, b)
		("concat", parts) if p.owner == "Str" => parts.map_try(Sb.expr_of).map_ok(|es| S(Call({ name: "||", args: es, distinct: Bool.False })))
		("is_ok", [v]) => match v {
			N(e) => Ok(S(Not(IsNull(e))))
			K(_) => Ok(S(Literal(Bool(Bool.True))))
			Opt(o) => Ok(S(o.present))
			_ => Err("is_ok needs a nullable value")
		}
		("is_err", [v]) => match v {
			N(e) => Ok(S(IsNull(e)))
			K(_) => Ok(S(Literal(Bool(Bool.False))))
			Opt(o) => Ok(S(Not(o.present)))
			_ => Err("is_err needs a nullable value")
		}
		("map_ok", [v, f]) => match v {
			N(e) => Sb.ex_of(Sb.apply(cx, f, [S(e)])).map_ok(|x| N(x))
			K(e) => Sb.ex_of(Sb.apply(cx, f, [S(e)])).map_ok(|x| K(x))
			Opt(o) => Sb.apply(cx, f, [o.v]).map_ok(|inner| match inner {
				S(e) => N(e)
				other => Opt({ present: o.present, v: other })
			})
			_ => Err("map_ok needs a nullable value")
		}
		("map_err", [v, _]) => Ok(v)
		("null", [v]) => Ok(v)
		("rows", [TableName(name)]) => {
			alias = "s${cx.depth.to_str()}"
			Ok(L({ kind: Sub(name), alias, item: Row({ alias, table: name }), filters: [] }))
		}
		("make", [S(Literal(Text(name)))]) => Ok(TableName(name))
		("map", [L(l), f]) => Sb.apply({ ..cx, depth: cx.depth + 1 }, f, [l.item]).map_ok(|v| L({ ..l, item: v }))
		("keep_if", [L(l), f]) => {
			e = Sb.apply({ ..cx, depth: cx.depth + 1 }, f, [l.item]) |> Sb.ex_of()?
			Ok(L({ ..l, filters: l.filters.append(e) }))
		}
		("len", [L(l)]) => match l.kind {
			Group => Ok(S(Sb.aggregate_of("COUNT", [], Bool.False, l.filters)))
			Sub(t) => Ok(S(Scalar(Sb.sub_select(t, l.alias, [{ alias: "value", value: Sb.aggregate_of("COUNT", [], Bool.False, []) }], l.filters))))
		}
		("sum", [l]) => Sb.list_agg("SUM", Bool.False, l, ty)
		("max_of", [l]) => Sb.list_agg("MAX", Bool.True, l, ty)
		("min_of", [l]) => Sb.list_agg("MIN", Bool.True, l, ty)
		("avg_of", [l]) => Sb.list_agg("AVG", Bool.True, l, ty)
		("count_distinct", [L(l)]) => Ok(S(Sb.aggregate_of("COUNT", [Sb.expr_of(l.item)?], Bool.True, l.filters)))
		("any", [L(l), f]) => {
			e = Sb.apply({ ..cx, depth: cx.depth + 1 }, f, [l.item]) |> Sb.ex_of()?
			match l.kind {
				Sub(t) => Ok(S(Exists(Sb.sub_select(t, l.alias, [{ alias: "value", value: Literal(Int(1)) }], l.filters.append(e)))))
				Group => Ok(S(Compare({ op: Lt, left: Literal(Int(0)), right: Sb.aggregate_of("COUNT", [], Bool.False, l.filters.append(e)) })))
			}
		}
		("is_empty", [L(l)]) => match l.kind {
			Sub(t) => Ok(S(Not(Exists(Sb.sub_select(t, l.alias, [{ alias: "value", value: Literal(Int(1)) }], l.filters)))))
			Group => Err("a group is never empty")
		}
		("contains", [L(l), x]) => match l.kind {
			Sub(t) => Ok(S(InQuery({ value: Sb.expr_of(x)?, body: Sb.sub_select(t, l.alias, [{ alias: "value", value: Sb.expr_of(l.item)? }], l.filters) })))
			Group => Err("`contains` over a group has no SQL form")
		}
		("contains", [S(Slot(s)), x]) => Ok(S(InSlot({ value: Sb.expr_of(x)?, at: s.at, item: BigInt })))
		("over", [_]) => Ok(OverV({ base: Err(None), partition: [], order_by: [], frame: Err(None) }))
		("partition", [OverV(o), k]) => Ok(OverV({ ..o, partition: o.partition.concat(Sb.keys_of(k)?) }))
		("order_asc", [OverV(o), k]) => Ok(OverV({ ..o, order_by: o.order_by.append({ key: Sb.expr_of(k)?, direction: Asc, nulls: Default }) }))
		("order_desc", [OverV(o), k]) => Ok(OverV({ ..o, order_by: o.order_by.append({ key: Sb.expr_of(k)?, direction: Desc, nulls: Default }) }))
		("rows_between", [OverV(o), a, b]) => Sb.framed(o, Rows, a, b)
		("range_between", [OverV(o), a, b]) => Sb.framed(o, Range, a, b)
		("groups_between", [OverV(o), a, b]) => Sb.framed(o, Groups, a, b)
		("exclude_ties", [OverV(o)]) => match o.frame {
			Ok(f) => Ok(OverV({ ..o, frame: Ok({ ..f, exclude: Ties }) }))
			Err(_) => Err("EXCLUDE needs a frame")
		}
		("row_number", [_, OverV(o)]) => Sb.win("ROW_NUMBER", [], o, Bool.False)
		("rank", [_, OverV(o)]) => Sb.win("RANK", [], o, Bool.False)
		("dense_rank", [_, OverV(o)]) => Sb.win("DENSE_RANK", [], o, Bool.False)
		("count_over", [_, OverV(o)]) => Sb.win("COUNT", [], o, Bool.False)
		("lag", [_, OverV(o), v]) => Sb.win("LAG", [Sb.expr_of(v)?], o, Bool.True)
		("lead", [_, OverV(o), v]) => Sb.win("LEAD", [Sb.expr_of(v)?], o, Bool.True)
		("sum_over", [_, OverV(o), v]) => Sb.win("SUM", [Sb.expr_of(v)?], o, Bool.False)
		(m, _) => Err("`${p.owner}.${m}` has no SQL form on this dialect")
	}

	win : Str, List(Ast.Expr), Ast.WindowSpec, Bool -> Try(Sb.Ev, Str)
	win = |name, args, spec, nullable| {
		e = Window({ call: Call({ name, args, distinct: Bool.False }), over: spec })
		Ok(if nullable N(e) else S(e))
	}

	bound : Sb.Ev -> Try(Ast.Bound, Str)
	bound = |v| match v {
		TagV("UnboundedPreceding", []) => Ok(UnboundedPreceding)
		TagV("UnboundedFollowing", []) => Ok(UnboundedFollowing)
		TagV("Current", []) => Ok(Current)
		TagV("Preceding", [n]) => Ok(Preceding(Sb.expr_of(n)?))
		TagV("Following", [n]) => Ok(Following(Sb.expr_of(n)?))
		_ => Err("a frame bound must be written at the call")
	}

	framed : Ast.WindowSpec, [Rows, Range, Groups], Sb.Ev, Sb.Ev -> Try(Sb.Ev, Str)
	framed = |o, units, a, b| Ok(OverV({ ..o, frame: Ok({ units, start: Sb.bound(a)?, end: Sb.bound(b)?, exclude: NoOthers }) }))

	## Renumber the slots of a dynamic clause as clauses join a statement.
	shift : Ast.Expr, U64 -> Ast.Expr
	shift = |e, by| match e {
		RowRef(r) => RowRef(r)
		Slot(s) => Slot({ ..s, at: s.at + by })
		InSlot(s) => InSlot({ ..s, value: Sb.shift(s.value, by), at: s.at + by })
		Not(x) => Not(Sb.shift(x, by))
		IsNull(x) => IsNull(Sb.shift(x, by))
		And(xs) => And(xs.map(|x| Sb.shift(x, by)))
		Or(xs) => Or(xs.map(|x| Sb.shift(x, by)))
		Compare(c) => Compare({ ..c, left: Sb.shift(c.left, by), right: Sb.shift(c.right, by) })
		Arith(c) => Arith({ ..c, left: Sb.shift(c.left, by), right: Sb.shift(c.right, by) })
		Coalesce(xs) => Coalesce(xs.map(|x| Sb.shift(x, by)))
		Call(c) => Call({ ..c, args: c.args.map(|x| Sb.shift(x, by)) })
		Ext(n) => Ext({ ..n, args: n.args.map(|x| Sb.shift(x, by)) })
		other => other
	}

	## Rendering.
	Dialect : {
		name : Str,
		ph : U64 -> Str,
		same : Str,
		not_same : Str,
		in_slot : Str, Str, Str -> Str,
		render_ext : Ast.ExtNode, List(Str) -> Try(Str, Str),
	}

	pg : Sb.Dialect
	pg = { name: "postgres", ph: |k| "$${(k + 1).to_str()}", same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM", in_slot: |v, p, ty| "${v} = ANY(${p}::${ty}[])", render_ext: |n, _| Err("no renderer for ${n.plugin}.${n.name}") }

	lite : Sb.Dialect
	lite = { name: "sqlite", ph: |k| "?${(k + 1).to_str()}", same: "IS", not_same: "IS NOT", in_slot: |v, p, _| "${v} IN (SELECT value FROM json_each(${p}))", render_ext: |n, _| Err("no renderer for ${n.plugin}.${n.name}") }

	q_id : Str -> Str
	q_id = |s| "\"${s.replace_each("\"", "\"\"")}\""

	lit_text : Ast.Literal -> Str
	lit_text = |l| match l {
		Null => "NULL"
		Bool(b) => if b "TRUE" else "FALSE"
		Int(n) => n.to_str()
		Dec(d) => d.to_str()
		Float(f) => f.to_str()
		Text(s) => "'${s.replace_each("'", "''")}'"
		Bytes(_) => "X''"
	}

	ty_text : Ast.SqlType -> Str
	ty_text = |t| match t {
		BigInt => "BIGINT"
		Double => "DOUBLE PRECISION"
		Boolean => "BOOLEAN"
		Text => "TEXT"
		Numeric(n) => "NUMERIC(${n.precision.to_str()}, ${n.scale.to_str()})"
		Named(n) => n
		_ => "TEXT"
	}

	exprs : Sb.Dialect, List(Ast.Expr), Str -> Try(Str, Str)
	exprs = |d, xs, sep| xs.map_try(|x| Sb.ex(d, x)).map_ok(|ts| Str.join_with(ts, sep))

	ex : Sb.Dialect, Ast.Expr -> Try(Str, Str)
	ex = |d, e| match e {
		Column(c) => Ok("${Sb.q_id(c.source)}.${Sb.q_id(c.name)}")
		Slot(s) => Ok(if d.name == "postgres" "${Sb.mark("I${s.at.to_str()}")}::${Sb.ty_text(s.ty)}" else Sb.mark("I${s.at.to_str()}"))
		Extra(x) => Ok(if d.name == "postgres" "${Sb.mark("X${x.name}")}::${Sb.ty_text(x.ty)}" else Sb.mark("X${x.name}"))
		Literal(Bool(b)) if d.name == "sqlite" => Ok(if b "1" else "0")
		Literal(l) => Ok(Sb.lit_text(l))
		Not(x) => Ok("(NOT ${Sb.ex(d, x)?})")
		And(xs) => Ok("(${Sb.exprs(d, xs, " AND ")?})")
		Or(xs) => Ok("(${Sb.exprs(d, xs, " OR ")?})")
		IsNull(x) => Ok("(${Sb.ex(d, x)?} IS NULL)")
		Coalesce(xs) => Ok("COALESCE(${Sb.exprs(d, xs, ", ")?})")
		Compare(c) => {
			sym = match c.op {
				Eq => "="
				Ne => "<>"
				Lt => "<"
				Le => "<="
				Gt => ">"
				Ge => ">="
				Same => d.same
				NotSame => d.not_same
				MaybeEq => d.same
			}
			Ok("(${Sb.ex(d, c.left)?} ${sym} ${Sb.ex(d, c.right)?})")
		}
		Arith(c) => {
			sym = match c.op {
				Add => "+"
				Sub => "-"
				Mul => "*"
				Div => "/"
				Rem => "%"
			}
			Ok("(${Sb.ex(d, c.left)?} ${sym} ${Sb.ex(d, c.right)?})")
		}
		Case(c) => {
			arms = c.arms.map_try(|a| Ok("WHEN ${Sb.ex(d, a.test)?} THEN ${Sb.ex(d, a.value)?}"))?
			tail = match c.otherwise {
				Ok(x) => " ELSE ${Sb.ex(d, x)?}"
				Err(_) => ""
			}
			Ok("CASE ${Str.join_with(arms, " ")}${tail} END")
		}
		Call(c) if c.name == "||" => Ok("(${Sb.exprs(d, c.args, " || ")?})")
		Call(c) => Ok("${c.name}(${Sb.exprs(d, c.args, ", ")?})")
		Aggregate(a) => {
			args = if a.args.is_empty() "*" else Sb.exprs(d, a.args, ", ")?
			filter = match a.filter {
				Ok(f) => " FILTER (WHERE ${Sb.ex(d, f)?})"
				Err(_) => ""
			}
			Ok("${a.name}(${if a.distinct "DISTINCT " else ""}${args})${filter}")
		}
		Window(w) => Ok("${Sb.ex(d, w.call)?} OVER (${Sb.window_text(d, w.over)?})")
		Cast(c) => Ok("CAST(${Sb.ex(d, c.value)?} AS ${Sb.ty_text(c.to)})")
		InList(i) => Ok("(${Sb.ex(d, i.value)?} IN (${Sb.exprs(d, i.items, ", ")?}))")
		InSlot(i) => Ok("(${(d.in_slot)(Sb.ex(d, i.value)?, Sb.mark("I${i.at.to_str()}"), Sb.ty_text(i.item))})")
		InQuery(i) => Ok("(${Sb.ex(d, i.value)?} IN (${Sb.stmt_text(d, i.body)?}))")
		Exists(s) => Ok("EXISTS (${Sb.stmt_text(d, s)?})")
		Scalar(s) => Ok("(${Sb.stmt_text(d, s)?})")
		RowRef(r) => Ok("${Sb.q_id(r.alias)}.${Sb.q_id(r.table)}")
		Ext(n) => (d.render_ext)(n, n.args.map_try(|x| Sb.ex(d, x))?)
	}

	window_text : Sb.Dialect, Ast.WindowSpec -> Try(Str, Str)
	window_text = |d, w| {
		part = if w.partition.is_empty() "" else "PARTITION BY ${Sb.exprs(d, w.partition, ", ")?}"
		ord = if w.order_by.is_empty() "" else "ORDER BY ${Sb.orderings(d, w.order_by)?}"
		frame = match w.frame {
			Err(_) => ""
			Ok(f) => {
				units = match f.units {
					Rows => "ROWS"
					Range => "RANGE"
					Groups => "GROUPS"
				}
				ex_text = match f.exclude {
					NoOthers => ""
					CurrentRow => " EXCLUDE CURRENT ROW"
					Group => " EXCLUDE GROUP"
					Ties => " EXCLUDE TIES"
				}
				"${units} BETWEEN ${Sb.bound_text(d, f.start)?} AND ${Sb.bound_text(d, f.end)?}${ex_text}"
			}
		}
		Ok(Str.join_with([part, ord, frame].drop_if(|s| s == ""), " "))
	}

	bound_text : Sb.Dialect, Ast.Bound -> Try(Str, Str)
	bound_text = |d, b| match b {
		UnboundedPreceding => Ok("UNBOUNDED PRECEDING")
		UnboundedFollowing => Ok("UNBOUNDED FOLLOWING")
		Current => Ok("CURRENT ROW")
		Preceding(e) => Ok("${Sb.ex(d, e)?} PRECEDING")
		Following(e) => Ok("${Sb.ex(d, e)?} FOLLOWING")
	}

	orderings : Sb.Dialect, List(Ast.Ordering) -> Try(Str, Str)
	orderings = |d, os| os.map_try(
		|o| {
			key = Sb.ex(d, o.key)?
			dir = match o.direction {
				Asc => "ASC"
				Desc => "DESC"
			}
			Ok("${key} ${dir}")
		},
	).map_ok(|ts| Str.join_with(ts, ", "))

	source_text : Sb.Dialect, Ast.Source -> Try(Str, Str)
	source_text = |d, s| match s {
		Table(t) => Ok("${Sb.q_id(t.name)} AS ${Sb.q_id(t.alias)}")
		Derived(x) => Ok("${if x.lateral "LATERAL " else ""}(${Sb.stmt_text(d, x.body)?}) AS ${Sb.q_id(x.alias)}")
		Join(j) => {
			kind = match j.kind {
				Inner => "INNER JOIN"
				Left => "LEFT JOIN"
				Right => "RIGHT JOIN"
				Full => "FULL JOIN"
				Cross => "CROSS JOIN"
			}
			on = match j.on {
				On(e) => " ON ${Sb.ex(d, e)?}"
				Using(cs) => " USING (${Str.join_with(cs.map(Sb.q_id), ", ")})"
				Natural | NoCondition => ""
			}
			Ok("${Sb.source_text(d, j.left)?} ${kind} ${Sb.source_text(d, j.right)?}${on}")
		}
		Ext(n) => (d.render_ext)(n, [])
	}

	stmt_text : Sb.Dialect, Ast.Stmt -> Try(Str, Str)
	stmt_text = |d, s| match s {
		Select(q) => {
			withs = if q.ctes.is_empty() "" else {
				rec = if q.ctes.any(|c| c.recursive) "RECURSIVE " else ""
				parts = q.ctes.map_try(|c| Ok("${Sb.q_id(c.name)} AS (${Sb.stmt_text(d, c.body)?})"))?
				"WITH ${rec}${Str.join_with(parts, ", ")} "
			}
			dist = match q.distinct {
				All => ""
				Distinct => "DISTINCT "
				DistinctOn(xs) => "DISTINCT ON (${Sb.exprs(d, xs, ", ")?}) "
			}
			outs = q.outputs.map_try(|o| Ok("${Sb.ex(d, o.value)?} AS ${Sb.q_id(o.alias)}"))?
			from = match q.source {
				Ok(x) => " FROM ${Sb.source_text(d, x)?}"
				Err(_) => ""
			}
			where_ = match q.filter {
				Ok(e) => " WHERE ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			group = if q.group_by.is_empty() "" else " GROUP BY ${Sb.exprs(d, q.group_by, ", ")?}"
			have = match q.having {
				Ok(e) => " HAVING ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			order = if q.order_by.is_empty() "" else " ORDER BY ${Sb.orderings(d, q.order_by)?}"
			lim = match q.limit {
				Ok(e) => " LIMIT ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			off = match q.offset {
				Ok(e) => " OFFSET ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			Ok("${withs}SELECT ${dist}${Str.join_with(outs, ", ")}${from}${where_}${group}${have}${order}${lim}${off}")
		}
		Compound(c) => {
			sym = match c.op {
				Union => "UNION"
				UnionAll => "UNION ALL"
				Intersect => "INTERSECT"
				IntersectAll => "INTERSECT ALL"
				Except => "EXCEPT"
				ExceptAll => "EXCEPT ALL"
			}
			Ok("${Sb.stmt_text(d, c.left)?} ${sym} ${Sb.stmt_text(d, c.right)?}")
		}
		Delete(x) => {
			where_ = match x.filter {
				Ok(e) => " WHERE ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			Ok("DELETE FROM ${Sb.q_id(x.table)} AS ${Sb.q_id(x.alias)}${where_}")
		}
		Update(x) => {
			sets = x.set.map_try(|c| Ok("${Sb.q_id(c.column)} = ${Sb.ex(d, c.value)?}"))?
			where_ = match x.filter {
				Ok(e) => " WHERE ${Sb.ex(d, e)?}"
				Err(_) => ""
			}
			Ok("UPDATE ${Sb.q_id(x.table)} AS ${Sb.q_id(x.alias)} SET ${Str.join_with(sets, ", ")}${where_}")
		}
		_ => Err("not rendered by this prototype")
	}

	## The generic traversal a transform needs: every SELECT of a statement, however deep.
	map_selects : Ast.Stmt, (Ast.Select -> Ast.Select) -> Ast.Stmt
	map_selects = |s, f| match s {
		Select(q) => {
			inner = {
				..q,
				ctes: q.ctes.map(|c| { ..c, body: Sb.map_selects(c.body, f) }),
				outputs: q.outputs.map(|o| { ..o, value: Sb.map_expr(o.value, f) }),
				source: q.source.map_ok(|x| Sb.map_source(x, f)),
				filter: q.filter.map_ok(|e| Sb.map_expr(e, f)),
				having: q.having.map_ok(|e| Sb.map_expr(e, f)),
			}
			Select(f(inner))
		}
		Compound(c) => Compound({ ..c, left: Sb.map_selects(c.left, f), right: Sb.map_selects(c.right, f) })
		other => other
	}

	map_source : Ast.Source, (Ast.Select -> Ast.Select) -> Ast.Source
	map_source = |s, f| match s {
		Derived(d) => Derived({ ..d, body: Sb.map_selects(d.body, f) })
		Join(j) => Join({ ..j, left: Sb.map_source(j.left, f), right: Sb.map_source(j.right, f) })
		other => other
	}

	map_expr : Ast.Expr, (Ast.Select -> Ast.Select) -> Ast.Expr
	map_expr = |e, f| match e {
		Exists(s) => Exists(Sb.map_selects(s, f))
		Scalar(s) => Scalar(Sb.map_selects(s, f))
		InQuery(i) => InQuery({ value: Sb.map_expr(i.value, f), body: Sb.map_selects(i.body, f) })
		Not(x) => Not(Sb.map_expr(x, f))
		And(xs) => And(xs.map(|x| Sb.map_expr(x, f)))
		Or(xs) => Or(xs.map(|x| Sb.map_expr(x, f)))
		Compare(c) => Compare({ ..c, left: Sb.map_expr(c.left, f), right: Sb.map_expr(c.right, f) })
		other => other
	}

	## Rename every column reference.
	map_columns : Ast.Stmt, (Str -> Str) -> Ast.Stmt
	map_columns = |s, rename| Sb.map_selects(
		s,
		|q| {
			fix = |e| Sb.rename_expr(e, rename)
			{
				..q,
				outputs: q.outputs.map(|o| { ..o, value: fix(o.value) }),
				filter: q.filter.map_ok(fix),
				group_by: q.group_by.map(fix),
				having: q.having.map_ok(fix),
				order_by: q.order_by.map(|o| { ..o, key: fix(o.key) }),
				source: q.source.map_ok(|x| Sb.rename_source(x, rename)),
			}
		},
	)

	rename_source : Ast.Source, (Str -> Str) -> Ast.Source
	rename_source = |s, rename| match s {
		Join(j) => Join(
			{
				..j,
				left: Sb.rename_source(j.left, rename),
				right: Sb.rename_source(j.right, rename),
				on: match j.on {
					On(e) => On(Sb.rename_expr(e, rename))
					Using(cs) => Using(cs.map(rename))
					other => other
				},
			},
		)
		other => other
	}

	rename_expr : Ast.Expr, (Str -> Str) -> Ast.Expr
	rename_expr = |e, rename| match e {
		Column(c) => Column({ ..c, name: rename(c.name) })
		Not(x) => Not(Sb.rename_expr(x, rename))
		IsNull(x) => IsNull(Sb.rename_expr(x, rename))
		And(xs) => And(xs.map(|x| Sb.rename_expr(x, rename)))
		Or(xs) => Or(xs.map(|x| Sb.rename_expr(x, rename)))
		Compare(c) => Compare({ ..c, left: Sb.rename_expr(c.left, rename), right: Sb.rename_expr(c.right, rename) })
		Arith(c) => Arith({ ..c, left: Sb.rename_expr(c.left, rename), right: Sb.rename_expr(c.right, rename) })
		Coalesce(xs) => Coalesce(xs.map(|x| Sb.rename_expr(x, rename)))
		Call(c) => Call({ ..c, args: c.args.map(|x| Sb.rename_expr(x, rename)) })
		Aggregate(a) => Aggregate({ ..a, args: a.args.map(|x| Sb.rename_expr(x, rename)) })
		other => other
	}

	## Rendering with plugins: nodes come from the plugins, and transforms run first.
	dialect_with : Sb.Dialect, List(Sb.Plugin) -> Sb.Dialect
	dialect_with = |d, ps| {
		nodes = ps.join_map(|p| p.nodes)
		{
			..d,
			render_ext: |n, args| match nodes.find_first(|x| x.plugin == n.plugin and x.name == n.name) {
				Ok(node) => (node.render)(args, n.attrs)
				Err(_) => Err("no renderer for ${n.plugin}.${n.name}")
			},
		}
	}

	transformed : Ast.Stmt, List(Sb.Plugin) -> Ast.Stmt
	transformed = |s, ps| ps.join_map(|p| p.transforms).fold(s, |acc, t| t(acc))

	## The one pipeline from a statement to text: plugin transforms, null lowering by polarity, render, placeholders.
	## A bound chain runs it at compile time (in `ready`); a dynamic statement runs it at run time.
	finished : Sb.Cfg, Try(Ast.Stmt, Str) -> { sql : Try(Str, Str), plan : List(Sb.Src) }
	finished = |cfg, body| match body {
		Err(why) => { sql: Err(why), plan: [] }
		Ok(s) => {
			final = Sb.pol_stmt(Sb.transformed(s, cfg.plugins))
			match Sb.stmt_text(Sb.dialect_with(cfg.dial, cfg.plugins), final) {
				Ok(marked) => Sb.finish_marks(cfg.dial, marked)
				Err(why) => { sql: Err(why), plan: [] }
			}
		}
	}

	## A slot while text is assembled: its source between two bytes 1, outside any quoted text.
	mark : Str -> Str
	mark = |k| "\u(1)${k}\u(1)"

	## Replace the marks by the dialect's placeholders, numbered densely by first use.
	finish_marks : Sb.Dialect, Str -> { sql : Try(Str, Str), plan : List(Sb.Src) }
	finish_marks = |d, marked| {
		parts = marked.split_on("\u(1)")
		start : { text : Str, plan : List(Sb.Src) }
		start = { text: "", plan: [] }
		done = parts.map_with_index(|p, i| (p, i)).fold(
			start,
			|acc, (p, i)|
				if i % 2 == 0 {
					{ ..acc, text: Str.concat(acc.text, p) }
				} else {
					src : Sb.Src
					src = if p.starts_with("X") Extra(p.drop_prefix("X")) else Input(U64.from_str(p.drop_prefix("I")) ?? 0)
					match acc.plan.find_first_index(|x| x == src) {
						Ok(k) => { ..acc, text: Str.concat(acc.text, (d.ph)(k)) }
						Err(_) => { text: Str.concat(acc.text, (d.ph)(acc.plan.len())), plan: acc.plan.append(src) }
					}
				},
		)
		{ sql: Ok(done.text), plan: done.plan }
	}

	bind_plan : List(Sb.Src), List(Code.Value), List({ name : Str, value : Code.Value }) -> Try(List(Code.Value), Str)
	bind_plan = |plan, inputs, extras| plan.map_try(
		|src| match src {
			Input(k) => inputs.get(k).map_err(|_| "input ${k.to_str()} is missing")
			Extra(n) => extras.find_first(|e| e.name == n).map_ok(|e| e.value).map_err(|_| "the value `${n}` that a transform asked for was not supplied")
		},
	)

	## Null lowering by polarity (02 M1, 03 U7). Pos: the context keeps a row only when TRUE,
	## so NULL may stand for Roc's false. Neg: under one NOT. Exact: a value, so no NULL may appear.
	flip : [Pos, Neg, Exact] -> [Pos, Neg, Exact]
	flip = |p| match p {
		Pos => Neg
		Neg => Pos
		Exact => Exact
	}

	pol_expr : Ast.Expr, [Pos, Neg, Exact] -> Ast.Expr
	pol_expr = |e, p| match e {
		Not(x) => Not(Sb.pol_expr(x, Sb.flip(p)))
		And(xs) => And(xs.map(|x| Sb.pol_expr(x, p)))
		Or(xs) => Or(xs.map(|x| Sb.pol_expr(x, p)))
		Compare(c) => {
			cop = match c.op {
				MaybeEq => if p == Pos Eq else Same
				other => other
			}
			Compare({ op: cop, left: Sb.pol_expr(c.left, Exact), right: Sb.pol_expr(c.right, Exact) })
		}
		Case(c) => Case({ arms: c.arms.map(|a| { test: Sb.pol_expr(a.test, Pos), value: Sb.pol_expr(a.value, Exact) }), otherwise: c.otherwise.map_ok(|x| Sb.pol_expr(x, Exact)) })
		Coalesce(xs) => Coalesce(xs.map(|x| Sb.pol_expr(x, Exact)))
		IsNull(x) => IsNull(Sb.pol_expr(x, Exact))
		Arith(c) => Arith({ ..c, left: Sb.pol_expr(c.left, Exact), right: Sb.pol_expr(c.right, Exact) })
		Call(c) => Call({ ..c, args: c.args.map(|x| Sb.pol_expr(x, Exact)) })
		Aggregate(a) => Aggregate({ ..a, args: a.args.map(|x| Sb.pol_expr(x, Exact)), filter: a.filter.map_ok(|x| Sb.pol_expr(x, Pos)) })
		Cast(c) => Cast({ ..c, value: Sb.pol_expr(c.value, Exact) })
		InQuery(i) => InQuery({ value: Sb.pol_expr(i.value, Exact), body: Sb.pol_stmt(i.body) })
		Exists(s) => Exists(Sb.pol_stmt(s))
		Scalar(s) => Scalar(Sb.pol_stmt(s))
		Ext(n) => Ext({ ..n, args: n.args.map(|x| Sb.pol_expr(x, Exact)) })
		other => other
	}

	pol_source : Ast.Source -> Ast.Source
	pol_source = |s| match s {
		Join(j) => Join({ ..j, left: Sb.pol_source(j.left), right: Sb.pol_source(j.right), on: match j.on {
			On(e) => On(Sb.pol_expr(e, Pos))
			other => other
		} })
		Derived(x) => Derived({ ..x, body: Sb.pol_stmt(x.body) })
		other => other
	}

	pol_stmt : Ast.Stmt -> Ast.Stmt
	pol_stmt = |s| match s {
		Select(q) => Select({
			..q,
			ctes: q.ctes.map(|c| { ..c, body: Sb.pol_stmt(c.body) }),
			outputs: q.outputs.map(|o| { ..o, value: Sb.pol_expr(o.value, Exact) }),
			source: q.source.map_ok(Sb.pol_source),
			filter: q.filter.map_ok(|x| Sb.pol_expr(x, Pos)),
			group_by: q.group_by.map(|x| Sb.pol_expr(x, Exact)),
			having: q.having.map_ok(|x| Sb.pol_expr(x, Pos)),
			order_by: q.order_by.map(|o| { ..o, key: Sb.pol_expr(o.key, Exact) }),
		})
		Compound(c) => Compound({ ..c, left: Sb.pol_stmt(c.left), right: Sb.pol_stmt(c.right) })
		Delete(x) => Delete({ ..x, filter: x.filter.map_ok(|f| Sb.pol_expr(f, Pos)) })
		Update(x) => Update({ ..x, filter: x.filter.map_ok(|f| Sb.pol_expr(f, Pos)), set: x.set.map(|c| { ..c, value: Sb.pol_expr(c.value, Exact) }) })
		other => other
	}

	param_json : Code.Value, List(Sb.Plugin) -> Str
	param_json = |v, ps| match v {
		Encoded(bytes) => match Bf.decode(bytes) {
			Ok(decoded) => match ps.join_map(|p| p.types).keep_oks(|t| (t.to_param)(decoded)) {
				[first, ..] => "\"${first}\""
				[] => "null"
			}
			Err(_) => "null"
		}
		other => Sb.value_json(other)
	}

	report_with : Str, Try(Ast.Stmt, Str), List(Code.Value), List(Sb.Plugin) -> Str
	report_with = |label, stmt, inputs, ps| {
		params = "[${Str.join_with(inputs.map(|v| Sb.param_json(v, ps)), ",")}]"
		text = |d| match stmt {
			Ok(s) => match Sb.stmt_text(Sb.dialect_with(d, ps), Sb.transformed(s, ps)) {
				Ok(t) => t
				Err(why) => "RENDER-ERROR: ${why}"
			}
			Err(why) => "BUILD-ERROR: ${why}"
		}
		"#${label}\nPG\t${text(Sb.pg)}\nLITE\t${text(Sb.lite)}\nPARAMS\t${params}\n"
	}

	## JSON for the harness that executes the statement.
	value_json : Code.Value -> Str
	value_json = |v| match v {
		Int(n) => n.to_str()
		Dec(d) => d.to_str()
		Frac(f) => f.to_str()
		Bool(b) => if b "true" else "false"
		Str(s) => "\"${s.replace_each("\\", "\\\\").replace_each("\"", "\\\"")}\""
		List(xs) => "[${Str.join_with(xs.map(Sb.value_json), ",")}]"
		Wrap(x) => Sb.value_json(x)
		_ => "null"
	}

	## One line per dialect, for the harness.
	report : Str, Try(Ast.Stmt, Str), List(Code.Value) -> Str
	report = |label, stmt, inputs| {
		params = "[${Str.join_with(inputs.map(Sb.value_json), ",")}]"
		text = |d| match stmt {
			Ok(s) => Sb.stmt_text(d, s) ?? "RENDER-ERROR"
			Err(why) => "BUILD-ERROR: ${why}"
		}
		"#${label}\nPG\t${text(Sb.pg)}\nLITE\t${text(Sb.lite)}\nPARAMS\t${params}\n"
	}

	## A dynamic statement, rendered at run time.
	show_dyn : Str, Sb.Dyn(db, row) -> Str
	show_dyn = |label, d| {
		r = d.rendered()
		params = match Sb.bind_plan(r.plan, r.inputs, []) {
			Ok(vs) => "[${Str.join_with(vs.map(Sb.value_json), ",")}]"
			Err(why) => "BIND-ERROR: ${why}"
		}
		"#${label}\nSQL\t${r.sql ?? "RENDER-ERROR"}\nPARAMS\t${params}\n"
	}

	## A consumer that does what a driver call would: render, bind, and hand over (here: a length).
	## One function, so that each call site keeps one call.
	dyn_len : Sb.Dyn(db, row) -> U64
	dyn_len = |d| {
		r = d.rendered()
		sql = r.sql ?? ""
		params = Sb.bind_plan(r.plan, r.inputs, []) ?? []
		a = sql.count_utf8_bytes()
		b = params.len()
		c = r.plan.len()
		x1 = a + b
		x2 = x1 + c
		x3 = x2 * 3
		x4 = x3 // 3
		x5 = if x4 > 1000000 0 else x4
		x6 = x5 + 0
		x6
	}

	show : Str, Sb.Prepared(db, out) -> Str
	show = |label, p| Sb.show_with(label, p, [])

	show_with : Str, Sb.Prepared(db, out), List({ name : Str, value : Code.Value }) -> Str
	show_with = |label, p, extras| {
		params = match p.params(extras) {
			Ok(vs) => "[${Str.join_with(vs.map(Sb.value_json), ",")}]"
			Err(why) => "BIND-ERROR: ${why}"
		}
		"#${label}\nSQL\t${p.sql() ?? "RENDER-ERROR"}\nPARAMS\t${params}\n"
	}

	## Build-time probes: consumers that read only part of a Prepared.
	show_inputs : Str, Sb.Prepared(db, out) -> Str
	show_inputs = |label, p| "${label} ${Str.join_with(p.inputs().map(Sb.value_json), ",")}"

	show_ok : Str, Sb.Prepared(db, out) -> Str
	show_ok = |label, p| match p.sql() {
		Ok(_) => "${label} ok ${p.inputs().len().to_str()}"
		Err(e) => "${label} ${e}"
	}
}
