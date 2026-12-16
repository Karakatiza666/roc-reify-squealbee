# Must not compile: an upsert on a database type without the capability
# `on_conflict` (03 R113). MySQL has no upsert with a conflict target, so its
# `Caps` lacks it; this test's type is SQLite's without it.
# Control: tests/must-compile/no_on_conflict.roc (the type with `on_conflict`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

NoUpsert : Sql.Db(Sqlite.Plain, { sqlite : {}, returning : {}, savepoints : {} })

Person : { id : I64, name : Str }

people : Sql.Table(NoUpsert, Person)
people = Sql.table("people")

q : {} -> Sql.Prepared(NoUpsert, Sql.Written)
q = |{}| people_new.insert({ name: "ann" }).on_conflict_ignore(|p| p.name).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
