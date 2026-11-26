# Must not compile: an isolation level the options do not have (05 §6.3).
# Control: tests/must-compile/tx_unknown_isolation.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Lite, Person, Person)
people = Sql.table("people")

pg_people : Sql.Table(Pg, Person, Person)
pg_people = Sql.table("people")

remove : I64 -> Sql.Prepared(Lite, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

pg_remove : I64 -> Sql.Prepared(Pg, Sql.Written)
pg_remove = |id| Sql.delete(pg_people, |p| p.id == id).ready()

snap! : Sql.Conn(Pg) => Try(Sql.Written, _)
snap! = |conn| conn.transaction!({ isolation: Snapshot }, |tx| tx.run!(pg_remove(1)).map_err(|e| Db(e)))

main! = |_args| Ok({})
