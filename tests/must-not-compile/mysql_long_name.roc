# Must not compile: a table name of 65 characters on MySQL (19 G23): MySQL allows 64, and the name is refused, never cut.
# Control: tests/must-compile/mysql_long_name.roc (the name of 64 characters).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Item : { id : I64 }

items : Sql.Table(My, Item, {})
items = Sql.table("ttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttt")

items_def : Sql.Defined(My)
items_def = items.define().identity(|i| i.id).done()

main! = |_args| Ok({})
