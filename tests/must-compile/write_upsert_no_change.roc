# Control of tests/must-not-compile/write_upsert_no_change.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(_, Person)
people = Sql.table("people")

q : NewPerson -> Sql.Prepared(Lite, Sql.Written)
q = |n| people_new.insert(n).on_conflict(|p| p.name, |old, new| { ..old, score: new.score }).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
