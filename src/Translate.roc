## The translator: a lambda's description (`Code`) to an AST
## expression, or a refusal at the node that has no SQL form.
##
## It runs while the compiler runs, inside a bound chain, so its own size and
## shape do not reach a program. Internal: `Sql`'s builders call it.
##
## What a lambda's values mean is an `Ev`:
## - `S(e)`: a value that is always present (a required column, a literal, a
##   captured required value, any expression over them).
## - `N(e)`: a value that may be absent: a `?:` column read with `.?`, a
##   `Try(a, [Null])` column, a captured `Try(a, [Null])`, `MAX` of a group,
##   `lag`. SQL `NULL` is Roc's `Err(Null)`.
## - `K(e)`: `Ok(x)` with `x` present, so known not to be absent. Equality
##   with it is one-sided.
## - `Row`, `Opt`, `Tup`, `Rec`: a table's row, an outer-joined row (present
##   when its marker test holds), a joined pair, a record.
## - `L`: a list of rows: a group's (aggregates) or a table's (a subquery),
##   with the order `sort_by` gave it (a nested list's `ORDER BY`).
## - `ListSlot`, `ListLit`: a captured list and a literal list, for `contains`.
## - `Fn`: a lambda, applied by `map`, `keep_if`, `any` and `map_ok`.
## - `TableName`, `Witness`, `OverV`, `TagV`: values that only steer translation.
import Ast
import Builtins
import Sort

