## A third-party dialect in its own module: uses only the public Sb surface.
import Sb

Duck :: {}.{
	dialect : Sb.Dialect
	dialect = { name: "duck", ph: |k| "$${(k + 1).to_str()}", same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM", in_slot: |v, p, _| "list_contains(${p}, ${v})", render_ext: |n, _| Err("no renderer for ${n.plugin}.${n.name}") }

	config : {} -> Sb.Cfg
	config = |{}| Sb.cfg_of(Duck.dialect, [])
}
