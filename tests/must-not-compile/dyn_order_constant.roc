# Must not compile: a sort key as a value is checked against the dialect's renderer
# where it is written (13 F-6.4): `ORDER BY` a captured value sorts by a
# constant, so it is refused while the compiler runs, not when the program
# runs.
# Control: tests/must-compile/dyn_order_constant.roc.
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

by : I64 -> Sql.Order(Pg, Person)
by = |m| people.order(|_p| m)

main! = |_args| Ok({})
