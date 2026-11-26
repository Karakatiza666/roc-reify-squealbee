## camelCase fields over snake_case columns (05 §7.8): a transform renames
## each column of a table (`displayName` becomes `display_name`) in reads,
## writes and the package's DDL. The output alias of a read keeps the field
## name, so the decoder and the types do not change. A column of a derived
## table or a CTE is an output name, and is left alone.
import sql.Ast
import sql.Dialect

CamelCase :: {}.{

	plugin : Dialect.Plugin
	plugin = { ..Dialect.plugin("camel_case", "camel_case"), transforms: [|_, s| CamelCase.rewrite(s)] }

	## `displayName` as `display_name`.
	snake : Str -> Str
	snake = |name| Str.from_utf8_lossy(name.to_utf8().fold([], |acc, b| if (b >= 'A' and b <= 'Z') acc.append('_').append(b + 32) else acc.append(b)))

	rewrite : Ast.Stmt -> Ast.Stmt
	rewrite = |stmt| match stmt {
		Ddl(d) => Ddl(ddl(d))
		_ => Ast.map_stmts(stmt, renamed)
	}
}

renamed : Ast.Scope, Ast.Stmt -> Ast.Stmt
renamed = |scope, s| match s {
	Select(q) => {
		own = match q.source {
			Ok(src) => aliases(src, scope)
			Err(_) => []
		}
		Select(select(q, own))
	}
	Insert(x) => {
		own = [x.alias, x.table, "excluded"]
		e = |v| expr(v, own)
		Insert({
			..x,
			columns: x.columns.map(CamelCase.snake),
			conflict: x.conflict.map_ok(
				|c| {
					target: c.target.map(CamelCase.snake),
					action: match c.action {
						Set(sets) => Set(sets.map(|a| { column: CamelCase.snake(a.column), value: e(a.value) }))
						Nothing => Nothing
					},
					filter: c.filter.map_ok(e),
				},
			),
			returning: x.returning.map(|o| { ..o, value: e(o.value) }),
		})
	}
	Update(x) => {
		own = [x.alias, x.table].concat(x.from.map_ok(|src| aliases(src, scope)) ?? [])
		e = |v| expr(v, own)
		Update({ ..x, set: x.set.map(|a| { column: CamelCase.snake(a.column), value: e(a.value) }), filter: x.filter.map_ok(e), returning: x.returning.map(|o| { ..o, value: e(o.value) }) })
	}
	Delete(x) => {
		own = [x.alias, x.table].concat(x.using.map_ok(|src| aliases(src, scope)) ?? [])
		e = |v| expr(v, own)
		Delete({ ..x, filter: x.filter.map_ok(e), returning: x.returning.map(|o| { ..o, value: e(o.value) }) })
	}
	other => other
}

## The aliases of the tables of a `FROM`, not of a CTE in scope.
aliases : Ast.Source, Ast.Scope -> List(Str)
aliases = |src, scope| match src {
	Table(t) if !scope.ctes.contains(t.name) => [t.alias]
	Join(j) => aliases(j.left, scope).concat(aliases(j.right, scope))
	_ => []
}

## Every expression of a select renamed, and the `ON` of its joins. A
## subquery's own tables were renamed when the walk reached it; this reaches
## into it for the correlated columns of `own` (aliases are unique across a
## statement, 05 §5.6).
select : Ast.Select, List(Str) -> Ast.Select
select = |q, own|
	if own.is_empty() {
		q
	} else {
		e = |v| expr(v, own)
		{
			..q,
			distinct: match q.distinct {
				DistinctOn(xs) => DistinctOn(xs.map(e))
				other => other
			},
			outputs: q.outputs.map(|o| { ..o, value: e(o.value) }),
			source: q.source.map_ok(|src| source(src, own)),
			filter: q.filter.map_ok(e),
			group_by: q.group_by.map(e),
			having: q.having.map_ok(e),
			order_by: q.order_by.map(|o| { ..o, key: e(o.key) }),
		}
	}

source : Ast.Source, List(Str) -> Ast.Source
source = |src, own| match src {
	Join(j) =>
		Join({
			..j,
			left: source(j.left, own),
			right: source(j.right, own),
			on: match j.on {
				On(x) => On(expr(x, own))
				Using(cs) => Using(cs.map(CamelCase.snake))
				other => other
			},
		})
	other => other
}

expr : Ast.Expr, List(Str) -> Ast.Expr
expr = |e, own| match e {
	Column(c) if own.contains(c.source) => Column({ ..c, name: CamelCase.snake(c.name) })
	other => Ast.map_children(other, |x| expr(x, own), |s| stmt(s, own))
}

## A nested statement, for the correlated columns of `own`.
stmt : Ast.Stmt, List(Str) -> Ast.Stmt
stmt = |s, own| Ast.map_stmts(
	s,
	|_, x| match x {
		Select(q) => Select(select(q, own))
		other => other
	},
)

## The package's DDL: column names, keys and index keys.
ddl : Ast.Ddl -> Ast.Ddl
ddl = |d| {
	names = |cs| cs.map(CamelCase.snake)
	column = |c| { ..c, name: CamelCase.snake(c.name) }
	bare = |x| match x {
		Column(c) if c.source == "" => Column({ ..c, name: CamelCase.snake(c.name) })
		other => other
	}
	match d {
		CreateTable(t) =>
			CreateTable({
				..t,
				columns: t.columns.map(column),
				constraints: t.constraints.map(
					|k| match k {
						PrimaryKey(cs) => PrimaryKey(names(cs))
						Unique(u) => Unique({ ..u, columns: names(u.columns) })
						ForeignKey(f) => ForeignKey({ ..f, columns: names(f.columns), ref_columns: names(f.ref_columns) })
						Check(c) => Check({ ..c, test: Ast.map_children(c.test, bare, |s| s) })
					},
				),
			})
		AddColumn(x) => AddColumn({ ..x, column: column(x.column) })
		DropColumn(x) => DropColumn({ ..x, column: CamelCase.snake(x.column) })
		RenameColumn(x) => RenameColumn({ ..x, from: CamelCase.snake(x.from), to: CamelCase.snake(x.to) })
		CreateIndex(x) => CreateIndex({ ..x, keys: x.keys.map(bare) })
		other => other
	}
}
