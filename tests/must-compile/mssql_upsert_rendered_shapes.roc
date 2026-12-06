# Control of tests/must-not-compile/mssql_upsert_rendered_shapes.roc: both rows give the `?:` field, so the rows have one shape.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(Ms, Person)
people = Sql.table("people")

people_new = people.without(|{ id: _, ..r }| r)

rows : List(NewPerson)
rows = [{ name: "a", score: 1, team: 7 }, { name: "b", score: 2, team: 8 }]

q : {} -> Sql.Prepared(Ms, Sql.Written)
q = |{}| people_new.insert_many(rows).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})
