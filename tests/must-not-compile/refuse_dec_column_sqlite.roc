# Must not compile: reading a Dec column has no form on SQLite (03 R5; 05 §8.2).
# Control: tests/must-compile/refuse_dec_column_sqlite.roc (the same query on PostgreSQL).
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

q : {} -> Sql.Prepared(Lite, List({ id : I64 }))
q = |{}| Sql.from(items).order_by(|i| i.price, Asc).select(|i| { id: i.id }).ready()

main! = |_args| Ok({})
