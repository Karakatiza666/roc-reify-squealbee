# Must not compile: a clause's lambda is translated where the clause is written,
# while the compiler runs (05 §4.7, §4.8): a builtin with no SQL form is
# refused there, with the caret on the call.
# Control: tests/must-compile/dyn_unmapped_builtin.roc.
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

at_least : I64 -> Sql.Clause(Pg, Person)
at_least = |m| people.clause(|p| p.score // 2 > m)

main! = |_args| Ok({})
