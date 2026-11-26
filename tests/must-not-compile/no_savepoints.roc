# Must not compile: `tx.savepoint!` on a database type without the capability
# `savepoints` (03 R113, R119). DuckDB has no savepoints, so its `Caps` lacks
# it; this test's type is SQLite's without it.
# Control: tests/must-compile/no_savepoints.roc (the type with `savepoints`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

NoSp : Sql.Db(Sqlite.Plain, { sqlite : {}, returning : {}, on_conflict : {} })

Person : { id : I64, name : Str }

people : Sql.Table(NoSp, Person, Person)
people = Sql.table("people")

remove : I64 -> Sql.Prepared(NoSp, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

body! : Sql.Conn(NoSp) => Try(Sql.Written, _)
body! = |conn| conn.transaction!({}, |t| t.savepoint!(|tx| tx.run!(remove(1)).map_err(|e| Db(e))))

main! = |_args| Ok({})
