# Must not compile: an upsert of two rendered rows on SQL Server where one row leaves out a `?:` field and the other gives it (03 R188, 20 F-12.5.5). The rows are the source of a `MERGE`, which has no `DEFAULT`: a field that every row leaves out is left out of the insert, but rows that leave out different fields have no form.
# Control: tests/must-compile/mssql_upsert_rendered_shapes.roc (both rows give the field).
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
rows = [{ name: "a", score: 1, team: 7 }, { name: "b", score: 2 }]

q : {} -> Sql.Prepared(Ms, Sql.Written)
q = |{}| people_new.insert_many(rows).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})
