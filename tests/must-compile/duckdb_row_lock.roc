# Control of tests/must-not-compile/duckdb_row_lock.roc: the query on DuckDB
# with no lock.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Duck, Person, Person)
people = Sql.table("people")

unlocked : Sql.Prepared(Duck, List(Person))
unlocked = Sql.from(people).filter(|p| p.id == 1).ready()

main! = |_args| Ok({})
