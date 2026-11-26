## Renumbers the captured inputs of a dynamic statement's parts (05 §4.7).
##
## A `Clause`, an `Order` and the base of a `Dynamic` are each translated on
## their own, while the compiler runs, so each numbers its slots from 0. When a
## dynamic statement is put together at run time, each part's inputs follow
## the inputs before it, so every `Slot` and `InSlot` of the part moves up by
## their count. Run-time code (08 §7): the walk is first-order, with explicit
## `match` and `for` loops and no function arguments, and compares no AST
## values. Internal: `Sql` calls it.
import Ast

Shift :: {}.{

	## `e` with every slot `k` read as `k + by`.
	expr : Ast.Expr, U64 -> Ast.Expr
	expr = |e, by| if (by == 0) e else shift_expr(e, by)

	## The keys of `os` with every slot `k` read as `k + by`.
	orderings : List(Ast.Ordering), U64 -> List(Ast.Ordering)
	orderings = |os, by| if (by == 0) os else shift_orderings(os, by)
}

shift_orderings : List(Ast.Ordering), U64 -> List(Ast.Ordering)
shift_orderings = |os, by| {
	var $out = List.with_capacity(os.len())
	for o in os {
		$out = $out.append({ ..o, key: shift_expr(o.key, by) })
	}
	$out
}

shift_list : List(Ast.Expr), U64 -> List(Ast.Expr)
shift_list = |xs, by| {
	var $out = List.with_capacity(xs.len())
	for x in xs {
		$out = $out.append(shift_expr(x, by))
	}
	$out
}

shift_opt : Try(Ast.Expr, [None]), U64 -> Try(Ast.Expr, [None])
shift_opt = |o, by| match o {
	Ok(e) => Ok(shift_expr(e, by))
	Err(_) => Err(None)
}

shift_bound : Ast.Bound, U64 -> Ast.Bound
shift_bound = |b, by| match b {
	Preceding(x) => Preceding(shift_expr(x, by))
	Following(x) => Following(shift_expr(x, by))
	UnboundedPreceding => UnboundedPreceding
	Current => Current
	UnboundedFollowing => UnboundedFollowing
}

shift_spec : Ast.WindowSpec, U64 -> Ast.WindowSpec
shift_spec = |w, by| {
	frame = match w.frame {
		Ok(f) => Ok({ ..f, start: shift_bound(f.start, by), end: shift_bound(f.end, by) })
		Err(_) => Err(None)
	}
	{ ..w, partition: shift_list(w.partition, by), order_by: shift_orderings(w.order_by, by), frame }
}

shift_source : Ast.Source, U64 -> Ast.Source
shift_source = |s, by| match s {
	Table(t) => Table(t)
	Derived(d) => Derived({ ..d, body: shift_stmt(d.body, by) })
	Join(j) => Join({
		..j,
		left: shift_source(j.left, by),
		right: shift_source(j.right, by),
		on: match j.on {
			On(e) => On(shift_expr(e, by))
			Using(cols) => Using(cols)
			Natural => Natural
			NoCondition => NoCondition
		},
	})
	Ext(x) => Ext({ ..x, node: { ..x.node, args: shift_list(x.node.args, by) } })
}

shift_select : Ast.Select, U64 -> Ast.Select
shift_select = |q, by| {
	var $ctes = List.with_capacity(q.ctes.len())
	for c in q.ctes {
		$ctes = $ctes.append({ ..c, body: shift_stmt(c.body, by) })
	}
	var $outputs = List.with_capacity(q.outputs.len())
	for o in q.outputs {
		$outputs = $outputs.append({ alias: o.alias, value: shift_expr(o.value, by) })
	}
	var $windows = List.with_capacity(q.windows.len())
	for w in q.windows {
		$windows = $windows.append({ name: w.name, spec: shift_spec(w.spec, by) })
	}
	distinct = match q.distinct {
		DistinctOn(xs) => DistinctOn(shift_list(xs, by))
		All => All
		Distinct => Distinct
	}
	source = match q.source {
		Ok(src) => Ok(shift_source(src, by))
		Err(_) => Err(None)
	}
	{
		..q,
		ctes: $ctes,
		distinct,
		outputs: $outputs,
		source,
		filter: shift_opt(q.filter, by),
		group_by: shift_list(q.group_by, by),
		having: shift_opt(q.having, by),
		windows: $windows,
		order_by: shift_orderings(q.order_by, by),
		limit: shift_opt(q.limit, by),
		offset: shift_opt(q.offset, by),
	}
}

