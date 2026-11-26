# Must not compile: `RETURNING` on MySQL (19 G27). `Mysql.Caps` has no `returning`.
# Control: tests/must-compile/mysql_returning.roc (the insert with no `RETURNING`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

NewPerson : { name : Str, team : Try(I64, [Null]) }

people : Sql.Table(My, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(My, List({ id : I64 }))
q = |{}| Sql.insert(people, { name: "ann", team: Err(Null) }).returning(|p| { id: p.id }).ready()

main! = |_args| Ok({})
