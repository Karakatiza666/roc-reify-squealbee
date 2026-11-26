# Must compile (03 Q5): a transaction's body that captures the outer `Conn`
# and runs a statement on it. Roc has no linear types, so the distinct `Tx`
# type cannot make this a compile error (05 §6.3); the guard is at run time,
# where the driver can tell (14 F-7.1).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Lite, Person, Person)
people = Sql.table("people")

remove : I64 -> Sql.Prepared(Lite, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

both! : Sql.Conn(Lite) => Try(Sql.Written, _)
both! = |conn| conn.transaction!(
	{},
	|tx| {
		_ = tx.run!(remove(1)).map_err(|e| Db(e))?
		conn.run!(remove(2)).map_err(|e| Db(e))
	},
)

main! = |_args| Ok({})
