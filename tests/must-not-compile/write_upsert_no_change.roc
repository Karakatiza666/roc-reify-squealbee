# Must not compile: an upsert whose patch keeps the row there: `on_conflict_ignore` says that.
# Control: tests/must-compile/write_upsert_no_change.roc.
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
q = |n| people_new.insert(n).on_conflict(|p| p.name, |old, _new| old).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
