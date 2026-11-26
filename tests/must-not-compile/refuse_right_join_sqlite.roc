# Must not compile: SQLite before 3.39 has no RIGHT JOIN; the method needs the
# capability `right_join`, which `Sqlite.Db({})` does not have.
# Control: tests/must-compile/refuse_right_join_sqlite.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

Loose : { a ?: I64 }

people : Sql.Table(_, Person, Person)
people = Sql.table("people")

loose : Sql.Table(_, Loose, Loose)
loose = Sql.table("loose")

q : {} -> Sql.Prepared(Lite, List({ id : I64 }))
q = |{}| Sql.from(people).right_join(people, |a, b| a.id == b.id).select(|(_, b)| { id: b.id }).ready()

main! = |_args| Ok({})
