# Must not compile: a `GROUPS` frame with `EXCLUDE TIES` on MySQL (19 G5): the compiler has no form, so `ready()` fails while the compiler runs.
# Control: tests/must-compile/mysql_groups_frame.roc (the window with a `ROWS` frame).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

NewPerson : { name : Str, team : Try(I64, [Null]) }

people : Sql.Table(My, Person, NewPerson)
people = Sql.table("people")

q : {} -> Sql.Prepared(My, List({ id : I64, ties : I64 }))
q = |{}| Sql.from(people).select_w(|w, _s, p| { id: p.id, ties: Sql.count_over(w, Sql.over(w).order_asc(p.name).groups_between(Current, Current).exclude_ties()) }).ready()

main! = |_args| Ok({})