Translate :: {}.{

	Ev := [
		S(Ast.Expr),
		N(Ast.Expr),
		K(Ast.Expr),
		Row({ alias : Str, table : Str }),
		Tup(List(Translate.Ev)),
		Rec(List({ name : Str, v : Translate.Ev })),
		Opt({ present : Ast.Expr, v : Translate.Ev }),
		L({ kind : [Group, Sub({ schema : Str, name : Str })], alias : Str, item : Translate.Ev, filters : List(Ast.Expr), order : List(Ast.Ordering) }),
		ListSlot({ at : U64, item : Ast.SqlType }),
		ListLit(List(Translate.Ev)),
		Fn({ row : U32, caps : List(Translate.Ev) }),
		Witness,
		TableName({ schema : Str, name : Str }),
		OverV(Ast.WindowSpec),
		TagV(Str, List(Translate.Ev)),
	]

	## What a translation reads besides the lambda: the forms of the builtins
	## and of `Sql`'s own functions, keyed by `Code.prim`, and whether the
	## dialect has a form for `Dec` (`Err` with the reason when it has none:
	## SQLite for now).
	##
	## `stored` is `Err` with a description of the clause when the lambda is
	## kept in the database (a schema definition's check or default): it runs
	## there with no parameters, so a captured value is refused.
	##
	## `types` are the column types the database knows (`Sql.types_of`): the
	## package's, the dialect's and the plugins'. A captured value of one of
	## them binds with its SQL type (`Code.Binds`, `Bind.Format`).
	##
	## `functions` are the plugins' functions (`Dialect.Function`): a call of
	## one is lowered by the plugin, with its arguments translated first.
	##
	## `refused` are the functions that have no exact form on the dialect
	## named `dialect` (`Spec.refused_prims`): a call of one stops the
	## build with the reason, before `prims` and `functions` are looked at.
	Env : { prims : List({ prim : Code.PrimId, form : Builtins.Form }), dec : Try({}, Str), stored : Try({}, Str), types : List(Translate.ColumnType), functions : List(Translate.Function), refused : List({ prim : Code.PrimId, why : Str }), dialect : Str }

	## A plugin function of `Env`: the same record as `Dialect.Function`.
	Function : { prim : Code.PrimId, name : Str, lower : { args : List(Ast.Expr), nullable : List(Bool), result : Code.Ty } -> Try(Ast.Expr, Str) }

	## A column type of `Env`: the same record as `Dialect.ColumnType`.
	ColumnType : { type : Code.TypeId, name : Str, sql_type : Ast.SqlType, checks ?: List(Ast.ColumnCheck) }

	## Translates one lambda. Its parameters mean `params`, in order. A clause
	## with no SQL form stops the build at the node that has none,
	## with the reason. When the program runs the translator, it is an `Err`.
	lowered : Code(f), Translate.Env, List(Translate.Ev) -> Try(Translate.Ev, Str)
	lowered = |code, env, params| {
		g = code.graph()
		cx = { g, env, first: code.first_slot(), params, defs: [], depth: 1 }
		root = g.root_row()
		match tr(cx, g.to_tree(root.id)) {
			Ok(v) => Ok(v)
			Err(f) =>
				match locate(g, f.at) {
					Ok(at) => code.refuse_or(at, f.why, |_| Err(f.why))
					Err(_) => if (root.nodes.is_empty()) Err(f.why) else code.refuse_or({ row: root.id, node: 0 }, f.why, |_| Err(f.why))
				}
		}
	}

	## A refusal of a whole lambda, for a reason no one node of it has (a patch
	## that changes nothing, a conflict key that is not columns): the build
	## stops at the lambda's first node, as `lowered` refuses. At run time: `Err`.
	refuse : Code(f), Str -> Try(a, Str)
	refuse = |code, why| {
		g = code.graph()
		root = g.root_row()
		if (root.nodes.is_empty()) Err(why) else code.refuse_or({ row: root.id, node: 0 }, why, |_| Err(why))
	}

	## The value of a table's row read under `alias`.
	row : Str, Str -> Translate.Ev
	row = |alias, table| Row({ alias, table })

	## A pair of joined rows.
	pair : Translate.Ev, Translate.Ev -> Translate.Ev
	pair = |a, b| Tup([a, b])

	## An outer-joined row: present when `present` holds.
	optional : Ast.Expr, Translate.Ev -> Translate.Ev
	optional = |present, v| Opt({ present, v })

	## The rows of the current group, for `aggregate` and `totals`.
	group : Translate.Ev -> Translate.Ev
	group = |item| L({ kind: Group, alias: "", item, filters: [], order: [] })

	## The parameter of `select_w` and `filter_with` that is only a witness.
	witness : Translate.Ev
	witness = Witness

	## Everything joined so far becomes nullable: the left side of a `RIGHT` or
	## `FULL JOIN`. `marker` gives each table's presence test.
	optional_side : Translate.Ev, (Str -> Ast.Expr) -> Translate.Ev
	optional_side = |ev, marker| match ev {
		Row(r) => Opt({ present: marker(r.alias), v: ev })
		Tup(items) => Tup(items.map(|x| Translate.optional_side(x, marker)))
		Opt(_) => ev
		other => other
	}

	## The value of a statement's result read by name: the columns of a derived
	## table, a CTE or a set operation (`source` empty: an output name). Each
	## column is named by its path, as `outputs` names it.
	columns : Code.Ty, Str, Str -> Translate.Ev
	columns = |ty, source, prefix| match ty {
		Named(name, [inner, ..], _) if name == "Builtin.Try" =>
			match inner {
				Record(_) | Tuple(_) => Opt({ present: Not(IsNull(Column({ source, name: "${prefix}__present" }))), v: Translate.columns(inner, source, prefix) })
				_ => N(Column({ source, name: if (prefix == "") "value" else prefix.drop_suffix(".") }))
			}
		Named(_, _, backing) => Translate.columns(backing, source, prefix)
		Record(fields) => Rec(fields.map(|f| { name: f.name, v: Translate.columns(f.ty, source, "${prefix}${f.name}.") }))
		Tuple(items) => Tup(items.map_with_index(|t, i| Translate.columns(t, source, "${prefix}${i.to_str()}.")))
		_ => S(Column({ source, name: if (prefix == "") "value" else prefix.drop_suffix(".") }))
	}

	## The output columns of a result of type `ty`, each named by its path
	## (`name`, `0.name`, `author.id`), sorted by name so that two arms of a set
	## operation line up. An outer-joined row adds a `__present` marker column.
	outputs : Translate.Ev, Code.Ty -> Try(List({ alias : Str, value : Ast.Expr }), Str)
	outputs = |ev, ty| outputs_at(ev, ty, "").map_ok(|os| by_alias(os))

	## The expressions of a group key: a column, or a record or tuple of them.
	keys : Translate.Ev -> Try(List(Ast.Expr), Str)
	keys = |ev| match ev {
		S(e) | N(e) | K(e) => Ok([e])
		Rec(fs) => fs.map_try(|f| Translate.keys(f.v)).map_ok(|xs| xs.join_map(|x| x))
		Tup(items) => items.map_try(Translate.keys).map_ok(|xs| xs.join_map(|x| x))
		_ => Err("a group key must be columns or expressions, or a record or tuple of them")
	}

	## The expressions of an `ORDER BY` key, each with whether it may be absent:
	## a column, or a record or tuple of them.
	order_keys : Translate.Ev -> Try(List({ key : Ast.Expr, nullable : Bool }), Str)
	order_keys = |ev| match ev {
		S(e) | K(e) => Ok([{ key: e, nullable: Bool.False }])
		N(e) => Ok([{ key: e, nullable: Bool.True }])
		Rec(fs) => fs.map_try(|f| Translate.order_keys(f.v)).map_ok(|xs| xs.join_map(|x| x))
		Tup(items) => items.map_try(Translate.order_keys).map_ok(|xs| xs.join_map(|x| x))
		_ => Err("an ORDER BY key must be columns or expressions, or a record or tuple of them")
	}

	## Where an `ORDER BY` key's absent rows go. By default they come
	## first when ascending and last when descending, on every dialect (the
	## engines' own defaults differ); `NullsFirst` and `NullsLast` say so
	## explicitly. A key that is never absent has nothing to place, so it gets
	## no `NULLS` clause, whatever was asked.
	nulls_of : Bool, [Asc, Desc], [ByDirection, NullsFirst, NullsLast] -> [Default, First, Last]
	nulls_of = |nullable, direction, nulls_at| if !nullable {
		Default
	} else {
		match (nulls_at, direction) {
			(NullsFirst, _) => First
			(NullsLast, _) => Last
			(ByDirection, Asc) => First
			(ByDirection, Desc) => Last
		}
	}

	## The orderings of one key: its expressions, with their placement.
	orderings : Translate.Ev, [Asc, Desc], [ByDirection, NullsFirst, NullsLast] -> Try(List(Ast.Ordering), Str)
	orderings = |ev, direction, nulls_at| Translate.order_keys(ev).map_ok(|ks| ks.map(|k| { key: k.key, direction, nulls: Translate.nulls_of(k.nullable, direction, nulls_at) }))

	## Whether a value of type `ty` holds a `Dec` anywhere: in a record, a tuple
	## or a nullable value. A result with one has no form where `Dec` has none.
	has_dec : Code.Ty -> Bool
	has_dec = |ty| match ty {
		Dec => Bool.True
		Record(fields) => fields.any(|f| Translate.has_dec(f.ty))
		Tuple(items) => items.any(Translate.has_dec)
		Named(name, [inner, ..], _) if name == "Builtin.Try" => Translate.has_dec(inner)
		Named(_, _, backing) => Translate.has_dec(backing)
		_ => Bool.False
	}

	## One SQL expression, or the reason a value is not one.
	expr : Translate.Ev -> Try(Ast.Expr, Str)
	expr = |ev| match ev {
		S(e) | N(e) | K(e) => Ok(e)
		Row(r) => Ok(RowRef(r))
		TagV(name, []) => Ok(Literal(Text(name)))
		_ => Err("this value is not one SQL expression")
	}

	## Whether an expression holds a window function, which `WHERE` cannot read.
	has_window : Ast.Expr -> Bool
	has_window = |e| match e {
		Window(_) => Bool.True
		Not(x) | IsNull(x) => Translate.has_window(x)
		And(xs) | Or(xs) | Coalesce(xs) => xs.any(Translate.has_window)
		Compare(c) => Translate.has_window(c.left) or Translate.has_window(c.right)
		Arith(c) => Translate.has_window(c.left) or Translate.has_window(c.right)
		Case(c) => c.arms.any(|a| Translate.has_window(a.test) or Translate.has_window(a.value)) or (c.otherwise.map_ok(Translate.has_window) ?? Bool.False)
		Call(c) => c.args.any(Translate.has_window)
		Cast(c) => Translate.has_window(c.value)
		_ => Bool.False
	}

	## Whether an expression holds an aggregate, so that a filter over it is `HAVING`.
	has_aggregate : Ast.Expr -> Bool
	has_aggregate = |e| match e {
		Aggregate(_) => Bool.True
		Not(x) | IsNull(x) => Translate.has_aggregate(x)
		And(xs) | Or(xs) | Coalesce(xs) => xs.any(Translate.has_aggregate)
		Compare(c) => Translate.has_aggregate(c.left) or Translate.has_aggregate(c.right)
		Arith(c) => Translate.has_aggregate(c.left) or Translate.has_aggregate(c.right)
		Case(c) => c.arms.any(|a| Translate.has_aggregate(a.test) or Translate.has_aggregate(a.value)) or (c.otherwise.map_ok(Translate.has_aggregate) ?? Bool.False)
		Call(c) => c.args.any(Translate.has_aggregate)
		Cast(c) => Translate.has_aggregate(c.value)
		_ => Bool.False
	}

	## The SQL type of a Roc type that has a column form.
	sql_type : Code.Ty -> Try(Ast.SqlType, Str)
	sql_type = |ty| match ty {
		I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 => Ok(BigInt)
		F32 | F64 => Ok(Double)
		Dec => Ok(Numeric({ precision: 39, scale: 18 }))
		Bool => Ok(Boolean)
		Str => Ok(Text)
		ListOf(U8) => Ok(Bytes)
		Named(name, _, _) if name == "Builtin.Try" => Err("a nullable value has the type of what it holds")
		Named(_, _, backing) => Translate.sql_type(backing)
		# A union without payloads is its tag's name (05 §8.3).
		TagUnion(tags) if !tags.is_empty() and tags.all(|t| t.payloads.is_empty()) => Ok(Text)
		_ => Err("the type ${ty.name()} has no column form")
	}

	## `sql_type`, where a column type of the package, the dialect or a plugin
	## (`types`) is its SQL type. It is recognised by its type id, or by its
	## name where the compiler describes it from inside its own module or
	## where it is a builtin integer (`U128`).
	sql_type_in : Code.Ty, List(Translate.ColumnType) -> Try(Ast.SqlType, Str)
	sql_type_in = |ty, types| match ty {
		Abstract(name, id, _) =>
			match types.find_first(|m| m.type == id) {
				Ok(m) => Ok(m.sql_type)
				Err(_) => Err("the type ${name} has no column form: neither the package, the dialect nor a plugin of this database maps it")
			}
		Named(name, _, _) if name == "Builtin.Try" => Err("a nullable value has the type of what it holds")
		Named(name, _, backing) =>
			match types.find_first(|m| m.name == name) {
				Ok(m) => Ok(m.sql_type)
				Err(_) => Translate.sql_type_in(backing, types)
			}
		ListOf(U8) => Ok(Bytes)
		# A list column (03 R300, R361): an array of its item's type.
		ListOf(item) => Translate.sql_type_in(item, types).map_ok(|x| ArrayOf(x))
		# A builtin integer that may not fit a signed 64-bit column, which a plugin may map by name (27 R543).
		U64 | I128 | U128 =>
			match types.find_first(|m| m.name == ty.name()) {
				Ok(m) => Ok(m.sql_type)
				Err(_) => Translate.sql_type(ty)
			}
		_ => Translate.sql_type(ty)
	}

	## A table's row read under `alias` field by field, as a patch reads it: a
	## record of its columns, each nullable one (`?:` or `Try(a, [Null])`) as a
	## value that may be absent. A patch's result is then a record whose fields
	## are the row's columns, which `Translate.changes` compares with them.
	row_fields : Code.Ty, Str -> Translate.Ev
	row_fields = |ty, alias| match ty {
		Record(fields) =>
			Rec(
				fields.map(
					|f| {
						c = Column({ source: alias, name: f.name })
						nullable = match (f.presence, f.ty) {
							(Optional, _) => Bool.True
							(_, Named(n, _, _)) => n == "Builtin.Try"
							_ => Bool.False
						}
						{ name: f.name, v: if (nullable) N(c) else S(c) }
					},
				),
			)
		Named(_, _, backing) => Translate.row_fields(backing, alias)
		_ => Row({ alias, table: "" })
	}

	## A table's shape for plugin transforms: its columns, the
	## fields of its row type, and the ones that may be absent.
	shape_of : Str, Code.Ty -> { name : Str, columns : List(Str), nullable : List(Str) }
	shape_of = |name, ty| match ty {
		Record(fields) => {
			absent = |f| match (f.presence, f.ty) {
				(Optional, _) => Bool.True
				(_, Named(n, _, _)) => n == "Builtin.Try"
				_ => Bool.False
			}
			{ name, columns: fields.map(|f| f.name), nullable: fields.keep_if(absent).map(|f| f.name) }
		}
		Named(n, _, backing) if n != "Builtin.Try" => Translate.shape_of(name, backing)
		_ => { name, columns: [], nullable: [] }
	}

	## What a patch writes: each column of the row type `ty` whose
	## value in the patch's result is not the column itself, with that value.
	## A `?:` field the result leaves out is written NULL. Only changed fields
	## are written; a patch that changes none is refused.
	changes : Translate.Ev, Code.Ty, Str -> Try(List({ column : Str, value : Ast.Expr }), Str)
	changes = |result, ty, alias| match ty {
		Named(_, _, backing) => Translate.changes(result, backing, alias)
		Record(fields) =>
			match result {
				Rec(vals) => {
					var $out = []
					for f in fields {
						value = match vals.find_first(|v| v.name == f.name) {
							Ok(v) =>
								match v.v {
									# A captured list into a list column: one array parameter (03 R361).
									ListSlot(s) => Slot({ at: s.at, ty: ArrayOf(s.item) })
									other =>
										match Translate.expr(other) {
											Ok(e) => e
											Err(_) => return Err("the patch's value of `${f.name}` is not one SQL value")
										}
								}
							Err(_) =>
								match f.presence {
									Optional => Literal(Null)
									_ => return Err("the patch's result has no value for `${f.name}`")
								}
						}
						same = match value {
							Column(c) => c.source == alias and c.name == f.name
							_ => Bool.False
						}
						if !same {
							$out = $out.append({ column: f.name, value })
						}
					}
					if $out.is_empty() {
						Err("this patch changes no field, so it would write nothing; return the row with at least one field changed (`{ ..row, field: value }`)")
					} else {
						Ok($out)
					}
				}
				_ => Err("a patch must return the row as a record: `{ ..row, field: value }`")
			}
		_ => Err("a table's row must be a record")
	}

	## Renumbers the aliases of a statement that another chain built, before it
	## is nested in this one: its tables and derived tables become
	## `t<start>`, `t<start + 1>`, .., in order of appearance, so no alias of the
	## outer statement is reused inside it and a correlated reference cannot bind
	## to the wrong table. Returns the statement and the next free number.
	renumber : Ast.Stmt, U64 -> { stmt : Ast.Stmt, next : U64 }
	renumber = |s, start| {
		defined = aliases_stmt(s, [])
		var $map = []
		var $n = start
		for a in defined {
			if !$map.any(|m| m.from == a) {
				$map = $map.append({ from: a, to: "t${$n.to_str()}" })
				$n = $n + 1
			}
		}
		{ stmt: rename_stmt(s, $map), next: $n }
	}
}

