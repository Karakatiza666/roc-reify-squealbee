# Control of tests/must-not-compile/mysql_timestamptz.roc: the table with a `Sql.Timestamp`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql
import sql.Postgres

My : Mysql.Db({})

Item : { id : I64, at : Sql.Timestamp }

items : Sql.Table(My, Item, { at : Sql.Timestamp })
items = Sql.table("items")

items_def : Sql.Defined(My)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
