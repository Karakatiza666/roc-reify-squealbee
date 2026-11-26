# Must not compile: a `?:` field of the insert type is NOT NULL with no default (05 §4.2, check 4).
# Control: tests/must-compile/schema_optional_not_null.roc (the same field nullable in the row type).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, name : Str, note : Str }

items : Sql.Table(Pg, Item, { name : Str, note ?: Str })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
