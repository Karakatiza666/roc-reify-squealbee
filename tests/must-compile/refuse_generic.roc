# Control for tests/must-not-compile/refuse_generic.roc: the same generic
# query with a function that has a SQL form compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Person : { id : I64, score : I64 }

people : {} -> Sql.Table(db, Person, Person)
people = |{}| Sql.table("people")

halves = |n| Sql.from(people({})).filter(|p| p.score > n).select(|p| p.id).ready()

pg_halves : I64 -> Sql.Prepared(Pg, List(I64))
pg_halves = halves

main! = |args| {
	echo!(Str.inspect(pg_halves(args.len().to_i64_wrap()).to_sql()))
	Ok({})
}
