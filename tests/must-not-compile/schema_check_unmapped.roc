# Must not compile: a check whose lambda has no SQL form (05 §10.2) (translation refused).
# Control: tests/must-compile/schema_check_unmapped.roc (a check the translator maps).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Item : { id : I64, n : I64 }

items : Sql.Table(Pg, Item, { n : I64 })
items = Sql.table("items")

items_def : Sql.Defined(Pg)
items_def = items.define().identity(|i| i.id).check("even", |i| i.n // 2 > 0).done()

main! = |_args| Ok({})
