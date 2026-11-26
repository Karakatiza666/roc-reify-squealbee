## A helper for plugin transforms: adds a test to every read of chosen
## tables, as soft delete and tenancy need. The test of an inner-joined
## table goes in `WHERE`; the test of a table on the optional side of an
## outer join goes in that join's `ON`, or the join would drop the rows
## that have no match (02 Feature 12).
import sql.Ast

Pushdown :: {}.{

	## The select with `test(alias)` added for each table of its `FROM` that
	## `wanted(name)` accepts. A table named like a CTE in `scope` is the CTE,
	## and is left alone.
	select : Ast.Select, Ast.Scope, (Str -> Bool), (Str -> Ast.Expr) -> Ast.Select
	select = |q, scope, wanted, test| match q.source {
		Ok(src) => {
			done = pushed(src, |name| wanted(name) and !scope.ctes.contains(name), test)
			{ ..q, source: Ok(done.source), filter: Pushdown.conj(q.filter, done.tests) }
		}
		Err(_) => q
	}

	## A filter with more tests, as one flat `And`.
	conj : Try(Ast.Expr, [None]), List(Ast.Expr) -> Try(Ast.Expr, [None])
	conj = |filter, tests| match (filter, tests) {
		(_, []) => filter
		(Ok(And(xs)), _) => Ok(And(xs.concat(tests)))
		(Ok(e), _) => Ok(And([e].concat(tests)))
		(Err(_), [one]) => Ok(one)
		(Err(_), _) => Ok(And(tests))
	}
}

pushed : Ast.Source, (Str -> Bool), (Str -> Ast.Expr) -> { source : Ast.Source, tests : List(Ast.Expr) }
pushed = |src, wanted, test| match src {
	Table(t) if wanted(t.name) => { source: Table(t), tests: [test(t.alias)] }
	Join(j) => {
		l = pushed(j.left, wanted, test)
		r = pushed(j.right, wanted, test)
		with_on = |tests| match (j.on, tests) {
			(_, []) => j.on
			(On(e), _) => On(And([e].concat(tests)))
			(_, _) => On(And(tests))
		}
		match j.kind {
			Left => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(r.tests) }), tests: l.tests }
			Right => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(l.tests) }), tests: r.tests }
			Full => { source: Join({ ..j, left: l.source, right: r.source, on: with_on(l.tests.concat(r.tests)) }), tests: [] }
			Inner | Cross => { source: Join({ ..j, left: l.source, right: r.source }), tests: l.tests.concat(r.tests) }
		}
	}
	other => { source: other, tests: [] }
}
