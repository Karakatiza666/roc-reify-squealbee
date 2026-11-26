# Must not compile: a `Postgres.Timestamptz` column on MySQL (19 §2.5, 03 R123): MySQL has no type that keeps an instant.
# Control: tests/must-compile/mysql_timestamptz.roc (the table with a `Sql.Timestamp`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql
import sql.Postgres

My : Mysql.Db({})

Item : { id : I64, at : Postgres.Timestamptz }

items : Sql.Table(My, Item, { at : Postgres.Timestamptz })
items = Sql.table("items")

items_def : Sql.Defined(My)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
