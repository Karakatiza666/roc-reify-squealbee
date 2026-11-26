# Must not compile: a refusal inside a generic query (05 §10.2). The query
# names no database, so nothing is translated until a use fixes the
# dialect; then the refusal is reported, with the caret inside the generic
# function.
# Control: tests/must-compile/refuse_generic.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Person : { id : I64, score : I64 }

people : {} -> Sql.Table(db, Person, Person)
people = |{}| Sql.table("people")

halves = |n| Sql.from(people({})).filter(|p| p.score // 2 > n).select(|p| p.id).ready()

pg_halves : I64 -> Sql.Prepared(Pg, List(I64))
pg_halves = halves

main! = |args| {
	echo!(Str.inspect(pg_halves(args.len().to_i64_wrap()).to_sql()))
	Ok({})
}
