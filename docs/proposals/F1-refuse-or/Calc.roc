# A minimal translator: `|x| x + 1` becomes SQL text; any other operation is
# refused with `Code.refuse_at`.
Calc :: {}.{
	to_sql : Str, Code(F64 -> F64) -> Str
	to_sql = |label, code| {
		row = code.graph().root_row()
		match Calc.root(row) {
			Ok(text) => "${label}: ${text}"
			Err({ node, why }) => code.refuse_at({ row: row.id, node }, why)
		}
	}

	root : Code.Row -> Try(Str, { node : U32, why : Str })
	root = |row| match row.body.end {
		Value([Node(index)]) => Calc.node_sql(row, index)
		Value([Param(_)]) => Ok("x")
		_ => Err({ node: 0, why: "this body has no SQL form" })
	}

	node_sql : Code.Row, U32 -> Try(Str, { node : U32, why : Str })
	node_sql = |row, index| match row.node(index).op {
		Prim({ method, .. }) if method == "plus" => Ok("x + 1")
		Prim({ method, .. }) => Err({ node: index, why: "`${method}` has no SQL form" })
		_ => Err({ node: index, why: "this node has no SQL form" })
	}
}