# ---------------------------------------------------------------------------
# The walk. Private: `Translate.lowered` is the entry.

## Why a node has no SQL form, and which node to point at.
Fail : { why : Str, at : [Prim(Code.PrimId), Field(Str), DecLit, Capture(U32), Anywhere] }

Cx : { g : Code.Graph, env : Translate.Env, first : U64, params : List(Translate.Ev), defs : List({ id : U32, v : Translate.Ev }), depth : U64 }

fail : Str -> Fail
fail = |why| { why, at: Anywhere }

## The first node of the description that a failure names: the call of the
## refused function, or the read of the refused field. `Code.Tree` carries no
## node index (a change of the fork), so the node is found by what it is.
locate : Code.Graph, [Prim(Code.PrimId), Field(Str), DecLit, Capture(U32), Anywhere] -> Try({ row : U32, node : U32 }, [NotFound])
locate = |g, at| {
	matches = |n| match (at, n.op) {
		(Prim(id), Prim(p)) => p.id == id
		(Field(name), Field(f)) => f == name
		(Field(name), OptField(f)) => f == name
		(DecLit, Lit(Fixed(_))) => Bool.True
		(Capture(k), _) => n.args.contains(Input(k))
		_ => Bool.False
	}
	g.rows().fold_until(
		Err(NotFound),
		|acc, r| match r.nodes.find_first_index(matches) {
			Ok(i) => Break(Ok({ row: r.id, node: i.to_u32_wrap() }))
			Err(_) => Continue(acc)
		},
	)
}

tr : Cx, Code.Tree -> Try(Translate.Ev, Fail)
tr = |cx, t| match t {
	Param(k) =>
		match cx.params.get(k.to_u64()) {
			Ok(v) => Ok(v)
			Err(_) => Err(fail("this lambda takes more parameters than the builder gives it"))
		}
	Input(k) => slot(cx, k)
	Def(k) =>
		match cx.defs.find_first(|d| d.id == k) {
			Ok(d) => Ok(d.v)
			Err(_) => Err(fail("a local value the translator did not see defined"))
		}
	Block(b) => {
		var $inner = cx
		for d in b.defs {
			v = tr($inner, d.value)?
			$inner = { ..$inner, defs: $inner.defs.append({ id: d.id, v }) }
		}
		match b.end {
			Value([v]) => tr($inner, v)
			_ => Err(fail("a block that returns early, loops or branches has no SQL form"))
		}
	}
	Op(o) => op(cx, o.op, o.args, o.ty)
	Arg(_) | Out(_) => Err(fail("a loop or a value with several outputs has no SQL form"))
}

## A captured value: a placeholder of the value's SQL type.
slot : Cx, U32 -> Try(Translate.Ev, Fail)
slot = |cx, k| {
	match cx.env.stored {
		Err(what) => return Err({ why: "${what} is stored in the database and runs there with no parameters, so it cannot read a value that exists only when the program runs; write a literal or a top-level constant", at: Capture(k) })
		Ok(_) => {}
	}
	at = cx.first + k.to_u64()
	ty = match cx.g.slots().get(k.to_u64()) {
		Ok(found) => found
		Err(_) => return Err(fail("a captured value with no type"))
	}
	if Translate.has_dec(ty) {
		match cx.env.dec {
			Err(why) => return Err(fail("this captured value cannot be bound: ${why}"))
			Ok(_) => {}
		}
	}
	match ty {
		Named(name, [inner, ..], _) if name == "Builtin.Try" =>
			match Translate.sql_type_in(inner, cx.env.types) {
				Ok(t) => Ok(N(Slot({ at, ty: t })))
				Err(why) => Err(fail("this captured value cannot be bound: ${why}"))
			}
		ListOf(U8) => Ok(S(Slot({ at, ty: Bytes })))
		ListOf(item) =>
			match item {
				I8 | I16 | I32 | I64 | U8 | U16 | U32 | Str => Ok(ListSlot({ at, item: Translate.sql_type(item) ?? Text }))
				_ => Err(fail("a captured list of ${item.name()} cannot be bound as one parameter; lists of integers and of `Str` can"))
			}
		Record(_) | Tuple(_) => Err(fail("a captured record or tuple read whole has no SQL form; read its fields"))
		other =>
			match Translate.sql_type_in(other, cx.env.types) {
				Ok(t) => Ok(S(Slot({ at, ty: t })))
				Err(why) => Err(fail("this captured value cannot be bound: ${why}"))
			}
	}
}

evs : Cx, List(Code.Tree) -> Try(List(Translate.Ev), Fail)
evs = |cx, ts| {
	var $out = []
	for t in ts {
		$out = $out.append(tr(cx, t)?)
	}
	Ok($out)
}

ex : Translate.Ev -> Try(Ast.Expr, Fail)
ex = |v| Translate.expr(v).map_err(fail)

is_try : Code.Ty -> Bool
is_try = |ty| match ty {
	Named(name, _, _) => name == "Builtin.Try"
	_ => Bool.False
}

