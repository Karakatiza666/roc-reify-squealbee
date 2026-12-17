## pgvector for PostgreSQL: the `vector` column type, the three
## distances as functions the translator lowers, their operators as nodes,
## and `CREATE EXTENSION` as setup DDL.
##
## Config: `Postgres.config([Pgvector.plugin])`; caps:
## `Postgres.Caps({ pgvector : {} })`. A distance is called in `filter_with`,
## `select_with` or `clause_with`, whose scope gives the witness:
## `.select_with(|s, i| { id: i.id, d: Pgvector.cosine_distance(s, i.embedding, probe) })`.
import sql.Sql
import sql.Dialect
import sql.Ast

Pgvector :: {}.{

	## A vector of `F64`. A captured one binds as pgvector's text form `[1,2]`
	## with the cast `$1::vector`; a column reads from the same text.
	Vector :: { items : List(F64) }.{
		from_list : List(F64) -> Pgvector.Vector
		from_list = |items| Vector.({ items: items })

		to_list : Pgvector.Vector -> List(F64)
		to_list = |Vector.(v)| v.items

		## pgvector's text form: `[1,0.5]`.
		to_str : Pgvector.Vector -> Str
		to_str = |Vector.(v)| "[${Str.join_with(v.items.map(|f| f.to_str()), ",")}]"

		to_inspect : Pgvector.Vector -> Str
		to_inspect = |v| v.to_str()

		is_eq : Pgvector.Vector, Pgvector.Vector -> Bool
		is_eq = |a, b| a.to_str() == b.to_str()

		encoder_for : Sql.BindFormat -> (Pgvector.Vector, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Pgvector.Vector, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match Pgvector.parse(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}

	## The vector of the text form `[1,0.5]`.
	parse : Str -> Try(Pgvector.Vector, [BadVector])
	parse = |text| {
		inner = text.trim().drop_prefix("[").drop_suffix("]")
		if inner.trim().is_empty() {
			Ok(Pgvector.Vector.from_list([]))
		} else {
			items = inner.split_on(",").map_try(|s| F64.from_str(s.trim())).map_err(|_| BadVector)?
			Ok(Pgvector.Vector.from_list(items))
		}
	}

	## `a <=> b`: cosine distance.
	cosine_distance : Sql.Scope(Sql.Db(d, { pgvector : {}, postgres : {}, ..c })), Pgvector.Vector, Pgvector.Vector -> F64

	## `a <-> b`: Euclidean distance.
	l2_distance : Sql.Scope(Sql.Db(d, { pgvector : {}, postgres : {}, ..c })), Pgvector.Vector, Pgvector.Vector -> F64

	## `a <#> b`: the negative inner product (pgvector's operator, for an index).
	negative_inner_product : Sql.Scope(Sql.Db(d, { pgvector : {}, postgres : {}, ..c })), Pgvector.Vector, Pgvector.Vector -> F64

	plugin : Dialect.Plugin
	plugin = {
		..Dialect.plugin("pgvector", "pgvector"),
		dialects: ["postgres"],
		functions: [
			{ prim: Code.prim(Pgvector.cosine_distance), name: "Pgvector.cosine_distance", lower: lower("cosine") },
			{ prim: Code.prim(Pgvector.l2_distance), name: "Pgvector.l2_distance", lower: lower("l2") },
			{ prim: Code.prim(Pgvector.negative_inner_product), name: "Pgvector.negative_inner_product", lower: lower("inner") },
		],
		types: [{ type: Code.type_id(vector_proxy), name: "Pgvector.Vector", sql_type: Named("vector") }],
		nodes: [infix("cosine", "<=>"), infix("l2", "<->"), infix("inner", "<#>"), extension],
		ddl: [Ext({ plugin: "pgvector", name: "extension", args: [], attrs: [] })],
	}
}

vector_proxy : Code.Proxy(Pgvector.Vector)
vector_proxy = Code.proxy()

lower : Str -> (Dialect.Lowering -> Try(Ast.Expr, Str))
lower = |name| |l| match l.args {
	[_, _] => Ok(Ext({ plugin: "pgvector", name, args: l.args, attrs: [] }))
	_ => Err("a distance takes two vectors")
}

infix : Str, Str -> Dialect.Node
infix = |name, symbol| {
	name,
	dialects: ["postgres"],
	render: |_, _, args| match args {
		[a, b] => Ok(Dialect.Pieces.concat([Dialect.Pieces.text("("), a, Dialect.Pieces.text(" ${symbol} "), b, Dialect.Pieces.text(")")]))
		_ => Err(Invalid("a distance takes two vectors"))
	},
}

extension : Dialect.Node
extension = { name: "extension", dialects: ["postgres"], render: |_, _, _| Ok(Dialect.Pieces.text("CREATE EXTENSION IF NOT EXISTS vector")) }
