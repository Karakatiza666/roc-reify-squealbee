# Must not compile: a subquery reads a table of another database (SQLite) in a
# PostgreSQL query. `rows(s)` ties the table to the outer query's database
# through the scope `s` (03 R6).
# Control: tests/must-compile/refuse_subquery_other_db.roc.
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
q = |n| Sql.from(people).filter_with(|s, p| lite_people.rows(s).any(|o| o.score > p.score + n)).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
