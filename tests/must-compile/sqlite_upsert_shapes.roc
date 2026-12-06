# Control of tests/must-not-compile/sqlite_upsert_shapes.roc: the same rows with `DO NOTHING` (two statements, not refused), and as a captured list (03 R176).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

NewPerson : { name : Str, score ?: I64 }

people : Sql.Table(Lite, Person)
people = Sql.table("people")

people_new : Sql.Into(Lite, Person, NewPerson)
people_new = people.into()

two_shapes : List(NewPerson)
two_shapes = [{ name: "ann", score: 1 }, { name: "bob" }]

q : {} -> Sql.Prepared(Lite, Sql.Written)
q = |{}| people_new.insert_many(two_shapes).on_conflict_ignore(|p| p.name).ready()

q_many : List(NewPerson) -> Sql.Prepared(Lite, Sql.Written)
q_many = |rows| people_new.insert_many(rows).on_conflict(|p| p.name, |old, _new| { ..old, score: old.score + 1 }).ready()

expect (q({}).to_sql() ?? []).len() == 2
expect q_many(two_shapes).to_sql().is_ok()

main! = |_args| Ok({})
