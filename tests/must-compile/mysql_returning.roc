# Control of tests/must-not-compile/mysql_returning.roc: the insert with no `RETURNING`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

people : Sql.Table(My, Person)
people = Sql.table("people")

q : {} -> Sql.Prepared(My, Sql.Written)
q = |{}| people_new.insert({ name: "ann", team: Err(Null) }).ready()

main! = |_args| Ok({})

people_new = people.without(|{ id: _, ..r }| r)
