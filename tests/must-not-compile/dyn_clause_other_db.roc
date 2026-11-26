# Must not compile: a clause of one database's table in another database's dynamic
# statement is a type error at `filter`.
# Control: tests/must-compile/dyn_clause_other_db.roc.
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

pg_slim : Sql.Table(Pg, Slim, Slim)
pg_slim = Sql.table("people")

lite_rated : Sql.Table(Lite, Person, Person)
lite_rated = Sql.table("people")

named : Str -> Sql.Clause(Lite, Slim)
named = |t| lite_people.clause(|p| p.name == t)

search : Str -> Sql.Dynamic(Pg, Slim)
search = |t| pg_slim.dynamic().filter(named(t))

main! = |_args| Ok({})
