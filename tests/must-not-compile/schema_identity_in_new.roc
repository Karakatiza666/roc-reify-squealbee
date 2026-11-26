# Must not compile: the insert type requires the identity column (05 §4.2, check 2).
# Control: tests/must-compile/schema_identity_in_new.roc (the identity column `?:` in the insert type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
