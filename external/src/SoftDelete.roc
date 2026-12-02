## Soft delete (05 §7.8): every table whose row has the column (such as
## `deleted_at`) hides its deleted rows in every read, and a `DELETE` of it
## becomes an `UPDATE` that sets the column to the database clock in UTC
## (`Ast.Keyword(CurrentTimestamp)`, each dialect's form of `Sql.now`). An
## `UPDATE` does not change a deleted row.
##
## The tables come from the config's shapes, so the plugin takes no table
## list: `Postgres.config_with([SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])`.
## Reads in joins (the `ON` of an outer join), subqueries, CTE bodies and
## `INSERT .. SELECT` are reached by the package's walker (`Ast.map_stmts`).
import sql.Ast
import sql.Dialect
import Pushdown

SoftDelete :: {}.{

	plugin : Str -> Dialect.Plugin
	plugin = |column| {
		..Dialect.plugin("soft_delete", "soft_delete"),
		transforms: [|cx, s| SoftDelete.rewrite(s, cx.tables.keep_if(|t| t.columns.contains(column)).map(|t| t.name), column)],
	}

	## The statement with the reads of `tables` limited to live rows.
	rewrite : Ast.Stmt, List(Str), Str -> Ast.Stmt
	rewrite = |stmt, tables, column|
		if tables.is_empty() {
			stmt
		} else {
			live = |alias| IsNull(Column({ source: alias, name: column }))
			Ast.map_stmts(
				stmt,
				|scope, s| match s {
					Select(q) => Select(Pushdown.select(q, scope, |name| tables.contains(name), live))
					Delete(d) if tables.contains(d.table) and !scope.ctes.contains(d.table) =>
						Update({
							ctes: d.ctes,
							schema: d.schema,
							table: d.table,
							alias: d.alias,
							set: [{ column, value: Keyword(CurrentTimestamp) }],
							from: d.using,
							filter: Pushdown.conj(d.filter, [live(d.alias)]),
							returning: d.returning,
						})
					Update(u) if tables.contains(u.table) and !scope.ctes.contains(u.table) => Update({ ..u, filter: Pushdown.conj(u.filter, [live(u.alias)]) })
					other => other
				},
			)
		}
}