op : Cx, Code.Op, List(Code.Tree), Code.Ty -> Try(Translate.Ev, Fail)
op = |cx, o, args, ty| match o {
	Lit(Int(n, _)) => Ok(S(Literal(Int(n))))
	Lit(Str(s)) => Ok(S(Literal(Text(s))))
	Lit(Bool(b)) => Ok(S(Literal(Bool(b))))
	Lit(Frac(f, _)) => Ok(S(Literal(Float(f))))
	Lit(Fixed(d)) =>
		match cx.env.dec {
			Ok(_) => Ok(S(Literal(Dec(d))))
			Err(why) => Err({ why, at: DecLit })
		}
	Lit(Bytes(b)) => Ok(S(Literal(Bytes(b))))
	Lit(Numeral(_)) => Err(fail("a number literal of a type of your own has no SQL form"))
	Field(name) =>
		match args {
			[a] => {
				dec_read(cx, ty, name)?
				field(tr(cx, a)?, name, is_try(ty))
			}
			_ => Err(fail("a field read with no record"))
		}
	OptField(name) =>
		match args {
			[a] => {
				dec_read(cx, ty, name)?
				field(tr(cx, a)?, name, Bool.True)
			}
			_ => Err(fail("a field read with no record"))
		}
	Index(i) =>
		match args {
			[a] =>
				match tr(cx, a)? {
					Tup(items) =>
						match items.get(i) {
							Ok(v) => Ok(v)
							Err(_) => Err(fail("a tuple position out of range"))
						}
					_ => Err(fail("only a joined row has positions"))
				}
			_ => Err(fail("a tuple read with no tuple"))
		}
	Unwrap | Wrap(_) =>
		match args {
			[a] => tr(cx, a)
			_ => Err(fail("a nominal value with no backing"))
		}
	Payload("Ok", 0) =>
		match args {
			[a] =>
				match tr(cx, a)? {
					N(e) | K(e) => Ok(S(e))
					Opt(x) => Ok(x.v)
					other => Ok(other)
				}
			_ => Err(fail("a payload read with no value"))
		}
	Payload(_, _) => Err(fail("only the `Ok` of a nullable value has a SQL form"))
	Tag(name) => {
		vals = evs(cx, args)?
		match (name, vals) {
			("Ok", [S(e)]) => Ok(K(e))
			("Ok", [v]) => Ok(v)
			("Err", [TagV("Null", [])]) => Ok(N(Literal(Null)))
			("Err", _) => Err(fail("only `Err(Null)` has a SQL form: it is NULL"))
			_ => Ok(TagV(name, vals))
		}
	}
	Record(names) => {
		vals = evs(cx, args)?
		Ok(Rec(names.map_with_index(|n, i| { name: n, v: vals.get(i) ?? Witness })))
	}
	Tuple => Ok(Tup(evs(cx, args)?))
	List => Ok(ListLit(evs(cx, args)?))
	Closure(r) => Ok(Fn({ row: r, caps: evs(cx, args)? }))
	Call(r) => tr({ ..cx, params: evs(cx, args)?, defs: [] }, cx.g.to_tree(r))
	And(_) => logic(cx, args, Bool.True)
	Or(_) => logic(cx, args, Bool.False)
	Switch(sw) => switch(cx, sw.arms.map(|a| a.key), args)
	Prim(p) => prim(cx, p, args, ty)
	Item => Err(fail("reading a list item by index has no SQL form"))
	ForRange(_) | ForList(_) | Loop(_) => Err(fail("a loop has no SQL form; use `map`, `keep_if`, `any` or an aggregate"))
	Lambda(_) => Err(fail("a lambda value has no SQL form here"))
	Crash => Err(fail("`crash` has no SQL form"))
	Derived(name, _) => Err(fail("the derived `${name}` has no SQL form"))
}

## A read of a `Dec` field where the dialect has no form for `Dec`.
dec_read : Cx, Code.Ty, Str -> Try({}, Fail)
dec_read = |cx, ty, name| match cx.env.dec {
	Err(why) if Translate.has_dec(ty) => Err({ why, at: Field(name) })
	_ => Ok({})
}

logic : Cx, List(Code.Tree), Bool -> Try(Translate.Ev, Fail)
logic = |cx, args, is_and| {
	var $es = []
	for a in args {
		$es = $es.append(ex(tr(cx, a)?)?)
	}
	Ok(S(if (is_and) And($es) else Or($es)))
}

field : Translate.Ev, Str, Bool -> Try(Translate.Ev, Fail)
field = |ev, name, nullable| match ev {
	Row(r) => {
		c = Column({ source: r.alias, name })
		Ok(if (nullable) N(c) else S(c))
	}
	Rec(fs) =>
		match fs.find_first(|f| f.name == name) {
			Ok(f) => Ok(f.v)
			Err(_) => Err({ why: "this record has no field ${name}", at: Field(name) })
		}
	Opt(_) => Err({ why: "an outer-joined row may be absent: read it through `map_ok`, `is_ok` or a `match` on its `Ok`", at: Field(name) })
	_ => Err({ why: "this value has no field ${name} in SQL", at: Field(name) })
}

nullish : Translate.Ev -> Bool
nullish = |v| match v {
	N(_) => Bool.True
	_ => Bool.False
}

## A `match` or `if`. Two shapes have a SQL form: a `Try` matched on `Ok` and
## `Err` (also `??`), and a `Bool`.
switch : Cx, List(Code.Key), List(Code.Tree) -> Try(Translate.Ev, Fail)
switch = |cx, keys, args| match (keys, args) {
	([Tag("Err"), Tag("Ok")], [scrutinee, on_err, on_ok]) => {
		v = tr(cx, scrutinee)?
		test = match v {
			N(e) => Not(IsNull(e))
			Opt(o) => o.present
			K(_) | S(_) => Literal(Bool(Bool.True))
			_ => return Err(fail("this `match` has no SQL form: its value is not a nullable column"))
		}
		a = tr(cx, on_ok)?
		b = tr(cx, on_err)?
		match (a, b) {
			(Rec(_), Rec(_)) => return merged(test, a, b, v)
			_ => {}
		}
		x = ex(a)?
		y = ex(b)?
		result = match (v, a) {
			(N(e), _) if e == x => Coalesce([e, y])
			_ => Case({ arms: [{ test, value: x }], otherwise: Ok(y) })
		}
		Ok(if (nullish(a) or nullish(b)) N(result) else S(result))
	}
	([Lit(Bool(_)), Lit(Bool(_))], [scrutinee, on_false, on_true]) => {
		test = ex(tr(cx, scrutinee)?)?
		a = tr(cx, on_true)?
		b = tr(cx, on_false)?
		match (a, b) {
			(Rec(_), Rec(_)) => merged(test, a, b, S(test))
			(S(Literal(Bool(t))), S(Literal(Bool(f)))) if t and !f => Ok(S(test))
			(S(Literal(Bool(t))), S(Literal(Bool(f)))) if !t and f => Ok(S(Not(test)))
			_ => {
				result = Case({ arms: [{ test, value: ex(a)? }], otherwise: Ok(ex(b)?) })
				Ok(if (nullish(a) or nullish(b)) N(result) else S(result))
			}
		}
	}
	_ => Err(fail("this `match` has no SQL form: only a `Bool` and a nullable value's `Ok` and `Err` can be matched"))
}

## Two values that are the same SQL expression, both present or both nullable.
same_value : Translate.Ev, Translate.Ev -> Bool
same_value = |a, b| match (a, b) {
	(S(x), S(y)) | (N(x), N(y)) | (K(x), K(y)) => x == y
	(TagV(x, []), TagV(y, [])) => x == y
	_ => Bool.False
}

## Two records, one per branch of a `match` or an `if` whose test is `test`:
## one record whose fields branch where the branches differ. A record update
## of a row with `?:` fields arrives this way: Roc copies an optional field by
## matching on it (`Ok(x)` keeps `x`, `Err(_)` leaves it out), which is the
## column itself. A field one branch leaves out is absent there: NULL.
merged : Ast.Expr, Translate.Ev, Translate.Ev, Translate.Ev -> Try(Translate.Ev, Fail)
merged = |test, yes, no, scrutinee| match (yes, no) {
	(Rec(xs), Rec(ys)) => {
		var $names = xs.map(|f| f.name)
		for f in ys {
			if !$names.contains(f.name) {
				$names = $names.append(f.name)
			}
		}
		var $out = []
		for name in $names {
			x = xs.find_first(|f| f.name == name).map_ok(|f| f.v)
			y = ys.find_first(|f| f.name == name).map_ok(|f| f.v)
			v = match (x, y, scrutinee) {
				# `Ok(c) => { .., f: c }` and `Err(_) => { .. }` with `f` left out:
				# the optional column `c` itself.
				(Ok(S(e)), Err(_), N(c)) if e == c => N(c)
				(Ok(K(e)), Err(_), N(c)) if e == c => N(c)
				(Ok(p), Ok(q), _) if same_value(p, q) => p
				(Ok(Rec(_)), Ok(Rec(_)), _) => merged(test, x ?? Witness, y ?? Witness, scrutinee)?
				_ => {
					p = x ?? N(Literal(Null))
					q = y ?? N(Literal(Null))
					e = Case({ arms: [{ test, value: ex(p)? }], otherwise: Ok(ex(q)?) })
					if (nullish(p) or nullish(q)) N(e) else S(e)
				}
			}
			$out = $out.append({ name, v })
		}
		Ok(Rec($out))
	}
	_ => Err(fail("both branches must be records"))
}

