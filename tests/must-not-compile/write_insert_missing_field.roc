# Must not compile: an insert whose record lacks a required field of the insert type.
# Control: tests/must-compile/write_insert_missing_field.roc.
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
q = |{}| Sql.insert(people, { name: "x" }).ready()

main! = |_args| Ok({})
