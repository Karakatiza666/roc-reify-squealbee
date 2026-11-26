# Control of tests/must-not-compile/duckdb_savepoint.roc: the same body on
# DuckDB with no savepoint.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Duck, Person, Person)
people = Sql.table("people")

remove : I64 -> Sql.Prepared(Duck, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

body! : Sql.Conn(Duck) => Try(Sql.Written, _)
body! = |conn| conn.transaction!({}, |tx| tx.run!(remove(1)).map_err(|e| Db(e)))

main! = |_args| Ok({})
