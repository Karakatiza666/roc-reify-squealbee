# Control of tests/must-not-compile/no_on_conflict.roc: the same program on a
# database type with the capability `on_conflict`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Upsert : Sql.Db(Sqlite.Plain, { sqlite : {}, returning : {}, savepoints : {}, on_conflict : {} })

Person : { id : I64, name : Str }

people : Sql.Table(Upsert, Person)
people = Sql.table("people")

q : {} -> Sql.Prepared(Upsert, Sql.Written)
q = |{}| people_new.insert({ name: "ann" }).on_conflict_ignore(|p| p.name).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
