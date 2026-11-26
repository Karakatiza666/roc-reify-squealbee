# Control of tests/must-not-compile/write_conflict_target.roc: the same program without the mistake.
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

q : NewPerson -> Sql.Prepared(Pg, Sql.Written)
q = |n| Sql.insert(people, n).on_conflict_ignore(|p| p.name).ready()

main! = |_args| Ok({})
