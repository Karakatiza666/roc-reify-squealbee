# Must not compile: a clause that reads a `Dec` column on SQLite (03 R5) is refused
# where it is written.
# Control: tests/must-compile/dyn_dec_sqlite.roc.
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

rated : I64 -> Sql.Clause(Lite, Person)
rated = |m| lite_rated.clause(|p| p.rate > 0.5 and p.score > m)

main! = |_args| Ok({})
