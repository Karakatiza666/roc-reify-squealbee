# Control of tests/must-not-compile/mysql_long_name.roc: the name of 64 characters.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Item : { id : I64 }

items : Sql.Table(My, Item, {})
items = Sql.table("tttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttt")

items_def : Sql.Defined(My)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
