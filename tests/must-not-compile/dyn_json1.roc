# Must not compile: a clause that binds a list as one parameter needs `json1` on
# SQLite; the clause is rendered with its table while the compiler runs, so
# the dialect's refusal stops the build where the clause is written (13
# F-6.4).
# Control: tests/must-compile/dyn_json1.roc.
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

any_score : List(I64) -> Sql.Clause(Lite, Slim)
any_score = |xs| lite_people.clause(|p| xs.contains(p.score))

main! = |_args| Ok({})
