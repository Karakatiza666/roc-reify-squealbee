# Must not compile: `FOR UPDATE` on SQL Server (19 §3.5, 03 R113). `Mssql.Caps` has no
# `row_locks`.
# Control: tests/must-compile/mssql_row_lock.roc (the query with no lock).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Ms, Person, Person)
people = Sql.table("people")

locked : Sql.Prepared(Ms, List(Person))
locked = Sql.from(people).filter(|p| p.id == 1).for_update().ready()

main! = |_args| Ok({})
