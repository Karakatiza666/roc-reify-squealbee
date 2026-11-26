# Must not compile: a Dec literal has no form on SQLite (03 R5; 05 §8.2).
# Control: tests/must-compile/refuse_dec_literal_sqlite.roc (the same query on PostgreSQL).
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

q : {} -> Sql.Prepared(Lite, List({ id : I64, rate : Dec }))
q = |{}| Sql.from(people).select(|p| { id: p.id, rate: 0.5 }).ready()

main! = |_args| Ok({})
