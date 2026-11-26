# Must not compile: a clause over another table's rows is a type error at `filter`:
# a `Clause(db, row)` filters only a `Dynamic(db, row)`.
# Control: tests/must-compile/dyn_clause_other_table.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, rate : Dec }

Post : { id : I64, author : I64, title : Str }

people : Sql.Table(Pg, Person, Person)
people = Sql.table("people")

posts : Sql.Table(Pg, Post, Post)
posts = Sql.table("posts")

Slim : { id : I64, name : Str, score : I64 }

lite_people : Sql.Table(Lite, Slim, Slim)
lite_people = Sql.table("people")

lite_rated : Sql.Table(Lite, Person, Person)
lite_rated = Sql.table("people")

titled : Str -> Sql.Clause(Pg, Post)
titled = |t| posts.clause(|p| p.title == t)

search : Str -> Sql.Dynamic(Pg, Person)
search = |t| people.dynamic().filter(titled(t))

main! = |_args| Ok({})
