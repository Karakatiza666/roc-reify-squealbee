# Control of tests/must-not-compile/tx_body_bare_error.roc: the application's error in App(..).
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

guard! : Sql.Conn(Lite), I64 => Try(Sql.Written, _)
guard! = |conn, n| conn.transaction!({}, |tx| if (n < 0) Err(App(Negative)) else tx.run!(remove(n)).map_err(|e| Db(e)))

main! = |_args| Ok({})
