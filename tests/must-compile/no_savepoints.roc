# Control of tests/must-not-compile/no_savepoints.roc: the same program on a
# database type with the capability `savepoints`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Sp : Sql.Db(Sqlite.Plain, { sqlite : {}, returning : {}, on_conflict : {}, savepoints : {} })

Person : { id : I64, name : Str }

people : Sql.Table(Sp, Person, Person)
people = Sql.table("people")

remove : I64 -> Sql.Prepared(Sp, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

body! : Sql.Conn(Sp) => Try(Sql.Written, _)
body! = |conn| conn.transaction!({}, |t| t.savepoint!(|tx| tx.run!(remove(1)).map_err(|e| Db(e))))

main! = |_args| Ok({})
