# Control of tests/must-not-compile/write_insert_missing_field.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

people : Sql.Table(Pg, Person)
people = Sql.table("people")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| people_new.insert({ name: "x", score: 1 }).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
