# Control of tests/must-not-compile/write_insert_from_type.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(Pg, Person)
people = Sql.table("people")

people_new = people.without(|{ id: _, ..r }| r)

as_new : Person -> NewPerson
as_new = |p| { name: p.name, score: p.score }

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| people_new.insert_from(Sql.from(people).select(as_new)).ready()

main! = |_args| Ok({})
