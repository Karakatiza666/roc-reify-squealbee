# Must not compile: an `insert_from` whose query's result is not the insert type.
# Control: tests/must-compile/write_insert_from_type.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(Pg, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(Pg, Sql.Written)
q = |{}| Sql.insert_from(people, Sql.from(people).select(|p| { name: p.name })).ready()

main! = |_args| Ok({})
