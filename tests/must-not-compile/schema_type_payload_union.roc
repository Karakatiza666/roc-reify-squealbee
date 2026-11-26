# Must not compile: a tag union with payloads as a column (05 §8.3) (05 §4.2, check 5).
# Control: tests/must-compile/schema_type_payload_union.roc (a union without payloads).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, shape : [Circle(I64), Square(I64)] }

items : Sql.Table(Pg, Item, { shape : [Circle(I64), Square(I64)] })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
