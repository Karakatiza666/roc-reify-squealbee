# Must not compile: ORDER BY a captured value sorts by a constant (05 §5.5).
# Control: tests/must-compile/refuse_order_by_constant.roc.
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
q = |n| Sql.from(people).order_by(|_| n, Asc).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
