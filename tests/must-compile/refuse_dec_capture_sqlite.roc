# Control of tests/must-not-compile/refuse_dec_capture_sqlite.roc: the same query on PostgreSQL, which has NUMERIC.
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

q : Dec -> Sql.Prepared(Pg, List({ id : I64, x : Dec }))
q = |x| Sql.from(people).select(|p| { id: p.id, x }).ready()

main! = |_args| Ok({})
