# Control of tests/must-not-compile/tx_run_tagged_twice.roc: the body with `tx.run!` as it is.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Lite, Person, Person)
people = Sql.table("people")

remove : I64 -> Sql.Prepared(Lite, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

gone! : Sql.Conn(Lite) => Try(Sql.Written, _)
gone! = |conn| conn.transaction!({}, |tx| tx.run!(remove(1)))

main! = |_args| Ok({})
