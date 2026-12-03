# Must not compile: a PostgreSQL statement run on a SQLite connection.
# The connection and the statement carry their database type, so `run!`
# rejects the pair (05 §4.5, statement to connection; 01 n11).
# Control: tests/must-compile/dialect_match.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

count! : Sql.Conn(Lite), Sql.Prepared(Pg, Sql.Written) => Try(Sql.Written, [Db(Sql.Error)])
count! = |conn, statement| conn.run!(statement)

main! = |_args| Ok({})
