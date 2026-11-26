## The polarity cases of 05 §5.4 (the g6 probe), ported to hand-built ASTs.
##
## Each case is a Roc function evaluated in plain Roc on the 18 rows of the
## `nulls` fixture (`a`, `b` each absent, 1 or 2; `c` 1 or 2), next to the AST
## the translator emits for it (05 §5.4: `Eq` for two required operands,
## `MaybeEq` for one nullable and one required or `Ok(required)`, `Same` for two
## nullable). Null lowering and the renderer then choose `=` or the null-safe
## form; the runner checks that every engine returns the rows plain Roc keeps.
import sql.Ast
import Case

Polarity :: {}.{

	Row : { id : I64, a : Try(I64, [Null]), b : Try(I64, [Null]), c : I64 }

	## The rows of the `nulls` fixture.
	rows : List(Polarity.Row)
	rows = {
		vals = [Err(Null), Ok(1), Ok(2)]
		var $out = []
		var $id = 1
		for a in vals {
			for b in vals {
				for c in [1, 2] {
					$out = $out.append({ id: $id, a, b, c })
					$id = $id + 1
				}
			}
		}
		$out
	}

	cases : List(Case.T)
	cases = {
		a = Case.col("t1", "a")
		b = Case.col("t1", "b")
		c = Case.col("t1", "c")
		one_null = |x, y| Case.cmp(MaybeEq, x, y)
		both_null = |x, y| Case.cmp(Same, x, y)
		ok = Literal(Bool(Bool.True))
		no = Literal(Bool(Bool.False))
		slot = Slot({ at: 0, ty: BigInt })
		[
			Polarity.filter("c01", |r| r.a == Ok(r.c), one_null(a, c), []),
			Polarity.filter("c02", |r| !(r.a == Ok(r.c)), Not(one_null(a, c)), []),
			Polarity.filter("c03", |r| r.a != Ok(r.c), Not(one_null(a, c)), []),
			Polarity.filter("c04", |r| r.a == r.b, both_null(a, b), []),
			Polarity.filter("c05", |r| !(r.a == r.b), Not(both_null(a, b)), []),
			Polarity.filter("c06", |r| r.a != r.b, Not(both_null(a, b)), []),
			Polarity.filter("c07", |r| !(!(r.a == Ok(r.c))), Not(Not(one_null(a, c))), []),
			Polarity.filter("c08", |r| r.a == Ok(r.c) or !(r.b == Ok(r.c)), Or([one_null(a, c), Not(one_null(b, c))]), []),
			Polarity.filter("c09", |r| !(r.a == Ok(r.c) and r.b == Ok(r.c)), Not(And([one_null(a, c), one_null(b, c)])), []),
			Polarity.filter("c10", |r| !(r.a == Ok(r.c) or r.c == 2), Not(Or([one_null(a, c), Case.cmp(Eq, c, Case.int(2))])), []),
			# `if .. Bool.False else Bool.True` is recognised as a negation.
			Polarity.filter("c11", |r| if (r.a == Ok(r.c)) Bool.False else Bool.True, Not(one_null(a, c)), []),
			Polarity.filter("c12", |r| r.a == Ok(1), one_null(a, Case.int(1)), []),
			Polarity.filter("c13", |r| !(r.a == Ok(1)), Not(one_null(a, Case.int(1))), []),
			Polarity.filter("c14", |r| r.a == Ok(r.c) and r.b != Ok(r.c), And([one_null(a, c), Not(one_null(b, c))]), []),
			# Captured values: a required one (n = 1) and a nullable one.
			Polarity.filter("cap_eq", |r| r.a == Ok(1), one_null(a, slot), [I(1)]),
			Polarity.filter("cap_ne", |r| r.a != Ok(1), Not(one_null(a, slot)), [I(1)]),
			Polarity.filter("cap_opt_eq_null", |r| r.a == Err(Null), both_null(a, slot), [N]),
			Polarity.filter("cap_opt_eq_one", |r| r.a == Ok(1), both_null(a, slot), [I(1)]),
			Polarity.filter("cap_opt_ne_null", |r| r.a != Err(Null), Not(both_null(a, slot)), [N]),
			Polarity.filter("cap_opt_ne_one", |r| r.a != Ok(1), Not(both_null(a, slot)), [I(1)]),
			# Output columns: exact.
			Polarity.value("v1", |r| r.a == Ok(r.c), one_null(a, c)),
			Polarity.value("v2", |r| r.a == r.b, both_null(a, b)),
			Polarity.value("v3", |r| !(r.a == Ok(r.c)), Not(one_null(a, c))),
			# CASE: a test is positive wherever it is; a result is a value.
			Polarity.filter("k1", |r| if (r.a == Ok(r.c)) r.b == Ok(r.c) else Bool.True, Case({ arms: [{ test: one_null(a, c), value: one_null(b, c) }], otherwise: Ok(ok) }), []),
			Polarity.filter("k2", |r| !(if (r.a == Ok(r.c)) r.b == Ok(r.c) else Bool.False), Not(Case({ arms: [{ test: one_null(a, c), value: one_null(b, c) }], otherwise: Ok(no) })), []),
			Polarity.value("k3", |r| if (r.a == r.b) Bool.False else r.b == Ok(r.c), Case({ arms: [{ test: both_null(a, b), value: no }], otherwise: Ok(one_null(b, c)) })),
		]
	}

	select : List({ alias : Str, value : Ast.Expr }), Try(Ast.Expr, [None]) -> Ast.Stmt
	select = |outputs, where_| Select({ ..Ast.select, outputs, source: Case.table("t", "t1"), filter: where_ })

	filter : Str, (Polarity.Row -> Bool), Ast.Expr, List(Case.V) -> Case.T
	filter = |name, f, ast, inputs| {
		..Case.base,
		name,
		rule: "polarity",
		fixture: "nulls",
		plain: Bool.True,
		stmts: [Polarity.select([Case.out("id", Case.col("t1", "id"))], Ok(ast))],
		inputs,
		want: Polarity.rows.keep_if(f).map(|r| [r.id.to_str()]),
	}

	value : Str, (Polarity.Row -> Bool), Ast.Expr -> Case.T
	value = |name, f, ast| {
		..Case.base,
		name,
		rule: "polarity",
		fixture: "nulls",
		plain: Bool.True,
		stmts: [Polarity.select([Case.out("id", Case.col("t1", "id")), Case.out("v", ast)], Err(None))],
		want: Polarity.rows.map(|r| [r.id.to_str(), if (f(r)) "1" else "0"]),
	}
}
