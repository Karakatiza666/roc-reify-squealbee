# Control of tests/must-not-compile/dyn_clause_other_db.roc: the same program without the mistake.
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

named : Str -> Sql.Clause(Pg, Slim)
named = |t| pg_slim.clause(|p| p.name == t)

search : Str -> Sql.Dynamic(Pg, Slim)
search = |t| pg_slim.dynamic().filter(named(t))

main! = |_args| Ok({})
