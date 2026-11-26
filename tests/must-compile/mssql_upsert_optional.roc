# Control of tests/must-not-compile/mssql_upsert_optional.roc: the row type with no `?:` field.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str, score : I64, team : Try(I64, [Null]) }

NewPerson : { name : Str, score : I64, team : Try(I64, [Null]) }

people : Sql.Table(Ms, Person, NewPerson)
people = Sql.table("people")

q : List(NewPerson) -> Sql.Prepared(Ms, Sql.Written)
q = |ns| Sql.insert_many(people, ns).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})
