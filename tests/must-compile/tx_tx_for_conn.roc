# Control of tests/must-not-compile/tx_tx_for_conn.roc: a Conn where a Conn is needed.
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

on_conn! : Sql.Conn(Lite) => Try(Sql.Written, [Db(Sql.Error)])
on_conn! = |conn| conn.run!(remove(1))

inside! : Sql.Conn(Lite) => Try(Sql.Written, [Db(Sql.Error)])
inside! = |conn| on_conn!(conn)

main! = |_args| Ok({})
