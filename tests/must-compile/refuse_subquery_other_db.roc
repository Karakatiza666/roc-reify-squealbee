# Control of tests/must-not-compile/refuse_subquery_other_db.roc: the subquery
# reads a table of the outer query's database.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

people : Sql.Table(Pg, Person, Person)
people = Sql.table("people")

lite_people : Sql.Table(Lite, Person, Person)
lite_people = Sql.table("people")

q : I64 -> Sql.Prepared(Pg, List({ id : I64 }))
q = |n| Sql.from(people).filter_with(|s, p| people.rows(s).any(|o| o.score > p.score + n)).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
