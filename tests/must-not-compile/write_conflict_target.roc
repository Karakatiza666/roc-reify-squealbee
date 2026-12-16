# Must not compile: a conflict target that is not columns of the table.
# Control: tests/must-compile/write_conflict_target.roc.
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

q : NewPerson -> Sql.Prepared(Pg, Sql.Written)
q = |n| people_new.insert(n).on_conflict_ignore(|p| p.score + 1).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
