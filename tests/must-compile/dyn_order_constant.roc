# Control of tests/must-not-compile/dyn_order_constant.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, rate : Dec }

Post : { id : I64, author : I64, title : Str }

people : Sql.Table(Pg, Person)
people = Sql.table("people")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

Slim : { id : I64, name : Str, score : I64 }

lite_people : Sql.Table(Lite, Slim)
lite_people = Sql.table("people")

lite_rated : Sql.Table(Lite, Person)
lite_rated = Sql.table("people")

by : I64 -> Sql.Order(Pg, Person)
by = |m| people.order(|p| p.score + m)

main! = |_args| Ok({})
