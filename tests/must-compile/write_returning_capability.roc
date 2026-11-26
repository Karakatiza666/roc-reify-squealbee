# Control of tests/must-not-compile/write_returning_capability.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(_, Person, NewPerson)
people = Sql.table("people")

q : I64 -> Sql.Prepared(Lite, List({ id : I64 }))
q = |id| Sql.delete(people, |p| p.id == id).returning(|p| { id: p.id }).ready()

main! = |_args| Ok({})
