# Control of tests/must-not-compile/refuse_dec_result_sqlite.roc: the same query on PostgreSQL, which has NUMERIC.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

Priced : { id : I64, price : Dec }

people : Sql.Table(_, Person, Person)
people = Sql.table("people")

items : Sql.Table(_, Priced, Priced)
items = Sql.table("items")

q : {} -> Sql.Prepared(Pg, List(Priced))
q = |{}| Sql.from(items).ready()

main! = |_args| {
	echo!(Str.inspect(q({}).to_sql()))
	Ok({})
}
