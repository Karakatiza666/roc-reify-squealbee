## SQLite FTS5: full-text match, rank and highlight over a
## virtual table, and the virtual table's `CREATE VIRTUAL TABLE` as setup DDL.
##
## FTS5 matches a table, not a column, and rejects a table alias: the
## functions take the whole row, which the translator passes as `RowRef`,
## rendered `"t1"."docs"` (02 Feature 12).
##
## Config: `Sqlite.config([Fts5.plugin([Sql.shape(docs)])])`; caps:
## `Sqlite.Caps({ fts5 : {} })`. Rows are read and written as for any table.
import sql.Ast
import sql.Sql
import sql.Dialect

Fts5 :: {}.{

	## `row MATCH query`.
	matches : Sql.Scope(Sql.Db(d, { fts5 : {}, sqlite : {}, ..c })), row, Str -> Bool

	## `bm25(row)`: the rank; lower is a better match.
	bm25 : Sql.Scope(Sql.Db(d, { fts5 : {}, sqlite : {}, ..c })), row -> F64

	## `highlight(row, column, open, close)`: the text of the column at
	## position `column` of the virtual table, with each match marked.
	highlight : Sql.Scope(Sql.Db(d, { fts5 : {}, sqlite : {}, ..c })), row, I64, Str, Str -> Str

	## The plugin, with the virtual tables it creates: each shape's columns,
	## in field order.
	plugin : List(Dialect.TableShape) -> Dialect.Plugin
	plugin = |tables| {
		..Dialect.plugin("fts5", "fts5"),
		dialects: ["sqlite"],
		functions: [
			{ prim: Code.prim(Fts5.matches), name: "Fts5.matches", lower: |l| Ok(Ext({ plugin: "fts5", name: "match", args: l.args, attrs: [] })) },
			{ prim: Code.prim(Fts5.bm25), name: "Fts5.bm25", lower: |l| Ok(Ext({ plugin: "fts5", name: "bm25", args: l.args, attrs: [] })) },
			{ prim: Code.prim(Fts5.highlight), name: "Fts5.highlight", lower: |l| Ok(Ext({ plugin: "fts5", name: "highlight", args: l.args, attrs: [] })) },
		],
		nodes: [match_node, call_node("bm25"), call_node("highlight"), virtual_table],
		ddl: tables.map(|t| Ext({ plugin: "fts5", name: "virtual_table", args: [], attrs: [{ key: "table", value: t.name }].concat(t.columns.map(|c| { key: "column", value: c })) })),
	}
}

match_node : Dialect.Node
match_node = {
	name: "match",
	dialects: ["sqlite"],
	render: |_, _, args| match args {
		[row, query] => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("("), row, Dialect.Pieces.text(" MATCH "), query, Dialect.Pieces.text(")")]))
		_ => Err(Invalid("MATCH takes a row and a query"))
	},
}

call_node : Str -> Dialect.Node
call_node = |name| {
	name,
	dialects: ["sqlite"],
	render: |_, _, args| Ok(Dialect.Pieces.concat([Dialect.Pieces.text("${name}("), Dialect.Pieces.join(args, ", "), Dialect.Pieces.text(")")])),
}

## `CREATE VIRTUAL TABLE IF NOT EXISTS "docs" USING fts5("title", "body")`: a setup
## statement is safe to run twice.
virtual_table : Dialect.Node
virtual_table = {
	name: "virtual_table",
	dialects: ["sqlite"],
	render: |r, n, _| {
		table = n.attrs.find_first(|a| a.key == "table").map_ok(|a| a.value) ?? ""
		columns = n.attrs.keep_if(|a| a.key == "column").map_try(|a| r.ident(a.value))?
		Ok(Dialect.Pieces.concat([Dialect.Pieces.text("CREATE VIRTUAL TABLE IF NOT EXISTS "), r.ident(table)?, Dialect.Pieces.text(" USING fts5("), Dialect.Pieces.join(columns, ", "), Dialect.Pieces.text(")")]))
	},
}
