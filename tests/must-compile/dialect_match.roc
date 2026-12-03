# Control for tests/must-not-compile/dialect_mismatch.roc: the same
# program with one database type compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

count! : Sql.Conn(Pg), Sql.Prepared(Pg, Sql.Written) => Try(Sql.Written, [Db(Sql.Error)])
count! = |conn, statement| conn.run!(statement)

main! = |_args| Ok({})