apply : Cx, Translate.Ev, List(Translate.Ev) -> Try(Translate.Ev, Fail)
apply = |cx, f, args| match f {
	Fn(c) => tr({ ..cx, params: c.caps.concat(args), defs: [] }, cx.g.to_tree(c.row))
	_ => Err(fail("only a lambda written at the call can be applied here"))
}

prim : Cx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, List(Code.Tree), Code.Ty -> Try(Translate.Ev, Fail)
prim = |cx, p, args, ty| match cx.env.refused.find_first(|x| x.prim == p.id) {
	Ok(x) => Err({ why: "`${p.owner}.${p.method}` has no exact form on ${cx.env.dialect}: ${x.why}", at: Prim(p.id) })
	Err(_) => known(cx, p, args, ty)
}

## A function the dialect does not refuse: a form of `prims`, or a plugin's.
known : Cx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, List(Code.Tree), Code.Ty -> Try(Translate.Ev, Fail)
known = |cx, p, args, ty| match cx.env.prims.find_first(|e| e.prim == p.id) {
	Ok(entry) => {
		vals = evs(cx, args)?
		match form(cx, entry.form, vals, ty) {
			Ok(v) => Ok(v)
			Err(f) =>
				match f.at {
					Anywhere => Err({ why: "`${p.owner}.${p.method}`: ${f.why}", at: Prim(p.id) })
					_ => Err(f)
				}
		}
	}
	Err(_) =>
		match cx.env.functions.find_first(|f| f.prim == p.id) {
			Ok(f) => plugin_call(cx, p, f, args, ty)
			Err(_) => Err({ why: "`${p.owner}.${p.method}` has no SQL form", at: Prim(p.id) })
		}
}

## A plugin function: its arguments translated, the `Sql.Scope`
## witness left out and a whole row passed as `RowRef`, then the plugin's
## lowering. A result of type `Try(a, [Null])` may be absent.
plugin_call : Cx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, Translate.Function, List(Code.Tree), Code.Ty -> Try(Translate.Ev, Fail)
plugin_call = |cx, p, f, args, ty| {
	vals = evs(cx, args)?
	var $args = []
	var $nullable = []
	for v in vals {
		match v {
			Witness => {}
			Row(r) => {
				$args = $args.append(RowRef({ alias: r.alias, table: r.table }))
				$nullable = $nullable.append(Bool.False)
			}
			N(e) => {
				$args = $args.append(e)
				$nullable = $nullable.append(Bool.True)
			}
			other => {
				e = match ex(other) {
					Ok(x) => x
					Err(why) => return Err({ why: "`${p.owner}.${p.method}`: ${why.why}", at: Prim(p.id) })
				}
				$args = $args.append(e)
				$nullable = $nullable.append(Bool.False)
			}
		}
	}
	match (f.lower)({ args: $args, nullable: $nullable, result: ty }) {
		Ok(e) => if (is_try(ty)) Ok(N(e)) else Ok(S(e))
		Err(why) => Err({ why: "`${p.owner}.${p.method}`: ${why}", at: Prim(p.id) })
	}
}

## `a == b` keeps Roc's meaning (03 U7): two present values, `Eq`; one
## nullable, `MaybeEq`, which null lowering makes `=` or null-safe by polarity;
## two nullable, the null-safe `Same`.
equal : Translate.Ev, Translate.Ev -> Try(Translate.Ev, Fail)
equal = |a, b| {
	x = ex(a)?
	y = ex(b)?
	o = if (nullish(a) and nullish(b)) Same else if (nullish(a) or nullish(b)) MaybeEq else Eq
	Ok(S(Compare({ op: o, left: x, right: y })))
}

required : Translate.Ev -> Try(Ast.Expr, Fail)
required = |v| match v {
	S(e) | K(e) => Ok(e)
	N(_) => Err(fail("this operand may be absent here; unwrap it with `??` or a `match` first"))
	_ => ex(v)
}

is_int : Code.Ty -> Bool
is_int = |t| match t {
	I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 => Bool.True
	_ => Bool.False
}

## `COALESCE(CAST(SUM(x) AS T), 0)`: Roc's sum of nothing is 0, and the engines
## give `SUM` different result types. The cast follows the Roc type:
## `BIGINT` for an integer, `DOUBLE PRECISION` for a float, `NUMERIC` for a `Dec`.
summed : Ast.Expr, Code.Ty -> Try(Ast.Expr, Fail)
summed = |agg, ty| {
	to = Translate.sql_type(ty).map_err(fail)?
	zero = if (is_int(ty)) Literal(Int(0)) else Literal(Float(0))
	Ok(Coalesce([Cast({ value: agg, to }), zero]))
}

sub_select : { schema : Str, name : Str }, Str, List({ alias : Str, value : Ast.Expr }), List(Ast.Expr) -> Ast.Stmt
sub_select = |t, alias, outs, filters| Select({ ..Ast.select, outputs: outs, source: Ok(Table({ schema: t.schema, name: t.name, alias })), filter: conj(filters) })

conj : List(Ast.Expr) -> Try(Ast.Expr, [None])
conj = |xs| match xs {
	[] => Err(None)
	[one] => Ok(one)
	many => Ok(And(many))
}

## An aggregate over a list: a group's rows, or a subquery of another table.
over_list : Translate.Ev, Str, List(Ast.Expr), Bool, (Ast.Expr -> Try(Ast.Expr, Fail)) -> Try(Ast.Expr, Fail)
over_list = |list, name, args, distinct, finish| match list {
	L(l) => {
		agg = |fs| Aggregate({ name, args, distinct, filter: conj(fs) })
		match l.kind {
			Group => finish(agg(l.filters))
			Sub(table) => finish(Scalar(sub_select(table, l.alias, [{ alias: "value", value: agg([]) }], l.filters)))
		}
	}
	_ => Err(fail("this needs the rows of a group or of a table"))
}

## Over a subquery the aggregate is inside the scalar subquery, so `finish`
## wraps the subquery; over a group it wraps the aggregate.
item_of : Translate.Ev -> Try(Ast.Expr, Fail)
item_of = |list| match list {
	L(l) => ex(l.item)
	_ => Err(fail("this needs the rows of a group or of a table"))
}

