# Control of tests/must-not-compile/schema_timestamptz_sqlite.roc: the same table on PostgreSQL.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, at : Postgres.Timestamptz }

items : Sql.Table(Pg, Item, { at : Postgres.Timestamptz })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
