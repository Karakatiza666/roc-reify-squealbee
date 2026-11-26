# Control of tests/must-not-compile/schema_missing_column.roc: the same column with a default.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str, active : Bool }

items : Sql.Table(Pg, Item, { name : Str })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).default(|i| i.active, Bool.True).done()

main! = |_args| Ok({})
