# Control of tests/must-not-compile/mysql_full_join.roc: the query with a `left_join`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

NewPerson : { name : Str, team : Try(I64, [Null]) }

people : Sql.Table(My, Person, NewPerson)
people = Sql.table("people")

Team : { id : I64, title : Str }

teams : Sql.Table(My, Team, { title : Str })
teams = Sql.table("teams")

q : {} -> Sql.Prepared(My, List({ id : I64 }))
q = |{}| Sql.from(people).left_join(teams, |p, t| p.team == Ok(t.id)).select(|(p, _)| { id: p.id }).ready()

main! = |_args| Ok({})
