# Must not compile: an upsert of captured rows with a `?:` field on SQL Server (19 G29, 20 Q-12.4.1). The rows are the source of a `MERGE`, which has no `DEFAULT`.
# Control: tests/must-compile/mssql_upsert_optional.roc (the row type with no `?:` field).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(Ms, Person, NewPerson)
people = Sql.table("people")

q : List(NewPerson) -> Sql.Prepared(Ms, Sql.Written)
q = |ns| Sql.insert_many(people, ns).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})