## The forms of the builtins and of `Sql`'s functions.
form : Cx, Builtins.Form, List(Translate.Ev), Code.Ty -> Try(Translate.Ev, Fail)
form = |cx, which, vals, ty| match (which, vals) {
	(Lt, [a, b]) => Ok(S(Compare({ op: Lt, left: required(a)?, right: required(b)? })))
	(Le, [a, b]) => Ok(S(Compare({ op: Le, left: required(a)?, right: required(b)? })))
	(Gt, [a, b]) => Ok(S(Compare({ op: Lt, left: required(b)?, right: required(a)? })))
	(Ge, [a, b]) => Ok(S(Compare({ op: Le, left: required(b)?, right: required(a)? })))
	(Eq, [a, b]) => equal(a, b)
	(Not, [a]) => Ok(S(Not(required(a)?)))
	(Add, [a, b]) => Ok(S(Arith({ op: Add, left: required(a)?, right: required(b)? })))
	(Sub, [a, b]) => Ok(S(Arith({ op: Sub, left: required(a)?, right: required(b)? })))
	(Mul, [a, b]) => Ok(S(Arith({ op: Mul, left: required(a)?, right: required(b)? })))
	(Neg, [a]) => Ok(S(Arith({ op: Sub, left: Literal(Int(0)), right: required(a)? })))
	(ToFloat, [a]) => Ok(S(Cast({ value: required(a)?, to: Double })))
	(Concat, parts) => {
		var $es = []
		for p in parts {
			$es = $es.append(required(p)?)
		}
		Ok(S(Call({ name: "||", args: $es, distinct: Bool.False })))
	}
	# Never `LIKE`, whose `%` and `_` are patterns (05 §8.5). Lengths are in
	# characters on both engines, so the prefix compares whole characters.
	(StartsWith, [s, p]) => {
		x = required(s)?
		y = required(p)?
		Ok(S(Compare({ op: Eq, left: Call({ name: "substr", args: [x, Literal(Int(1)), Call({ name: "length", args: [y], distinct: Bool.False })], distinct: Bool.False }), right: y })))
	}
	# `right(s, n)`; SQLite has no `right`, and its compiler writes `substr(s, -n)`,
	# which for n = 0 is the whole string: hence the guard for the empty suffix.
	(EndsWith, [s, p]) => {
		x = required(s)?
		y = required(p)?
		n = Call({ name: "length", args: [y], distinct: Bool.False })
		Ok(S(Or([Compare({ op: Eq, left: n, right: Literal(Int(0)) }), Compare({ op: Eq, left: Call({ name: "right", args: [x, n], distinct: Bool.False }), right: y })])))
	}
	# `strpos(s, p)`, a search, never `LIKE` (05 §8.5): `instr` on SQLite and
	# MySQL, `CHARINDEX` on SQL Server, which gives 0 for the empty needle where
	# Roc and the other engines find it (the dialect guards it).
	(StrContains, [s, p]) => Ok(S(Compare({ op: Lt, left: Literal(Int(0)), right: Call({ name: "strpos", args: [required(s)?, required(p)?], distinct: Bool.False }) })))
	# `octet_length`; SQLite (before 3.43) writes `length(CAST(s AS BLOB))`.
	(ByteLen, [s]) => Ok(S(Call({ name: "octet_length", args: [required(s)?], distinct: Bool.False })))
	(StrIsEmpty, [s]) => Ok(S(Compare({ op: Eq, left: required(s)?, right: Literal(Text("")) })))
	(AsciiCase(to), [s]) => Ok(S(ascii_case(required(s)?, to)))
	(CaselessEq, [a, b]) => Ok(S(Compare({ op: Eq, left: ascii_case(required(a)?, Lower), right: ascii_case(required(b)?, Lower) })))
	# The witness only steers the type checker: no value reaches SQL.
	(Now, [_]) => Ok(S(Keyword(CurrentTimestamp)))
	(IsOk, [v]) =>
		match v {
			N(e) => Ok(S(Not(IsNull(e))))
			K(_) => Ok(S(Literal(Bool(Bool.True))))
			Opt(o) => Ok(S(o.present))
			_ => Err(fail("`is_ok` needs a nullable value"))
		}
	(IsErr, [v]) =>
		match v {
			N(e) => Ok(S(IsNull(e)))
			K(_) => Ok(S(Literal(Bool(Bool.False))))
			Opt(o) => Ok(S(Not(o.present)))
			_ => Err(fail("`is_err` needs a nullable value"))
		}
	(MapOk, [v, f]) =>
		match v {
			# Absent stays absent whatever the function does with its argument: a
			# constant, or a predicate that SQL Server turns into a `BIT` with
			# `ELSE 0` (03 R114), would give a value for `NULL` (R211).
			N(e) => ex(apply(cx, f, [S(e)])?).map_ok(|x| N(Case({ arms: [{ test: Not(IsNull(e)), value: x }], otherwise: Err(None) })))
			K(e) => ex(apply(cx, f, [S(e)])?).map_ok(|x| K(x))
			Opt(o) =>
				match apply(cx, f, [o.v])? {
					S(e) | N(e) => Ok(N(Case({ arms: [{ test: o.present, value: e }], otherwise: Err(None) })))
					K(e) => Ok(N(Case({ arms: [{ test: o.present, value: e }], otherwise: Err(None) })))
					other => Ok(Opt({ present: o.present, v: other }))
				}
			_ => Err(fail("`map_ok` needs a nullable value"))
		}
	(Contains, [list, x]) =>
		match list {
			# A captured list is one array parameter; its items are never absent,
			# and `x` must not be either, so the test is never NULL and is
			# correct under any polarity (07 F-1.10).
			ListSlot(s) =>
				match x {
					S(e) | K(e) => Ok(S(InSlot({ value: e, at: s.at, item: s.item })))
					_ => Err(fail("`contains` of a value that may be absent in a captured list has no SQL form"))
				}
			ListLit(items) => {
				var $es = []
				for i in items {
					$es = $es.append(required(i)?)
				}
				Ok(S(InList({ value: required(x)?, items: $es })))
			}
			L(l) =>
				match l.kind {
					Sub(table) => {
						item = ex(l.item)?
						v = ex(x)?
						# Both present: `IN`, which an index can serve. Otherwise Roc's
						# `==` decides membership, so two absent values are equal:
						# `EXISTS` with the null-safe comparison, never NULL (07 F-1.10).
						if nullish(x) or nullish(l.item) {
							Ok(S(Exists(sub_select(table, l.alias, [{ alias: "value", value: Literal(Int(1)) }], l.filters.append(Compare({ op: Same, left: item, right: v }))))))
						} else {
							Ok(S(InQuery({ value: v, body: sub_select(table, l.alias, [{ alias: "value", value: item }], l.filters) })))
						}
					}
					Group => Err(fail("`contains` over the rows of a group has no SQL form"))
				}
			_ => Err(fail("`contains` needs a captured list, a literal list or the rows of a table"))
		}
	(Len, [L(l)]) =>
		match l.kind {
			Group => Ok(S(Aggregate({ name: "count", args: [], distinct: Bool.False, filter: conj(l.filters) })))
			Sub(t) => Ok(S(Scalar(sub_select(t, l.alias, [{ alias: "value", value: Aggregate({ name: "count", args: [], distinct: Bool.False, filter: Err(None) }) }], l.filters))))
		}
	(Sum, [list]) => {
		x = item_of(list)?
		over_list(list, "sum", [x], Bool.False, |e| summed(e, ty)).map_ok(|e| S(e))
	}
	(Map, [L(l), f]) => apply({ ..cx, depth: cx.depth + 1 }, f, [l.item]).map_ok(|v| L({ ..l, item: v }))
	(KeepIf, [L(l), f]) => {
		e = ex(apply({ ..cx, depth: cx.depth + 1 }, f, [l.item])?)?
		Ok(L({ ..l, filters: l.filters.append(e) }))
	}
	(Any, [L(l), f]) => {
		e = ex(apply({ ..cx, depth: cx.depth + 1 }, f, [l.item])?)?
		match l.kind {
			Sub(t) => Ok(S(Exists(sub_select(t, l.alias, [{ alias: "value", value: Literal(Int(1)) }], l.filters.append(e)))))
			Group => Ok(S(Compare({ op: Lt, left: Literal(Int(0)), right: Aggregate({ name: "count", args: [], distinct: Bool.False, filter: conj(l.filters.append(e)) }) })))
		}
	}
	# Roc's sort is stable, so the last `sort_by` gives the first key (03 R252).
	(SortBy(dir), [L(l), f]) => {
		key = apply({ ..cx, depth: cx.depth + 1 }, f, [l.item])?
		os = Translate.orderings(key, dir, ByDirection).map_err(fail)?
		Ok(L({ ..l, order: os.concat(l.order) }))
	}
	(IsEmpty, [L(l)]) =>
		match l.kind {
			Sub(t) => Ok(S(Not(Exists(sub_select(t, l.alias, [{ alias: "value", value: Literal(Int(1)) }], l.filters)))))
			Group => Ok(S(Literal(Bool(Bool.False))))
		}
	(TableName, [S(Literal(Text(name)))]) => Ok(TableName({ schema: "", name }))
	# `Sql.table_in(schema, name)`.
	(TableName, [S(Literal(Text(schema))), S(Literal(Text(name)))]) => Ok(TableName({ schema, name }))
	# The second argument is the `Sql.Scope` witness that ties the table to the
	# outer query's database (03 R6); it only steers the type checker.
	(Rows, [TableName(t), _]) => {
		alias = "s${cx.depth.to_str()}"
		Ok(L({ kind: Sub(t), alias, item: Row({ alias, table: t.name }), filters: [], order: [] }))
	}
	(Null, [v]) => Ok(v)
	(Aggregate(kind), [list]) => {
		x = item_of(list)?
		match kind {
			Max => over_list(list, "max", [x], Bool.False, |e| Ok(e)).map_ok(|e| N(e))
			Min => over_list(list, "min", [x], Bool.False, |e| Ok(e)).map_ok(|e| N(e))
			Avg => over_list(list, "avg", [x], Bool.False, |e| Ok(Cast({ value: e, to: Double }))).map_ok(|e| N(e))
			CountDistinct => over_list(list, "count", [x], Bool.True, |e| Ok(e)).map_ok(|e| S(e))
		}
	}
	(Over, [_]) => Ok(OverV({ base: Err(None), partition: [], order_by: [], frame: Err(None) }))
	(Partition, [OverV(o), k]) => Ok(OverV({ ..o, partition: o.partition.concat(Translate.keys(k).map_err(fail)?) }))
	(OrderBy(dir), [OverV(o), k]) => Ok(OverV({ ..o, order_by: o.order_by.concat(Translate.orderings(k, dir, ByDirection).map_err(fail)?) }))
	(OrderByNulls(dir), [OverV(o), k, p]) => Ok(OverV({ ..o, order_by: o.order_by.concat(Translate.orderings(k, dir, placement(p)?).map_err(fail)?) }))
	(Frame(units), [OverV(o), a, b]) => Ok(OverV({ ..o, frame: Ok({ units, start: bound(a)?, end: bound(b)?, exclude: NoOthers }) }))
	(ExcludeTies, [OverV(o)]) =>
		match o.frame {
			Ok(fr) => Ok(OverV({ ..o, frame: Ok({ ..fr, exclude: Ties }) }))
			Err(_) => Err(fail("EXCLUDE TIES needs a frame: call `rows_between`, `range_between` or `groups_between` first"))
		}
	(Window(w), [_, OverV(o)]) if !w.takes_value => window(w.name, [], o, w.nullable)
	(Window(w), [_, OverV(o), v]) if w.takes_value => window(w.name, [ex(v)?], o, w.nullable)
	(SumOver, [_, OverV(o), v]) => summed(Window({ call: Call({ name: "sum", args: [ex(v)?], distinct: Bool.False }), over: o }), ty).map_ok(|e| S(e))
	_ => Err(fail("this call has no SQL form with these arguments"))
}

