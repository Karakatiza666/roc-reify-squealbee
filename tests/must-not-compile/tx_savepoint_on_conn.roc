# Must not compile: savepoint! on a Conn; a savepoint exists only inside a
# transaction (05 §6.3). Control: tests/must-compile/tx_savepoint_on_conn.roc.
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

outside! : Sql.Conn(Lite) => Try(Sql.Written, _)
outside! = |conn| conn.savepoint!(|tx| tx.run!(remove(1)).map_err(|e| Db(e)))

main! = |_args| Ok({})
