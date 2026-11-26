## Tenancy (05 §7.5, §7.8): every table whose row has the column (such as
## `tenant_id`) is limited to one tenant, whose id exists only when the
## program runs. The transform runs at compile time, so it writes an `Extra`
## node named `tenant`; the connection holds the value
## (`Tenancy.scoped(conn, 7)`), and a statement run on a connection without
## it is a `Bind` error that names it.
##
## Reads get `tenant_id = <tenant>` (in the `ON` of an outer join), `UPDATE`
## and `DELETE` get it in `WHERE`, and an `INSERT .. VALUES` or
## `INSERT .. SELECT` writes the column (16 F-9.6).
import sql.Ast
import sql.Dialect
import sql.Sql
import Pushdown

Tenancy :: {}.{

	plugin : Str -> Dialect.Plugin
	plugin = |column| {
		..Dialect.plugin("tenancy", "tenancy"),
		extras: [{ name: "tenant", ty: BigInt }],
		transforms: [|cx, s| Tenancy.rewrite(s, cx.tables.keep_if(|t| t.columns.contains(column)).map(|t| t.name), column)],
	}

	## The connection for one tenant: the typed form of `with_extra`.
	scoped : Sql.Conn(db), I64 -> Sql.Conn(db)
	scoped = |conn, tenant| conn.with_extra("tenant", Int(tenant))

	## The values of `Prepared.params_with`, for one tenant.
	extras : I64 -> List({ name : Str, value : Dialect.Param })
	extras = |tenant| [{ name: "tenant", value: Int(tenant) }]

	rewrite : Ast.Stmt, List(Str), Str -> Ast.Stmt
	rewrite = |stmt, tables, column|
		if tables.is_empty() {
			stmt
		} else {
			value = Extra({ name: "tenant", ty: BigInt })
			mine = |alias| Compare({ op: Eq, left: Column({ source: alias, name: column }), right: value })
			ours = |name, scope| tables.contains(name) and !scope.ctes.contains(name)
			Ast.map_stmts(
				stmt,
				|scope, s| match s {
					Select(q) => Select(Pushdown.select(q, scope, |name| tables.contains(name), mine))
					Update(u) if ours(u.table, scope) => Update({ ..u, filter: Pushdown.conj(u.filter, [mine(u.alias)]) })
					Delete(d) if ours(d.table, scope) => Delete({ ..d, filter: Pushdown.conj(d.filter, [mine(d.alias)]) })
					Insert(x) if ours(x.table, scope) and !x.columns.contains(column) =>
						match x.rows {
							Values(rows) => Insert({ ..x, columns: x.columns.append(column), rows: Values(rows.map(|row| row.append(Value(value)))) })
							DefaultValues => Insert({ ..x, columns: [column], rows: Values([[Value(value)]]) })
							Query(q) => Insert({ ..x, columns: x.columns.append(column), rows: Query(Tenancy.with_output(q, column, value)) })
						}
					other => other
				},
			)
		}

	## The query of an `INSERT .. SELECT` with one more output, in each branch of a set operation.
	with_output : Ast.Stmt, Str, Ast.Expr -> Ast.Stmt
	with_output = |stmt, column, value| match stmt {
		Select(q) => Select({ ..q, outputs: q.outputs.append({ alias: column, value }) })
		Compound(c) => Compound({ ..c, left: Tenancy.with_output(c.left, column, value), right: Tenancy.with_output(c.right, column, value) })
		other => other
	}
}
