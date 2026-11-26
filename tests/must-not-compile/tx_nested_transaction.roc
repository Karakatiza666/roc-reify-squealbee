# Must not compile: a transaction started on a Tx. Only savepoint! nests (05 §6.3,
# 03 U8). Control: tests/must-compile/tx_nested_transaction.roc.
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

nested! : Sql.Conn(Lite) => Try(Sql.Written, _)
nested! = |conn| conn.transaction!({}, |tx| tx.transaction!({}, |inner| inner.run!(remove(1)).map_err(|e| Db(e))))

main! = |_args| Ok({})
