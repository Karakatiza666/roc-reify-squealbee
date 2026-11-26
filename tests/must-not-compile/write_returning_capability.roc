# Must not compile: RETURNING on a database type without the capability `returning`.
# Control: tests/must-compile/write_returning_capability.roc.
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

NoReturning : Sql.Db(Sqlite.Plain, { sqlite : {} })

q : I64 -> Sql.Prepared(NoReturning, List({ id : I64 }))
q = |id| Sql.delete(people, |p| p.id == id).returning(|p| { id: p.id }).ready()

main! = |_args| Ok({})
