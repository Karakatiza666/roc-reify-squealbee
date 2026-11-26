# Control of tests/must-not-compile/no_on_conflict.roc: the same program on a
# database type with the capability `on_conflict`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Upsert : Sql.Db(Sqlite.Plain, { sqlite : {}, returning : {}, savepoints : {}, on_conflict : {} })

Person : { id : I64, name : Str }

NewPerson : { name : Str }

people : Sql.Table(Upsert, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(Upsert, Sql.Written)
q = |{}| Sql.insert(people, { name: "ann" }).on_conflict_ignore(|p| p.name).ready()

main! = |_args| Ok({})
