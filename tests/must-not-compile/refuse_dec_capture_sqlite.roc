# Must not compile: a captured Dec cannot be bound on SQLite (03 R5; 05 §8.2).
# Control: tests/must-compile/refuse_dec_capture_sqlite.roc (the same query on PostgreSQL).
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

q : Dec -> Sql.Prepared(Lite, List({ id : I64, x : Dec }))
q = |x| Sql.from(people).select(|p| { id: p.id, x }).ready()

main! = |_args| Ok({})
