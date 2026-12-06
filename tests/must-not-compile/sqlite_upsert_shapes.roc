# Must not compile: on SQLite a `DO UPDATE` of literal rows of two shapes (one row leaves out `score`) is two statements, so it is refused (03 R176).
# Control: tests/must-compile/sqlite_upsert_shapes.roc (the same rows with `on_conflict_ignore`, and as a captured list).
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
q = |{}| people_new.insert_many(two_shapes).on_conflict(|p| p.name, |old, _new| { ..old, score: old.score + 1 }).ready()

main! = |_args| Ok({})
