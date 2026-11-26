# Control of tests/must-not-compile/mssql_row_lock.roc: the query on SQL Server
# with no lock.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Ms, Person, Person)
people = Sql.table("people")

unlocked : Sql.Prepared(Ms, List(Person))
unlocked = Sql.from(people).filter(|p| p.id == 1).ready()

main! = |_args| Ok({})
