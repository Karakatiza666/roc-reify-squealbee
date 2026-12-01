# Must not compile: a PostgreSQL statement run in a SQLite transaction: a Tx
# carries its database type as a Conn does (05 §4.5). Control:
# tests/must-compile/tx_dialect_mismatch.roc.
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

mixed! : Sql.Tx(Lite) => Try(Sql.Written, [Db(Sql.Error)])
mixed! = |tx| tx.run!(pg_remove(1))

main! = |_args| Ok({})
