# Control of tests/must-not-compile/write_insert_missing_field.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(Pg, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert(people, { name: "x", score: 1 }).ready()

main! = |_args| Ok({})
