# P04: can a plugin lower the builtin U128 comparisons (`Code.prim(U128.is_lt)`),
# and does `Code.type_id` take a U128 proxy?
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

u128_proxy : Code.Proxy(U128)
u128_proxy = Code.proxy()

cmp = |op| |l| match l.args {
	[a, b] => Ok(Compare({ op, left: a, right: b }))
	_ => Err("two arguments")
}

plugin : Dialect.Plugin
plugin = {
	..Dialect.plugin("u128", "u128"),
	functions: [
		{ prim: Code.prim(U128.is_eq), name: "U128.is_eq", lower: cmp(Eq) },
		{ prim: Code.prim(U128.is_lt), name: "U128.is_lt", lower: cmp(Lt) },
	],
	types: [{ type: Code.type_id(u128_proxy), name: "U128", sql_type: Named("u128") }],
}

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([plugin])
}

Pg : Sql.Db(App, Postgres.Caps({ u128 : {} }))

Acct : { id : I64, a : U128, b : U128 }

accts : Sql.Table(Pg, Acct)
accts = Sql.table("accts")

q1 : Sql.Prepared(Pg, List(I64))
q1 = Sql.from(accts).filter(|r| r.a < r.b).select(|r| r.id).ready()

q2 : Sql.Prepared(Pg, List(I64))
q2 = Sql.from(accts).filter(|r| r.a == r.b).select(|r| r.id).ready()


q4 : Sql.Prepared(Pg, List(I64))
q4 = Sql.from(accts).filter(|r| r.a == 5).select(|r| r.id).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("q1: ${text(q1)}\n")
	echo!("q2: ${text(q2)}\n")
	echo!("q4: ${text(q4)}\n")
	Ok({})
}
