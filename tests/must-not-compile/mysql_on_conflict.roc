# Must not compile: an upsert with a conflict target on MySQL (19 G29, 03 R122). `Mysql.Caps` has no `on_conflict`; `on_duplicate_key` fires on any unique key.
# Control: tests/must-compile/mysql_on_conflict.roc (the same upsert with `on_duplicate_key`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

NewPerson : { name : Str, team : Try(I64, [Null]) }

people : Sql.Table(My, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(My, Sql.Written)
q = |{}| Sql.insert(people, { name: "ann", team: Err(Null) }).on_conflict(|p| p.name, |old, new| { ..old, team: new.team }).ready()

main! = |_args| Ok({})
