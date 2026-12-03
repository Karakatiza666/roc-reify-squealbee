# Control of tests/must-not-compile/schema_array_mysql.roc: the list as
# `Sql.JsonOf(List(Str))`, a JSON column.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Item : { id : I64, tags : Sql.JsonOf(List(Str)) }

items : Sql.Table(My, Item, { tags : Sql.JsonOf(List(Str)) })
items = Sql.table("items")

items_def : Sql.Defined(My)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