## `translate(s, 'AB..Z', 'ab..z')`: only the 26 ASCII letters change, as in
## Roc, whatever the engine's locale. SQLite and MySQL, which have
## no `translate`, write it as nested `REPLACE`s.
ascii_case : Ast.Expr, [Lower, Upper] -> Ast.Expr
ascii_case = |s, to| {
	upper = Literal(Text("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
	lower = Literal(Text("abcdefghijklmnopqrstuvwxyz"))
	match to {
		Lower => Call({ name: "translate", args: [s, upper, lower], distinct: Bool.False })
		Upper => Call({ name: "translate", args: [s, lower, upper], distinct: Bool.False })
	}
}

window : Str, List(Ast.Expr), Ast.WindowSpec, Bool -> Try(Translate.Ev, Fail)
window = |name, args, spec, nullable| {
	# `count` with no value is an aggregate: PostgreSQL needs `count(*)`.
	call = if (name == "count") Aggregate({ name, args, distinct: Bool.False, filter: Err(None) }) else Call({ name, args, distinct: Bool.False })
	e = Window({ call, over: spec })
	Ok(if (nullable) N(e) else S(e))
}

placement : Translate.Ev -> Try([ByDirection, NullsFirst, NullsLast], Fail)
placement = |v| match v {
	TagV("NullsFirst", []) => Ok(NullsFirst)
	TagV("NullsLast", []) => Ok(NullsLast)
	_ => Err(fail("the placement of absent values must be written at the call: `NullsFirst` or `NullsLast`"))
}

bound : Translate.Ev -> Try(Ast.Bound, Fail)
bound = |v| match v {
	TagV("UnboundedPreceding", []) => Ok(UnboundedPreceding)
	TagV("UnboundedFollowing", []) => Ok(UnboundedFollowing)
	TagV("Current", []) => Ok(Current)
	TagV("Preceding", [n]) => Ok(Preceding(required(n)?))
	TagV("Following", [n]) => Ok(Following(required(n)?))
	_ => Err(fail("a frame bound must be written at the call, such as `Preceding(1)`"))
}

## The output columns of a value of type `ty`, named by path from `prefix`.
outputs_at : Translate.Ev, Code.Ty, Str -> Try(List({ alias : Str, value : Ast.Expr }), Str)
outputs_at = |ev, ty, prefix| {
	name = if (prefix == "") "value" else prefix.drop_suffix(".")
	match (ev, ty) {
		(_, Named(n, [inner, ..], _)) if n == "Builtin.Try" =>
			match ev {
				Opt(o) => {
					rest = outputs_at(o.v, inner, prefix)?
					Ok(rest.append({ alias: "${prefix}__present", value: Case({ arms: [{ test: o.present, value: Literal(Int(1)) }], otherwise: Err(None) }) }))
				}
				S(e) | N(e) | K(e) => Ok([{ alias: name, value: e }])
				_ => Err("this nullable result has no column form")
			}
		(_, Named(_, _, backing)) => outputs_at(ev, backing, prefix)
		(Row(r), Record(fields)) => Ok(fields.map(|f| { alias: "${prefix}${f.name}", value: Column({ source: r.alias, name: f.name }) }))
		(Rec(fs), Record(fields)) => {
			var $out = []
			for f in fields {
				match fs.find_first(|x| x.name == f.name) {
					Ok(x) => {
						$out = $out.concat(outputs_at(x.v, f.ty, "${prefix}${f.name}.")?)
					}
					# A `?:` field the result leaves out has no column (an
					# `insert_from` query's result type is the insert type).
					Err(_) =>
						match f.presence {
							Optional => {}
							_ => return Err("the result has no value for ${f.name}")
						}
				}
			}
			Ok($out)
		}
		(Tup(items), Tuple(tys)) => {
			var $out = []
			var $i = 0
			for it in items {
				match tys.get($i) {
					Ok(t) => {
						$out = $out.concat(outputs_at(it, t, "${prefix}${$i.to_str()}.")?)
					}
					Err(_) => return Err("a tuple of the wrong size")
				}
				$i = $i + 1
			}
			Ok($out)
		}
		(S(e), _) | (N(e), _) | (K(e), _) => Ok([{ alias: name, value: e }])
		# A tag of a union without payloads is its name (05 §8.3).
		(TagV(tag, []), _) => Ok([{ alias: name, value: Literal(Text(tag)) }])
		(Opt(_), _) => Err("an outer-joined row in the result must have the type `Try(row, [Null])`")
		(L(l), ListOf(item)) => nested_list(l, item, name)
		_ => Err("this result has no column form: a result is a record, a tuple or a value of columns")
	}
}

## A nested list: another table's rows read whole into a field of
## the result, `t.rows(s).keep_if(..).sort_by(..).map(..)`. Its column is
## `json_list` of a subquery that selects the element's columns, each named by
## its path as `outputs` names them, in the order of `sort_by`; each dialect
## writes it as one JSON array of objects, `[]` when no row matches
## (`Dialect.json_list`), and `Decode` reads it back.
nested_list : { kind : [Group, Sub({ schema : Str, name : Str })], alias : Str, item : Translate.Ev, filters : List(Ast.Expr), order : List(Ast.Ordering) }, Code.Ty, Str -> Try(List({ alias : Str, value : Ast.Expr }), Str)
nested_list = |l, item, name| match l.kind {
	Group => Err("a nested list has no form over the rows of a group; read another table's rows with `t.rows(s)` in `select_with`")
	Sub(table) => {
		element_ok(item)?
		cols = outputs_at(l.item, item, "")?
		inner = Select({ ..Ast.select, outputs: by_alias(cols), source: Ok(Table({ schema: table.schema, name: table.name, alias: l.alias })), filter: conj(l.filters), order_by: l.order })
		Ok([{ alias: name, value: Call({ name: "json_list", args: [Scalar(inner)], distinct: Bool.False }) }])
	}
}

## The element types of a nested list: the values every engine
## writes into JSON in a form that reads back exactly. One of them, or a
## record or a tuple of them; each may be nullable.
element_ok : Code.Ty -> Try({}, Str)
element_ok = |ty| match ty {
	I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 | F32 | F64 | Bool | Str => Ok({})
	TagUnion(tags) if !tags.is_empty() and tags.all(|t| t.payloads.is_empty()) => Ok({})
	Record(fields) => fields.map_try(|f| element_ok(f.ty)).map_ok(|_| {})
	Tuple(items) => items.map_try(element_ok).map_ok(|_| {})
	Named(n, [inner, ..], _) if n == "Builtin.Try" =>
		match inner {
			Record(_) | Tuple(_) | Named(_, _, Record(_)) => Err("a nullable record in a nested list has no form; make its fields nullable instead")
			_ => element_ok(inner)
		}
	ListOf(U8) => Err("bytes (`List(U8)`) in a nested list have no form: each engine writes them into JSON its own way; read them with a second query")
	ListOf(_) => Err("a nested list inside a nested list has no form; read the inner rows with a second query and put them together in Roc (`Sql.group_children`)")
	Dec => Err("a `Dec` in a nested list has no form: the engines write it into JSON as a number, which does not keep its digits; read it with a second query, or store an `I64` in fixed units")
	Abstract(name, _, _) => Err("the column type ${name} in a nested list has no form yet: the engines write it into JSON in different forms; read it with a second query")
	# A typed key is its stored value (26 R514).
	Named(n, _, backing) if n == "Sql.Keyed" => element_ok(backing)
	Named(n, _, backing) =>
		match backing {
			Record(_) | Tuple(_) | TagUnion(_) => element_ok(backing)
			_ => Err("the column type ${n} in a nested list has no form yet: the engines write it into JSON in different forms; read it with a second query")
		}
	_ => Err("the type ${ty.name()} has no form in a nested list")
}

## Output columns sorted by their alias, in byte order (a loop sort).
by_alias : List({ alias : Str, value : Ast.Expr }) -> List({ alias : Str, value : Ast.Expr })
by_alias = |cols| Sort.by_text(cols, cols.map(|c| c.alias))

# ---------------------------------------------------------------------------
# Alias renumbering. First-order walks: no function is passed down (08 §7).

aliases_stmt : Ast.Stmt, List(Str) -> List(Str)
aliases_stmt = |s, acc| match s {
	Select(q) => {
		var $a = acc
		for c in q.ctes {
			$a = aliases_stmt(c.body, $a)
		}
		$a = match q.source {
			Ok(src) => aliases_source(src, $a)
			Err(_) => $a
		}
		for o in q.outputs {
			$a = aliases_expr(o.value, $a)
		}
		$a = aliases_opt(q.filter, $a)
		$a = aliases_opt(q.having, $a)
		for k in q.group_by {
			$a = aliases_expr(k, $a)
		}
		for o in q.order_by {
			$a = aliases_expr(o.key, $a)
		}
		$a
	}
	Compound(c) => aliases_stmt(c.right, aliases_stmt(c.left, acc))
	_ => acc
}

aliases_opt : Try(Ast.Expr, [None]), List(Str) -> List(Str)
aliases_opt = |o, acc| match o {
	Ok(e) => aliases_expr(e, acc)
	Err(_) => acc
}

aliases_source : Ast.Source, List(Str) -> List(Str)
aliases_source = |s, acc| match s {
	Table(t) => acc.append(t.alias)
	Derived(d) => aliases_stmt(d.body, acc).append(d.alias)
	Join(j) => {
		both = aliases_source(j.right, aliases_source(j.left, acc))
		match j.on {
			On(e) => aliases_expr(e, both)
			_ => both
		}
	}
	Ext(x) => acc.append(x.alias)
}

aliases_list : List(Ast.Expr), List(Str) -> List(Str)
aliases_list = |xs, acc| {
	var $a = acc
	for x in xs {
		$a = aliases_expr(x, $a)
	}
	$a
}

aliases_expr : Ast.Expr, List(Str) -> List(Str)
aliases_expr = |e, acc| match e {
	Exists(s) | Scalar(s) => aliases_stmt(s, acc)
	InQuery(i) => aliases_stmt(i.body, aliases_expr(i.value, acc))
	Not(x) | IsNull(x) => aliases_expr(x, acc)
	And(xs) | Or(xs) | Coalesce(xs) => aliases_list(xs, acc)
	Compare(c) => aliases_expr(c.right, aliases_expr(c.left, acc))
	Arith(c) => aliases_expr(c.right, aliases_expr(c.left, acc))
	Case(c) => {
		var $a = acc
		for arm in c.arms {
			$a = aliases_expr(arm.value, aliases_expr(arm.test, $a))
		}
		aliases_opt(c.otherwise, $a)
	}
	Call(c) => aliases_list(c.args, acc)
	Aggregate(x) => aliases_opt(x.filter, aliases_list(x.args, acc))
	Cast(c) => aliases_expr(c.value, acc)
	InList(i) => aliases_list(i.items, aliases_expr(i.value, acc))
	InSlot(i) => aliases_expr(i.value, acc)
	Window(w) => aliases_expr(w.call, acc)
	_ => acc
}

Renames : List({ from : Str, to : Str })

renamed : Str, Renames -> Str
renamed = |alias, map| match map.find_first(|m| m.from == alias) {
	Ok(m) => m.to
	Err(_) => alias
}

rename_stmt : Ast.Stmt, Renames -> Ast.Stmt
rename_stmt = |s, map| match s {
	Select(q) => {
		var $ctes = []
		for c in q.ctes {
			$ctes = $ctes.append({ ..c, body: rename_stmt(c.body, map) })
		}
		var $outputs = []
		for o in q.outputs {
			$outputs = $outputs.append({ alias: o.alias, value: rename_expr(o.value, map) })
		}
		var $order = []
		for o in q.order_by {
			$order = $order.append({ ..o, key: rename_expr(o.key, map) })
		}
		var $locks = []
		for l in q.locks {
			$locks = $locks.append({ ..l, of: l.of.map(|a| renamed(a, map)) })
		}
		Select({
			..q,
			ctes: $ctes,
			outputs: $outputs,
			source: match q.source {
				Ok(src) => Ok(rename_source(src, map))
				Err(_) => Err(None)
			},
			filter: rename_opt(q.filter, map),
			group_by: rename_list(q.group_by, map),
			having: rename_opt(q.having, map),
			order_by: $order,
			limit: rename_opt(q.limit, map),
			offset: rename_opt(q.offset, map),
			locks: $locks,
		})
	}
	Compound(c) => Compound({ ..c, left: rename_stmt(c.left, map), right: rename_stmt(c.right, map) })
	other => other
}

rename_opt : Try(Ast.Expr, [None]), Renames -> Try(Ast.Expr, [None])
rename_opt = |o, map| match o {
	Ok(e) => Ok(rename_expr(e, map))
	Err(_) => Err(None)
}

rename_list : List(Ast.Expr), Renames -> List(Ast.Expr)
rename_list = |xs, map| {
	var $out = []
	for x in xs {
		$out = $out.append(rename_expr(x, map))
	}
	$out
}

rename_source : Ast.Source, Renames -> Ast.Source
rename_source = |s, map| match s {
	Table(t) => Table({ ..t, alias: renamed(t.alias, map) })
	Derived(d) => Derived({ ..d, body: rename_stmt(d.body, map), alias: renamed(d.alias, map) })
	Join(j) => Join({
		..j,
		left: rename_source(j.left, map),
		right: rename_source(j.right, map),
		on: match j.on {
			On(e) => On(rename_expr(e, map))
			other => other
		},
	})
	Ext(x) => Ext({ ..x, alias: renamed(x.alias, map), node: { ..x.node, args: rename_list(x.node.args, map) } })
}

rename_spec : Ast.WindowSpec, Renames -> Ast.WindowSpec
rename_spec = |w, map| {
	var $order = []
	for o in w.order_by {
		$order = $order.append({ ..o, key: rename_expr(o.key, map) })
	}
	{ ..w, partition: rename_list(w.partition, map), order_by: $order }
}

rename_expr : Ast.Expr, Renames -> Ast.Expr
rename_expr = |e, map| match e {
	Column(c) if c.source != "" => Column({ ..c, source: renamed(c.source, map) })
	RowRef(r) => RowRef({ ..r, alias: renamed(r.alias, map) })
	Not(x) => Not(rename_expr(x, map))
	IsNull(x) => IsNull(rename_expr(x, map))
	And(xs) => And(rename_list(xs, map))
	Or(xs) => Or(rename_list(xs, map))
	Coalesce(xs) => Coalesce(rename_list(xs, map))
	Compare(c) => Compare({ ..c, left: rename_expr(c.left, map), right: rename_expr(c.right, map) })
	Arith(c) => Arith({ ..c, left: rename_expr(c.left, map), right: rename_expr(c.right, map) })
	Case(c) => {
		var $arms = []
		for a in c.arms {
			$arms = $arms.append({ test: rename_expr(a.test, map), value: rename_expr(a.value, map) })
		}
		Case({ arms: $arms, otherwise: rename_opt(c.otherwise, map) })
	}
	Call(c) => Call({ ..c, args: rename_list(c.args, map) })
	Aggregate(a) => Aggregate({ ..a, args: rename_list(a.args, map), filter: rename_opt(a.filter, map) })
	Window(w) => Window({ call: rename_expr(w.call, map), over: rename_spec(w.over, map) })
	Cast(c) => Cast({ ..c, value: rename_expr(c.value, map) })
	InList(i) => InList({ value: rename_expr(i.value, map), items: rename_list(i.items, map) })
	InSlot(i) => InSlot({ ..i, value: rename_expr(i.value, map) })
	InQuery(i) => InQuery({ value: rename_expr(i.value, map), body: rename_stmt(i.body, map) })
	Exists(s) => Exists(rename_stmt(s, map))
	Scalar(s) => Scalar(rename_stmt(s, map))
	Ext(n) => Ext({ ..n, args: rename_list(n.args, map) })
	other => other
}
