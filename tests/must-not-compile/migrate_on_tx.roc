# Must not compile: migrate! inside a transaction body. A migration runs each
# section in a transaction of its own, so it exists only on `Conn` (05 §6.3,
# 14 F-7.8). Control: tests/must-compile/migrate_on_tx.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

inside! : Sql.Conn(Lite), List(Sql.Migration) => Try(Sql.Applied, _)
inside! = |conn, files| conn.transaction!({}, |tx| tx.migrate!(files).map_err(|e| Db(e)))

main! = |_args| Ok({})
