# Must not compile: a body that tags `tx.run!`'s error again. `tx.run!` gives
# `[Db(Sql.Error)]` already (03 R233), so `.map_err(|e| Db(e))` makes `Db(Db(..))`.
# Control: tests/must-compile/tx_run_tagged_twice.roc.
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
gone! = |conn| conn.transaction!({}, |tx| tx.run!(remove(1)).map_err(|e| Db(e)))

main! = |_args| Ok({})
