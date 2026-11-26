# Must not compile: a `GROUPS` frame with `EXCLUDE TIES` on SQL Server (19 G5): the compiler has no form, so `ready()` fails while the compiler runs.
# Control: tests/must-compile/mssql_groups_frame.roc (the window with a `ROWS` frame).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

NewPerson : { name : Str, team : Try(I64, [Null]) }

people : Sql.Table(Ms, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(Ms, List({ id : I64, ties : I64 }))
q = |{}| Sql.from(people).select_w(|w, _s, p| { id: p.id, ties: Sql.count_over(w, Sql.over(w).order_asc(p.name).groups_between(Current, Current).exclude_ties()) }).ready()

main! = |_args| Ok({})
