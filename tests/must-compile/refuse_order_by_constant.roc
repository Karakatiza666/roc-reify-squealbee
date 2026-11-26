# Control of tests/must-not-compile/refuse_order_by_constant.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

Loose : { a ?: I64 }

people : Sql.Table(_, Person, Person)
people = Sql.table("people")

loose : Sql.Table(_, Loose, Loose)
loose = Sql.table("loose")

q : I64 -> Sql.Prepared(Pg, List({ id : I64 }))
q = |n| Sql.from(people).order_by(|p| p.score + n, Asc).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
