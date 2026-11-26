# Must not compile: a patch that changes no field: the UPDATE would write nothing.
# Control: tests/must-compile/write_patch_no_change.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(_, Person, NewPerson)
people = Sql.table("people")

q : I64 -> Sql.Prepared(Pg, Sql.Written)
q = |id| Sql.update(people, |p| p.id == id, |p| p).ready()

main! = |_args| Ok({})