shift_stmt : Ast.Stmt, U64 -> Ast.Stmt
shift_stmt = |s, by| match s {
	Select(q) => Select(shift_select(q, by))
	Compound(c) => Compound({ ..c, left: shift_stmt(c.left, by), right: shift_stmt(c.right, by), order_by: shift_orderings(c.order_by, by), limit: shift_opt(c.limit, by), offset: shift_opt(c.offset, by) })
	# A clause holds expressions and subqueries only: writes and DDL have no
	# place in it.
	Insert(_) | Update(_) | Delete(_) | Ddl(_) | Ext(_) => s
}

shift_expr : Ast.Expr, U64 -> Ast.Expr
shift_expr = |e, by| match e {
	Slot(x) => Slot({ ..x, at: x.at + by })
	InSlot(i) => InSlot({ ..i, value: shift_expr(i.value, by), at: i.at + by })
	Not(x) => Not(shift_expr(x, by))
	IsNull(x) => IsNull(shift_expr(x, by))
	And(xs) => And(shift_list(xs, by))
	Or(xs) => Or(shift_list(xs, by))
	Coalesce(xs) => Coalesce(shift_list(xs, by))
	Compare(c) => Compare({ ..c, left: shift_expr(c.left, by), right: shift_expr(c.right, by) })
	Arith(c) => Arith({ ..c, left: shift_expr(c.left, by), right: shift_expr(c.right, by) })
	Case(c) => {
		var $arms = List.with_capacity(c.arms.len())
		for a in c.arms {
			$arms = $arms.append({ test: shift_expr(a.test, by), value: shift_expr(a.value, by) })
		}
		Case({ arms: $arms, otherwise: shift_opt(c.otherwise, by) })
	}
	Call(c) => Call({ ..c, args: shift_list(c.args, by) })
	Aggregate(a) => Aggregate({ ..a, args: shift_list(a.args, by), filter: shift_opt(a.filter, by) })
	Window(w) => Window({ call: shift_expr(w.call, by), over: shift_spec(w.over, by) })
	Cast(c) => Cast({ ..c, value: shift_expr(c.value, by) })
	InList(i) => InList({ value: shift_expr(i.value, by), items: shift_list(i.items, by) })
	InQuery(i) => InQuery({ value: shift_expr(i.value, by), body: shift_stmt(i.body, by) })
	Exists(st) => Exists(shift_stmt(st, by))
	Scalar(st) => Scalar(shift_stmt(st, by))
	Ext(n) => Ext({ ..n, args: shift_list(n.args, by) })
	Column(_) | RowRef(_) | Extra(_) | Literal(_) | Keyword(_) => e
}

expect Shift.expr(Compare({ op: Lt, left: Slot({ at: 0, ty: BigInt }), right: Column({ source: "t1", name: "a" }) }), 3) == Compare({ op: Lt, left: Slot({ at: 3, ty: BigInt }), right: Column({ source: "t1", name: "a" }) })
expect Shift.expr(InSlot({ value: Slot({ at: 1, ty: BigInt }), at: 0, item: BigInt }), 2) == InSlot({ value: Slot({ at: 3, ty: BigInt }), at: 2, item: BigInt })
expect {
	sub : Ast.Expr
	sub = Exists(Select({ ..Ast.select, filter: Ok(Compare({ op: Eq, left: Slot({ at: 0, ty: Text }), right: Literal(Int(1)) })) }))
	Shift.expr(sub, 5) == Exists(Select({ ..Ast.select, filter: Ok(Compare({ op: Eq, left: Slot({ at: 5, ty: Text }), right: Literal(Int(1)) })) }))
}
