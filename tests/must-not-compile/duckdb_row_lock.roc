# Must not compile: `FOR UPDATE` on DuckDB (19 §1.1). `Duckdb.Caps` has no
# `row_locks`.
# Control: tests/must-compile/duckdb_row_lock.roc (the query with no lock).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Duck, Person, Person)
people = Sql.table("people")

locked : Sql.Prepared(Duck, List(Person))
locked = Sql.from(people).filter(|p| p.id == 1).for_update().ready()

main! = |_args| Ok({})
