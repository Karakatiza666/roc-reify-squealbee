## Third-party plugin: a transform that asks for a run-time value (03 U6).
import Sb
import Ast

Tenancy :: {}.{
	plugin : List(Str) -> Sb.Plugin
	plugin = |tables| { name: "tenancy", capability: "tenancy", functions: [], types: [], nodes: [], transforms: [|s| Tenancy.rewrite(s, tables)] }

	## Every read of a listed table gets `tenant_id = <the run-time value named "tenant">`.
	rewrite : Ast.Stmt, List(Str) -> Ast.Stmt
	rewrite = |s, tables| Sb.map_selects(
		s,
		|q| match q.source {
			Ok(Table(t)) if tables.contains(t.name) => { ..q, filter: Sb.conj(q.filter, [Compare({ op: Eq, left: Column({ source: t.alias, name: "tenant_id" }), right: Extra({ name: "tenant", ty: BigInt }) })]) }
			_ => q
		},
	)

	## A transform that fails, to see when transforms run.
	broken : Sb.Plugin
	broken = { name: "broken", capability: "broken", functions: [], types: [], nodes: [], transforms: [|_| crash "the broken transform ran"] }
}
