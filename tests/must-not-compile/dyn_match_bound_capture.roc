# Must not compile: a clause written inline that captures a name bound by a `match`
# pattern (05 §3.8, fork change F3): the compiler cannot bind it. The
# control writes the clause in a helper function, as 05 §3.8 does.
# Control: tests/must-compile/dyn_match_bound_capture.roc.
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

search : Try(Str, [None]) -> Sql.Dynamic(Pg, Person)
search = |name| match name {
	Ok(n) => people.dynamic().filter(people.clause(|p| p.name == n))
	Err(_) => people.dynamic()
}

main! = |_args| Ok({})
