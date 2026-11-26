# Control of tests/must-not-compile/tx_nested_transaction.roc: savepoint! nests.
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
nested! = |conn| conn.transaction!({}, |tx| tx.savepoint!(|inner| inner.run!(remove(1)).map_err(|e| Db(e))))

main! = |_args| Ok({})
