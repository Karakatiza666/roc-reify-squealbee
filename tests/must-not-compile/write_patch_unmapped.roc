# Must not compile: a patch that computes a value with no SQL form.
# Control: tests/must-compile/write_patch_unmapped.roc.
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

q : {} -> Sql.Prepared(Lite, Sql.Written)
q = |{}| Sql.update(people, |p| p.score > 3, |p| { ..p, score: p.score // 2 }).ready()

main! = |_args| Ok({})
