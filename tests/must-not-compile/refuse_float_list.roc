# Must not compile: only lists of integers and of `Str` can be bound as one
# parameter.
# Control: tests/must-compile/refuse_float_list.roc.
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

q : List(F64) -> Sql.Prepared(Pg, List({ id : I64 }))
q = |xs| Sql.from(people).filter(|p| xs.contains(p.score.to_f64())).select(|p| { id: p.id }).ready()

main! = |_args| Ok({})
