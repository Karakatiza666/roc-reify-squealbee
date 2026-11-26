# Must not compile: a Postgres.Timestamptz column on SQLite (05 §8.3) (05 §4.2, check 5).
# Control: tests/must-compile/schema_timestamptz_sqlite.roc (the same table on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, at : Postgres.Timestamptz }

items : Sql.Table(Lite, Item, { at : Postgres.Timestamptz })
items = Sql.table("items")

items_def : Sql.Defined(Lite)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
