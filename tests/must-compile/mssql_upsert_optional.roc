# Control of tests/must-not-compile/mssql_upsert_optional.roc: the row type with no `?:` field.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str, score : I64, team : Try(I64, [Null]) }

NewPerson : { name : Str, score : I64, team : Try(I64, [Null]) }

people : Sql.Table(Ms, Person)
people = Sql.table("people")

people_new = people.without(|{ id: _, ..r }| r)

q : List(NewPerson) -> Sql.Prepared(Ms, Sql.Written)
q = |ns| people_new.insert_many(ns).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})
