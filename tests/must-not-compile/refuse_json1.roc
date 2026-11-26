# Must not compile: a captured list is bound as one parameter, which needs
# JSON1 on SQLite; `Sqlite.Db({})` does not declare it, and `ready()` turns
# the renderer's refusal into a compile-time error (07 F-1.4).
# Control: tests/must-compile/refuse_json1.roc.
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

q : List(I64) -> Sql.Prepared(Lite, List({ id : I64 }))
q = |xs| Sql.from(people).filter(|p| xs.contains(p.score)).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
