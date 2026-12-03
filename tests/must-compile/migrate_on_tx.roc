# Control of tests/must-not-compile/migrate_on_tx.roc: migrate! on the `Conn`,
# outside a transaction, compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

outside! : Sql.Conn(Lite), List(Sql.Migration) => Try(Sql.Applied, [Db(Sql.Error)])
outside! = |conn, files| conn.migrate!(files)

main! = |_args| Ok({})
